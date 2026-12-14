"""Tests del Control Maestro de Sala (POST/GET /api/room/power).

El abanico real nunca se ejecuta: el registry se sustituye por
controladores scripteados. Los tests cubren la autorizacion (permiso
`devices.control` + PIN del operador), el informe de progreso y los
fallos parciales/deadline.
"""

import asyncio

import pytest

from app.core.config import get_settings
from app.power.base import (
    DevicePowerController,
    PowerControllerRegistry,
    PowerResult,
)
from app.services import room_master_service as rms
from app.services.room_master_service import RoomMasterService
from tests.conftest import (
    ADMIN_EMAIL,
    ADMIN_PASSWORD,
    MEDIATOR_EMAIL,
    MEDIATOR_PASSWORD,
    bearer,
    login,
)


class ScriptedController(DevicePowerController):
    """Controlador determinista: falla los uid indicados, y puede
    bloquearse tras una puerta (asyncio.Event) o retrasarse `delay`s."""

    method = "fake"
    requires_live_channel = False

    def __init__(self, fail_uids=(), delay=0.0, gate=None):
        self.fail_uids = set(fail_uids)
        self.delay = delay
        self.gate = gate
        self.calls: list[tuple[str, str]] = []

    def _result(self, action: str, device) -> PowerResult:
        return PowerResult(
            action=action,
            method=self.method,
            executed=True,
            success=device.device_uid not in self.fail_uids,
            detail="ok" if device.device_uid not in self.fail_uids else "fallo simulado",
        )

    async def _act(self, action: str, device) -> PowerResult:
        self.calls.append((action, device.device_uid))
        if self.gate is not None:
            await self.gate.wait()
        if self.delay:
            await asyncio.sleep(self.delay)
        return self._result(action, device)

    async def turn_on(self, device) -> PowerResult:
        return await self._act("on", device)

    async def turn_off(self, device) -> PowerResult:
        return await self._act("off", device)


class ChannelOnlyController(ScriptedController):
    """Sin canal WebSocket vivo: ejerce el camino `no_channel`."""

    method = "fake-ws"
    requires_live_channel = True


@pytest.fixture
def fake_registry():
    return PowerControllerRegistry()


@pytest.fixture
def master_service(fake_registry):
    """Singleton fresco por test con el registry falso inyectado."""
    service = RoomMasterService(registry=fake_registry)
    previous = rms._singleton
    rms._singleton = service
    yield service
    rms._singleton = previous


async def register_device(client, token, uid, name):
    response = await client.post(
        "/api/devices",
        json={
            "device_uid": uid,
            "name": name,
            "type": "screen",
            "ip_address": "10.15.1.151",
            "port": 8001,
        },
        headers=bearer(token),
    )
    assert response.status_code == 201, response.text


async def wait_completed(client, token, timeout=5.0) -> dict:
    deadline = asyncio.get_event_loop().time() + timeout
    while True:
        response = await client.get("/api/room/power", headers=bearer(token))
        assert response.status_code == 200, response.text
        body = response.json()
        if body["state"] == "completed":
            return body
        if asyncio.get_event_loop().time() > deadline:
            pytest.fail("master job did not complete in time")
        await asyncio.sleep(0.02)


async def test_power_requires_authentication(client):
    response = await client.post(
        "/api/room/power", json={"action": "on", "pin": "1234"}
    )
    assert response.status_code == 401


async def test_power_forbidden_for_mediator(client, mediator):
    token = await login(client, MEDIATOR_EMAIL, MEDIATOR_PASSWORD)
    response = await client.post(
        "/api/room/power",
        json={"action": "on", "pin": MEDIATOR_PASSWORD},
        headers=bearer(token),
    )
    assert response.status_code == 403


async def test_wrong_pin_rejected_without_starting_a_job(
    client, admin, master_service
):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    response = await client.post(
        "/api/room/power",
        json={"action": "on", "pin": "9999"},
        headers=bearer(token),
    )
    assert response.status_code == 400, response.text
    assert "PIN" in response.json()["detail"]

    status = await client.get("/api/room/power", headers=bearer(token))
    assert status.json()["state"] == "none"
    assert master_service._job is None


async def test_master_fan_out_reports_every_device(
    client, admin, fake_registry, master_service
):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    controller = ScriptedController()
    fake_registry.set_fallback(lambda: controller)
    for i in range(3):
        await register_device(client, token, f"UID-{i}", f"Pantalla {i}")

    accepted = await client.post(
        "/api/room/power",
        json={"action": "on", "pin": ADMIN_PASSWORD},
        headers=bearer(token),
    )
    assert accepted.status_code == 202, accepted.text
    body = accepted.json()
    assert body["total"] == 3
    assert body["job_id"]
    assert body["action"] == "on"

    # Mientras corre (o al terminar) el GET siempre responde 200 con el
    # informe; los tres dispositivos aparecen en el orden del inventario.
    final = await wait_completed(client, token)
    assert final["total"] == 3
    assert final["succeeded"] == 3
    assert final["failed"] == 0
    assert [r["device_uid"] for r in final["results"]] == [
        "UID-0",
        "UID-1",
        "UID-2",
    ]
    assert all(r["method"] == "fake" and r["success"] for r in final["results"])

    # La accion llego a cada dispositivo exactamente una vez.
    assert sorted(controller.calls) == [("on", f"UID-{i}") for i in range(3)]


async def test_partial_failure_is_reported_per_device(
    client, admin, fake_registry, master_service
):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    fake_registry.set_fallback(
        lambda: ScriptedController(fail_uids={"UID-1"})
    )
    await register_device(client, token, "UID-0", "Pantalla 0")
    await register_device(client, token, "UID-1", "Pantalla 1")
    await register_device(client, token, "UID-2", "Pantalla 2")

    accepted = await client.post(
        "/api/room/power",
        json={"action": "off", "pin": ADMIN_PASSWORD},
        headers=bearer(token),
    )
    assert accepted.status_code == 202

    final = await wait_completed(client, token)
    assert final["succeeded"] == 2
    assert final["failed"] == 1
    failed = [r for r in final["results"] if not r["success"]]
    assert len(failed) == 1
    assert failed[0]["device_uid"] == "UID-1"
    assert failed[0]["detail"] == "fallo simulado"


async def test_second_order_rejected_while_a_job_runs(
    client, admin, fake_registry, master_service
):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    gate = asyncio.Event()
    fake_registry.set_fallback(lambda: ScriptedController(gate=gate))
    await register_device(client, token, "UID-0", "Pantalla 0")

    first = await client.post(
        "/api/room/power",
        json={"action": "on", "pin": ADMIN_PASSWORD},
        headers=bearer(token),
    )
    assert first.status_code == 202

    second = await client.post(
        "/api/room/power",
        json={"action": "off", "pin": ADMIN_PASSWORD},
        headers=bearer(token),
    )
    assert second.status_code == 409

    gate.set()
    final = await wait_completed(client, token)
    assert final["succeeded"] == 1


async def test_no_channel_devices_fail_gracefully(
    client, admin, fake_registry, master_service, monkeypatch
):
    # Sin canal vivo: la espera acotada del executor se minimiza para
    # que el test no espere el default de 30s.
    monkeypatch.setattr(get_settings(), "CAUCE_POWER_CHANNEL_WAIT_S", 0.01)
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    fake_registry.set_fallback(lambda: ChannelOnlyController())
    await register_device(client, token, "UID-0", "Pantalla 0")

    accepted = await client.post(
        "/api/room/power",
        json={"action": "on", "pin": ADMIN_PASSWORD},
        headers=bearer(token),
    )
    assert accepted.status_code == 202

    final = await wait_completed(client, token)
    assert final["failed"] == 1
    result = final["results"][0]
    assert result["method"] == "no_channel"
    assert result["success"] is False


async def test_global_deadline_reports_pending_devices(
    client, admin, fake_registry, master_service, monkeypatch
):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    monkeypatch.setattr(get_settings(), "CAUCE_ROOM_MASTER_TIMEOUT_S", 0.05)
    fake_registry.set_fallback(lambda: ScriptedController(delay=0.3))
    await register_device(client, token, "UID-0", "Pantalla 0")

    accepted = await client.post(
        "/api/room/power",
        json={"action": "on", "pin": ADMIN_PASSWORD},
        headers=bearer(token),
    )
    assert accepted.status_code == 202

    final = await wait_completed(client, token)
    assert final["state"] == "completed"
    result = final["results"][0]
    assert result["method"] == "deadline"
    assert result["success"] is False


async def test_pin_format_is_validated(client, admin, master_service):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    response = await client.post(
        "/api/room/power",
        json={"action": "on", "pin": "12ab"},
        headers=bearer(token),
    )
    assert response.status_code == 422
