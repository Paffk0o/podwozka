"""Online payments: PaymentIntent at order, Stripe webhooks (really signed), follow-ups, sweeper."""

from datetime import UTC, datetime, timedelta

import pytest
from fastapi import HTTPException

from app.modules.payments import service as payments
from app.modules.rides import service as rides
from app.modules.rides.models import Ride
from app.modules.rides.schemas import PaymentMethod, PaymentStatus

pytestmark = pytest.mark.unit


P = PaymentStatus


@pytest.mark.parametrize(
    ("current", "target", "allowed"),
    [
        (P.PENDING, P.AUTHORIZED, True),
        (P.PENDING, P.PAID, True),
        (P.PENDING, P.FAILED, True),
        (P.FAILED, P.PAID, True),
        (P.AUTHORIZED, P.PAID, True),
        (P.AUTHORIZED, P.CANCELLED, True),
        (P.PAID, P.REFUNDED, True),
        (P.CASH_DUE, P.CASH_COLLECTED, True),
        (P.PAID, P.FAILED, False),
        (P.PAID, P.CANCELLED, False),
        (P.REFUNDED, P.PAID, False),
        (P.CANCELLED, P.AUTHORIZED, False),
        (P.AUTHORIZED, P.FAILED, False),
        (P.CASH_DUE, P.PAID, False),
    ],
)
def test_payment_status_transition_allowed_or_forbidden(
    current: P, target: P, allowed: bool
) -> None:
    assert (target in rides.PAYMENT_TRANSITIONS[current]) is allowed


def test_payment_transitions_table_covers_every_status() -> None:
    assert set(rides.PAYMENT_TRANSITIONS) == set(PaymentStatus)


@pytest.mark.parametrize(
    ("method", "ride_status", "payment_status", "action"),
    [
        ("card", "completed", "authorized", "capture"),
        ("card", "completed", "paid", None),
        ("card", "cancelled_by_driver", "authorized", "cancel"),
        ("card", "no_driver", "pending", "cancel"),
        ("blik", "no_driver", "paid", "refund"),
        ("blik", "cancelled_by_passenger", "paid", "refund"),
        ("blik", "cancelled_by_passenger", "refunded", None),
        ("blik", "dispatching", "paid", None),
        ("cash", "cancelled_by_passenger", "cash_due", None),
    ],
)
def test_payment_follow_up_action_per_method_ride_and_payment_status(
    method: str, ride_status: str, payment_status: str, action: str | None
) -> None:
    ride = Ride(payment_method=method, status=ride_status, payment_status=payment_status)
    assert payments.required_action(ride) == action


def test_card_horizon_limit_applies_only_to_card_reservations() -> None:
    now = datetime.now(UTC)
    far = now + timedelta(days=10)
    payments.check_card_horizon(PaymentMethod.BLIK, far, now)
    payments.check_card_horizon(PaymentMethod.CASH, far, now)
    payments.check_card_horizon(PaymentMethod.CARD, None, now)  # a ride "now"
    with pytest.raises(HTTPException) as error:
        payments.check_card_horizon(PaymentMethod.CARD, far, now)
    assert error.value.status_code == 422


def test_card_horizon_boundary_is_exactly_the_hold_window() -> None:
    now = datetime.now(UTC)
    payments.check_card_horizon(PaymentMethod.CARD, now + payments.CARD_HOLD_MAX_AHEAD, now)
    with pytest.raises(HTTPException) as error:
        payments.check_card_horizon(
            PaymentMethod.CARD, now + payments.CARD_HOLD_MAX_AHEAD + timedelta(seconds=1), now
        )
    assert error.value.status_code == 422
