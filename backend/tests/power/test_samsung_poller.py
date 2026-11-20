"""Hermetic tests of the Samsung TV status poller.

The probe replaces the network reader and the session factory; no TV
and no production database is touched. The route wiring is covered by
tests/api/test_samsung_pair.py, the service behaviour by
tests/test_devices.py.
"""

import pytest
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from sqlalchemy.pool import StaticPool

from app.core.database import Base
from app.core.tasks import samsung_probe_once
from app.schemas.device import DeviceRegister
from app.services.device_service import DeviceService

IP = "10.15.1.156"


@pytest.fixture
async def session_factory():
    engine = create_async_engine(
        "sqlite+aiosqlite://",
        poolclass=StaticPool,
        connect_args={"check_same_thread": False},
    )
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    yield async_sessionmaker(engine, expire_on_commit=False)
    await engine.dispose()


async def register(session, *, uid, device_type, ip=IP):
    service = DeviceService(session)
    return await service.register(
        DeviceRegister(
            device_uid=uid,
            name=f"Pantalla {uid}",
            type=device_type,
            ip_address=ip,
        )
    )


def reader_returning(states):
    """state_reader fake: ip -> configured state (KeyError on others)."""
    async def reader(ip):
        return states[ip]

    return reader


async def test_probe_marks_online_active_when_tv_on(session_factory):
    async with session_factory() as session:
        await register(session, uid="VITRINA-MAKER", device_type="samsung_tv")
    probed = await samsung_probe_once(
        state_reader=reader_returning({IP: "on"}),
        session_factory=session_factory,
    )
    assert probed == 1
    async with session_factory() as session:
        device = await DeviceService(session).get_device("VITRINA-MAKER")
        assert (device.status, device.device_state) == ("online", "active")
        assert device.last_seen is not None


async def test_probe_standby_is_online_idle(session_factory):
    async with session_factory() as session:
        await register(session, uid="VITRINA-MAKER", device_type="samsung_tv")
    await samsung_probe_once(
        state_reader=reader_returning({IP: "standby"}),
        session_factory=session_factory,
    )
    async with session_factory() as session:
        device = await DeviceService(session).get_device("VITRINA-MAKER")
        assert (device.status, device.device_state) == ("online", "idle")


async def test_probe_unreachable_tv_is_left_untouched(session_factory):
    async with session_factory() as session:
        await register(session, uid="VITRINA-MAKER", device_type="samsung_tv")
    await samsung_probe_once(
        state_reader=reader_returning({IP: None}),
        session_factory=session_factory,
    )
    async with session_factory() as session:
        device = await DeviceService(session).get_device("VITRINA-MAKER")
        # Unreachable is the offline sweep's business, not the probe's.
        assert device.status == "offline"
        assert device.last_seen is None


async def test_probe_skips_non_samsung_and_ipless_devices(session_factory):
    async with session_factory() as session:
        await register(session, uid="VITRINA-MAKER", device_type="samsung_tv")
        await register(session, uid="TV-TCL", device_type="google_tv")
        # Registered without IP: nothing to probe yet.
        await register(
            session, uid="SAMSUNG-NUEVA", device_type="samsung_tv", ip=None
        )
    probes: list[str] = []

    async def reader(ip):
        probes.append(ip)
        return "on"

    probed = await samsung_probe_once(
        state_reader=reader, session_factory=session_factory
    )
    assert probed == 1
    assert probes == [IP]


async def test_probe_state_change_is_evented(session_factory):
    async with session_factory() as session:
        await register(session, uid="VITRINA-MAKER", device_type="samsung_tv")
    await samsung_probe_once(
        state_reader=reader_returning({IP: "on"}),
        session_factory=session_factory,
    )
    await samsung_probe_once(
        state_reader=reader_returning({IP: "standby"}),
        session_factory=session_factory,
    )
    async with session_factory() as session:
        events = await DeviceService(session).list_events("VITRINA-MAKER")
    types = [e.event_type for e in events]
    assert "status_changed" in types
    assert "device_state_changed" in types
