"""Tests hermeticos de la logica de programacion de la sala.

next_occurrence es el corazon del modulo: convierte horas de pared de
la sala (America/Bogota, UTC-5 sin DST) + dias de semana en instantes
UTC estrictamente futuros. Se prueba con fechas fijas, no con now().
"""

from datetime import UTC, datetime, timedelta
from zoneinfo import ZoneInfo

import pytest
from sqlalchemy.ext.asyncio import async_sessionmaker

from app.core.config import get_settings
from app.core.exceptions import BadRequestError, NotFoundError
from app.services.schedule_service import (
    ScheduleService,
    next_occurrence,
    normalize_weekdays,
)
from app.utils.time import (
    ensure_utc,
    format_hhmm,
    parse_hhmm,
    timezone_startup_error,
)

get_settings().CAUCE_TIMEZONE = "America/Bogota"

# 2026-12-11 es viernes (weekday 4); 08:00 local = 13:00 UTC.
FRIDAY_10_00 = datetime(2026, 12, 11, 10, 0, tzinfo=UTC)


@pytest.fixture
async def session_factory(db_engine):
    """Session factory on conftest's in-memory engine (no seed needed)."""
    yield async_sessionmaker(db_engine, expire_on_commit=False)


def utc(year, month, day, hour, minute=0):
    return datetime(year, month, day, hour, minute, tzinfo=UTC)


def test_parse_and_format_hhmm_roundtrip():
    assert format_hhmm(parse_hhmm("08:05")) == "08:05"
    assert format_hhmm(parse_hhmm("00:00")) == "00:00"


def test_normalize_weekdays_sorts_and_dedupes():
    assert normalize_weekdays([4, 0, 4, 2]) == [0, 2, 4]


def test_normalize_weekdays_rejects_empty_and_out_of_range():
    with pytest.raises(BadRequestError):
        normalize_weekdays([])
    with pytest.raises(BadRequestError):
        normalize_weekdays([7])
    with pytest.raises(BadRequestError):
        normalize_weekdays([-1])


def test_next_occurrence_today_when_still_in_the_future():
    # 10:00 UTC = 05:00 en Bogota: el encendido de hoy 08:00 todavia
    # no ha pasado.
    instant = next_occurrence(parse_hhmm("08:00"), [4], FRIDAY_10_00)
    assert instant == utc(2026, 12, 11, 13, 0)


def test_next_occurrence_next_week_when_today_already_passed():
    # 14:00 UTC = 09:00 local: el 08:00 de hoy ya paso; solo viernes.
    instant = next_occurrence(parse_hhmm("08:00"), [4], utc(2026, 12, 11, 14, 0))
    assert instant == utc(2026, 12, 18, 13, 0)


def test_next_occurrence_is_strictly_after_now():
    # Exactamente en el limite: el instante igual a now no cuenta;
    # evita disparos sorpresa al guardar justo en la hora.
    instant = next_occurrence(parse_hhmm("08:00"), [4], utc(2026, 12, 11, 13, 0))
    assert instant == utc(2026, 12, 18, 13, 0)


def test_next_occurrence_wraps_to_next_allowed_weekday():
    # Desde viernes al lunes siguiente (0=lunes).
    instant = next_occurrence(parse_hhmm("08:00"), [0], FRIDAY_10_00)
    assert instant == utc(2026, 12, 14, 13, 0)
    # Y al domingo (6): dos dias despues.
    instant = next_occurrence(parse_hhmm("08:00"), [6], FRIDAY_10_00)
    assert instant == utc(2026, 12, 13, 13, 0)


def test_next_occurrence_crosses_the_local_date_line():
    # 04:30 UTC del viernes 11 = 23:30 del JUEVES 10 en Bogota: la
    # ocurrencia local de hoy ya es el propio instante (no cuenta,
    # estrictamente despues) y salta al jueves siguiente.
    instant = next_occurrence(
        parse_hhmm("23:30"), [3], utc(2026, 12, 11, 4, 30)
    )
    assert instant == utc(2026, 12, 18, 4, 30)


def test_next_occurrence_picks_the_earliest_of_several_days():
    # Viernes 10:00 UTC: de lunes y miercoles, el proximo es lunes 14.
    instant = next_occurrence(parse_hhmm("08:00"), [0, 2], FRIDAY_10_00)
    assert instant == utc(2026, 12, 14, 13, 0)


def test_next_occurrence_result_is_utc_and_matches_local_wall_clock():
    instant = next_occurrence(parse_hhmm("08:00"), [4], FRIDAY_10_00)
    assert instant.tzinfo is not None
    local = instant.astimezone(ZoneInfo("America/Bogota"))
    assert (local.hour, local.minute) == (8, 0)
    assert local.weekday() == 4


async def test_put_computes_future_nexts_from_now(session_factory):
    async with session_factory() as session:
        service = ScheduleService(session)
        schedule = await service.put(
            on_time="08:00", off_time="17:00", weekdays=[0, 1, 2, 3, 4]
        )
        now = datetime.now(UTC)
        assert schedule.enabled is True
        assert ensure_utc(schedule.next_on_at) > now
        assert ensure_utc(schedule.next_off_at) > now
        assert ensure_utc(schedule.next_on_at) < now + timedelta(days=8)


async def test_put_rejects_equal_times(session_factory):
    async with session_factory() as session:
        service = ScheduleService(session)
        with pytest.raises(BadRequestError):
            await service.put(on_time="08:00", off_time="08:00", weekdays=[0])


async def test_patch_missing_schedule_raises_not_found(session_factory):
    async with session_factory() as session:
        with pytest.raises(NotFoundError):
            await ScheduleService(session).patch(enabled=False)


def test_timezone_startup_error_is_none_with_valid_zone():
    assert timezone_startup_error() is None


def test_timezone_startup_error_names_the_fix_on_bad_zone(monkeypatch):
    # Una zona inexistente reproduce la condicion del servidor sin
    # tzdata: el chequeo de arranque debe nombrar el remedio.
    monkeypatch.setattr(get_settings(), "CAUCE_TIMEZONE", "No/Existe")
    message = timezone_startup_error()
    assert message is not None
    assert "tzdata" in message
    assert "No/Existe" in message


def test_timezone_startup_error_rejects_malformed_zone(monkeypatch):
    monkeypatch.setattr(get_settings(), "CAUCE_TIMEZONE", "")
    message = timezone_startup_error()
    assert message is not None
    assert "valid IANA" in message
