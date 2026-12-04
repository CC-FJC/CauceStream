"""Control Maestro de Sala: encendido y apagado de todos los
dispositivos del inventario.

La orden exige el permiso `devices.control` Y el PIN del operador
(verificado contra su cuenta: freno contra pulsaciones accidentales).
Ejecuta en paralelo el mismo camino de control que el endpoint
individual (ver `app/power/executor.py`); el progreso del job se
consulta con GET. Documentacion completa en
`backend/docs/room_master.md`.
"""

from fastapi import APIRouter, Depends, status

from app.api.deps import (
    get_device_service,
    get_room_master_service,
    require_permission,
)
from app.models.user import User
from app.schemas.room import (
    RoomPowerAccepted,
    RoomPowerRequest,
    RoomPowerStatus,
)
from app.services.device_service import DeviceService
from app.services.room_master_service import RoomMasterService

router = APIRouter(prefix="/room", tags=["room"])


@router.post(
    "/power",
    response_model=RoomPowerAccepted,
    status_code=status.HTTP_202_ACCEPTED,
    summary="Turn the whole room on or off (master fan-out)",
)
async def set_room_power(
    payload: RoomPowerRequest,
    actor: User = Depends(require_permission("devices.control")),
    service: DeviceService = Depends(get_device_service),
    master: RoomMasterService = Depends(get_room_master_service),
):
    """Aceptar la orden maestra y disparar el job en segundo plano.

    El 202 significa "job lanzado", no "sala encendida": cada
    dispositivo tarda (ADB, Wake-on-LAN, esperas de arranque) y el
    resultado por equipo se consulta con `GET /room/power`. El PIN del
    body se verifica contra la cuenta del operador (400 si no coincide)
    y solo un job corre a la vez (409 si ya hay uno activo).
    """
    devices = await service.list_devices()
    job = await master.start_power(actor, payload.action, payload.pin, devices)
    return RoomPowerAccepted(
        job_id=job.job_id, action=payload.action, total=job.total
    )


@router.get(
    "/power",
    response_model=RoomPowerStatus,
    summary="Room master job progress",
)
async def get_room_power(
    actor: User = Depends(require_permission("devices.control")),
    master: RoomMasterService = Depends(get_room_master_service),
):
    """Progreso del job maestro en curso o del ultimo terminado.

    El estado vive en memoria (no hay historial en la BD): tras un
    reinicio del backend vuelve a `state=none`. El estado autoritativo
    de cada pantalla sigue llegando por los heartbeats.
    """
    return await master.status()
