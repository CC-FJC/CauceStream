"""Esquemas de la programacion de encendido/apagado de la sala.

Contrato (ver backend/docs/schedules.md):
- GET    /api/room/schedule        -> ScheduleOut | null (null = sin configurar)
- PUT    /api/room/schedule        -> crea o reemplaza (upsert de la fila unica)
- PATCH  /api/room/schedule        -> actualizacion parcial (404 si no existe)
- GET    /api/room/schedule/runs   -> historial de corridas

Los horarios (`on_time`/`off_time`) son HH:MM en hora local de la sala
(`CAUCE_TIMEZONE`); `weekdays` usa numeros de dia de Python (0=lunes
.. 6=domingo). Las respuestas exponen las proximas ejecuciones en UTC.
"""

from datetime import datetime, time
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

from app.utils.time import format_hhmm

HHMM = Annotated[str, Field(pattern=r"^([01]\d|2[0-3]):[0-5]\d$")]
Weekday = Annotated[int, Field(ge=0, le=6)]

RunAction = Literal["on", "off"]
RunStatus = Literal["completed", "skipped_busy"]


class ScheduleUpsert(BaseModel):
    """Crea o reemplaza la programacion unica de la sala."""

    on_time: HHMM
    off_time: HHMM
    weekdays: list[Weekday] = Field(min_length=1, max_length=7)
    enabled: bool = True


class ScheduleUpdate(BaseModel):
    """Actualizacion parcial de la programacion existente."""

    on_time: HHMM | None = None
    off_time: HHMM | None = None
    weekdays: list[Weekday] | None = Field(default=None, min_length=1, max_length=7)
    enabled: bool | None = None


class ScheduleOut(BaseModel):
    """La programacion vigente y sus proximas ejecuciones (UTC).

    `next_on_at`/`next_off_at` son null mientras este deshabilitada.
    """

    model_config = ConfigDict(from_attributes=True)

    on_time: str
    off_time: str
    weekdays: list[int]
    enabled: bool
    next_on_at: datetime | None
    next_off_at: datetime | None
    created_at: datetime
    updated_at: datetime

    @field_validator("on_time", "off_time", mode="before")
    @classmethod
    def _format_time(cls, value: object) -> object:
        """El ORM guarda datetime.time; la API habla HH:MM."""
        if isinstance(value, time):
            return format_hhmm(value)
        return value


class ScheduleRunOut(BaseModel):
    """Una corrida de la programacion (disparo o salto por job ocupado)."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    action: RunAction
    status: RunStatus
    triggered_at: datetime
    started_at: datetime | None
    finished_at: datetime | None
    total: int | None
    succeeded: int | None
    failed: int | None
    detail: str | None
    created_at: datetime


class ScheduleRunList(BaseModel):
    """Pagina del historial de corridas, la mas reciente primero."""

    total: int
    runs: list[ScheduleRunOut]
