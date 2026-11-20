"""Hermetic tests of the Samsung Tizen power controller.

Fakes replace every primitive (state reader, pinger, WOL, WebSocket
connector), so no TV, socket, or network is needed. The primitives
mirror tests/power/test_adb_controller.py.
"""

from app.models.device import Device
from app.power import is_samsung_type
from app.power.samsung import (
    SamsungControllerConfig,
    SamsungControlError,
    SamsungTvPowerController,
)

IP = "10.15.1.156"
MAC = "04:CB:01:71:AB:A6"


def make_device(**kwargs) -> Device:
    defaults = dict(
        device_uid="VITRINA-MAKER",
        name="Vitrina Maker",
        type="samsung_tv",
        ip_address=IP,
        mac_address=MAC,
    )
    defaults.update(kwargs)
    return Device(**defaults)


cfg = SamsungControllerConfig(
    pair_name="MAKER-SERVER",
    ws_port=8002,
    api_port=8001,
    boot_wait_s=0.05,
    confirm_wait_s=0.01,
    pair_wait_s=0.5,
    ping_interval_s=0.01,
    ping_timeout_s=1.0,
    socket_timeout_s=1.0,
)


class FakeSocket:
    def __init__(self, hook=None):
        self.sent: list[str] = []
        self.closed = False
        # Called after each send: simulates the TV changing its state
        # after receiving a key.
        self.hook = hook

    async def send(self, payload: str) -> None:
        self.sent.append(payload)
        if self.hook is not None:
            self.hook(payload)

    async def close(self) -> None:
        self.closed = True


class FakeConnector:
    """ws_connector fake.

    - `events`: queue of connect events (popped per call).
    - `error`: exception to raise instead of connecting.
    - `socket_hook`: attached to every created socket (post-key state
      change of the TV).
    - Records every call (ip, token, pair_name, ws_port).
    """

    def __init__(self, events=(), error=None, socket_hook=None):
        self.events = list(events)
        self.error = error
        self.socket_hook = socket_hook
        self.calls: list[tuple[str, str | None, str, int]] = []
        self.sockets: list[FakeSocket] = []

    async def __call__(self, ip, token, pair_name, ws_port, hello_timeout):
        self.calls.append((ip, token, pair_name, ws_port))
        if self.error is not None:
            raise self.error
        socket = FakeSocket(hook=self.socket_hook)
        self.sockets.append(socket)
        index = len(self.sockets) - 1
        if index < len(self.events):
            return socket, self.events[index]
        return socket, self.events[-1] if self.events else {}


def make_controller(
    *,
    state="on",
    ping_ok=True,
    wol_log=None,
    events=(),
    error=None,
    key_flips_to=None,
):
    states = {"state": state}
    connector = FakeConnector(
        events=events,
        error=error,
        socket_hook=(
            (lambda payload: states.__setitem__("state", key_flips_to))
            if key_flips_to is not None
            else None
        ),
    )
    log = wol_log if wol_log is not None else []
    controller = SamsungTvPowerController(
        cfg,
        state_reader=lambda ip, timeout: states["state"],
        pinger=lambda ip, timeout: ping_ok,
        sleeper=lambda seconds: states.update(_slept=states.get("_slept", 0) + 1),
        wol_sender=lambda mac, ip, ports: log.append((mac, ip, tuple(ports))),
        ws_connector=connector,
    )
    controller.states = states  # test-side mutation of the reported state
    return controller, connector, log


# --- type helpers ---


def test_is_samsung_type_accepts_canonical_and_aliases():
    for accepted in ("samsung_tv", "Samsung_TV", " samsung ", "tizen_tv", "SAMSUNG TV"):
        assert is_samsung_type(accepted)
    for rejected in ("google_tv", "android_tv", "tablet", "", "tv"):
        assert not is_samsung_type(rejected)


# --- turn_off ---


async def test_turn_off_already_standby_is_success_without_key():
    controller, connector, _ = make_controller(state="standby")
    result = await controller.turn_off(make_device())
    assert (result.success, result.executed) == (True, False)
    assert connector.calls == []
    assert "standby" in result.detail


async def test_turn_off_unreachable_and_silent_is_already_off():
    controller, connector, _ = make_controller(state=None, ping_ok=False)
    result = await controller.turn_off(make_device())
    assert (result.success, result.executed) == (True, False)
    assert connector.calls == []
    assert "already off" in result.detail


async def test_turn_off_sends_key_power_and_confirms_standby():
    controller, connector, _ = make_controller(state="on", key_flips_to="standby")
    result = await controller.turn_off(make_device())
    assert (result.success, result.executed) == (True, True)
    assert len(connector.calls) == 1
    socket = connector.sockets[0]
    assert any("KEY_POWER" in payload for payload in socket.sent)
    assert "standby confirmed" in result.detail


async def test_turn_off_reported_as_off_when_it_stops_answering_ping():
    controller, connector, _ = make_controller(state="on", key_flips_to="off-menu")
    # After the key, the TV stops answering ping (deep standby/power cut).
    controller._pinger = lambda ip, timeout: False
    result = await controller.turn_off(make_device())
    assert (result.success, result.executed) == (True, True)
    assert "does not respond to ping" in result.detail


async def test_turn_off_without_token_captures_the_granted_token():
    # Connecting without token opens the TV's permission dialog; on
    # acceptance the connect event brings the NEW token. It must be
    # captured (never discarded) so an accepted dialog is not lost.
    events = [{"event": "ms.channel.connect", "data": {"token": "GRANTED-99"}}]
    controller, connector, _ = make_controller(
        state="on", events=events, key_flips_to="standby"
    )
    device = make_device(power_token=None)
    result = await controller.turn_off(device)
    assert result.success is True
    assert controller.last_granted_token == "GRANTED-99"
    # It connected without token: the dialog appeared on the TV.
    assert connector.calls[0][1] is None


async def test_turn_off_grants_nothing_when_the_token_matches():
    events = [{"event": "ms.channel.connect", "data": {"token": "123"}}]
    controller, connector, _ = make_controller(
        state="on", events=events, key_flips_to="standby"
    )
    result = await controller.turn_off(make_device(power_token="123"))
    assert result.success is True
    assert controller.last_granted_token is None


async def test_turn_on_reports_granted_token_change():
    events = [{"event": "ms.channel.connect", "data": {"token": "ROTATED-7"}}]
    controller, connector, _ = make_controller(
        state="standby", events=events, key_flips_to="on"
    )
    # Stored token now invalid: the TV re-granted (dialog accepted).
    result = await controller.turn_on(make_device(power_token="OLD"))
    assert result.success is True
    assert controller.last_granted_token == "ROTATED-7"


async def test_turn_off_control_error_is_failure_with_kind():
    controller, connector, _ = make_controller(
        state="on",
        error=SamsungControlError("rejected", "invalid token"),
    )
    result = await controller.turn_off(make_device())
    assert (result.success, result.executed) == (False, True)
    assert "rejected" in result.detail


# --- turn_on ---


async def test_turn_on_without_token_asks_to_pair_first():
    controller, connector, _ = make_controller(state="standby")
    result = await controller.turn_on(make_device(power_token=None))
    assert (result.success, result.executed) == (False, False)
    assert connector.calls == []
    assert "pair" in result.detail


async def test_turn_on_already_on_is_success_without_key():
    controller, connector, _ = make_controller(state="on")
    result = await controller.turn_on(make_device(power_token="123"))
    assert (result.success, result.executed) == (True, False)
    assert connector.calls == []


async def test_turn_on_standby_sends_key_and_confirms():
    controller, connector, _ = make_controller(state="standby", key_flips_to="on")
    device = make_device(power_token="123")
    result = await controller.turn_on(device)
    assert (result.success, result.executed) == (True, True)
    assert connector.calls[0] == (IP, "123", "MAKER-SERVER", 8002)
    assert "TV on" in result.detail


async def test_turn_on_ping_ok_and_on_needs_no_key():
    wol_log = []
    controller, connector, _ = make_controller(state="on", wol_log=wol_log)
    result = await controller.turn_on(make_device(power_token="123"))
    assert (result.success, result.executed) == (True, False)
    assert wol_log == []  # ping OK: no WOL needed
    assert connector.sockets == []  # already on: no KEY_POWER


async def test_turn_on_cold_boot_uses_wol_then_no_key_needed():
    wol_log = []
    ping = {"ok": False}
    states = {"state": None}
    connector = FakeConnector()
    controller = SamsungTvPowerController(
        cfg,
        state_reader=lambda ip, timeout: states["state"],
        pinger=lambda ip, timeout: ping["ok"],
        sleeper=lambda seconds: None,
        # The magic packet wakes the TV: from now on it answers ping
        # and has booted straight into "on" (no KEY_POWER required).
        wol_sender=lambda mac, ip, ports: (
            wol_log.append((mac, ip, tuple(ports))),
            ping.__setitem__("ok", True),
            states.__setitem__("state", "on"),
        ),
        ws_connector=connector,
    )
    result = await controller.turn_on(make_device(power_token="123"))
    assert wol_log == [(MAC, IP, (9, 7))]
    assert connector.sockets == []  # booted straight to on: no KEY_POWER
    assert (result.success, result.executed) == (True, False)
    assert "WOL" in result.detail


async def test_turn_on_wol_used_when_tv_does_not_ping():
    wol_log = []
    controller, connector, _ = make_controller(state=None, wol_log=wol_log)
    # WOL failed: nothing ever comes up.
    controller._pinger = lambda ip, timeout: False
    result = await controller.turn_on(make_device(power_token="123"))
    assert (result.success, result.executed) == (False, True)
    assert wol_log == [(MAC, IP, (9, 7))]
    assert "Wake-on-LAN" in result.detail


async def test_turn_on_public_ip_is_rejected():
    controller, connector, _ = make_controller(state="standby")
    result = await controller.turn_on(make_device(power_token="123", ip_address="8.8.8.8"))
    assert result.success is False
    assert "non-private" in result.detail


# --- pair ---


async def test_pair_stored_token_with_same_name_is_verified_silently():
    connector_events = [{"event": "ms.channel.connect"}]
    controller, connector, _ = make_controller(state="on", events=connector_events)
    device = make_device(power_token="98932964", power_pair_name="MAKER-SERVER")
    status, token = await controller.pair(device)
    assert status == "verified"
    assert token == "98932964"
    # Verification is silent: no on-screen pairing dialog, token reused.
    assert connector.calls == [(IP, "98932964", "MAKER-SERVER", 8002)]


async def test_pair_stored_token_with_other_name_requests_dialog():
    connector_events = [
        {"event": "ms.channel.connect", "data": {"token": "NEW TOKEN"}}
    ]
    controller, connector, _ = make_controller(state="on", events=connector_events)
    device = make_device(power_token="98932964", power_pair_name="OTRO-NOMBRE")
    status, token = await controller.pair(device)
    assert status == "paired"
    assert token == "NEW TOKEN"
    assert connector.calls[0] == (IP, None, "MAKER-SERVER", 8002)


async def test_pair_new_token_after_dialog():
    connector_events = [
        {"event": "ms.channel.connect", "data": {"token": "53702081"}}
    ]
    controller, connector, _ = make_controller(state="on", events=connector_events)
    status, token = await controller.pair(make_device())
    assert status == "paired"
    assert token == "53702081"


async def test_pair_off_tv_without_mac_is_no_mac():
    controller, connector, _ = make_controller(state=None, ping_ok=False)
    status, detail = await controller.pair(make_device(mac_address=None))
    assert status == "no_mac"
    assert "MAC" in detail


async def test_pair_unreachable_tv_is_reported():
    wol_log = []
    controller, connector, _ = make_controller(state=None, ping_ok=False, wol_log=wol_log)
    controller._pinger = lambda ip, timeout: False
    status, detail = await controller.pair(make_device())
    assert status == "unreachable"
    assert "Wake-on-LAN" in detail


async def test_pair_timeout_and_denied_dialog_surface_the_kinds():
    controller, connector, _ = make_controller(
        state="on",
        error=SamsungControlError("timeout", "no one accepted"),
    )
    status, detail = await controller.pair(make_device())
    assert status == "timeout"
    controller, connector, _ = make_controller(
        state="on",
        error=SamsungControlError("denied", "closed on screen"),
    )
    status, detail = await controller.pair(make_device())
    assert status == "denied"
