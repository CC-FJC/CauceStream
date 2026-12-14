"""Tests hermeticos del runner de la programacion de sala.

El job maestro se sustituye por un fake: aqui se prueba la mecanica
del tick (ocurrencia perdida tras reinicio -> salto; ocurrencia en su
hora -> disparo + corrida registrada; job maestro ocupado -> reintento
y salto con registro), nunca el abanico real de encendido.
"""

from datetime import timedelta
from types import SimpleNamespace

import pytest
from sqlalchemy.ext.asyncio import async_sessionmaker

from app.core.config import get_settings
from app.core.exceptions import ConflictError
from app.schemas.device import DeviceRegister
from app.services.device_service import DeviceService
from app.services.schedule_runner import ScheduleRunner
from app.services.schedule_service import ScheduleService
from app.utils.time import ensure_utc, utc_now

get_settings().CAUCE_TIMEZONE = "America/Bogota"

UIDS = ["UID-0", "UID-1"]


@pytest.fixture
async def session_factory(db_engine):
    yield async_sessionmaker(db_engine, expire_on_commit=False)


class FakeMaster:
    """Mismo contrato que RoomMasterService para el camino del runner."""

    def __init__(self) -> None:
        self.calls: list[tuple[str, list[str]]] = []
        self.completions = 0
        self.busy = False
        # Informe agregado del "job": un fallo parcial.
        self.outcome = SimpleNamespace(total=2, succeeded=1, failed=1)

    async def start_system_power(self, action, devices):
        if self.busy:
            raise ConflictError("A master power job is already running")
        self.calls.append((action, [d.device_uid for d in devices]))
        return self.outcome

    async def await_completion(self):
        self.completions += 1


async def seed_devices(session_factory):
    async with session_factory() as session:
        service = DeviceService(session)
        for uid in UIDS:
            await service.register(
                DeviceRegister(device_uid=uid, name=f"Pantalla {uid}", type="screen")
            )


async def seed_schedule(session_factory, *, enabled=True):
    async with session_factory() as session:
        service = ScheduleService(session)
        await service.put(
            on_time="08:00",
            off_time="17:00",
            weekdays=[0, 1, 2, 3, 4, 5, 6],
            enabled=enabled,
        )


async def force_due(session_factory, action, *, minutes_ago=5):
    """Simula una ocurrencia vencida (caida del servidor incluida)."""
    async with session_factory() as session:
        schedule = await ScheduleService(session).get()
        setattr(
            schedule, f"next_{action}_at", utc_now() - timedelta(minutes=minutes_ago)
        )
        await session.commit()


async def fetch_schedule(session_factory):
    async with session_factory() as session:
        return await ScheduleService(session).get()


async def fetch_runs(session_factory):
    async with session_factory() as session:
        return await ScheduleService(session).list_runs(10, 0)


async def test_no_schedule_nothing_happens(session_factory):
    master = FakeMaster()
    runner = ScheduleRunner(session_factory=session_factory, master=master)
    report = await runner.tick_once()
    assert report == {"fired": [], "busy": [], "skipped_busy": [], "recovered": []}
    assert master.calls == []


async def test_disabled_schedule_never_fires(session_factory):
    master = FakeMaster()
    await seed_devices(session_factory)
    await seed_schedule(session_factory, enabled=False)
    runner = ScheduleRunner(session_factory=session_factory, master=master)
    report = await runner.tick_once()
    assert report["fired"] == []
    assert master.calls == []
    schedule = await fetch_schedule(session_factory)
    assert schedule.next_on_at is None
    assert schedule.next_off_at is None


async def test_missed_occurrence_on_first_tick_is_skipped(session_factory):
    """Arranque del backend con una ocurrencia ya vencida: salto (no
    catch-up), reprogramada desde ahora, sin tocar dispositivos."""
    master = FakeMaster()
    await seed_devices(session_factory)
    await seed_schedule(session_factory)
    await force_due(session_factory, "on")

    runner = ScheduleRunner(session_factory=session_factory, master=master)
    report = await runner.tick_once()
    assert report["recovered"] == ["on"]
    assert report["fired"] == []
    assert master.calls == []
    assert master.completions == 0

    # Sin corrida registrada (no hubo disparo) y reprogramada al futuro.
    total, runs = await fetch_runs(session_factory)
    assert (total, runs) == (0, [])
    schedule = await fetch_schedule(session_factory)
    assert ensure_utc(schedule.next_on_at) > utc_now()


async def test_due_occurrence_fires_master_job(session_factory):
    master = FakeMaster()
    await seed_devices(session_factory)
    await seed_schedule(session_factory)
    runner = ScheduleRunner(session_factory=session_factory, master=master)

    # Primer tick sin nada vencido: deja constancia de que el proceso
    # esta vivo (la ocurrencia que sigue ya no sera "perdida").
    report = await runner.tick_once()
    assert report["fired"] == []

    await force_due(session_factory, "on")
    report = await runner.tick_once()
    assert report["fired"] == ["on"]
    # El abanico recibio TODO el inventario, en el camino sin PIN.
    assert master.calls == [("on", UIDS)]
    assert master.completions == 1

    # La corrida queda registrada con el informe agregado del job.
    total, runs = await fetch_runs(session_factory)
    assert total == 1
    run = runs[0]
    assert (run.action, run.status) == ("on", "completed")
    assert (run.total, run.succeeded, run.failed) == (2, 1, 1)
    assert run.started_at is not None
    assert run.finished_at is not None
    assert run.triggered_at <= run.started_at

    # Y la accion queda reprogramada al futuro.
    schedule = await fetch_schedule(session_factory)
    assert ensure_utc(schedule.next_on_at) > utc_now()


async def test_busy_master_retries_then_records_skip(session_factory, monkeypatch):
    master = FakeMaster()
    await seed_devices(session_factory)
    await seed_schedule(session_factory)
    runner = ScheduleRunner(session_factory=session_factory, master=master)
    await runner.tick_once()  # proceso vivo

    master.busy = True
    await force_due(session_factory, "off")
    report = await runner.tick_once()
    # Dentro de la ventana de reintento: ni salto ni corrida.
    assert report["busy"] == ["off"]
    total, runs = await fetch_runs(session_factory)
    assert total == 0

    # La ventana se agota: se registra el salto y se reprograma.
    monkeypatch.setattr(get_settings(), "CAUCE_SCHEDULE_BUSY_RETRY_S", 0.0)
    report = await runner.tick_once()
    assert report["skipped_busy"] == ["off"]
    assert master.calls == []
    total, runs = await fetch_runs(session_factory)
    assert total == 1
    run = runs[0]
    assert (run.action, run.status) == ("off", "skipped_busy")
    assert run.total is None
    assert run.detail and "busy" in run.detail
    schedule = await fetch_schedule(session_factory)
    assert ensure_utc(schedule.next_off_at) > utc_now()


async def test_schedule_updated_between_ticks_uses_new_times(session_factory):
    """Un PUT mientras el runner vive reprograma sin disparar nada."""
    master = FakeMaster()
    await seed_devices(session_factory)
    await seed_schedule(session_factory)
    runner = ScheduleRunner(session_factory=session_factory, master=master)
    await runner.tick_once()

    async with session_factory() as session:
        await ScheduleService(session).put(
            on_time="09:30", off_time="16:45", weekdays=[1, 3, 5]
        )
    report = await runner.tick_once()
    assert report["fired"] == []
    schedule = await fetch_schedule(session_factory)
    assert ensure_utc(schedule.next_on_at) > utc_now()
