"""Background runner that fires the room power schedule.

Pure asyncio, same pattern as the offline sweep and the Samsung
poller: one tick every `CAUCE_SCHEDULE_TICK_S` seconds. When a next
instant is due, the runner launches the room master job WITHOUT the
operator PIN (the schedule was authorized when it was configured),
awaits it (always bounded by the master deadline), records the run and
recomputes the next occurrence.

Occurrence semantics (agreed with the room operators):
- Missed while the backend was down -> SKIPPED, never caught up. The
  first tick after startup recomputes an already-due instant instead
  of firing it: surprise mass power actions on boot are worse than a
  skipped occurrence.
- Due while a manual master job runs -> retried on the next ticks for
  up to `CAUCE_SCHEDULE_BUSY_RETRY_S`; past that the occurrence is
  recorded as `skipped_busy` and rescheduled.
"""

import asyncio
import logging
from datetime import datetime

from app.core.config import get_settings
from app.core.database import AsyncSessionLocal
from app.core.exceptions import ConflictError
from app.services.device_service import DeviceService
from app.services.room_master_service import get_room_master_service
from app.services.schedule_service import ScheduleService
from app.utils.time import ensure_utc, utc_now

logger = logging.getLogger(__name__)

# tick outcome -> report bucket
OUTCOMES = ("fired", "busy", "skipped_busy", "recovered")


class ScheduleRunner:
    """Ticks the schedule and drives the master power job."""

    def __init__(self, *, session_factory=None, master=None) -> None:
        # session_factory/master exist for the hermetic tests.
        self._session_factory = session_factory or AsyncSessionLocal
        self._master = master
        self._last_tick: datetime | None = None
        # action -> UTC instant first seen due-but-busy.
        self._busy_since: dict[str, datetime] = {}

    @property
    def master(self):
        if self._master is None:
            self._master = get_room_master_service()
        return self._master

    async def tick_once(self, *, now: datetime | None = None) -> dict:
        """One scheduler pass. Returns a small report (tests/logging)."""
        now = now or utc_now()
        report = {key: [] for key in OUTCOMES}
        async with self._session_factory() as session:
            service = ScheduleService(session)
            schedule = await service.get()
            if schedule is None or not schedule.enabled:
                self._busy_since.clear()
                self._last_tick = now
                return report
            for action, due_at in (
                ("on", ensure_utc(schedule.next_on_at)),
                ("off", ensure_utc(schedule.next_off_at)),
            ):
                if due_at is None or due_at > now:
                    continue
                if self._last_tick is None:
                    # First tick after startup with an already-due
                    # instant: the occurrence was missed while the
                    # process was down. Skip it, reschedule from now.
                    await service.recompute_next(schedule, action, from_utc=now)
                    report["recovered"].append(action)
                    logger.info(
                        "Room schedule: skipped missed %s occurrence (due %s)",
                        action,
                        due_at.isoformat(),
                    )
                    continue
                outcome = await self._fire(session, service, schedule, action, due_at, now)
                report[outcome].append(action)
            self._last_tick = now
            return report

    async def _fire(
        self,
        session,
        service: ScheduleService,
        schedule,
        action: str,
        due_at: datetime,
        now: datetime,
    ) -> str:
        """Launch (or fail to launch) the master job for one due action."""
        try:
            devices = await DeviceService(session).list_devices()
            job = await self.master.start_system_power(action, devices)
        except ConflictError:
            return await self._handle_busy(service, schedule, action, due_at, now)

        self._busy_since.pop(action, None)
        started = utc_now()
        await self.master.await_completion()
        finished = utc_now()
        await service.record_run(
            schedule.id,
            action=action,
            status="completed",
            triggered_at=due_at,
            started_at=started,
            finished_at=finished,
            total=job.total,
            succeeded=job.succeeded,
            failed=job.failed,
        )
        await service.recompute_next(schedule, action, from_utc=finished)
        logger.info(
            "Room schedule fired %s at %s: %d/%d devices ok",
            action,
            due_at.isoformat(),
            job.succeeded,
            job.total,
        )
        return "fired"

    async def _handle_busy(
        self,
        service: ScheduleService,
        schedule,
        action: str,
        due_at: datetime,
        now: datetime,
    ) -> str:
        """A master job is running: retry within the busy window."""
        settings = get_settings()
        since = self._busy_since.setdefault(action, now)
        if (now - since).total_seconds() < settings.CAUCE_SCHEDULE_BUSY_RETRY_S:
            return "busy"
        await service.record_run(
            schedule.id,
            action=action,
            status="skipped_busy",
            triggered_at=due_at,
            detail=(
                "A master power job stayed busy for over "
                f"{int(settings.CAUCE_SCHEDULE_BUSY_RETRY_S)} s"
            ),
        )
        await service.recompute_next(schedule, action, from_utc=now)
        self._busy_since.pop(action, None)
        logger.warning(
            "Room schedule skipped %s (due %s): master job busy",
            action,
            due_at.isoformat(),
        )
        return "skipped_busy"

    async def run_forever(self) -> None:
        """Tick immediately at startup, then every tick interval.

        The immediate first tick is what classifies an already-due
        instant as "missed while down" (skip) instead of firing it.
        """
        interval = get_settings().CAUCE_SCHEDULE_TICK_S
        while True:
            try:
                await self.tick_once()
            except asyncio.CancelledError:
                raise
            except Exception:
                logger.exception("Room schedule tick failed; retrying next cycle")
            await asyncio.sleep(interval)
