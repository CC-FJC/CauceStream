"""Time helpers. All backend timestamps are timezone-aware UTC."""

from datetime import UTC, datetime, time
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from app.core.config import get_settings


def utc_now() -> datetime:
    """Current timezone-aware UTC datetime."""
    return datetime.now(UTC)


def ensure_utc(value: datetime | None) -> datetime | None:
    """Timezone-aware UTC datetime or None.

    PostgreSQL returns aware timestamps; SQLite (tests) returns naive
    ones. Naive values are interpreted as UTC so comparisons never mix
    naive and aware datetimes.
    """
    if value is None or value.tzinfo is not None:
        return value
    return value.replace(tzinfo=UTC)


def timezone_startup_error() -> str | None:
    """Check that CAUCE_TIMEZONE resolves; None when it does.

    Returns an actionable message when the room timezone cannot be
    loaded (missing tzdata package or a bad IANA name). Without this
    check the failure only surfaces as a 500 on the schedule
    endpoints, with no clue at boot: Windows has no system timezone
    database, so the tzdata package is a hard requirement of the
    room schedule feature.
    """
    name = get_settings().CAUCE_TIMEZONE
    try:
        ZoneInfo(name)
    except ZoneInfoNotFoundError:
        return (
            f"CAUCE_TIMEZONE '{name}' is not available: install the tzdata "
            "package (pip install tzdata) or fix the value; the room power "
            "schedule will fail with 500 until then"
        )
    except ValueError:
        return f"CAUCE_TIMEZONE '{name}' is not a valid IANA timezone name"
    return None


def parse_hhmm(value: str) -> time:
    """Parse a validated HH:MM string into a time object."""
    hours, minutes = value.split(":")
    return time(int(hours), int(minutes))


def format_hhmm(value: time) -> str:
    """Render a time as HH:MM."""
    return f"{value.hour:02d}:{value.minute:02d}"
