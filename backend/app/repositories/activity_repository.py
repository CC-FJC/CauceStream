"""Room-wide activity feed data access."""

from datetime import datetime

import sqlalchemy as sa
from sqlalchemy import Select, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import Device, DeviceEvent
from app.models.device_event import EVENT_MEDIA_CHANGED

# A first heartbeat with no media reports NULL -> "unknown": the
# establishment of an empty value, not a content notification. The
# feed hides it (the per-device history keeps it); a real media
# dropping back to "unknown" (5 -> "unknown") still shows.
_MEDIA_ESTABLISHMENT = (
    (DeviceEvent.event_type == EVENT_MEDIA_CHANGED)
    & (DeviceEvent.previous_value.is_(None))
    & (DeviceEvent.new_value == "unknown")
)


class ActivityRepository:
    """Activity feed queries. No business rules here.

    Every event row is joined with its device (the feed always shows
    the device by uid and name). Events whose device was deleted never
    appear: the FK cascades, so an orphaned event cannot exist.
    """

    def __init__(self, session: AsyncSession) -> None:
        self.session = session

    def _filtered(
        self,
        stmt: Select,
        *,
        event_types: list[str],
        device_uid: str | None,
        since: datetime | None,
        until: datetime | None,
    ) -> Select:
        stmt = stmt.where(
            DeviceEvent.event_type.in_(event_types), sa.not_(_MEDIA_ESTABLISHMENT)
        )
        if device_uid is not None:
            stmt = stmt.where(Device.device_uid == device_uid)
        if since is not None:
            stmt = stmt.where(DeviceEvent.created_at >= since)
        if until is not None:
            stmt = stmt.where(DeviceEvent.created_at <= until)
        return stmt

    async def list_events(
        self,
        *,
        event_types: list[str],
        device_uid: str | None = None,
        since: datetime | None = None,
        until: datetime | None = None,
        limit: int,
        offset: int,
    ) -> list[tuple[DeviceEvent, str, str]]:
        """Newest events first; a deterministic id tiebreak keeps the
        order stable between pages when many events share a second."""
        stmt = select(DeviceEvent, Device.device_uid, Device.name).join(
            Device, DeviceEvent.device_id == Device.id
        )
        stmt = self._filtered(
            stmt,
            event_types=event_types,
            device_uid=device_uid,
            since=since,
            until=until,
        )
        stmt = stmt.order_by(
            DeviceEvent.created_at.desc(), DeviceEvent.id.desc()
        ).limit(limit).offset(offset)
        rows = await self.session.execute(stmt)
        return [(event, device_uid, device_name) for event, device_uid, device_name in rows]

    async def count_events(
        self,
        *,
        event_types: list[str],
        device_uid: str | None = None,
        since: datetime | None = None,
        until: datetime | None = None,
    ) -> int:
        """Total events matching the filters (not just the page): the
        UI decides whether a "load more" page exists."""
        stmt = select(func.count()).select_from(DeviceEvent).join(
            Device, DeviceEvent.device_id == Device.id
        )
        stmt = self._filtered(
            stmt,
            event_types=event_types,
            device_uid=device_uid,
            since=since,
            until=until,
        )
        return int(await self.session.scalar(stmt) or 0)
