"""Room activity feed endpoint."""

from datetime import datetime

from fastapi import APIRouter, Depends, Query

from app.api.deps import get_activity_service, require_permission
from app.models.user import User
from app.schemas.activity import ActivityPage
from app.services.activity_service import ActivityService, parse_event_types

router = APIRouter(prefix="/activity", tags=["activity"])


@router.get(
    "",
    response_model=ActivityPage,
    summary="Room activity feed",
)
async def list_activity(
    event_types: str | None = Query(
        default=None,
        max_length=200,
        description=(
            "Comma-separated event types (device_state_changed, "
            "status_changed, media_changed, ip_changed, ...). Empty = "
            "the activity module's default set (screen state, "
            "connectivity, content changes)."
        ),
    ),
    device_uid: str | None = Query(
        default=None, max_length=100, description="Only events of this device."
    ),
    since: datetime | None = Query(
        default=None, description="Events created at or after this moment (ISO 8601)."
    ),
    until: datetime | None = Query(
        default=None, description="Events created at or before this moment (ISO 8601)."
    ),
    limit: int = Query(default=30, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    actor: User = Depends(require_permission("devices.view")),
    service: ActivityService = Depends(get_activity_service),
):
    """Newest-first room activity log with filters and pagination.

    Each event comes enriched (device name, media names for content
    changes, attribution of admin-originated events) so a page renders
    without extra queries. `total` counts every event matching the
    filters, not only the returned page.
    """
    return await service.list_activity(
        event_types=parse_event_types(event_types),
        device_uid=device_uid,
        since=since,
        until=until,
        limit=limit,
        offset=offset,
    )
