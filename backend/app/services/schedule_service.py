"""Business logic for the room power schedule.

The schedule decides WHEN the whole room turns on/off; the room master
service (`room_master_service`) is HOW. Times are wall-clock values in
the room timezone (`CAUCE_TIMEZONE`, default America/Bogota); the
stored `next_*_at` instants are UTC.

Missed occurrences are skipped, never caught up: every write recomputes
the next instants from "now", and the runner (schedule_runner.py) does
the same on the first tick after a restart.
"""

import logging
from datetime import UTC, datetime, time, timedelta
from zoneinfo import ZoneInfo

from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import get_settings
from app.core.exceptions import BadRequestError, NotFoundError
from app.models.schedule import RoomSchedule, ScheduleRun
from app.repositories.schedule_repository import ScheduleRepository
from app.utils.time import parse_hhmm

logger = logging.getLogger(__name__)

# Python weekday numbers: 0=Monday .. 6=Sunday.
WEEKDAY_NUMBERS = frozenset(range(7))


def normalize_weekdays(weekdays: list[int]) -> list[int]:
    """Sorted unique weekday numbers; raises on empty/out-of-range."""
    unique = sorted(set(weekdays))
    if not unique:
        raise BadRequestError("weekdays must not be empty")
    if any(day not in WEEKDAY_NUMBERS for day in unique):
        raise BadRequestError("weekdays must be numbers 0 (Mon) to 6 (Sun)")
    return unique


def next_occurrence(
    hhmm: time, weekdays: list[int], from_utc: datetime
) -> datetime:
    """Earliest UTC instant strictly after `from_utc` whose local wall
    clock equals `hhmm` on an allowed weekday.

    Strictly after: a schedule saved exactly at its own time takes the
    next matching day (no surprise immediate triggers). The scan window
    is 8 days, which always contains at least one allowed weekday.
    """
    tz = ZoneInfo(get_settings().CAUCE_TIMEZONE)
    local = from_utc.astimezone(tz)
    for offset in range(8):
        day = local.date() + timedelta(days=offset)
        if day.weekday() not in weekdays:
            continue
        # fold=0 (default): the room timezone has no DST transitions,
        # and America/Bogota has had none since 1994.
        candidate = datetime.combine(day, hhmm, tzinfo=tz)
        if candidate.astimezone(UTC) > from_utc:
            return candidate.astimezone(UTC)
    raise RuntimeError("unreachable: 8 days always contain an allowed weekday")


class ScheduleService:
    """Room schedule CRUD plus the persistence side of each run."""

    def __init__(self, session: AsyncSession) -> None:
        self.session = session
        self._repo = ScheduleRepository(session)

    async def get(self) -> RoomSchedule | None:
        return await self._repo.get()

    async def put(
        self,
        *,
        on_time: str,
        off_time: str,
        weekdays: list[int],
        enabled: bool = True,
    ) -> RoomSchedule:
        """Create or fully replace the singleton schedule."""
        on_t = parse_hhmm(on_time)
        off_t = parse_hhmm(off_time)
        if on_t == off_t:
            raise BadRequestError("on_time and off_time must differ")
        days = normalize_weekdays(weekdays)

        schedule = await self._repo.get()
        if schedule is None:
            schedule = await self._repo.add(RoomSchedule(on_time=on_t, off_time=off_t, weekdays=days, enabled=enabled))
        else:
            schedule.on_time = on_t
            schedule.off_time = off_t
            schedule.weekdays = days
            schedule.enabled = enabled
        self._refresh_next(schedule)
        await self.session.commit()
        # Los defaults/onupdate son SQL: sin refresh, la serializacion
        # de la respuesta intentaria una carga lazy fuera del async.
        await self.session.refresh(schedule)
        return schedule

    async def patch(
        self,
        *,
        on_time: str | None = None,
        off_time: str | None = None,
        weekdays: list[int] | None = None,
        enabled: bool | None = None,
    ) -> RoomSchedule:
        """Partially update the existing schedule (404 when none)."""
        schedule = await self._require_schedule()
        if on_time is not None:
            schedule.on_time = parse_hhmm(on_time)
        if off_time is not None:
            schedule.off_time = parse_hhmm(off_time)
        if schedule.on_time == schedule.off_time:
            raise BadRequestError("on_time and off_time must differ")
        if weekdays is not None:
            schedule.weekdays = normalize_weekdays(weekdays)
        if enabled is not None:
            schedule.enabled = enabled
        self._refresh_next(schedule)
        await self.session.commit()
        await self.session.refresh(schedule)
        return schedule

    async def list_runs(
        self, limit: int, offset: int
    ) -> tuple[int, list[ScheduleRun]]:
        return await self._repo.list_runs(limit, offset)

    async def record_run(
        self,
        schedule_id: int,
        *,
        action: str,
        status: str,
        triggered_at: datetime,
        started_at: datetime | None = None,
        finished_at: datetime | None = None,
        total: int | None = None,
        succeeded: int | None = None,
        failed: int | None = None,
        detail: str | None = None,
    ) -> ScheduleRun:
        """Persist one scheduled trigger outcome (fire or busy-skip)."""
        run = await self._repo.add_run(
            ScheduleRun(
                schedule_id=schedule_id,
                action=action,
                status=status,
                triggered_at=triggered_at,
                started_at=started_at,
                finished_at=finished_at,
                total=total,
                succeeded=succeeded,
                failed=failed,
                detail=detail,
            )
        )
        await self.session.commit()
        return run

    async def recompute_next(
        self, schedule: RoomSchedule, action: str, *, from_utc: datetime
    ) -> None:
        """Recompute ONE action's next instant and persist it.

        Runner path: called right after handling an occurrence, so the
        next instant is computed from the moment the previous one was
        actually handled (never from a stale "now").
        """
        if action == "on":
            schedule.next_on_at = next_occurrence(
                schedule.on_time, schedule.weekdays, from_utc
            )
        else:
            schedule.next_off_at = next_occurrence(
                schedule.off_time, schedule.weekdays, from_utc
            )
        await self.session.commit()

    async def _require_schedule(self) -> RoomSchedule:
        schedule = await self._repo.get()
        if schedule is None:
            raise NotFoundError("Room schedule is not configured")
        return schedule

    def _refresh_next(self, schedule: RoomSchedule) -> None:
        """Recompute both next instants from now; NULL while disabled.

        Called on every write: nothing in the past is ever kept, which
        is what makes missed occurrences skip instead of catching up.
        """
        if not schedule.enabled:
            schedule.next_on_at = None
            schedule.next_off_at = None
            return
        now = datetime.now(UTC)
        schedule.next_on_at = next_occurrence(schedule.on_time, schedule.weekdays, now)
        schedule.next_off_at = next_occurrence(schedule.off_time, schedule.weekdays, now)
