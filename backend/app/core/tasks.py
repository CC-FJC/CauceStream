"""Periodic background tasks (plain asyncio, no external brokers).

Cauce must detect offline devices without waiting for a request, so a
lightweight sweep loop runs inside the application process. Samsung
TVs (Tizen) have no client app: their operational state (on/standby)
and therefore their online appearance come from a second loop that
polls each registered TV's own REST API.
"""

import asyncio
import logging
from collections.abc import Awaitable, Callable

from app.core.config import get_settings
from app.core.database import AsyncSessionLocal
from app.power import is_samsung_type
from app.power.samsung import read_power_state
from app.services.device_service import DeviceService
from app.services.schedule_runner import ScheduleRunner

logger = logging.getLogger(__name__)

# Async replacement used by the hermetic poller tests: ip -> state.
StateProbe = Callable[[str], Awaitable[str | None]]


async def room_schedule_loop() -> None:
    """Fire the room power schedule when its instants come due.

    Plain asyncio like the other loops: no external brokers. The
    runner ticks immediately (so anything already due after a restart
    is classified as missed and skipped) and then every
    CAUCE_SCHEDULE_TICK_S seconds.
    """
    await ScheduleRunner().run_forever()


async def sweep_offline_devices_once() -> int:
    """Run one offline-detection pass; returns the number of devices marked."""
    async with AsyncSessionLocal() as session:
        service = DeviceService(session)
        changed = await service.mark_stale_devices_offline()
        if changed:
            logger.info("Marked %d device(s) as offline", changed)
        # Pending autoconfig discoveries expire by heartbeat absence;
        # purge them in the same pass (no WebSocket disconnects needed).
        purged = await service.purge_stale_pending()
        if purged:
            logger.info("Purged %d stale autoconfig pending device(s)", purged)
        return changed


async def offline_devices_sweep_loop() -> None:
    """Periodically mark devices without recent heartbeats as offline."""
    interval = get_settings().DEVICE_SWEEP_INTERVAL_SECONDS
    while True:
        await asyncio.sleep(interval)
        try:
            await sweep_offline_devices_once()
        except asyncio.CancelledError:
            raise
        except Exception:
            logger.exception("Offline device sweep failed; retrying next cycle")


async def samsung_probe_once(
    *,
    state_reader: StateProbe | None = None,
    session_factory=None,
) -> int:
    """Probe every registered Samsung TV once; returns how many were probed.

    The TV does not heartbeat (it has no client app): the server asks
    its REST API whether it is on or in standby. Reachable TVs become
    online/active|idle via `DeviceService.note_samsung_probe`;
    unreachable ones are left untouched - the offline sweep marks them
    offline through the same stale-last_seen rule as any client.
    (`session_factory` exists for the hermetic tests.)
    """
    reader = state_reader or read_power_state
    factory = session_factory or AsyncSessionLocal
    probed = 0
    async with factory() as session:
        service = DeviceService(session)
        for device in await service.list_devices():
            if not is_samsung_type(device.type) or not device.ip_address:
                continue
            state = await reader(str(device.ip_address))
            await service.note_samsung_probe(device.device_uid, state)
            probed += 1
    return probed


async def samsung_status_poll_loop() -> None:
    """Periodically poll the power state of registered Samsung TVs."""
    interval = get_settings().CAUCE_SAMSUNG_POLL_INTERVAL_S
    while True:
        await asyncio.sleep(interval)
        try:
            await samsung_probe_once()
        except asyncio.CancelledError:
            raise
        except Exception:
            logger.exception("Samsung TV status poll failed; retrying next cycle")
