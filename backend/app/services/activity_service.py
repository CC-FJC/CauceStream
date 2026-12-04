"""Room-wide activity feed business logic.

The activity module is a READ-ONLY projection of the device change
history (`device_events`): it never creates events, it only exposes
them with filters, pagination and presentation-ready enrichment
(device names, media names, content-change attribution).
"""

from datetime import UTC, datetime

from sqlalchemy.ext.asyncio import AsyncSession

from app.core.exceptions import BadRequestError
from app.models.device_event import (
    EVENT_DEVICE_REGISTERED,
    EVENT_DEVICE_STATE_CHANGED,
    EVENT_IP_CHANGED,
    EVENT_MAC_CHANGED,
    EVENT_MEDIA_CHANGED,
    EVENT_NAME_CHANGED,
    EVENT_PORT_CHANGED,
    EVENT_STATUS_CHANGED,
    EVENT_TYPE_CHANGED,
)
from app.repositories import ActivityRepository, MediaRepository
from app.schemas.activity import ActivityEventRead, ActivityPage

# The room's operational log by default: screen state, connectivity
# and content changes. Inventory edits (IP, MAC, name, type, port) and
# registrations exist in the history but are not part of the activity
# module; an explicit event_types list can still request them.
DEFAULT_EVENT_TYPES = (
    EVENT_DEVICE_STATE_CHANGED,
    EVENT_STATUS_CHANGED,
    EVENT_MEDIA_CHANGED,
)

_KNOWN_EVENT_TYPES = frozenset(
    {
        EVENT_DEVICE_REGISTERED,
        EVENT_DEVICE_STATE_CHANGED,
        EVENT_IP_CHANGED,
        EVENT_MAC_CHANGED,
        EVENT_MEDIA_CHANGED,
        EVENT_NAME_CHANGED,
        EVENT_PORT_CHANGED,
        EVENT_STATUS_CHANGED,
        EVENT_TYPE_CHANGED,
    }
)


def parse_event_types(raw: str | None) -> list[str]:
    """Parse the comma-separated `event_types` query parameter.

    Empty/absent means the module's default set. Unknown types are a
    400 (the caller must not silently get an empty feed).
    """
    if raw is None or not raw.strip():
        return list(DEFAULT_EVENT_TYPES)
    requested = [part.strip() for part in raw.split(",") if part.strip()]
    if not requested:
        raise BadRequestError("event_types must be a comma-separated list of event types")
    unknown = [event_type for event_type in requested if event_type not in _KNOWN_EVENT_TYPES]
    if unknown:
        raise BadRequestError(f"Unknown event type(s): {', '.join(sorted(unknown))}")
    seen: set[str] = set()
    return [t for t in requested if not (t in seen or seen.add(t))]


def _assume_utc(value: datetime) -> datetime:
    """Naive datetimes are interpreted as UTC: Postgres columns are
    timestamptz and aware comparisons must never fail. The UI always
    sends aware ISO timestamps; this only protects hand-written calls."""
    if value.tzinfo is None:
        return value.replace(tzinfo=UTC)
    return value


def _media_id(value: str | None) -> int | None:
    """Media ids are stored as text; "unknown" and other non-numeric
    values have no library row to resolve."""
    if value is None:
        return None
    try:
        media_id = int(value)
    except ValueError:
        return None
    return media_id if media_id >= 1 else None


class ActivityService:
    def __init__(self, session: AsyncSession) -> None:
        self.session = session
        self.activity = ActivityRepository(session)
        self.media = MediaRepository(session)

    async def list_activity(
        self,
        *,
        event_types: list[str],
        device_uid: str | None = None,
        since: datetime | None = None,
        until: datetime | None = None,
        limit: int,
        offset: int,
    ) -> ActivityPage:
        """One page of the newest-first feed plus the total matching
        the same filters."""
        since = _assume_utc(since) if since is not None else None
        until = _assume_utc(until) if until is not None else None
        total = await self.activity.count_events(
            event_types=event_types,
            device_uid=device_uid,
            since=since,
            until=until,
        )
        rows = await self.activity.list_events(
            event_types=event_types,
            device_uid=device_uid,
            since=since,
            until=until,
            limit=limit,
            offset=offset,
        )
        events = [
            ActivityEventRead(
                id=event.id,
                event_type=event.event_type,
                device_uid=device_uid,
                device_name=device_name,
                previous_value=event.previous_value,
                new_value=event.new_value,
                actor=event.actor,
                created_at=event.created_at,
            )
            for event, device_uid, device_name in rows
        ]
        await self._attach_media_names(events)
        return ActivityPage(total=total, events=events)

    async def _attach_media_names(self, events: list[ActivityEventRead]) -> None:
        """Resolve media display names for media_changed events in one
        batch query (never per event). Unresolvable values (deleted
        media, "unknown") keep None: the UI renders a fallback."""
        ids = {
            media_id
            for event in events
            if event.event_type == EVENT_MEDIA_CHANGED
            for media_id in (_media_id(event.previous_value), _media_id(event.new_value))
            if media_id is not None
        }
        if not ids:
            return
        names = await self.media.names_by_ids(sorted(ids))
        for event in events:
            if event.event_type != EVENT_MEDIA_CHANGED:
                continue
            previous_id = _media_id(event.previous_value)
            new_id = _media_id(event.new_value)
            event.previous_media_name = names.get(previous_id) if previous_id else None
            event.new_media_name = names.get(new_id) if new_id else None
