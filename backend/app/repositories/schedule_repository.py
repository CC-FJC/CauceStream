"""Room schedule data access."""

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import RoomSchedule, ScheduleRun


class ScheduleRepository:
    """All room schedule queries. No business rules here."""

    def __init__(self, session: AsyncSession) -> None:
        self.session = session

    async def get(self) -> RoomSchedule | None:
        """The singleton schedule row (lowest id), or None."""
        return await self.session.scalar(
            select(RoomSchedule).order_by(RoomSchedule.id).limit(1)
        )

    async def add(self, schedule: RoomSchedule) -> RoomSchedule:
        self.session.add(schedule)
        await self.session.flush()
        return schedule

    async def add_run(self, run: ScheduleRun) -> ScheduleRun:
        self.session.add(run)
        await self.session.flush()
        return run

    async def list_runs(
        self, limit: int, offset: int
    ) -> tuple[int, list[ScheduleRun]]:
        """Total count plus one page of runs, newest first."""
        total = await self.session.scalar(select(func.count()).select_from(ScheduleRun))
        rows = await self.session.scalars(
            select(ScheduleRun).order_by(ScheduleRun.id.desc()).limit(limit).offset(offset)
        )
        return int(total or 0), list(rows)
