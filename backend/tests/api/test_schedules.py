"""Tests HTTP de la programacion de encendido/apagado de la sala.

Cubre la superficie REST (GET/PUT/PATCH /api/room/schedule y GET
/api/room/schedule/runs): autorizacion por permisos schedules.*,
upsert de la fila unica, validaciones y el historial de corridas.
La matematica de proxima ocurrencia y el runner de fondo tienen sus
propios archivos hermeticos.
"""

from datetime import UTC, datetime
from zoneinfo import ZoneInfo

from app.core.config import get_settings
from app.services.schedule_service import ScheduleService
from app.utils.time import ensure_utc
from tests.conftest import (
    ADMIN_EMAIL,
    ADMIN_PASSWORD,
    MEDIATOR_EMAIL,
    MEDIATOR_PASSWORD,
    bearer,
    login,
)

# Determinismo: la .env local podria definir otra zona; los tests
# asumen la de la sala.
get_settings().CAUCE_TIMEZONE = "America/Bogota"

SCHEDULE = {
    "on_time": "08:00",
    "off_time": "17:00",
    "weekdays": [0, 1, 2, 3, 4],
    "enabled": True,
}


def local_weekday(instant: str) -> int:
    tz = ZoneInfo(get_settings().CAUCE_TIMEZONE)
    # SQLite (tests) serializa naive: se interpreta como UTC.
    return ensure_utc(datetime.fromisoformat(instant)).astimezone(tz).weekday()


async def admin_token(client) -> str:
    return await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)


async def test_get_schedule_requires_authentication(client):
    response = await client.get("/api/room/schedule")
    assert response.status_code == 401


async def test_get_schedule_null_when_not_configured(client, admin):
    response = await client.get(
        "/api/room/schedule", headers=bearer(await admin_token(client))
    )
    assert response.status_code == 200
    assert response.json() is None


async def test_put_creates_the_schedule(client, admin, db_session):
    token_value = await admin_token(client)
    response = await client.put(
        "/api/room/schedule", json=SCHEDULE, headers=bearer(token_value)
    )
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["on_time"] == "08:00"
    assert body["off_time"] == "17:00"
    assert body["weekdays"] == [0, 1, 2, 3, 4]
    assert body["enabled"] is True

    # Las proximas ejecuciones existen, estan en el futuro y caen en
    # un dia permitido de la sala (hora local de Bogota).
    assert local_weekday(body["next_on_at"]) in SCHEDULE["weekdays"]
    assert local_weekday(body["next_off_at"]) in SCHEDULE["weekdays"]
    now = datetime.now(UTC)
    assert ensure_utc(datetime.fromisoformat(body["next_on_at"])) > now
    assert ensure_utc(datetime.fromisoformat(body["next_off_at"])) > now

    # Una sola fila en la tabla.
    schedule = await ScheduleService(db_session).get()
    assert schedule is not None
    assert schedule.id == 1


async def test_put_replaces_and_normalizes_weekdays(client, admin):
    token_value = await admin_token(client)
    first = await client.put(
        "/api/room/schedule", json=SCHEDULE, headers=bearer(token_value)
    )
    assert first.status_code == 200

    replaced = await client.put(
        "/api/room/schedule",
        json={"on_time": "07:30", "off_time": "18:15", "weekdays": [4, 4, 0]},
        headers=bearer(token_value),
    )
    assert replaced.status_code == 200, replaced.text
    body = replaced.json()
    assert body["on_time"] == "07:30"
    assert body["off_time"] == "18:15"
    assert body["weekdays"] == [0, 4]  # ordenado y sin duplicados


async def test_put_rejects_same_on_and_off_time(client, admin):
    token_value = await admin_token(client)
    response = await client.put(
        "/api/room/schedule",
        json={"on_time": "08:00", "off_time": "08:00", "weekdays": [0]},
        headers=bearer(token_value),
    )
    assert response.status_code == 400
    assert response.json()["code"] == "bad_request"


async def test_put_validates_payload(client, admin):
    token_value = await admin_token(client)
    base = {"on_time": "08:00", "off_time": "17:00", "weekdays": [0]}
    cases = [
        {**base, "on_time": "24:00"},
        {**base, "on_time": "8:00"},
        {**base, "off_time": "17:60"},
        {**base, "weekdays": []},
        {**base, "weekdays": [7]},
        {**base, "weekdays": [-1]},
    ]
    for payload in cases:
        response = await client.put(
            "/api/room/schedule", json=payload, headers=bearer(token_value)
        )
        assert response.status_code == 422, payload


async def test_patch_toggles_enabled(client, admin):
    token_value = await admin_token(client)
    await client.put("/api/room/schedule", json=SCHEDULE, headers=bearer(token_value))

    disabled = await client.patch(
        "/api/room/schedule", json={"enabled": False}, headers=bearer(token_value)
    )
    assert disabled.status_code == 200, disabled.text
    body = disabled.json()
    assert body["enabled"] is False
    # Deshabilitada: nada pendiente de disparar.
    assert body["next_on_at"] is None
    assert body["next_off_at"] is None

    reenabled = await client.patch(
        "/api/room/schedule", json={"enabled": True}, headers=bearer(token_value)
    )
    assert reenabled.status_code == 200
    body = reenabled.json()
    assert body["enabled"] is True
    # Rehabilitada: se reprograma desde ahora (nada del pasado).
    assert body["next_on_at"] is not None
    assert body["next_off_at"] is not None


async def test_patch_requires_existing_schedule(client, admin):
    token_value = await admin_token(client)
    response = await client.patch(
        "/api/room/schedule", json={"enabled": False}, headers=bearer(token_value)
    )
    assert response.status_code == 404


async def test_mediator_can_view_but_not_manage(client, mediator):
    token_value = await login(client, MEDIATOR_EMAIL, MEDIATOR_PASSWORD)
    viewed = await client.get("/api/room/schedule", headers=bearer(token_value))
    assert viewed.status_code == 200

    created = await client.put(
        "/api/room/schedule", json=SCHEDULE, headers=bearer(token_value)
    )
    assert created.status_code == 403

    patched = await client.patch(
        "/api/room/schedule", json={"enabled": False}, headers=bearer(token_value)
    )
    assert patched.status_code == 403


async def test_runs_history_newest_first(client, admin, db_session):
    token_value = await admin_token(client)
    created = await client.put(
        "/api/room/schedule", json=SCHEDULE, headers=bearer(token_value)
    )
    assert created.status_code == 200

    # Corridas sembradas directo por el servicio (el runner tiene sus
    # propios tests): un disparo fallido parcial y un salto por job
    # ocupado.
    service = ScheduleService(db_session)
    schedule = await service.get()
    await service.record_run(
        schedule.id,
        action="on",
        status="completed",
        triggered_at=datetime(2026, 12, 11, 13, 0, tzinfo=UTC),
        started_at=datetime(2026, 12, 11, 13, 0, 5, tzinfo=UTC),
        finished_at=datetime(2026, 12, 11, 13, 1, 30, tzinfo=UTC),
        total=3,
        succeeded=2,
        failed=1,
    )
    await service.record_run(
        schedule.id,
        action="off",
        status="skipped_busy",
        triggered_at=datetime(2026, 12, 11, 22, 0, tzinfo=UTC),
        detail="A master power job stayed busy for over 600 s",
    )

    response = await client.get(
        "/api/room/schedule/runs", headers=bearer(token_value)
    )
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["total"] == 2
    runs = body["runs"]
    assert [r["action"] for r in runs] == ["off", "on"]  # la mas nueva primero
    assert runs[0]["status"] == "skipped_busy"
    assert runs[0]["total"] is None
    assert "busy" in runs[0]["detail"]
    assert runs[1]["status"] == "completed"
    assert (runs[1]["total"], runs[1]["succeeded"], runs[1]["failed"]) == (3, 2, 1)
    assert runs[1]["started_at"] is not None


async def test_mediator_can_list_runs(client, mediator):
    token_value = await login(client, MEDIATOR_EMAIL, MEDIATOR_PASSWORD)
    response = await client.get(
        "/api/room/schedule/runs", headers=bearer(token_value)
    )
    assert response.status_code == 200
