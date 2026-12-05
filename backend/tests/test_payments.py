"""Online payments: PaymentIntent at order, Stripe webhooks (really signed), follow-ups, sweeper."""

import asyncio
import hashlib
import hmac
import json
import time
import uuid
from collections.abc import Iterator
from datetime import UTC, datetime, timedelta
from typing import Any

import pytest
from fastapi import HTTPException
from httpx import AsyncClient, Response
from sqlalchemy import func, select, update

from app.core.config import get_settings
from app.core.db import get_sessionmaker
from app.core.redis import get_redis
from app.modules.earnings import service as earnings
from app.modules.earnings.models import LedgerEntry
from app.modules.payments import service as payments
from app.modules.payments.gateway import get_payment_gateway, set_payment_gateway
from app.modules.payments.models import Payment, StripeEvent
from app.modules.rides import service as rides
from app.modules.rides.models import Ride, RideEvent
from app.modules.rides.schemas import PaymentMethod, PaymentStatus
from tests.conftest import KRAKOW, WIELICZKA, TokenFactory
from tests.dispatch_helpers import current, driver_headers, make_driver
from tests.fakes import FakePaymentGateway, FakeQueue
from tests.test_ride_in_progress import act, drive_to_completion

pytestmark = pytest.mark.usefixtures("seeded")

SECRET = "whsec_test_secret"
P = PaymentStatus


@pytest.fixture
def gateway(monkeypatch: pytest.MonkeyPatch) -> Iterator[FakePaymentGateway]:
    settings = get_settings()
    monkeypatch.setattr(settings, "stripe_secret_key", "sk_test_fake")
    monkeypatch.setattr(settings, "stripe_publishable_key", "pk_test_fake")
    monkeypatch.setattr(settings, "stripe_webhook_secret", SECRET)
    fake = FakePaymentGateway()
    set_payment_gateway(fake)
    yield fake
    set_payment_gateway(None)


# --- helpers ---


def sign(payload: str, secret: str = SECRET, at: int | None = None) -> str:
    """The `Stripe-Signature` header exactly as Stripe computes it (HMAC-SHA256)."""
    ts = at if at is not None else int(time.time())
    mac = hmac.new(secret.encode(), f"{ts}.{payload}".encode(), hashlib.sha256).hexdigest()
    return f"t={ts},v1={mac}"


def event(event_type: str, obj: dict[str, Any], event_id: str | None = None) -> dict[str, Any]:
    return {
        "id": event_id or f"evt_{uuid.uuid4().hex}",
        "object": "event",
        "type": event_type,
        "data": {"object": obj},
    }


def intent_event(event_type: str, intent_id: str, **extra: Any) -> dict[str, Any]:
    return event(event_type, {"id": intent_id, "object": "payment_intent", **extra})


def refund_event(event_type: str, intent_id: str, refund_status: str) -> dict[str, Any]:
    obj = {"id": "re_1", "object": "refund", "payment_intent": intent_id, "status": refund_status}
    return event(event_type, obj)


async def send(client: AsyncClient, evt: dict[str, Any], signature: str | None = None) -> Response:
    payload = json.dumps(evt)
    headers = {"Content-Type": "application/json"}
    headers["Stripe-Signature"] = signature if signature is not None else sign(payload)
    return await client.post("/payments/stripe/webhook", content=payload, headers=headers)


async def order(
    client: AsyncClient,
    headers: dict[str, str],
    method: str,
    scheduled_in: timedelta | None = None,
) -> dict[str, Any]:
    body: dict[str, Any] = {"pickup": WIELICZKA, "destination": KRAKOW}
    if scheduled_in is not None:
        body["scheduled_at"] = (datetime.now(UTC) + scheduled_in).isoformat()
    quote = await client.post("/quotes", headers=headers, json=body)
    assert quote.status_code == 201, quote.text
    response = await client.post(
        "/rides", headers=headers, json={"quote_id": quote.json()["id"], "payment_method": method}
    )
    assert response.status_code == 201, response.text
    return response.json()  # type: ignore[no-any-return]


async def accepted_card_ride(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    make_token: TokenFactory,
) -> tuple[str, str, dict[str, str]]:
    """A card ride, hold authorized, accepted by driver d1: (ride_id, intent_id, d1 headers)."""
    await make_driver("d1")
    created = await order(client, passenger_headers, "card")
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    await send(client, intent_event("payment_intent.amount_capturable_updated", intent_id))
    headers = driver_headers(make_token, "d1")
    offer = (await current(client, headers))["pending_offer"]
    accepted = await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=headers)
    assert accepted.status_code == 200, accepted.text
    return ride_id, intent_id, headers


async def ledger_entries(ride_id: str) -> list[LedgerEntry]:
    async with get_sessionmaker()() as session:
        result = await session.execute(select(LedgerEntry).where(LedgerEntry.ride_id == ride_id))
        return list(result.scalars())


async def ride_state(client: AsyncClient, headers: dict[str, str], ride_id: str) -> Any:
    response = await client.get(f"/rides/{ride_id}", headers=headers)
    assert response.status_code == 200
    return response.json()


async def set_ride(ride_id: str, **values: Any) -> None:
    async with get_sessionmaker()() as session:
        await session.execute(update(Ride).where(Ride.id == ride_id).values(**values))
        await session.commit()


async def ride_and_payment_status(ride_id: str) -> tuple[str, str]:
    async with get_sessionmaker()() as session:
        ride = await session.get(Ride, ride_id)
        assert ride is not None
        return ride.status, ride.payment_status


async def payment_row(ride_id: str) -> Payment:
    async with get_sessionmaker()() as session:
        return (
            await session.execute(select(Payment).where(Payment.ride_id == ride_id))
        ).scalar_one()


# --- ordering ---


async def test_card_order_waits_for_authorization(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "card")
    ride, payment = created["ride"], created["payment"]
    assert ride["status"] == "requested"
    assert ride["payment_status"] == "pending"
    intent = gateway.intents[payment["payment_intent_id"]]
    assert intent == {
        "ride_id": ride["id"],
        "amount": ride["price"],
        "currency": "pln",
        "method": "card",
        "idempotency_key": f"ride-{ride['id']}-intent",
    }
    assert payment["client_secret"].startswith(payment["payment_intent_id"])
    assert payment["publishable_key"] == "pk_test_fake"
    assert payment["customer_id"] is None and payment["ephemeral_key_secret"] is None
    row = await payment_row(ride["id"])
    assert (row.provider_intent_id, row.amount, row.method) == (
        payment["payment_intent_id"],
        ride["price"],
        "card",
    )


async def test_stripe_error_at_order_keeps_the_quote(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    quote = await client.post(
        "/quotes", headers=passenger_headers, json={"pickup": WIELICZKA, "destination": KRAKOW}
    )
    body = {"quote_id": quote.json()["id"], "payment_method": "blik"}
    gateway.fail = True
    failed = await client.post("/rides", headers=passenger_headers, json=body)
    assert failed.status_code == 502
    gateway.fail = False
    retried = await client.post("/rides", headers=passenger_headers, json=body)
    assert retried.status_code == 201, retried.text
    async with get_sessionmaker()() as session:
        assert (await session.execute(select(func.count()).select_from(Ride))).scalar_one() == 1


async def test_online_payments_disabled_without_keys(
    client: AsyncClient, passenger_headers: dict[str, str]
) -> None:
    assert get_payment_gateway() is None  # no STRIPE_* keys in the test environment
    config = (await client.get("/config")).json()
    assert config["payment_methods"] == ["cash"]


async def test_config_lists_online_methods_when_configured(
    client: AsyncClient, gateway: FakePaymentGateway
) -> None:
    config = (await client.get("/config")).json()
    assert config["payment_methods"] == ["card", "blik", "cash"]
    assert config["stripe_publishable_key"] == "pk_test_fake"


# --- full flows ---


async def test_card_flow_authorize_dispatch_complete_capture_paid(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    make_token: TokenFactory,
    gateway: FakePaymentGateway,
) -> None:
    await make_driver("d1")
    created = await order(client, passenger_headers, "card")
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    headers = driver_headers(make_token, "d1")
    assert (await current(client, headers))["pending_offer"] is None  # not dispatched unpaid

    ok = await send(
        client, intent_event("payment_intent.amount_capturable_updated", intent_id, amount=1)
    )
    assert ok.status_code == 200
    state = await ride_state(client, passenger_headers, ride_id)
    assert (state["status"], state["payment_status"]) == ("dispatching", "authorized")

    offer = (await current(client, headers))["pending_offer"]
    accepted = await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=headers)
    assert accepted.status_code == 200
    done = await drive_to_completion(client, headers, ride_id)
    assert done["status"] == "completed"
    assert done["payment_status"] == "authorized"  # capture asked, state waits for the webhook
    assert gateway.calls == [("capture", intent_id, f"ride-{ride_id}-capture-1")]

    await send(client, intent_event("payment_intent.succeeded", intent_id))
    state = await ride_state(client, passenger_headers, ride_id)
    assert state["payment_status"] == "paid"
    assert (await payment_row(ride_id)).action is None  # confirmed -> nothing pending
    cash = await client.post(f"/drivers/me/rides/{ride_id}/cash-collected", headers=headers)
    assert cash.status_code == 409  # not a cash ride


async def test_blik_flow_paid_dispatch_no_driver_refund(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "blik")
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    assert gateway.intents[intent_id]["method"] == "blik"

    await send(client, intent_event("payment_intent.succeeded", intent_id))
    state = await ride_state(client, passenger_headers, ride_id)
    # Paid -> dispatched at once; no driver online -> no_driver -> refund requested.
    assert (state["status"], state["payment_status"]) == ("no_driver", "paid")
    assert gateway.calls == [("refund", intent_id, f"ride-{ride_id}-refund-1")]

    await send(client, refund_event("refund.created", intent_id, "pending"))
    assert (await ride_state(client, passenger_headers, ride_id))["payment_status"] == "paid"
    await send(client, refund_event("refund.updated", intent_id, "succeeded"))
    assert (await ride_state(client, passenger_headers, ride_id))["payment_status"] == "refunded"


async def test_blik_reservation_goes_to_the_board_after_payment(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "blik", scheduled_in=timedelta(hours=3))
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    assert created["ride"]["status"] == "requested"
    await send(client, intent_event("payment_intent.succeeded", intent_id))
    state = await ride_state(client, passenger_headers, ride_id)
    assert (state["status"], state["payment_status"]) == ("scheduled", "paid")


async def test_blik_driver_cancellation_refunds(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    make_token: TokenFactory,
    gateway: FakePaymentGateway,
) -> None:
    await make_driver("d1")
    created = await order(client, passenger_headers, "blik")
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    await send(client, intent_event("payment_intent.succeeded", intent_id))
    headers = driver_headers(make_token, "d1")
    offer = (await current(client, headers))["pending_offer"]
    await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=headers)
    assert (await act(client, headers, ride_id, "depart")).status_code == 200
    cancelled = await client.post(
        f"/drivers/me/rides/{ride_id}/cancel", headers=headers, json={"reason": "Awaria"}
    )
    assert cancelled.status_code == 200
    assert gateway.actions() == ["refund"]


async def test_driver_suspension_refunds_blik_and_releases_card_hold(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    admin_headers: dict[str, str],
    make_token: TokenFactory,
    gateway: FakePaymentGateway,
) -> None:
    await make_driver("d1")
    headers = driver_headers(make_token, "d1")
    paid = await order(client, passenger_headers, "blik")
    await send(
        client, intent_event("payment_intent.succeeded", paid["payment"]["payment_intent_id"])
    )
    offer = (await current(client, headers))["pending_offer"]
    await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=headers)
    held = await order(
        client,
        {"Authorization": "Bearer " + make_token(sub="passenger-2")},
        "card",
        scheduled_in=timedelta(hours=3),
    )
    await send(
        client,
        intent_event(
            "payment_intent.amount_capturable_updated",
            held["payment"]["payment_intent_id"],
            amount=1,
        ),
    )
    claimed = await client.post(
        f"/drivers/me/scheduled-board/{held['ride']['id']}/claim", headers=headers
    )
    assert claimed.status_code == 200, claimed.text

    response = await client.post(
        "/admin/drivers/d1/suspend", headers=admin_headers, json={"reason": "Skargi"}
    )
    assert response.status_code == 200, response.text
    # The ride "now" is cancelled without the passenger's fault: BLIK refunded in full.
    assert (await ride_state(client, passenger_headers, paid["ride"]["id"]))["status"] == (
        "cancelled_by_driver"
    )
    assert gateway.actions() == ["refund"]
    # The reservation only changes its driver: the card hold stays for the next one.
    assert (await ride_and_payment_status(held["ride"]["id"])) == ("scheduled", "authorized")


async def test_passenger_cancel_releases_card_hold(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "card", scheduled_in=timedelta(hours=3))
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    await send(client, intent_event("payment_intent.amount_capturable_updated", intent_id))
    response = await client.post(f"/rides/{ride_id}/cancel", headers=passenger_headers, json={})
    assert response.json()["status"] == "cancelled_by_passenger"
    assert gateway.calls == [("cancel", intent_id, f"ride-{ride_id}-cancel-1")]
    await send(client, intent_event("payment_intent.canceled", intent_id))
    assert (await ride_state(client, passenger_headers, ride_id))["payment_status"] == "cancelled"


async def test_passenger_cancel_before_payment_cancels_intent(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "blik")
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    await client.post(f"/rides/{ride_id}/cancel", headers=passenger_headers, json={})
    assert gateway.actions() == ["cancel"]
    # The customer approved BLIK in the bank just before the cancellation reached Stripe:
    # the late `succeeded` is recorded and the money goes back.
    await send(client, intent_event("payment_intent.succeeded", intent_id))
    state = await ride_state(client, passenger_headers, ride_id)
    assert (state["status"], state["payment_status"]) == ("cancelled_by_passenger", "paid")
    assert gateway.actions() == ["cancel", "refund"]


async def test_failed_attempt_can_be_retried(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "blik", scheduled_in=timedelta(hours=3))
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    await send(client, intent_event("payment_intent.payment_failed", intent_id))
    state = await ride_state(client, passenger_headers, ride_id)
    assert (state["status"], state["payment_status"]) == ("requested", "failed")
    await send(client, intent_event("payment_intent.succeeded", intent_id))
    state = await ride_state(client, passenger_headers, ride_id)
    assert (state["status"], state["payment_status"]) == ("scheduled", "paid")
    # A late failure after success changes nothing (not an allowed transition).
    await send(client, intent_event("payment_intent.payment_failed", intent_id))
    assert (await ride_state(client, passenger_headers, ride_id))["payment_status"] == "paid"


# --- webhook security and idempotency ---


async def test_signature_is_required_and_verified(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "blik")
    evt = intent_event("payment_intent.succeeded", created["payment"]["payment_intent_id"])
    payload = json.dumps(evt)
    assert (await send(client, evt, signature=sign(payload, "whsec_other"))).status_code == 400
    old = int(time.time()) - 3600
    assert (await send(client, evt, signature=sign(payload, at=old))).status_code == 400
    missing = await client.post("/payments/stripe/webhook", content=payload)
    assert missing.status_code == 400
    garbage = "not json"
    bad_body = await client.post(
        "/payments/stripe/webhook", content=garbage, headers={"Stripe-Signature": sign(garbage)}
    )
    assert bad_body.status_code == 400
    state = await ride_state(client, passenger_headers, created["ride"]["id"])
    assert state["payment_status"] == "pending"  # nothing applied


async def test_webhook_unavailable_without_secret(client: AsyncClient) -> None:
    evt = event("payment_intent.succeeded", {"id": "pi_x"})
    assert (await send(client, evt)).status_code == 503


async def test_unknown_and_foreign_events_are_acknowledged(
    client: AsyncClient, gateway: FakePaymentGateway
) -> None:
    assert (await send(client, event("customer.created", {"id": "cus_1"}))).status_code == 200
    foreign = intent_event("payment_intent.succeeded", "pi_not_ours")
    assert (await send(client, foreign)).status_code == 200
    assert (await send(client, event("payment_intent.succeeded", {}))).status_code == 200
    async with get_sessionmaker()() as session:
        assert (await session.execute(select(func.count(StripeEvent.id)))).scalar_one() == 0


async def test_same_event_twice_is_a_no_op(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "card", scheduled_in=timedelta(hours=3))
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    evt = intent_event("payment_intent.amount_capturable_updated", intent_id)
    # Sequential and concurrent duplicates.
    first = await send(client, evt)
    results = await asyncio.gather(send(client, evt), send(client, evt))
    assert [r.status_code for r in (first, *results)] == [200, 200, 200]
    async with get_sessionmaker()() as session:
        transitions = (
            (await session.execute(select(RideEvent.to_status).where(RideEvent.ride_id == ride_id)))
            .scalars()
            .all()
        )
        stored = (await session.execute(select(func.count(StripeEvent.id)))).scalar_one()
    assert transitions == ["requested", "scheduled"]
    assert stored == 1


async def test_concurrent_distinct_events_are_serialised(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "blik", scheduled_in=timedelta(hours=3))
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    a = intent_event("payment_intent.succeeded", intent_id)
    b = intent_event("payment_intent.succeeded", intent_id)
    await asyncio.gather(send(client, a), send(client, b))
    async with get_sessionmaker()() as session:
        transitions = (
            (await session.execute(select(RideEvent.to_status).where(RideEvent.ride_id == ride_id)))
            .scalars()
            .all()
        )
    assert transitions == ["requested", "scheduled"]  # released once


async def test_payment_changes_are_published_as_ride_payment(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "blik", scheduled_in=timedelta(hours=3))
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    pubsub = get_redis().pubsub()
    await pubsub.subscribe(f"ride:{ride_id}")
    await pubsub.get_message(timeout=1)
    await send(client, intent_event("payment_intent.succeeded", intent_id))
    received = []
    for _ in range(40):
        message = await pubsub.get_message(ignore_subscribe_messages=True, timeout=0.1)
        if message:
            received.append(json.loads(message["data"]))
        elif received and any(m["type"] == "ride.payment" for m in received):
            break
    await pubsub.aclose()
    assert {"type": "ride.payment", "ride_id": ride_id, "payment_status": "paid"} in received


# --- sweeper ---


async def test_unconfirmed_payment_times_out(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "card")
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    async with get_sessionmaker()() as session:
        assert await payments.sweep(session) == 0  # still within the time limit
    await set_ride(ride_id, requested_at=datetime.now(UTC) - timedelta(minutes=16))
    async with get_sessionmaker()() as session:
        assert await payments.sweep(session) == 1
    state = await ride_state(client, passenger_headers, ride_id)
    assert state["status"] == "cancelled_by_passenger"
    assert state["cancel_reason"] == "Płatność nie została potwierdzona"
    assert gateway.calls == [("cancel", intent_id, f"ride-{ride_id}-cancel-1")]


async def test_sweeper_retries_unconfirmed_stripe_calls(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "card")
    ride_id = created["ride"]["id"]
    gateway.fail = True
    await client.post(f"/rides/{ride_id}/cancel", headers=passenger_headers, json={})
    assert gateway.actions() == ["cancel"]
    row = await payment_row(ride_id)
    assert (row.action, row.action_attempts) == ("cancel", 1)

    gateway.fail = False
    async with get_sessionmaker()() as session:
        assert await payments.sweep(session) == 0  # too early to retry
        later = datetime.now(UTC) + payments.RETRY_AFTER + timedelta(seconds=1)
        assert await payments.sweep(session, now=later) == 1
    assert gateway.calls[-1][2] == f"ride-{ride_id}-cancel-2"  # a new idempotency key

    async with get_sessionmaker()() as session:
        await session.execute(
            update(Payment)
            .where(Payment.ride_id == ride_id)
            .values(action_attempts=payments.MAX_ATTEMPTS, action_requested_at=None)
        )
        await session.commit()
        assert await payments.sweep(session) == 0  # gave up: manual handling
    assert len(gateway.calls) == 2


# --- state tables ---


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
def test_payment_transitions(current: P, target: P, allowed: bool) -> None:
    assert (target in rides.PAYMENT_TRANSITIONS[current]) is allowed


def test_every_payment_status_has_a_row() -> None:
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
def test_required_action(
    method: str, ride_status: str, payment_status: str, action: str | None
) -> None:
    ride = Ride(payment_method=method, status=ride_status, payment_status=payment_status)
    assert payments.required_action(ride) == action


async def test_start_payment_refuses_without_stripe() -> None:
    async with get_sessionmaker()() as session:
        with pytest.raises(HTTPException) as error:
            await payments.start_payment(session, Ride(id=uuid.uuid4(), price=1000))
    assert error.value.status_code == 422


# --- card hold expiry (the hold lasts days, a reservation can be weeks ahead) ---


async def test_card_reservation_beyond_the_hold_window_is_refused(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    when = datetime.now(UTC) + payments.CARD_HOLD_MAX_AHEAD + timedelta(hours=2)
    body = {"pickup": WIELICZKA, "destination": KRAKOW, "scheduled_at": when.isoformat()}
    quote = await client.post("/quotes", headers=passenger_headers, json=body)
    assert quote.status_code == 201, quote.text
    card = {"quote_id": quote.json()["id"], "payment_method": "card"}
    refused = await client.post("/rides", headers=passenger_headers, json=card)
    assert refused.status_code == 422
    assert "4 dni" in refused.json()["detail"]
    assert gateway.intents == {}  # no hold was placed
    # The quote stays usable with a method that does not expire.
    blik = await client.post(
        "/rides", headers=passenger_headers, json={**card, "payment_method": "blik"}
    )
    assert blik.status_code == 201, blik.text


async def test_card_reservation_within_the_hold_window_is_accepted(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    within = payments.CARD_HOLD_MAX_AHEAD - timedelta(hours=1)
    created = await order(client, passenger_headers, "card", scheduled_in=within)
    assert created["ride"]["status"] == "requested"
    assert len(gateway.intents) == 1


def test_card_horizon_applies_only_to_card_reservations() -> None:
    now = datetime.now(UTC)
    far = now + timedelta(days=10)
    payments.check_card_horizon(PaymentMethod.BLIK, far, now)
    payments.check_card_horizon(PaymentMethod.CASH, far, now)
    payments.check_card_horizon(PaymentMethod.CARD, None, now)  # a ride "now"
    with pytest.raises(HTTPException) as error:
        payments.check_card_horizon(PaymentMethod.CARD, far, now)
    assert error.value.status_code == 422


async def test_cancelled_hold_cancels_an_accepted_ride(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    make_token: TokenFactory,
    gateway: FakePaymentGateway,
    task_queue: FakeQueue,
) -> None:
    ride_id, intent_id, headers = await accepted_card_ride(client, passenger_headers, make_token)
    # Stripe cancels the PaymentIntent on its own (the authorization expired).
    ok = await send(client, intent_event("payment_intent.canceled", intent_id))
    assert ok.status_code == 200
    state = await ride_state(client, passenger_headers, ride_id)
    assert (state["status"], state["payment_status"]) == ("cancelled_by_passenger", "cancelled")
    assert state["cancel_reason"] == payments.PAYMENT_CANCELLED_REASON
    assert gateway.calls == []  # nothing left to cancel in Stripe
    assert "Kurs anulowany" in task_queue.push_titles("passenger-1")
    assert "Kurs anulowany" in task_queue.push_titles("d1")
    assert (await current(client, headers))["active_ride"] is None
    assert (await act(client, headers, ride_id, "depart")).status_code == 409
    async with get_sessionmaker()() as session:
        last = (
            (
                await session.execute(
                    select(RideEvent)
                    .where(RideEvent.ride_id == ride_id)
                    .order_by(RideEvent.id.desc())
                )
            )
            .scalars()
            .first()
        )
    assert last is not None and (last.actor_role, last.to_status) == (
        "system",
        "cancelled_by_passenger",
    )


async def test_cancelled_hold_cancels_a_reservation_on_the_board(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "card", scheduled_in=timedelta(hours=3))
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    await send(client, intent_event("payment_intent.amount_capturable_updated", intent_id))
    assert (await ride_state(client, passenger_headers, ride_id))["status"] == "scheduled"
    await send(client, intent_event("payment_intent.canceled", intent_id))
    state = await ride_state(client, passenger_headers, ride_id)
    assert (state["status"], state["payment_status"]) == ("cancelled_by_passenger", "cancelled")


async def test_cancelled_payment_of_an_unconfirmed_order_ends_it(
    client: AsyncClient, passenger_headers: dict[str, str], gateway: FakePaymentGateway
) -> None:
    created = await order(client, passenger_headers, "card")
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    await send(client, intent_event("payment_intent.canceled", intent_id))
    state = await ride_state(client, passenger_headers, ride_id)
    assert (state["status"], state["payment_status"]) == ("cancelled_by_passenger", "cancelled")


async def test_cancelled_payment_during_the_ride_gives_no_earnings(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    make_token: TokenFactory,
    gateway: FakePaymentGateway,
) -> None:
    ride_id, intent_id, headers = await accepted_card_ride(client, passenger_headers, make_token)
    for action in ("depart", "arrived", "start"):
        assert (await act(client, headers, ride_id, action)).status_code == 200
    await send(client, intent_event("payment_intent.canceled", intent_id))
    state = await ride_state(client, passenger_headers, ride_id)
    # The passenger is not left on the road; the ride is never paid, so never credited.
    assert (state["status"], state["payment_status"]) == ("in_progress", "cancelled")
    assert (await act(client, headers, ride_id, "complete")).status_code == 200
    assert gateway.calls == []  # nothing to capture
    assert await ledger_entries(ride_id) == []


async def test_card_earnings_are_recorded_only_after_capture(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    make_token: TokenFactory,
    gateway: FakePaymentGateway,
) -> None:
    ride_id, intent_id, headers = await accepted_card_ride(client, passenger_headers, make_token)
    done = await drive_to_completion(client, headers, ride_id)
    assert (done["status"], done["payment_status"]) == ("completed", "authorized")
    assert await ledger_entries(ride_id) == []  # held, not taken yet

    await send(client, intent_event("payment_intent.succeeded", intent_id))
    entries = await ledger_entries(ride_id)
    assert len(entries) == 1
    assert (entries[0].gross, entries[0].payment_method) == (done["price"], "card")
    assert entries[0].completed_at == datetime.fromisoformat(done["completed_at"])
    # A repeated confirmation (new event id) changes nothing.
    await send(client, intent_event("payment_intent.succeeded", intent_id))
    assert len(await ledger_entries(ride_id)) == 1


async def test_blik_earnings_are_recorded_at_completion(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    make_token: TokenFactory,
    gateway: FakePaymentGateway,
) -> None:
    await make_driver("d1")
    created = await order(client, passenger_headers, "blik")
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    await send(client, intent_event("payment_intent.succeeded", intent_id))  # charged at order
    headers = driver_headers(make_token, "d1")
    offer = (await current(client, headers))["pending_offer"]
    await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=headers)
    await drive_to_completion(client, headers, ride_id)
    assert len(await ledger_entries(ride_id)) == 1
    async with get_sessionmaker()() as session:
        ride = await rides.get_ride_for_update(session, uuid.UUID(ride_id))
        assert ride is not None
        assert await earnings.record_if_earned(session, ride) is None  # already recorded
        await session.rollback()


async def test_cancelled_hold_withdraws_a_pending_offer(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    make_token: TokenFactory,
    gateway: FakePaymentGateway,
) -> None:
    await make_driver("d1")
    created = await order(client, passenger_headers, "card")
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    await send(client, intent_event("payment_intent.amount_capturable_updated", intent_id))
    headers = driver_headers(make_token, "d1")
    offer = (await current(client, headers))["pending_offer"]
    assert offer is not None
    await send(client, intent_event("payment_intent.canceled", intent_id))
    state = await ride_state(client, passenger_headers, ride_id)
    assert state["status"] == "cancelled_by_passenger"
    assert (await current(client, headers))["pending_offer"] is None
    accepted = await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=headers)
    assert accepted.status_code != 200
