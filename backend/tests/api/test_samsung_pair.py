"""API tests of the Samsung Tizen pairing endpoint.

The SamsungTvPowerController used by the route is replaced with a fake
(no real TV, no socket). Hermetic behaviour of the controller itself:
tests/power/test_samsung_controller.py.
"""

import app.api.routes.devices as devices_routes
from app.api.deps import get_power_controller_registry
from app.core.config import get_settings
from app.main import app
from app.power.base import PowerControllerRegistry, PowerResult
from app.power.samsung import (
    SamsungControllerConfig,
    SamsungTvPowerController,
)
from app.schemas.device import DeviceRegister
from tests.conftest import ADMIN_EMAIL, ADMIN_PASSWORD, bearer, login

UID = "VITRINA-MAKER"
IP = "10.15.1.156"
MAC = "04:CB:01:71:AB:A6"

REGISTER_PAYLOAD = {
    "device_uid": UID,
    "name": "Vitrina Maker",
    "type": "samsung_tv",
    "ip_address": IP,
    "mac_address": MAC,
}


CURRENT_RESULT = {"result": ("paired", "1111")}


class FakePairController:
    """Result recorder: pair() returns whatever install_fake set."""

    instances: list["FakePairController"] = []

    def __init__(self, config):
        self.config = config
        self.pair_calls = 0
        self.seen_devices = []
        FakePairController.instances.append(self)

    async def pair(self, device):
        self.pair_calls += 1
        self.seen_devices.append(device)
        return CURRENT_RESULT["result"]


def install_fake(monkeypatch, pair_result):
    FakePairController.instances = []
    CURRENT_RESULT["result"] = pair_result
    monkeypatch.setattr(
        devices_routes, "SamsungTvPowerController", FakePairController
    )


async def register_samsung(client, token, payload=None):
    payload = payload or REGISTER_PAYLOAD
    # Registered through service to also test the payload model.
    response = await client.post(
        "/api/devices", json=payload, headers=bearer(token)
    )
    assert response.status_code == 201, response.text
    return response.json()


async def pair(client, token, uid=UID):
    return await client.post(f"/api/devices/{uid}/samsung/pair", headers=bearer(token))


async def test_pair_unknown_device_404(client, admin, monkeypatch):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    install_fake(monkeypatch, ("paired", "1111"))
    response = await pair(client, token, uid="GHOST-TV")
    assert response.status_code == 404


async def test_pair_only_for_samsung_types_422(client, admin, monkeypatch):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_samsung(
        client, token, {**REGISTER_PAYLOAD, "type": "google_tv"}
    )
    install_fake(monkeypatch, ("paired", "1111"))
    response = await pair(client, token)
    assert response.status_code == 422
    assert "samsung" in response.json()["detail"].lower()


async def test_pair_verified_stores_token_and_pair_name(client, admin, monkeypatch):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_samsung(
        client, token, {**REGISTER_PAYLOAD, "power_token": "98932964"}
    )
    install_fake(monkeypatch, ("verified", "98932964"))
    response = await pair(client, token)
    assert response.status_code == 200, response.text
    body = response.json()
    assert body == {
        "device_uid": UID,
        "paired": True,
        "status": "verified",
        "pair_name": "MAKER-SERVER",
    }
    # The fake receiver reused the registered token.
    fake = FakePairController.instances[0]
    assert fake.pair_calls == 1
    assert fake.seen_devices[0].power_token == "98932964"


async def test_pair_paired_stores_new_token(client, admin, monkeypatch):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_samsung(client, token)
    install_fake(monkeypatch, ("paired", "53702081"))
    response = await pair(client, token)
    assert response.status_code == 200
    assert response.json()["status"] == "paired"
    # The stored token is visible to the next call (verified flow) and
    # the DeviceRead exposes only the pair name, never the token.
    install_fake(monkeypatch, ("verified", "53702081"))
    response = await pair(client, token)
    rerun = FakePairController.instances[0]
    assert response.json()["status"] == "verified"
    assert rerun.seen_devices[0].power_token == "53702081"
    assert rerun.seen_devices[0].power_pair_name == "MAKER-SERVER"
    detail = (await client.get(f"/api/devices/{UID}", headers=bearer(token))).json()
    assert detail["power_pair_name"] == "MAKER-SERVER"
    assert "power_token" not in detail


async def test_pair_failure_is_409_with_kind_and_detail(client, admin, monkeypatch):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_samsung(client, token)
    install_fake(monkeypatch, ("timeout", "no one accepted the dialog"))
    response = await pair(client, token)
    assert response.status_code == 409
    body = response.json()["detail"]
    assert body["kind"] == "timeout"
    # A failure stores nothing.
    install_fake(monkeypatch, ("verified", "1111"))
    detail = (await client.get(f"/api/devices/{UID}", headers=bearer(token))).json()
    assert detail["power_pair_name"] is None


async def test_register_with_imported_token_keeps_pair_name(client, admin):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    body = await register_samsung(
        client, token, {**REGISTER_PAYLOAD, "power_token": "82182706"}
    )
    # The imported token was registered under the server's pair name.
    assert body["power_pair_name"] == "MAKER-SERVER"


async def test_register_rejects_oversize_token(client, admin):
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    payload = {**REGISTER_PAYLOAD, "power_token": "9" * 65}
    response = await client.post(
        "/api/devices", json=payload, headers=bearer(token)
    )
    assert response.status_code == 422


def test_device_register_schema_accepts_power_token():
    payload = DeviceRegister(**REGISTER_PAYLOAD, power_token="1234")
    assert payload.power_token == "1234"


async def test_power_off_granted_dialog_token_is_stored(client, admin):
    """Emparejamiento oportunista: apagar una TV sin token abre el
    dialogo en pantalla; cuando alguien lo acepta, la TV concede un
    token. El comando lo reporta y la ruta lo guarda: la aceptacion
    no se pierde y el siguiente encendido ya funciona."""
    token = await login(client, ADMIN_EMAIL, ADMIN_PASSWORD)
    await register_samsung(client, token)  # sin token almacenado

    class FakeSamsung(SamsungTvPowerController):
        async def turn_off(self, device):
            self.last_granted_token = "GRANTED-99"
            return PowerResult(
                "off", self.method, True, True,
                "KEY_POWER sent; standby confirmed",
            )

        async def turn_on(self, device):
            raise AssertionError("not used in this test")

    registry = PowerControllerRegistry()
    registry.register(
        "samsung_tv",
        lambda: FakeSamsung(
            SamsungControllerConfig.from_settings(get_settings())
        ),
    )
    app.dependency_overrides[get_power_controller_registry] = lambda: registry
    try:
        response = await client.post(
            f"/api/devices/{UID}/power",
            json={"action": "off"},
            headers=bearer(token),
        )
        assert response.status_code == 200, response.text
        assert "token guardado" in response.json()["detail"]
        detail = (
            await client.get(f"/api/devices/{UID}", headers=bearer(token))
        ).json()
        assert detail["power_pair_name"] == "MAKER-SERVER"
    finally:
        app.dependency_overrides.pop(get_power_controller_registry, None)
