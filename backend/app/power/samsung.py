"""Samsung TV (Tizen) power via the TV's own remote control API.

Ported from CAUCE/Control/Samsung (samsung_sala.py, version in
production at the museum):

- Real state: ``GET http://ip:8001/api/v2/`` -> ``device.PowerState``
  ("on"/"standby"). It is the source of idempotence: turning on an
  already-on TV is success without execution, like turning off one in
  standby.
- Control: WSS ``wss://ip:8002/api/v2/channels/samsung.remote.control``
  with ``?name=<base64>`` and, once paired,
  ``&token=<granted token>``. Self-signed certificate (unverified
  context, like the TV itself presents). The first message must be
  ``ms.channel.connect``; the commands are ``ms.remote.control`` with
  ``KEY_POWER``.
- Pairing: the same connection WITHOUT token opens the dialog
  "Allow <name> to control this TV" on the TV; on accepting it, the
  connect event brings ``data.token``. The token dies if the TV is
  restored or the authorization is revoked: it is re-paired with the
  same request.
- Ignition: Wake-on-LAN (magic packet, ports 9/7). In standby the TV
  answers ping/API but does NOT accept the remote control socket
  until it has booted.

The primitives are injectable (pinger/wol/state/websocket) like in
``adb.py``: the hermetic tests replace the network and the driver.
"""

from __future__ import annotations

import asyncio
import base64
import json
import logging
import ssl
import subprocess
import urllib.error
import urllib.request
from collections.abc import Awaitable, Callable, Coroutine
from dataclasses import dataclass, field
from typing import Any, Protocol

import websockets
from websockets.exceptions import WebSocketException

from app.core.config import get_settings
from app.models.device import Device
from app.power.adb import default_pinger
from app.power.base import (
    DevicePowerController,
    PowerResult,
    PowerTargetError,
    require_private_ip,
)
from app.power.wol import send_wake_on_lan

logger = logging.getLogger(__name__)

# Blocking primitives shared with adb.py (run via asyncio.to_thread).
Pinger = Callable[[str, float], bool]
Sleeper = Callable[[float], None]
WolSender = Callable[[str, str, tuple[int, ...]], None]
# (ip, timeout_s) -> "on" | "standby" | ... | None (blocking).
StateReader = Callable[[str, float], str | None]


def _noop_sleep(_seconds: float) -> None:
    return None


def _no_wol(_mac: str, _ip: str, _ports: tuple[int, ...]) -> None:
    return None


def _default_state_reader(ip: str, timeout: float) -> str | None:
    """GET /api/v2/ of the TV (blocking, runs in asyncio.to_thread)."""
    settings = get_settings()
    url = f"http://{ip}:{settings.CAUCE_SAMSUNG_API_PORT}/api/v2/"
    try:
        with urllib.request.urlopen(url, timeout=timeout) as response:
            data = json.loads(response.read().decode("utf-8"))
    except (OSError, urllib.error.URLError, ValueError):
        return None
    device = data.get("device") if isinstance(data, dict) else None
    raw = None
    if isinstance(device, dict):
        raw = device.get("PowerState")
    raw = raw or (data.get("PowerState") if isinstance(data, dict) else None)
    return raw.strip().lower() if isinstance(raw, str) else None


class ControlSocket(Protocol):
    """Minimal surface of the Samsung control WebSocket."""

    async def send(self, payload: str) -> None: ...

    async def close(self) -> None: ...


class SamsungControlError(Exception):
    """The TV could not be controlled; `kind` distinguishes the cause.

    - ``unreachable``: there is no socket/service behind the TV.
    - ``denied``: the pairing dialog was denied (or closed) on screen.
    - ``timeout``: no one accepted the dialog within the window.
    - ``rejected``: connected but the TV did not authorize
      (invalid/revoked token).
    """

    def __init__(self, kind: str, detail: str = "") -> None:
        super().__init__(detail or kind)
        self.kind = kind
        self.detail = detail or kind


@dataclass(frozen=True)
class SamsungControllerConfig:
    pair_name: str = "MAKER-SERVER"
    api_port: int = 8001
    ws_port: int = 8002
    boot_wait_s: float = 90.0
    confirm_wait_s: float = 20.0
    pair_wait_s: float = 90.0
    ping_interval_s: float = 3.0
    ping_timeout_s: float = 2.0
    wol_ports: tuple[int, ...] = field(default=(9, 7))
    socket_timeout_s: float = 8.0

    @classmethod
    def from_settings(cls, settings: Any = None) -> SamsungControllerConfig:
        settings = settings or get_settings()
        return cls(
            pair_name=settings.CAUCE_SAMSUNG_PAIR_NAME,
            api_port=settings.CAUCE_SAMSUNG_API_PORT,
            ws_port=settings.CAUCE_SAMSUNG_WS_PORT,
            boot_wait_s=settings.CAUCE_SAMSUNG_BOOT_WAIT_S,
            confirm_wait_s=settings.CAUCE_SAMSUNG_CONFIRM_WAIT_S,
            pair_wait_s=settings.CAUCE_SAMSUNG_PAIR_WAIT_S,
            wol_ports=tuple(
                int(p.strip())
                for p in settings.CAUCE_WOL_PORTS.split(",")
                if p.strip()
            ),
        )


def _socket_url(ip: str, pair_name: str, ws_port: int, token: str | None) -> str:
    encoded = base64.b64encode(pair_name.encode("utf-8")).decode("utf-8")
    url = (
        f"wss://{ip}:{ws_port}/api/v2/channels/samsung.remote.control"
        f"?name={encoded}"
    )
    if token:
        url += f"&token={token}"
    return url


def _unverified_ssl() -> ssl.SSLContext:
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.check_hostname = False
    context.verify_mode = ssl.CERT_NONE
    return context


async def _default_ws_connector(
    ip: str,
    token: str | None,
    pair_name: str,
    ws_port: int,
    hello_timeout: float,
) -> tuple[ControlSocket, dict]:
    """Opens and authorizes the control socket; returns (socket, event).

    Lifting [SamsungControlError] when there is no service or the TV
    does not authorize the connection.
    """
    timeout = max(hello_timeout, 5.0)  # the disconnect of unreachable ones
    try:
        socket = await websockets.connect(
            _socket_url(ip, pair_name, ws_port, token),
            ssl=_unverified_ssl(),
            open_timeout=timeout,
            close_timeout=2.0,
        )
    except (OSError, WebSocketException, asyncio.TimeoutError) as exc:
        raise SamsungControlError(
            "unreachable",
            f"samsung control socket not available ({type(exc).__name__})",
        ) from exc
    try:
        raw = await asyncio.wait_for(socket.recv(), timeout=hello_timeout)
        event = json.loads(raw)
    except (asyncio.TimeoutError, WebSocketException, OSError, ValueError) as exc:
        await _close_socket(socket)
        raise SamsungControlError(
            "timeout",
            f"the TV did not authorize the connection in time ({type(exc).__name__})",
        ) from exc
    if not isinstance(event, dict) or event.get("event") != "ms.channel.connect":
        raise SamsungControlError(
            "rejected",
            f"the TV did not authorize the connection: {json.dumps(event)[:200]}",
        )
    return socket, event


WsConnector = Callable[
    [str, str | None, str, int, float],
    Coroutine[Any, Any, tuple[ControlSocket, dict]],
]


async def _close_socket(socket: ControlSocket | None) -> None:
    if socket is None:
        return
    try:
        await socket.close()
    except Exception:  # noqa: BLE001 - closing never breaks the flow
        pass


async def send_key(socket: ControlSocket, key: str) -> None:
    """Sends a remote key (``ms.remote.control``) to the TV."""
    command = {
        "method": "ms.remote.control",
        "params": {
            "Cmd": "Click",
            "DataOfCmd": key,
            "Option": "false",
            "TypeOfRemote": "SendRemoteKey",
        },
    }
    await socket.send(json.dumps(command))


class SamsungTvPowerController(DevicePowerController):
    """On/off of a Samsung TV (Tizen) from the server.

    The on-command requires the TV to be paired
    (``device.power_token``); the off-command does not (KEY_POWER over
    the authorized socket). Idempotent off of an off TV and on of an
    on TV.
    """

    method = "samsung"

    def __init__(
        self,
        config: SamsungControllerConfig | None = None,
        *,
        state_reader: StateReader | None = None,
        pinger: Pinger | None = None,
        sleeper: Sleeper | None = None,
        wol_sender: WolSender | None = None,
        ws_connector: WsConnector | None = None,
    ) -> None:
        self.config = config or SamsungControllerConfig.from_settings()
        # Token granted by the TV in the last turn_on/turn_off (it
        # appears in the connect event when the command ran WITHOUT a
        # stored token and someone accepted the on-screen dialog). An
        # opportunistic pairing: the caller persists it so an accepted
        # dialog is never lost again. None after every action that did
        # not grant anything.
        self.last_granted_token: str | None = None
        self._state_reader = state_reader or _default_state_reader
        self._pinger = pinger or default_pinger
        self._sleeper = sleeper or _noop_sleep
        self._wol_sender = wol_sender or send_wake_on_lan
        self._ws_connector = ws_connector or _default_ws_connector

    # --- shared primitives ---

    async def _read_state(self, ip: str) -> str | None:
        return await asyncio.to_thread(
            self._state_reader, ip, self.config.socket_timeout_s
        )

    async def _ping(self, ip: str) -> bool:
        return await asyncio.to_thread(
            self._pinger, ip, self.config.ping_timeout_s
        )

    async def _ensure_awake(self, device: Device, ip: str) -> str | None:
        """Guarantees that the TV is awake (ping nor WOL counts as awake).

        Returns the state read upon waking up, or None if it never
        responded.
        """
        if await self._ping(ip):
            return await self._read_state(ip) or ""
        mac = device.mac_address
        if not mac:
            logger.warning(
                "Samsung %s does not respond and has no MAC for WOL", device.device_uid
            )
            return None
        await asyncio.to_thread(
            self._wol_sender, mac, ip, self.config.wol_ports
        )
        waited = 0.0
        while waited < self.config.boot_wait_s:
            if await self._ping(ip):
                # Settle: the tv websocket service starts a few seconds
                # after answering ping (same pattern as samsung_sala.py).
                await asyncio.to_thread(self._sleeper, 5.0)
                return await self._read_state(ip) or ""
            await asyncio.to_thread(self._sleeper, self.config.ping_interval_s)
            waited += self.config.ping_interval_s
        return None

    async def _send_power_key(
        self, device: Device, ip: str, token: str | None
    ) -> str | None:
        """Sends KEY_POWER; returns the token granted (if any).

        Connect WITHOUT token opens the permission dialog on the TV;
        on accepting it, the connect event carries the new token
        (`data.token`). Returning it lets the caller persist what the
        TV just granted instead of throwing it away - otherwise every
        accepted dialog is lost again on the next command.
        """
        socket, event = await self._ws_connector(
            ip,
            token,
            self.config.pair_name,
            self.config.ws_port,
            self.config.socket_timeout_s,
        )
        granted: str | None = None
        data = event.get("data") if isinstance(event, dict) else None
        if isinstance(data, dict):
            raw = data.get("token")
            if isinstance(raw, str) and raw:
                granted = raw
        try:
            await send_key(socket, "KEY_POWER")
        finally:
            await _close_socket(socket)
        return granted

    async def _wait_for_state(
        self, ip: str, target: str, timeout: float | None = None
    ) -> str | None:
        """Waits (bounded) for PowerState to reach `target`; returns it."""
        limit = timeout if timeout is not None else self.config.confirm_wait_s
        waited = 0.0
        while waited < limit:
            state = await self._read_state(ip)
            if state == target:
                return state
            await asyncio.to_thread(self._sleeper, 2.0)
            waited += 2.0
        return await self._read_state(ip)

    # --- DevicePowerController ---

    async def turn_on(self, device: Device) -> PowerResult:
        self.last_granted_token = None
        try:
            ip = require_private_ip(device)
        except PowerTargetError as exc:
            return PowerResult("on", self.method, False, False, str(exc))
        token = device.power_token
        if not token:
            return PowerResult(
                "on", self.method, False, False,
                "TV without Samsung pairing token: pair it first",
            )
        state_before = await self._read_state(ip)
        if state_before == "on":
            return PowerResult("on", self.method, False, True,
                               "was already on (PowerState on)")
        awake_state = await self._ensure_awake(device, ip)
        if awake_state is None:
            return PowerResult(
                "on", self.method, True, False,
                f"does not respond after Wake-on-LAN ({self.config.boot_wait_s:.0f}s)",
            )
        if awake_state == "on":
            return PowerResult(
                "on", self.method, False, True,
                "woke up by WOL without needing KEY_POWER",
            )
        try:
            granted = await self._send_power_key(device, ip, token)
            if granted and granted != token:
                self.last_granted_token = granted
        except SamsungControlError as exc:
            return PowerResult(
                "on", self.method, True, False,
                f"samsung control error ({exc.kind}): {exc.detail}",
            )
        final = await self._wait_for_state(ip, "on")
        if final == "on":
            return PowerResult("on", self.method, True, True,
                               "KEY_POWER sent; TV on")
        return PowerResult(
            "on", self.method, True, True,
            "KEY_POWER sent; on-state not confirmed by PowerState",
        )

    async def turn_off(self, device: Device) -> PowerResult:
        self.last_granted_token = None
        try:
            ip = require_private_ip(device)
        except PowerTargetError as exc:
            return PowerResult("off", self.method, False, False, str(exc))
        state_before = await self._read_state(ip)
        if state_before == "standby":
            return PowerResult("off", self.method, False, True,
                               "was already in standby")
        # Screen off and unreachable: same as the samsung_sala.py
        # criterion - no ping means standby.
        if state_before is None and not await self._ping(ip):
            return PowerResult("off", self.method, False, True,
                               "was already off (no response to ping)")
        try:
            granted = await self._send_power_key(device, ip, device.power_token)
            if granted and granted != device.power_token:
                self.last_granted_token = granted
        except SamsungControlError as exc:
            return PowerResult(
                "off", self.method, True, False,
                f"samsung control error ({exc.kind}): {exc.detail}",
            )
        final = await self._wait_for_state(ip, "standby")
        if final == "standby":
            return PowerResult("off", self.method, True, True,
                               "KEY_POWER sent; standby confirmed")
        if not await self._ping(ip):
            return PowerResult("off", self.method, True, True,
                               "KEY_POWER sent; turned off (does not respond to ping)")
        return PowerResult(
            "off", self.method, True, True,
            "KEY_POWER sent; standby not confirmed by PowerState",
        )

    async def pair(self, device: Device) -> tuple[str, str]:
        """Pair (or re-verify) the TV; returns (status, token|detail).

        Statuses: ``verified`` (saved token still authorizes, no
        dialog on screen), ``paired`` (new token granted after
        accepting the dialog), or the failure kinds of
        [SamsungControlError] (``unreachable``/``timeout``/
        ``rejected``) plus ``no_mac``. The caller stores the token.
        """
        try:
            ip = require_private_ip(device)
        except PowerTargetError as exc:
            return ("unreachable", str(exc))
        pair_name = self.config.pair_name
        token = device.power_token
        # A token granted for another name (server migrated to docker,
        # changed identity) does not authorize: ask for the dialog.
        if token and device.power_pair_name == pair_name:
            if await verify_token(
                ip,
                token,
                pair_name,
                self.config.ws_port,
                self.config.socket_timeout_s,
                self._ws_connector,
            ):
                return ("verified", token)
        if not device.mac_address and not await self._ping(ip):
            return ("no_mac", "the TV is off and has no MAC registered to wake it with WOL")
        awake = await self._ensure_awake(device, ip)
        if awake is None:
            return (
                "unreachable",
                f"the TV does not respond after Wake-on-LAN ({self.config.boot_wait_s:.0f}s)",
            )
        try:
            new_token = await request_pairing(
                ip,
                pair_name,
                self.config.pair_wait_s,
                self.config.ws_port,
                self._ws_connector,
            )
        except SamsungControlError as exc:
            return (exc.kind, exc.detail)
        return ("paired", new_token)


# --- Pairing (used by POST /api/devices/{uid}/samsung/pair) ---


async def read_power_state(ip: str, timeout: float | None = None) -> str | None:
    """Current PowerState of the TV ("on"/"standby"/...), or None if
    unreachable. Used by the status poller; blocking network I/O runs
    off the event loop."""
    config = SamsungControllerConfig.from_settings()
    return await asyncio.to_thread(
        _default_state_reader, ip, timeout if timeout is not None else config.socket_timeout_s
    )


async def verify_token(
    ip: str,
    token: str,
    pair_name: str,
    ws_port: int = 8002,
    timeout: float = 8.0,
    ws_connector: WsConnector | None = None,
) -> bool:
    """Does the stored token still authorize? It does not touch the TV."""
    connector = ws_connector or _default_ws_connector
    try:
        socket, _event = await connector(ip, token, pair_name, ws_port, timeout)
    except SamsungControlError:
        return False
    except (OSError, WebSocketException, asyncio.TimeoutError):
        return False
    await _close_socket(socket)
    return True


async def request_pairing(
    ip: str,
    pair_name: str,
    pair_wait_s: float,
    ws_port: int = 8002,
    ws_connector: WsConnector | None = None,
) -> str:
    """Requests a new pairing: on-screen dialog; on accepting it, the token.

    Blocks `pair_wait_s` while someone accepts the dialog on the TV
    with the remote. Raises [SamsungControlError] (unreachable/timeout/
    rejected) if the TV is off, no one accepts it, or denies it.
    """
    connector = ws_connector or _default_ws_connector
    try:
        socket, event = await connector(
            ip, None, pair_name, ws_port, max(pair_wait_s, 5.0)
        )
    except SamsungControlError as exc:
        raise exc
    token = None
    data = event.get("data")
    if isinstance(data, dict):
        token = data.get("token")
    if not isinstance(token, str) or not token:
        await _close_socket(socket)
        raise SamsungControlError(
            "rejected", "the TV authorized the connection but did not grant a token"
        )
    await _close_socket(socket)
    return token
