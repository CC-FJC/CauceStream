"""Activity feed schemas (room-wide device event log)."""

from datetime import datetime

from pydantic import BaseModel, Field


class ActivityEventRead(BaseModel):
    """One activity notification: a relevant change in a device's
    state, enriched so the UI never needs extra per-event queries.

    Value semantics depend on `event_type`:
    - device_state_changed: previous/new in {active, idle}.
    - status_changed: previous/new in {online, offline}.
    - media_changed: previous/new are media ids as text ("unknown"
      when the device reports no valid media); the matching
      `*_media_name` fields carry their display names.
    """

    id: int
    event_type: str
    device_uid: str
    device_name: str
    previous_value: str | None
    new_value: str | None
    # Display names for media_changed values (None for other event
    # types and for media deleted from the library).
    previous_media_name: str | None = None
    new_media_name: str | None = None
    # User who caused the event (content changes made from the
    # admin app); None for device-originated events.
    actor: str | None = None
    created_at: datetime


class ActivityPage(BaseModel):
    """One page of the activity feed plus the total number of events
    matching the same filters (the UI paginates with "load more")."""

    total: int = Field(ge=0)
    events: list[ActivityEventRead]
