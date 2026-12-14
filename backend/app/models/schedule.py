"""Room power schedule ORM models.

A single row in `room_schedule` (the service always reads the lowest
id) configures WHEN the whole room turns on/off; the room master
service is HOW it happens. `on_time`/`off_time` are wall-clock times in
the room timezone (`CAUCE_TIMEZONE`), not UTC; `weekdays` holds Python
weekday numbers (0=Monday .. 6=Sunday).

`next_on_at`/`next_off_at` are the UTC instants the background runner
is waiting for (NULL while disabled). Missed occurrences while the
backend was down are SKIPPED, never caught up: on the first tick after
a restart the runner recomputes them from the current time.
"""

from datetime import datetime, time

from sqlalchemy import JSON, DateTime, ForeignKey, String, Time, func
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base


class RoomSchedule(Base):
    """The room-wide power schedule (singleton row)."""

    __tablename__ = "room_schedule"

    id: Mapped[int] = mapped_column(primary_key=True)
    on_time: Mapped[time] = mapped_column(Time)
    off_time: Mapped[time] = mapped_column(Time)
    weekdays: Mapped[list[int]] = mapped_column(JSON)
    enabled: Mapped[bool] = mapped_column(default=True)
    # UTC instants the runner waits for; recomputed on every write and
    # after a restart. NULL means "do not fire" (disabled).
    next_on_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), default=None
    )
    next_off_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), default=None
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), nullable=False
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        server_default=func.now(),
        onupdate=func.now(),
        nullable=False,
    )


class ScheduleRun(Base):
    """Persistent trace of one scheduled trigger.

    The room master job itself lives in memory; scheduled runs happen
    with nobody watching, so each fire (or busy-skip) is recorded here
    for auditing.
    """

    __tablename__ = "schedule_runs"

    id: Mapped[int] = mapped_column(primary_key=True)
    schedule_id: Mapped[int] = mapped_column(
        ForeignKey("room_schedule.id"), nullable=False
    )
    action: Mapped[str] = mapped_column(String(10))
    # "completed": the master job ran (per-device outcome summarized in
    # the counts). "skipped_busy": a master job never freed up.
    status: Mapped[str] = mapped_column(String(20))
    # UTC instant of the scheduled occurrence that produced this run.
    triggered_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    started_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), default=None
    )
    finished_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), default=None
    )
    total: Mapped[int | None] = mapped_column(default=None)
    succeeded: Mapped[int | None] = mapped_column(default=None)
    failed: Mapped[int | None] = mapped_column(default=None)
    detail: Mapped[str | None] = mapped_column(String(200), default=None)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), nullable=False
    )
