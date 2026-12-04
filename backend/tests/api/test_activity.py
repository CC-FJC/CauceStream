"""Activity feed tests: the room-wide event log with filters,
pagination, enrichment (device/media names) and attribution of
admin-originated content changes."""

from datetime import UTC, datetime, timedelta

from sqlalchemy import select

from app.models import Device, DeviceEvent, Media
from tests.conftest import (
    ADMIN_EMAIL,
    ADMIN_PASSWORD,
    MEDIATOR_EMAIL,
    MEDIATOR_PASSWORD,
    bearer,
    login,
)

UID = "CAUCE-001"
OTHER_UID = "CAUCE-002"


async def register_device(client, token, uid=UID):
    response = await client.post(
        "/api/devices",
        json={
            "device_uid": uid,
            "name": f"Pantalla {uid}",
            "type": "screen",
            "ip_address": "10.15.1.151",
            "port": 8001,
        },
        headers=bearer(token),
    )
    assert response.status_code == 201, response.text


async def create_media(db_session, name="Loop sala") -> int:
    """Create a library medium straight through the ORM (test setup)."""
    media = Media(
        name=name,
        media_type="url",
        external_url="https://example.com/loop",
    )
    db_session.add(media)
    await db_session.commit()
    return media.id


async def heartbeat(client, uid=UID, device_state="active", current_media=None):
    """Heartbeat: los campos generales van en el primer nivel; el
    medio (atributo especifico del dispositivo) va dentro de payload.
    Sin current_media el servidor guarda explicitamente 'unknown'."""
    payload = {
        "ip_address": "10.15.1.151",
        "device_state": device_state,
        "payload": {} if current_media is None else {"current_media": current_media},
    }
    return await client.post(f"/api/devices/{uid}/heartbeat", json=payload)


async def assign(client, token, uid=UID, media_id=None):
    return await client.put(
        f"/api/devices/{uid}/assignment",
        json={"media_id": media_id},
        headers=bearer(token),
    )


async def activity(client, token, **params):
    return await client.get("/api/activity", params=params, headers=bearer(token))


# --- Feed shape ---


async def test_activity_feed_lists_default_event_types(
    client, admin, db_session
):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_device(client, token)

    # First heartbeat: connectivity + operational state (active).
    response = await heartbeat(client)
    assert response.status_code == 200

    page = (await activity(client, token)).json()
    # The default feed is the operational log: device_registered and
    # inventory edits (IP/port) never appear, only screen state,
    # connectivity and content changes.
    assert page["total"] == 2
    assert [event["event_type"] for event in page["events"]] == [
        "device_state_changed",
        "status_changed",
    ]
    first = page["events"][1]
    assert first["device_uid"] == UID
    assert first["device_name"] == f"Pantalla {UID}"
    assert first["previous_value"] == "offline"
    assert first["new_value"] == "online"
    assert first["actor"] is None


async def test_activity_feed_orders_newest_first(client, admin, db_session):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_device(client, token)

    await heartbeat(client)  # status_changed + device_state_changed
    await heartbeat(client, device_state="idle")  # device_state_changed

    page = (await activity(client, token)).json()
    events = page["events"]
    assert len(events) == 3
    # Newest first with a deterministic id tiebreak.
    ids = [event["id"] for event in events]
    assert ids == sorted(ids, reverse=True)
    assert events[0]["new_value"] == "idle"


# --- Content changes: enrichment and attribution ---


async def test_media_changed_event_carries_names_and_actor(
    client, admin, db_session
):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_device(client, token)
    first = await create_media(db_session, name="Primero")
    second = await create_media(db_session, name="Segundo")

    # An admin assigns content; the device confirms playing it.
    assigned = await assign(client, token, media_id=first)
    assert assigned.status_code == 200, assigned.text
    assert assigned.json()["assigned_by"] == ADMIN_EMAIL

    await heartbeat(client, current_media=first)
    # Content is replaced by the same admin and confirmed again.
    await assign(client, token, media_id=second)
    await heartbeat(client, current_media=second)

    page = (await activity(client, token, event_types="media_changed")).json()
    assert page["total"] == 2
    change = page["events"][0]
    assert change["previous_value"] == str(first)
    assert change["new_value"] == str(second)
    assert change["previous_media_name"] == "Primero"
    assert change["new_media_name"] == "Segundo"
    # The confirmation is attributed to the user who assigned the
    # content now on screen.
    assert change["actor"] == ADMIN_EMAIL


async def test_media_changed_without_matching_assignment_has_no_actor(
    client, admin, db_session
):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_device(client, token)
    media_id = await create_media(db_session)

    # Nobody assigned anything: the device reports a media on its own.
    await heartbeat(client, current_media=media_id)

    page = (await activity(client, token, event_types="media_changed")).json()
    change = page["events"][0]
    assert change["actor"] is None
    assert change["new_value"] == str(media_id)


async def test_activity_hides_media_establishment_noise(
    client, admin, db_session
):
    """A first heartbeat with no media (NULL -> "unknown") is the
    establishment of an empty value, not a content notification: the
    feed skips it while the per-device history keeps it."""
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_device(client, token)

    await heartbeat(client)  # no current_media in the payload

    page = (await activity(client, token, event_types="media_changed")).json()
    assert page["total"] == 0

    history = await client.get(
        f"/api/devices/{UID}/events", headers=bearer(token)
    )
    media_events = [
        event
        for event in history.json()
        if event["event_type"] == "media_changed"
    ]
    assert len(media_events) == 1
    assert media_events[0]["previous_value"] is None
    assert media_events[0]["new_value"] == "unknown"

    # A real media dropping back to "unknown" IS a content change and
    # shows in the feed.
    media_id = await create_media(db_session)
    await heartbeat(client, current_media=media_id)
    await heartbeat(client)
    page = (await activity(client, token, event_types="media_changed")).json()
    assert page["total"] == 2
    newest = page["events"][0]
    assert newest["previous_value"] == str(media_id)
    assert newest["new_value"] == "unknown"


async def test_deleted_media_keeps_the_event_without_a_name(
    client, admin, db_session
):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_device(client, token)
    media_id = await create_media(db_session, name="Efimero")

    await heartbeat(client, current_media=media_id)
    # The medium leaves the library; the historical event stays.
    media = await db_session.scalar(select(Media).where(Media.id == media_id))
    await db_session.delete(media)
    await db_session.commit()

    page = (await activity(client, token, event_types="media_changed")).json()
    change = page["events"][0]
    assert change["new_value"] == str(media_id)
    assert change["new_media_name"] is None


# --- Filters ---


async def test_activity_filters_by_device(client, admin, db_session):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_device(client, token)
    await register_device(client, token, uid=OTHER_UID)

    await heartbeat(client, uid=UID)
    await heartbeat(client, uid=OTHER_UID)

    page = (await activity(client, token, device_uid=UID)).json()
    assert page["total"] == 2
    assert {event["device_uid"] for event in page["events"]} == {UID}


async def test_activity_filters_by_event_type_list(client, admin, db_session):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_device(client, token)
    media_id = await create_media(db_session)

    await heartbeat(client)  # status + state
    await assign(client, token, media_id=media_id)
    await heartbeat(client, current_media=media_id)  # media_changed

    page = (
        await activity(client, token, event_types="status_changed,media_changed")
    ).json()
    types = [event["event_type"] for event in page["events"]]
    assert types == ["media_changed", "status_changed"]
    assert "device_state_changed" not in types


async def test_activity_rejects_unknown_event_types(client, admin, db_session):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    response = await activity(client, token, event_types="explosion")
    assert response.status_code == 400
    assert "explosion" in response.json()["detail"]


async def test_activity_date_range(client, admin, db_session):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_device(client, token)

    await heartbeat(client)
    now = datetime.now(UTC)
    # A window that contains the event...
    inside = (
        await activity(
            client,
            token,
            since=now - timedelta(hours=1),
            until=now + timedelta(hours=1),
        )
    ).json()
    assert inside["total"] == 2
    # ...and one that starts after it: nothing.
    after = (
        await activity(client, token, since=now + timedelta(hours=1))
    ).json()
    assert after["total"] == 0
    assert after["events"] == []


# --- Pagination ---


async def test_activity_pagination_with_total(client, admin, db_session):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_device(client, token)
    media_id = await create_media(db_session)

    await heartbeat(client)  # 2 default events
    await assign(client, token, media_id=media_id)
    await heartbeat(client, device_state="idle")  # 3rd event

    first_page = (await activity(client, token, limit=2, offset=0)).json()
    assert first_page["total"] == 3
    assert len(first_page["events"]) == 2

    second_page = (await activity(client, token, limit=2, offset=2)).json()
    assert second_page["total"] == 3
    assert len(second_page["events"]) == 1

    # Pages never overlap and keep the newest-first order.
    ids = [event["id"] for event in first_page["events"]] + [
        event["id"] for event in second_page["events"]
    ]
    assert ids == sorted(ids, reverse=True)


async def test_activity_validates_limit_and_offset(client, admin, db_session):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    too_big = await activity(client, token, limit=101)
    assert too_big.status_code == 422
    negative = await activity(client, token, offset=-1)
    assert negative.status_code == 422


# --- Permissions ---


async def test_activity_requires_authentication(client, admin, db_session):
    no_token = await client.get("/api/activity")
    assert no_token.status_code == 401


async def test_activity_readable_by_mediator(client, admin, mediator, db_session):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    mediator_token = await login(client, MEDIATOR_EMAIL, MEDIATOR_PASSWORD)
    await register_device(client, token)
    await heartbeat(client)

    response = await activity(client, mediator_token)
    assert response.status_code == 200
    assert response.json()["total"] == 2


# --- Events with no device never leak (cascade integrity) ---


async def test_deleting_a_device_removes_its_activity(client, admin, db_session):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_device(client, token)
    await heartbeat(client)

    deleted = await client.delete(f"/api/devices/{UID}", headers=bearer(token))
    assert deleted.status_code == 204

    page = (await activity(client, token)).json()
    assert page["total"] == 0
    rows = list(await db_session.scalars(select(DeviceEvent)))
    assert rows == []
    devices = list(await db_session.scalars(select(Device)))
    assert devices == []
