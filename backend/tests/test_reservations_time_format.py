"""Reservation reminders show local (Warsaw) time, across the DST switch."""

from datetime import UTC, datetime

import pytest

from app.modules.rides.reservations import _local

pytestmark = pytest.mark.unit


def test_summer_time_is_utc_plus_two() -> None:
    assert _local(datetime(2026, 7, 1, 10, 0, tzinfo=UTC)) == "01.07 12:00"


def test_winter_time_is_utc_plus_one() -> None:
    assert _local(datetime(2026, 12, 1, 10, 0, tzinfo=UTC)) == "01.12 11:00"
