"""Boundaries of the fare formula: minimum fare, night window edges, rounding, commission."""

from datetime import datetime
from zoneinfo import ZoneInfo

import pytest

from app.modules.pricing.calculator import calculate_price, commission
from tests.test_pricing_calculator import Rates

pytestmark = pytest.mark.unit

WARSAW = ZoneInfo("Europe/Warsaw")


def at(hour: int, minute: int = 0) -> datetime:
    return datetime(2026, 11, 16, hour, minute, tzinfo=WARSAW)


def test_fare_exactly_at_minimum_is_unchanged_and_one_step_below_is_raised() -> None:
    assert calculate_price(Rates(), 2_000, 120, at(12)) == 1500  # 800 + 600 + 100
    assert calculate_price(Rates(), 2_000, 60, at(12)) == 1500  # 1450 raised to the minimum
    assert calculate_price(Rates(), 2_000, 180, at(12)) == 1550  # above: no clamping


def test_zero_length_ride_costs_the_minimum_fare() -> None:
    assert calculate_price(Rates(), 0, 0, at(12)) == 1500


def test_night_multiplier_is_applied_before_the_minimum_fare_check() -> None:
    # subtotal 1300 is below the 1500 minimum by day, but 120% of it (1560) is above.
    assert calculate_price(Rates(), 1_000, 240, at(12)) == 1500
    assert calculate_price(Rates(), 1_000, 240, at(23)) == 1560


@pytest.mark.parametrize(
    ("hour", "minute", "night"),
    [(21, 59, False), (22, 0, True), (23, 59, True), (0, 0, True), (5, 59, True), (6, 0, False)],
)
def test_night_window_is_start_inclusive_and_end_exclusive(
    hour: int, minute: int, night: bool
) -> None:
    assert calculate_price(Rates(), 10_000, 900, at(hour, minute)) == (5460 if night else 4550)


def test_distance_component_rounds_half_up() -> None:
    rates = Rates(base_fare=0, per_minute=0, minimum_fare=0, per_km=333)
    assert calculate_price(rates, 1_500, 0, at(12)) == 500  # 499.5 -> 500
    assert calculate_price(rates, 1_499, 0, at(12)) == 499  # 499.167 -> 499


def test_commission_rounds_half_up_and_handles_extremes() -> None:
    assert commission(5, 10) == 1  # 0.5 -> 1
    assert commission(4, 10) == 0  # 0.4 -> 0
    assert commission(0, 10) == 0
    assert commission(1000, 0) == 0
    assert commission(1000, 50) == 500
