"""Control Maestro de Sala: encendido/apagado REAL de todos los
dispositivos del inventario.

Reemplaza la implementacion temporal que disparaba las tareas
programadas de Windows (`Cauce_ON`/`Cauce_OFF`) via PowerShell. Ahora
la orden maestra verifica el PIN del operador y ejecuta, en paralelo y
con concurrencia acotada, el mismo camino que el control individual de
cada dispositivo (`app/power/executor.py`): preferencia de WebSocket
por capability, rescate con controlador nativo, ADB, Samsung MDC o
Wake-on-LAN.

El job vive en memoria (singleton): no se persiste nada en la BD, la
fuente de verdad del estado de cada pantalla sigue siendo el heartbeat
del dispositivo. Una orden a la vez; mientras un job corre, nuevas
ordenes reciben 409.
"""

import asyncio
import logging
import uuid
from dataclasses import dataclass, field
from datetime import UTC, datetime

from app.core.config import get_settings
from app.core.database import AsyncSessionLocal
from app.core.exceptions import BadRequestError, ConflictError
from app.core.security import verify_password
from app.models.device import Device
from app.models.user import User
from app.power.base import PowerControllerRegistry
from app.power.executor import Action, PowerExecution, execute_power_action
from app.schemas.room import MasterDeviceResult, RoomPowerStatus
from app.services.device_service import DeviceService

logger = logging.getLogger(__name__)


@dataclass
class MasterPowerJob:
    """Job maestro en curso o ultimo terminado (estado en memoria)."""

    job_id: str
    action: Action
    started_at: datetime
    # Orden estable del inventario: los resultados se reportan en este
    # orden, no en el de finalizacion de cada dispositivo.
    order: list[str]
    names: dict[str, str] = field(default_factory=dict)
    results: dict[str, MasterDeviceResult] = field(default_factory=dict)
    finished_at: datetime | None = None

    @property
    def running(self) -> bool:
        return self.finished_at is None

    @property
    def total(self) -> int:
        return len(self.order)

    @property
    def succeeded(self) -> int:
        return sum(1 for r in self.results.values() if r.success)

    @property
    def failed(self) -> int:
        return sum(1 for r in self.results.values() if not r.success)


def _result_from_execution(device: Device, execution: PowerExecution) -> MasterDeviceResult:
    """Mapea la ejecucion compartida al informe por dispositivo.

    Los errores que en el endpoint individual son 409/504, aqui son
    resultados fallidos del informe agregado.
    """
    if execution.error == "no_channel":
        return MasterDeviceResult(
            device_uid=device.device_uid,
            name=device.name,
            method="no_channel",
            executed=False,
            success=False,
            detail="Sin canal WebSocket vivo tras la espera",
        )
    if execution.error == "timeout":
        return MasterDeviceResult(
            device_uid=device.device_uid,
            name=device.name,
            method="timeout",
            executed=False,
            success=False,
            detail="Agoto el tiempo por dispositivo",
        )
    result = execution.result
    return MasterDeviceResult(
        device_uid=device.device_uid,
        name=device.name,
        method=result.method,
        executed=result.executed,
        success=result.success,
        detail=result.detail,
    )


class RoomMasterService:
    """Logica de negocio de la orden maestra de sala."""

    def __init__(self, registry: PowerControllerRegistry) -> None:
        self._registry = registry
        self._job: MasterPowerJob | None = None
        # Referencia viva al task para que el GC no lo recorte.
        self._runner: asyncio.Task | None = None

    async def start_power(
        self, actor: User, action: Action, pin: str, devices: list[Device]
    ) -> MasterPowerJob:
        """Verifica el PIN, crea el job y dispara el abanico.

        Nunca espera a que la sala termine: devuelve el job creado
        (202) y el progreso se consulta con [status].
        """
        if not await verify_password(pin, actor.password_hash):
            raise BadRequestError("Wrong PIN")
        return await self._launch(action, devices)

    async def start_system_power(
        self, action: Action, devices: list[Device]
    ) -> MasterPowerJob:
        """Dispara el mismo abanico sin verificar PIN (scheduler).

        La programacion se autorizo al configurarla (permiso
        `schedules.manage` en la escritura); a la hora programada no
        hay operador delante y el PIN no aplica: es el freno contra
        pulsaciones accidentales del boton maestro manual, no un
        permiso.
        """
        return await self._launch(action, devices)

    async def await_completion(self) -> MasterPowerJob | None:
        """Espera a que termine el job lanzado (camino del scheduler).

        Siempre acotado: el job tiene deadline global propio
        (`CAUCE_ROOM_MASTER_TIMEOUT_S`) y nunca queda colgado.
        """
        if self._runner is not None:
            await self._runner
        return self._job

    async def _launch(self, action: Action, devices: list[Device]) -> MasterPowerJob:
        """Crea el job (si ninguno corre) y dispara el abanico."""
        if self._job is not None and self._job.running:
            raise ConflictError("A master power job is already running")

        job = MasterPowerJob(
            job_id=uuid.uuid4().hex[:8],
            action=action,
            started_at=datetime.now(UTC),
            order=[d.device_uid for d in devices],
            names={d.device_uid: d.name for d in devices},
        )
        self._job = job
        self._runner = asyncio.create_task(self._run(job, devices))
        return job

    async def status(self) -> RoomPowerStatus:
        """Progreso del job en curso o del ultimo terminado."""
        job = self._job
        if job is None:
            return RoomPowerStatus(state="none")
        return RoomPowerStatus(
            state="running" if job.running else "completed",
            action=job.action,
            job_id=job.job_id,
            total=len(job.order),
            succeeded=job.succeeded,
            failed=job.failed,
            results=[job.results[uid] for uid in job.order if uid in job.results],
            started_at=job.started_at,
            finished_at=job.finished_at,
        )

    async def _run(self, job: MasterPowerJob, devices: list[Device]) -> None:
        """Abanico paralelo con concurrencia acotada y deadline global."""
        settings = get_settings()
        semaphore = asyncio.Semaphore(settings.CAUCE_ROOM_MASTER_CONCURRENCY)
        pending = {d.device_uid for d in devices}

        async def one(device: Device) -> None:
            async with semaphore:
                execution = await execute_power_action(device, job.action, self._registry)
                await self._persist_opportunistic_pair(device, execution)
                job.results[device.device_uid] = _result_from_execution(device, execution)
                pending.discard(device.device_uid)

        async def fan_out() -> None:
            await asyncio.gather(*(one(d) for d in devices))

        try:
            await asyncio.wait_for(fan_out(), timeout=settings.CAUCE_ROOM_MASTER_TIMEOUT_S)
        except asyncio.TimeoutError:
            # Deadline global: los dispositivos que no llegaron a correr
            # quedan como fallo explicado, no desaparecen del informe.
            for uid in pending:
                job.results[uid] = MasterDeviceResult(
                    device_uid=uid,
                    name=job.names.get(uid, uid),
                    method="deadline",
                    executed=False,
                    success=False,
                    detail="No llego a ejecutarse dentro del plazo global de la orden",
                )
            logger.warning("Master power job %s hit the global deadline", job.job_id)
        except Exception:  # noqa: BLE001 - el job nunca debe morir en silencio
            logger.exception("Master power job %s crashed", job.job_id)
        finally:
            job.finished_at = datetime.now(UTC)

    async def _persist_opportunistic_pair(self, device: Device, execution: PowerExecution) -> None:
        """Emparejamiento oportunista Samsung dentro del job maestro.

        Igual que el endpoint individual: si la TV concedio un token
        nuevo durante la orden, se persiste en su propia sesion (el
        job vive fuera del ciclo de vida de la peticion).
        """
        granted = execution.granted_token
        settings = get_settings()
        if not granted or (
            device.power_token == granted
            and device.power_pair_name == settings.CAUCE_SAMSUNG_PAIR_NAME
        ):
            return
        try:
            async with AsyncSessionLocal() as session:
                await DeviceService(session).store_samsung_pair(
                    device.device_uid, granted, settings.CAUCE_SAMSUNG_PAIR_NAME
                )
        except Exception:  # noqa: BLE001 - nunca rompe la orden maestra
            logger.exception("Could not persist Samsung pair for %s", device.device_uid)


_singleton: RoomMasterService | None = None


def get_room_master_service() -> RoomMasterService:
    """Singleton: el job debe sobrevivir a la peticion que lo creo.

    Sin parametros: FastAPI analiza las dependencias como si cada
    argumento fuera un parametro de query/body del endpoint.
    """
    global _singleton
    if _singleton is None:
        from app.power import get_power_registry

        _singleton = RoomMasterService(get_power_registry())
    return _singleton
