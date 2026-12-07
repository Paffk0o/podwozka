"""When a ride counts as the driver's earning (cash at completion, online only once paid)."""

import uuid
from datetime import UTC, datetime

import pytest

from app.modules.earnings.service import is_earned
from app.modules.rides.models import Ride

pytestmark = pytest.mark.unit

DONE = datetime(2026, 11, 16, 12, 0, tzinfo=UTC)


def ride(method: str, payment_status: str, *, driver: str | None = "d1", done: bool = True) -> Ride:
    return Ride(
        id=uuid.uuid4(),
        payment_method=method,
        payment_status=payment_status,
        driver_id=driver,
        completed_at=DONE if done else None,
    )


@pytest.mark.parametrize(
    ("method", "payment_status", "earned"),
    [
        ("cash", "cash_due", True),
        ("cash", "cash_collected", True),
        ("card", "paid", True),
        ("blik", "paid", True),
        ("card", "authorized", False),  # hold only: the money is not taken yet
        ("card", "cancelled", False),
        ("card", "failed", False),
        ("blik", "pending", False),
        ("blik", "refunded", False),
    ],
)
def test_earning_depends_on_payment_method_and_status(
    method: str, payment_status: str, earned: bool
) -> None:
    assert is_earned(ride(method, payment_status)) is earned


def test_ride_without_driver_or_completion_never_earns() -> None:
    assert is_earned(ride("cash", "cash_due", driver=None)) is False
    assert is_earned(ride("cash", "cash_due", done=False)) is False
    assert is_earned(ride("card", "paid", done=False)) is False
