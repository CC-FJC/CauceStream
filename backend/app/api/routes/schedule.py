"""Programacion de encendido/apagado de la sala (HTTP layer only).

GET/PUT/PATCH /api/room/schedule y GET /api/room/schedule/runs.
La logica vive en ScheduleService; el disparo lo hace el runner de
fondo (`app/services/schedule_runner.py`), no estos endpoints.
Documentacion completa en `backend/docs/schedules.md`.
"""

from fastapi import APIRouter, Depends, Query

from app.api.deps import get_schedule_service, require_permission
from app.models.user import User
from app.schemas.schedule import (
    ScheduleOut,
    ScheduleRunList,
    ScheduleRunOut,
    ScheduleUpdate,
    ScheduleUpsert,
)
from app.services.schedule_service import ScheduleService

router = APIRouter(prefix="/room", tags=["room"])


@router.get(
    "/schedule",
    response_model=ScheduleOut | None,
    summary="Room power schedule (null when not configured)",
)
async def get_room_schedule(
    actor: User = Depends(require_permission("schedules.view")),
    service: ScheduleService = Depends(get_schedule_service),
):
    """La programacion vigente con sus proximas ejecuciones (UTC).

    `null` (200) significa que la sala no tiene programacion: el
    operador la crea con PUT. Mientras este deshabilitada, los
    `next_*_at` vienen null y el runner no dispara nada.
    """
    schedule = await service.get()
    return ScheduleOut.model_validate(schedule) if schedule else None


@router.put(
    "/schedule",
    response_model=ScheduleOut,
    summary="Create or replace the room power schedule",
)
async def put_room_schedule(
    payload: ScheduleUpsert,
    actor: User = Depends(require_permission("schedules.manage")),
    service: ScheduleService = Depends(get_schedule_service),
):
    """Crea la programacion unica o la reemplaza por completo.

    Las proximas ejecuciones se recalculan desde ahora: nada que ya
    paso se ejecuta tarde. 400 si on_time y off_time coinciden.
    """
    schedule = await service.put(
        on_time=payload.on_time,
        off_time=payload.off_time,
        weekdays=payload.weekdays,
        enabled=payload.enabled,
    )
    return ScheduleOut.model_validate(schedule)


@router.patch(
    "/schedule",
    response_model=ScheduleOut,
    summary="Partially update the room power schedule",
)
async def patch_room_schedule(
    payload: ScheduleUpdate,
    actor: User = Depends(require_permission("schedules.manage")),
    service: ScheduleService = Depends(get_schedule_service),
):
    """Actualizacion parcial (p. ej. alternar `enabled`).

    404 si todavia no existe programacion (crearla con PUT).
    """
    schedule = await service.patch(
        on_time=payload.on_time,
        off_time=payload.off_time,
        weekdays=payload.weekdays,
        enabled=payload.enabled,
    )
    return ScheduleOut.model_validate(schedule)


@router.get(
    "/schedule/runs",
    response_model=ScheduleRunList,
    summary="History of scheduled runs (newest first)",
)
async def list_room_schedule_runs(
    limit: int = Query(20, ge=1, le=100),
    offset: int = Query(0, ge=0),
    actor: User = Depends(require_permission("schedules.view")),
    service: ScheduleService = Depends(get_schedule_service),
):
    """Corridas de la programacion: disparos del job maestro (con su
    resultado agregado) y saltos por job ocupado. La auditoria de lo
    que corre sin nadie delante.
    """
    total, runs = await service.list_runs(limit, offset)
    return ScheduleRunList(
        total=total,
        runs=[ScheduleRunOut.model_validate(run) for run in runs],
    )
