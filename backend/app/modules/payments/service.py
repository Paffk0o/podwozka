"""Online payments (Stripe): a PaymentIntent per ride, webhooks, follow-ups and the sweeper.

Rules (zarys §4.3, backend/AGENTS.md):
- `rides.payment_status` of an online ride changes ONLY in `handle_event` (a verified webhook).
- Card: `capture_method=manual` — authorized at order, captured after `complete`.
  BLIK: no manual capture — charged at order.
- The ride waits in `requested` until the webhook confirms the payment (card: authorized,
  BLIK: paid); only then it goes to dispatch or the reservation board.
- Ride ended without completion (any cancellation, `no_driver`, payment timeout): an unpaid or
  held payment is cancelled (hold released), a BLIK charge is refunded in full. There is no
  late-cancellation fee (cash has none either).
- Backend calls to Stripe (capture / cancel / refund) only record what was asked (`payments
  .action`); the resulting state comes from the webhook. The sweeper retries unconfirmed calls.
- A card hold expires (Stripe: Visa online 4 days 18 h, others 7 days), so a card reservation
  may be at most `CARD_HOLD_MAX_AHEAD` ahead. If the PaymentIntent is cancelled anyway while the
  ride has not started (expired hold, cancelled in the Dashboard), the ride is cancelled by the
  system: it never happens unpaid.
- The driver's earnings for an online ride are recorded only once it is `paid`.
"""

import logging
import uuid
from datetime import UTC, datetime, timedelta
from typing import Any

from fastapi import HTTPException, status
from sqlalchemy import and_, or_, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import get_settings
from app.modules.earnings import service as earnings
from app.modules.notifications.service import notify
from app.modules.payments.gateway import PaymentGatewayError, get_payment_gateway
from app.modules.payments.models import Payment, StripeEvent
from app.modules.rides import service as rides
from app.modules.rides.models import Ride
from app.modules.rides.schemas import PaymentMethod, PaymentStatus, RideStatus, StripePaymentInit

log = logging.getLogger(__name__)
P = PaymentStatus
S = RideStatus

CAPTURE = "capture"
CANCEL = "cancel"
REFUND = "refund"
# An action Stripe has not confirmed by webhook is repeated after this time, at most N times.
RETRY_AFTER = timedelta(minutes=5)
MAX_ATTEMPTS = 5

# Visa's online authorization window is 4 days 18 hours: pickup at most 4 days after the order
# leaves time for the ride itself and the capture.
CARD_HOLD_MAX_AHEAD = timedelta(days=4)
PAYMENT_CANCELLED_REASON = "Płatność kartą została anulowana"
ENDED_WITHOUT_RIDE = frozenset({S.CANCELLED_BY_PASSENGER, S.CANCELLED_BY_DRIVER, S.NO_DRIVER})
UNPAID = frozenset({P.PENDING, P.FAILED, P.AUTHORIZED})

INTENT_EVENTS = {
    "payment_intent.amount_capturable_updated": P.AUTHORIZED,
    "payment_intent.succeeded": P.PAID,
    "payment_intent.payment_failed": P.FAILED,
    "payment_intent.canceled": P.CANCELLED,
}
# refund.* rather than charge.refunded: `charge.refunded` fires when a refund is created, also
# while it is still pending; `refund.updated` tells when it actually succeeded or failed.
REFUND_EVENTS = frozenset({"refund.created", "refund.updated", "refund.failed"})
HANDLED_EVENTS = frozenset(INTENT_EVENTS) | REFUND_EVENTS


def online_payments_available() -> bool:
    return get_settings().online_payments_enabled and get_payment_gateway() is not None


def check_card_horizon(method: PaymentMethod, scheduled_at: datetime | None, now: datetime) -> None:
    """Before the quote is used: a card hold would expire before a far-off pickup."""
    if method != PaymentMethod.CARD or scheduled_at is None:
        return
    if scheduled_at > now + CARD_HOLD_MAX_AHEAD:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            "Kartą można zarezerwować kurs najwyżej 4 dni do przodu — wybierz BLIK lub gotówkę",
        )


def available_methods() -> list[PaymentMethod]:
    if online_payments_available():
        return [PaymentMethod.CARD, PaymentMethod.BLIK, PaymentMethod.CASH]
    return [PaymentMethod.CASH]


async def start_payment(session: AsyncSession, ride: Ride) -> StripePaymentInit:
    """Inside the order transaction: create the PaymentIntent; on a Stripe error roll back
    the order (the quote stays usable) and answer 502."""
    gateway = get_payment_gateway()
    publishable_key = get_settings().stripe_publishable_key
    if gateway is None or not publishable_key:  # the caller checks; defensive
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Płatności online niedostępne")
    try:
        intent = await gateway.create_intent(
            ride_id=ride.id,
            amount=ride.price,
            currency=ride.currency.lower(),
            method=PaymentMethod(ride.payment_method),
            idempotency_key=f"ride-{ride.id}-intent",
        )
    except PaymentGatewayError:
        log.exception("ride %s: PaymentIntent not created", ride.id)
        await session.rollback()
        raise HTTPException(
            status.HTTP_502_BAD_GATEWAY,
            "Nie udało się przygotować płatności — spróbuj ponownie albo wybierz gotówkę",
        ) from None
    session.add(
        Payment(
            id=uuid.uuid4(),
            ride_id=ride.id,
            provider="stripe",
            provider_intent_id=intent.id,
            method=ride.payment_method,
            amount=ride.price,
            currency=ride.currency,
            action_attempts=0,
        )
    )
    return StripePaymentInit(
        payment_intent_id=intent.id,
        client_secret=intent.client_secret,
        customer_id=None,
        ephemeral_key_secret=None,
        publishable_key=publishable_key,
    )


def required_action(ride: Ride) -> str | None:
    """What Stripe still has to do for the ride's current state."""
    ride_status, payment_status = RideStatus(ride.status), PaymentStatus(ride.payment_status)
    if ride.payment_method == PaymentMethod.CASH:
        return None
    if ride_status == S.COMPLETED and payment_status == P.AUTHORIZED:
        return CAPTURE
    if ride_status in ENDED_WITHOUT_RIDE:
        if payment_status in UNPAID:
            return CANCEL
        if payment_status == P.PAID:
            return REFUND
    return None


async def _payment_for_update(session: AsyncSession, ride_id: uuid.UUID) -> Payment | None:
    result = await session.execute(
        select(Payment)
        .where(Payment.ride_id == ride_id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    return result.scalar_one_or_none()


async def reconcile(
    session: AsyncSession, ride_id: uuid.UUID, now: datetime | None = None
) -> str | None:
    """Ask Stripe for what the ride's state requires (capture / cancel / refund).
    Returns the action requested now, None if nothing was due."""
    now = now or datetime.now(UTC)
    ride = await rides.get_ride_for_update(session, ride_id)  # lock order: ride, then payment
    payment = await _payment_for_update(session, ride_id) if ride is not None else None
    if ride is None or payment is None:
        await session.rollback()
        return None
    action = required_action(ride)
    if action is None:
        if payment.action is not None:
            payment.action = None  # done (confirmed by the webhook)
            payment.action_attempts = 0
        await session.commit()
        return None
    if payment.action != action:
        payment.action_attempts = 0
    elif payment.action_requested_at and now - payment.action_requested_at < RETRY_AFTER:
        await session.rollback()
        return None  # asked recently, waiting for the webhook
    gateway = get_payment_gateway()
    if payment.action_attempts >= MAX_ATTEMPTS or gateway is None:
        log.error("ride %s: Stripe %s needs manual handling", ride.id, action)
        await session.rollback()
        return None
    attempt = payment.action_attempts + 1
    key = f"ride-{ride.id}-{action}-{attempt}"
    try:
        if action == CAPTURE:
            await gateway.capture(payment.provider_intent_id, key)
        elif action == CANCEL:
            await gateway.cancel(payment.provider_intent_id, key)
        else:
            await gateway.refund(payment.provider_intent_id, key)
    except PaymentGatewayError as exc:
        log.warning("ride %s: Stripe %s attempt %s failed: %s", ride.id, action, attempt, exc)
    payment.action = action
    payment.action_attempts = attempt
    payment.action_requested_at = now
    await session.commit()
    return action


async def reconcile_safely(session: AsyncSession, ride_id: uuid.UUID) -> None:
    try:
        await reconcile(session, ride_id)
    except Exception:
        log.exception("ride %s: payment follow-up failed; the sweeper will retry", ride_id)
        await session.rollback()


async def _cancel_unpaid_ride(session: AsyncSession, ride: Ride) -> list[str]:
    """The PaymentIntent was cancelled (expired hold, Dashboard) while the ride is still
    active: the ride must not happen unpaid. Returns drivers whose offer lock to release."""
    from app.modules.dispatch.service import cancel_pending_offers  # avoid an import cycle

    ride_status = RideStatus(ride.status)
    if ride_status in rides.FINAL_STATUSES:
        return []
    if not rides.can_transition(ride_status, S.CANCELLED_BY_PASSENGER):
        # Already under way: the passenger is not left on the road; needs manual handling
        # (no earnings are recorded, the ride is never `paid`).
        log.error("ride %s: payment cancelled during the ride — needs manual handling", ride.id)
        return []
    if ride_status == S.SCHEDULED:
        rides.board_updated(session, ride.region_id)
    ride.cancel_reason = PAYMENT_CANCELLED_REASON
    rides.transition(
        session, ride, S.CANCELLED_BY_PASSENGER, rides.SYSTEM, note=PAYMENT_CANCELLED_REASON
    )
    offered = await cancel_pending_offers(session, ride)
    data = {"type": "ride.status", "ride_id": str(ride.id)}
    notify(
        session,
        ride.passenger_id,
        "Kurs anulowany",
        "Płatność kartą została anulowana — zamów kurs ponownie",
        data,
    )
    if ride.driver_id:
        notify(session, ride.driver_id, "Kurs anulowany", "Płatność pasażera anulowana", data)
    return offered


async def handle_event(session: AsyncSession, event: dict[str, Any]) -> bool:
    """Apply a verified Stripe event. True = processed now; False = unknown type, not our
    PaymentIntent or already processed (repeated delivery)."""
    from app.modules.dispatch import presence
    from app.modules.dispatch.service import start_dispatch  # avoid an import cycle

    event_type = event.get("type", "")
    if event_type not in HANDLED_EVENTS:
        return False
    obj = (event.get("data") or {}).get("object")
    if not isinstance(obj, dict):
        return False
    intent_id = obj.get("id") if event_type in INTENT_EVENTS else obj.get("payment_intent")
    if not isinstance(intent_id, str) or not intent_id:
        return False
    payment = (
        await session.execute(select(Payment).where(Payment.provider_intent_id == intent_id))
    ).scalar_one_or_none()
    if payment is None:
        await session.rollback()
        return False
    # Idempotency: a concurrent delivery of the same event waits here for this transaction and
    # then inserts nothing.
    inserted = await session.execute(
        insert(StripeEvent)
        .values(id=event["id"], type=event_type)
        .on_conflict_do_nothing()
        .returning(StripeEvent.id)
    )
    if inserted.first() is None:
        await session.rollback()
        return False
    # The payment row references the ride (FK), so the ride exists.
    ride = (
        await session.execute(
            select(Ride)
            .where(Ride.id == payment.ride_id)
            .with_for_update()
            .execution_options(populate_existing=True)
        )
    ).scalar_one()

    target: PaymentStatus | None = INTENT_EVENTS.get(event_type)
    if event_type in REFUND_EVENTS:
        refund_status = obj.get("status")
        if refund_status == "succeeded":
            target = P.REFUNDED
        elif refund_status in ("failed", "canceled"):
            log.error(
                "ride %s: refund %s %s — needs manual handling",
                ride.id,
                obj.get("id"),
                refund_status,
            )
    dispatch = False
    offered: list[str] = []
    if target is not None and rides.change_payment_status(session, ride, target):
        if target in (P.AUTHORIZED, P.PAID):
            dispatch = rides.release_after_payment(session, ride)
        if target == P.PAID:
            await earnings.record_if_earned(session, ride)  # card: captured after completion
        elif target == P.CANCELLED:
            offered = await _cancel_unpaid_ride(session, ride)
        # E.g. authorized after the ride was cancelled -> cancel; captured -> clear the action.
        rides.queue_payment_followup(session, ride.id)
    ride_id = ride.id
    await rides.commit(session)
    for driver_id in offered:
        await presence.release_offer_lock(driver_id)
    if dispatch:
        await start_dispatch(session, ride_id)
    return True


async def sweep(session: AsyncSession, now: datetime | None = None) -> int:
    """Celery beat: cancel rides whose payment was not confirmed in time, and retry Stripe
    actions without a confirming webhook. Returns the number of rides handled."""
    now = now or datetime.now(UTC)
    timeout = timedelta(seconds=get_settings().payment_timeout_s)
    stale = (
        (
            await session.execute(
                select(Ride.id).where(
                    Ride.status == S.REQUESTED,
                    Ride.payment_method != PaymentMethod.CASH,
                    Ride.payment_status.in_((P.PENDING, P.FAILED)),
                    Ride.requested_at < now - timeout,
                )
            )
        )
        .scalars()
        .all()
    )
    await session.rollback()
    handled = 0
    for ride_id in stale:
        ride = await rides.get_ride_for_update(session, ride_id)
        if ride is None or ride.status != S.REQUESTED:
            await session.rollback()
            continue
        reason = "Płatność nie została potwierdzona"
        ride.cancel_reason = reason
        rides.transition(session, ride, S.CANCELLED_BY_PASSENGER, rides.SYSTEM, note=reason)
        rides.queue_push(
            session,
            ride.passenger_id,
            "Kurs anulowany",
            "Płatność nie została potwierdzona — zamów kurs ponownie",
            {"type": "ride.status", "ride_id": str(ride_id)},
        )
        await rides.commit(session)  # -> reconcile: cancel the PaymentIntent
        handled += 1

    due = (
        (
            await session.execute(
                select(Payment.ride_id)
                .join(Ride, Ride.id == Payment.ride_id)
                .where(
                    or_(
                        and_(Ride.status == S.COMPLETED, Ride.payment_status == P.AUTHORIZED),
                        and_(
                            Ride.status.in_(ENDED_WITHOUT_RIDE),
                            Ride.payment_status.in_((*UNPAID, P.PAID)),
                        ),
                    ),
                    or_(
                        Payment.action_requested_at.is_(None),
                        Payment.action_requested_at < now - RETRY_AFTER,
                    ),
                )
            )
        )
        .scalars()
        .all()
    )
    await session.rollback()
    for ride_id in due:
        if await reconcile(session, ride_id, now) is not None:
            handled += 1
    if handled:
        log.info("payments sweep: %s rides handled", handled)
    return handled
