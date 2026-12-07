"""Rides: the state machine and passenger operations.

Every status change goes through `transition()` — it checks the table of allowed transitions,
sets timestamps, writes a `ride_events` row and queues a live notification that is published
after the transaction commits (`commit()`).
"""

import logging
import uuid
from collections.abc import Collection, Sequence
from dataclasses import dataclass
from datetime import UTC, datetime
from enum import StrEnum
from typing import Any, Literal

from fastapi import HTTPException, status
from sqlalchemy import Select, func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.common.geo import point_wkt, wkb_point_latlng
from app.common.schemas import GeoPoint, Place
from app.core import events
from app.core.config import get_settings
from app.core.security import Principal
from app.modules.pricing.models import QuoteRecord
from app.modules.pricing.routing import haversine_m
from app.modules.rides.models import Rating, RideEvent
from app.modules.rides.models import Ride as RideRow
from app.modules.rides.schemas import (
    PaymentMethod,
    PaymentStatus,
    RatingCreate,
    Ride,
    RideCreate,
    RideCreated,
    RidePage,
    RidePassengerInfo,
    RideStatus,
    StripePaymentInit,
)
from app.modules.users import service as users_service
from app.modules.users.models import User

S = RideStatus
log = logging.getLogger(__name__)

ALLOWED_TRANSITIONS: dict[RideStatus, frozenset[RideStatus]] = {
    S.REQUESTED: frozenset({S.DISPATCHING, S.SCHEDULED, S.CANCELLED_BY_PASSENGER}),
    # A reservation is either claimed from the board (-> accepted) or, at T-30 min with
    # nobody assigned, dispatched like a ride "now".
    S.SCHEDULED: frozenset({S.DISPATCHING, S.ACCEPTED, S.CANCELLED_BY_PASSENGER}),
    S.DISPATCHING: frozenset({S.ACCEPTED, S.NO_DRIVER, S.CANCELLED_BY_PASSENGER}),
    # accepted -> scheduled: the driver gives a claimed reservation back to the board.
    S.ACCEPTED: frozenset(
        {S.DRIVER_ARRIVING, S.SCHEDULED, S.CANCELLED_BY_PASSENGER, S.CANCELLED_BY_DRIVER}
    ),
    S.DRIVER_ARRIVING: frozenset({S.ARRIVED, S.CANCELLED_BY_PASSENGER, S.CANCELLED_BY_DRIVER}),
    S.ARRIVED: frozenset({S.IN_PROGRESS, S.CANCELLED_BY_PASSENGER, S.CANCELLED_BY_DRIVER}),
    S.IN_PROGRESS: frozenset({S.COMPLETED}),
    S.COMPLETED: frozenset(),
    S.CANCELLED_BY_PASSENGER: frozenset(),
    S.CANCELLED_BY_DRIVER: frozenset(),
    S.NO_DRIVER: frozenset(),
}

FINAL_STATUSES = frozenset(s for s, targets in ALLOWED_TRANSITIONS.items() if not targets)
ACTIVE_STATUSES = frozenset(RideStatus) - FINAL_STATUSES
# The passenger's phone (personal data) goes only to the assigned driver while the ride is
# under way; never to the reservation board, offers, history or cancelled rides.
PASSENGER_PHONE_VISIBLE = frozenset({S.ACCEPTED, S.DRIVER_ARRIVING, S.ARRIVED, S.IN_PROGRESS})

# passenger: no passenger block; driver: the assigned driver's own ride; driver_preview: a ride
# shown to a driver who is not (yet) assigned (board, offer); admin: everything.
RideView = Literal["passenger", "driver", "driver_preview", "admin"]

PASSENGER_CANCELLABLE = frozenset(
    s for s, targets in ALLOWED_TRANSITIONS.items() if S.CANCELLED_BY_PASSENGER in targets
)
# Rides "now" that block ordering another one.
ONGOING_STATUSES = frozenset(
    {S.REQUESTED, S.DISPATCHING, S.ACCEPTED, S.DRIVER_ARRIVING, S.ARRIVED, S.IN_PROGRESS}
)

_TIMESTAMPS = {
    S.ACCEPTED: "accepted_at",
    S.IN_PROGRESS: "started_at",
    S.COMPLETED: "completed_at",
    S.CANCELLED_BY_PASSENGER: "cancelled_at",
    S.CANCELLED_BY_DRIVER: "cancelled_at",
}

_OUTBOX = "ride_outbox"
_PUSH_OUTBOX = "push_outbox"
_PAYMENT_FOLLOWUPS = "payment_followups"

P = PaymentStatus
# Online payment states move only on Stripe webhooks; cash only on the driver's confirmation.
PAYMENT_TRANSITIONS: dict[PaymentStatus, frozenset[PaymentStatus]] = {
    P.PENDING: frozenset({P.AUTHORIZED, P.PAID, P.FAILED, P.CANCELLED}),
    # A failed attempt can be retried in PaymentSheet with the same PaymentIntent.
    P.FAILED: frozenset({P.AUTHORIZED, P.PAID, P.CANCELLED}),
    P.AUTHORIZED: frozenset({P.PAID, P.CANCELLED}),
    P.PAID: frozenset({P.REFUNDED}),
    P.REFUNDED: frozenset(),
    P.CANCELLED: frozenset(),
    P.CASH_DUE: frozenset({P.CASH_COLLECTED}),
    P.CASH_COLLECTED: frozenset(),
}


class ActorRole(StrEnum):
    PASSENGER = "passenger"
    DRIVER = "driver"
    ADMIN = "admin"
    SYSTEM = "system"


@dataclass(frozen=True, slots=True)
class Actor:
    id: str | None
    role: ActorRole


SYSTEM = Actor(id=None, role=ActorRole.SYSTEM)


class InvalidTransitionError(HTTPException):
    def __init__(self, current: str, target: str) -> None:
        super().__init__(
            status.HTTP_409_CONFLICT, f"Niedozwolona zmiana statusu kursu: {current} -> {target}"
        )


def can_transition(current: RideStatus, target: RideStatus) -> bool:
    return target in ALLOWED_TRANSITIONS[current]


def queue_message(session: AsyncSession, channel: str, message: dict[str, Any]) -> None:
    """Queue a live notification; sent by `commit()` only if the transaction succeeds."""
    session.info.setdefault(_OUTBOX, []).append((channel, message))


def transition(
    session: AsyncSession,
    ride: RideRow,
    target: RideStatus,
    actor: Actor,
    note: str | None = None,
    at: datetime | None = None,
) -> None:
    """The ONLY way to change a ride's status."""
    current = RideStatus(ride.status)
    if not can_transition(current, target):
        raise InvalidTransitionError(current, target)
    at = at or datetime.now(UTC)
    ride.status = target
    if field := _TIMESTAMPS.get(target):
        setattr(ride, field, at)
    session.add(
        RideEvent(
            ride_id=ride.id,
            from_status=current,
            to_status=target,
            actor_id=actor.id,
            actor_role=actor.role,
            note=note,
            at=at,
        )
    )
    message = {"type": "ride.status", "ride_id": str(ride.id), "status": target, "at": at}
    queue_message(session, events.ride_channel(ride.id), message)
    # Drivers learn about cancellations even if they are not subscribed to the ride.
    if ride.driver_id and actor.id != ride.driver_id and target in FINAL_STATUSES:
        queue_message(session, events.user_channel(ride.driver_id), message)
    if ride.payment_method != PaymentMethod.CASH and target in FINAL_STATUSES:
        # Capture / cancel / refund in Stripe after the commit (payments.reconcile).
        queue_payment_followup(session, ride.id)


def queue_payment_followup(session: AsyncSession, ride_id: uuid.UUID) -> None:
    followups = session.info.setdefault(_PAYMENT_FOLLOWUPS, [])
    if ride_id not in followups:
        followups.append(ride_id)


def change_payment_status(session: AsyncSession, ride: RideRow, target: PaymentStatus) -> bool:
    """The ONLY way to change `payment_status`; notifies `ride.payment`. False = not allowed
    (e.g. a late webhook after a newer state) or no change."""
    current = PaymentStatus(ride.payment_status)
    if target not in PAYMENT_TRANSITIONS[current]:
        if current != target:
            log.warning("ride %s: payment %s -> %s ignored", ride.id, current, target)
        return False
    ride.payment_status = target
    queue_message(
        session,
        events.ride_channel(ride.id),
        {"type": "ride.payment", "ride_id": str(ride.id), "payment_status": target},
    )
    return True


def release_after_payment(session: AsyncSession, ride: RideRow) -> bool:
    """Payment confirmed for a ride waiting in `requested`: to the board (reservation) or to
    dispatch. True = the caller starts dispatch after the commit."""
    if ride.status != S.REQUESTED:
        return False
    if ride.scheduled_at is not None:
        transition(session, ride, S.SCHEDULED, SYSTEM, note="Płatność potwierdzona")
        board_updated(session, ride.region_id)
        return False
    transition(session, ride, S.DISPATCHING, SYSTEM, note="Płatność potwierdzona")
    return True


def board_updated(session: AsyncSession, region_id: uuid.UUID) -> None:
    """Tell the region's drivers to refresh the reservation board."""
    queue_message(
        session,
        events.board_channel(region_id),
        {"type": "board.updated", "region_id": str(region_id)},
    )


def queue_push(
    session: AsyncSession, user_id: str, title: str, body: str, data: dict[str, str]
) -> None:
    """Queue a push notification; handed to the worker by `commit()` after a successful commit."""
    session.info.setdefault(_PUSH_OUTBOX, []).append((user_id, title, body, data))


async def commit(session: AsyncSession) -> None:
    """Commit, then publish the queued live messages, hand pushes to the worker and run the
    Stripe follow-ups (capture / cancel / refund) of rides that reached a final status."""
    from app.modules.dispatch.queue import get_task_queue  # no import cycle at module load
    from app.modules.payments import service as payments

    await session.commit()
    for channel, message in session.info.pop(_OUTBOX, []):
        await events.publish(channel, message)
    for user_id, title, body, data in session.info.pop(_PUSH_OUTBOX, []):
        try:
            await get_task_queue().send_push(user_id, title, body, data)
        except Exception:  # a broker outage must not fail the request
            log.exception("could not queue push for %s", user_id)
    for ride_id in session.info.pop(_PAYMENT_FOLLOWUPS, []):
        # Never fails the request: the payments sweeper retries what did not go through.
        await payments.reconcile_safely(session, ride_id)


async def get_ride(session: AsyncSession, ride_id: uuid.UUID) -> RideRow | None:
    return await session.get(RideRow, ride_id)


async def get_ride_for_update(session: AsyncSession, ride_id: uuid.UUID) -> RideRow | None:
    """Row-locked read; concurrent writers on the same ride wait for this transaction."""
    result = await session.execute(
        select(RideRow)
        .where(RideRow.id == ride_id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    return result.scalar_one_or_none()


def _not_found() -> HTTPException:
    return HTTPException(status.HTTP_404_NOT_FOUND, "Ride not found")


# --- Passenger operations ---


async def create_ride(
    session: AsyncSession, principal: Principal, data: RideCreate
) -> tuple[RideRow, StripePaymentInit | None]:
    """Cash: straight to dispatch / the board. Card, BLIK: a PaymentIntent is created and the
    ride waits in `requested` until the Stripe webhook confirms the payment."""
    from app.modules.payments import service as payments  # avoid an import cycle

    online = data.payment_method != PaymentMethod.CASH
    if online and not payments.online_payments_available():
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            "Płatności online (karta, BLIK) są niedostępne — wybierz gotówkę",
        )
    user = await users_service.ensure_user(session, principal)
    if get_settings().require_verified_phone and not user.phone_verified:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, "Numer telefonu niezweryfikowany"
        )

    quote = (
        await session.execute(
            select(QuoteRecord).where(QuoteRecord.id == data.quote_id).with_for_update()
        )
    ).scalar_one_or_none()
    if quote is None or quote.passenger_id != principal.sub:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Quote not found")
    now = datetime.now(UTC)
    if quote.used_at is not None:
        raise HTTPException(status.HTTP_409_CONFLICT, "Wycena została już wykorzystana")
    if quote.expires_at <= now:
        raise HTTPException(status.HTTP_409_CONFLICT, "Wycena wygasła — poproś o nową")
    if quote.scheduled_at is None:
        # Two parallel orders "now" (different quotes) must not both pass the check below:
        # serialise them per passenger until this transaction ends.
        await _lock_passenger_orders(session, principal.sub)
        if await _has_ongoing_ride(session, principal.sub):
            raise HTTPException(status.HTTP_409_CONFLICT, "Masz już aktywny kurs")
    payments.check_card_horizon(data.payment_method, quote.scheduled_at, now)

    quote.used_at = now
    ride = RideRow(
        id=uuid.uuid4(),
        passenger_id=principal.sub,
        region_id=quote.region_id,
        quote_id=quote.id,
        tariff_id=quote.tariff_id,
        status=S.REQUESTED,
        pickup_location=point_wkt(quote.pickup_lat, quote.pickup_lng),
        pickup_address=quote.pickup_address,
        pickup_place_id=quote.pickup_place_id,
        destination_location=point_wkt(quote.destination_lat, quote.destination_lng),
        destination_address=quote.destination_address,
        destination_place_id=quote.destination_place_id,
        scheduled_at=quote.scheduled_at,
        requested_at=now,
        price=quote.price,
        currency="PLN",
        payment_method=data.payment_method,
        payment_status=PaymentStatus.PENDING if online else PaymentStatus.CASH_DUE,
        distance_m=quote.distance_m,
        duration_s=quote.duration_s,
        route_polyline=quote.route_polyline,
        passenger_note=data.passenger_note,
    )
    session.add(ride)
    session.add(
        RideEvent(
            ride_id=ride.id,
            from_status=None,
            to_status=S.REQUESTED,
            actor_id=principal.sub,
            actor_role=ActorRole.PASSENGER,
            at=now,
        )
    )
    await session.flush()
    payment: StripePaymentInit | None = None
    if online:
        payment = await payments.start_payment(session, ride)  # rolls back on Stripe errors
    else:
        passenger = Actor(principal.sub, ActorRole.PASSENGER)
        if ride.scheduled_at is not None:
            transition(session, ride, S.SCHEDULED, passenger, at=now)
            board_updated(session, ride.region_id)
        else:
            transition(session, ride, S.DISPATCHING, passenger, at=now)
    await commit(session)
    return ride, payment


async def _lock_passenger_orders(session: AsyncSession, passenger_id: str) -> None:
    """Transaction-scoped advisory lock per passenger (released on commit / rollback)."""
    key = func.hashtextextended(f"rides.create:{passenger_id}", 0)
    await session.execute(select(func.pg_advisory_xact_lock(key)))


async def _has_ongoing_ride(session: AsyncSession, passenger_id: str) -> bool:
    result = await session.execute(
        select(RideRow.id)
        .where(
            RideRow.passenger_id == passenger_id,
            RideRow.scheduled_at.is_(None),
            RideRow.status.in_(ONGOING_STATUSES),
        )
        .limit(1)
    )
    return result.first() is not None


async def get_passenger_ride(
    session: AsyncSession, principal: Principal, ride_id: uuid.UUID, for_update: bool = False
) -> RideRow:
    ride = await (get_ride_for_update if for_update else get_ride)(session, ride_id)
    # 404, not 403: do not reveal that someone else's ride exists.
    if ride is None or ride.passenger_id != principal.sub:
        raise _not_found()
    return ride


def filter_active(query: Select[Any], active: bool | None) -> Select[Any]:
    if active is True:
        return query.where(RideRow.status.in_(ACTIVE_STATUSES))
    if active is False:
        return query.where(RideRow.status.in_(FINAL_STATUSES))
    return query


async def page_rides(
    session: AsyncSession,
    query: Select[Any],
    limit: int,
    offset: int,
    view: RideView,
) -> RidePage:
    total = (
        await session.execute(select(func.count()).select_from(query.order_by(None).subquery()))
    ).scalar_one()
    rows = (
        await session.execute(
            query.order_by(RideRow.requested_at.desc(), RideRow.id).limit(limit).offset(offset)
        )
    ).scalars()
    items = await to_schemas(session, list(rows), view)
    return RidePage(items=items, total=total, limit=limit, offset=offset)


async def list_all_rides(
    session: AsyncSession,
    region_id: uuid.UUID | None,
    ride_status: RideStatus | None,
    date_from: datetime | None,
    date_to: datetime | None,
    limit: int,
    offset: int,
) -> RidePage:
    """Admin view: filters by region, status and order time (`requested_at`, [from, to))."""
    for value in (date_from, date_to):
        if value is not None and value.tzinfo is None:
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_CONTENT, "Daty muszą zawierać strefę czasową"
            )
    if date_from and date_to and date_to < date_from:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "date_to przed date_from")
    query = select(RideRow)
    if region_id is not None:
        query = query.where(RideRow.region_id == region_id)
    if ride_status is not None:
        query = query.where(RideRow.status == ride_status)
    if date_from is not None:
        query = query.where(RideRow.requested_at >= date_from)
    if date_to is not None:
        query = query.where(RideRow.requested_at < date_to)
    return await page_rides(session, query, limit, offset, view="admin")


async def list_passenger_rides(
    session: AsyncSession, principal: Principal, active: bool | None, limit: int, offset: int
) -> RidePage:
    query = filter_active(select(RideRow).where(RideRow.passenger_id == principal.sub), active)
    return await page_rides(session, query, limit, offset, view="passenger")


async def cancel_by_passenger(
    session: AsyncSession, principal: Principal, ride_id: uuid.UUID, reason: str | None
) -> RideRow:
    from app.modules.dispatch import presence
    from app.modules.dispatch.service import cancel_pending_offers  # avoid an import cycle

    ride = await get_passenger_ride(session, principal, ride_id, for_update=True)
    ride.cancel_reason = reason
    if ride.status == S.SCHEDULED:
        board_updated(session, ride.region_id)
    transition(session, ride, S.CANCELLED_BY_PASSENGER, Actor(principal.sub, ActorRole.PASSENGER))
    offered = await cancel_pending_offers(session, ride)
    await commit(session)
    for driver_id in offered:
        await presence.release_offer_lock(driver_id)
    return ride


# --- Ratings ---


async def rate(
    session: AsyncSession,
    ride: RideRow,
    from_user: str,
    from_role: ActorRole,
    data: RatingCreate,
) -> None:
    if ride.status != S.COMPLETED:
        raise HTTPException(status.HTTP_409_CONFLICT, "Można ocenić tylko zakończony kurs")
    to_user = ride.driver_id if from_role == ActorRole.PASSENGER else ride.passenger_id
    if to_user is None:  # pragma: no cover - a completed ride always has a driver
        raise HTTPException(status.HTTP_409_CONFLICT, "Kurs nie ma kierowcy")
    exists = await session.execute(
        select(Rating.id).where(Rating.ride_id == ride.id, Rating.from_role == from_role)
    )
    if exists.first() is not None:
        raise HTTPException(status.HTTP_409_CONFLICT, "Kurs został już oceniony")
    session.add(
        Rating(
            ride_id=ride.id,
            from_user_id=from_user,
            to_user_id=to_user,
            from_role=from_role,
            stars=data.stars,
            comment=data.comment,
        )
    )
    try:
        await session.commit()
    except IntegrityError:  # a parallel request rated the ride first (uq_ratings_ride_from_role)
        await session.rollback()
        raise HTTPException(status.HTTP_409_CONFLICT, "Kurs został już oceniony") from None


async def average_ratings(
    session: AsyncSession, user_ids: Collection[str], as_role: ActorRole
) -> dict[str, float]:
    """Average stars each user received in a role (as driver: rated by passengers, and vice
    versa), in one query; users never rated are left out."""
    if not user_ids:
        return {}
    from_role = ActorRole.PASSENGER if as_role == ActorRole.DRIVER else ActorRole.DRIVER
    rows = await session.execute(
        select(Rating.to_user_id, func.avg(Rating.stars))
        .where(Rating.to_user_id.in_(set(user_ids)), Rating.from_role == from_role)
        .group_by(Rating.to_user_id)
    )
    return {user_id: round(float(value), 2) for user_id, value in rows}


# --- Serialisation ---


def _place(location: Any, address: str, place_id: str | None) -> Place:
    lat, lng = wkb_point_latlng(location)
    return Place(location=GeoPoint(lat=lat, lng=lng), address=address, place_id=place_id)


def pickup_point(ride: RideRow) -> GeoPoint:
    lat, lng = wkb_point_latlng(ride.pickup_location)
    return GeoPoint(lat=lat, lng=lng)


def destination_point(ride: RideRow) -> GeoPoint:
    lat, lng = wkb_point_latlng(ride.destination_location)
    return GeoPoint(lat=lat, lng=lng)


def distance_m(a: GeoPoint, b: GeoPoint) -> float:
    return haversine_m(a, b)


def passenger_phone_visible(ride: RideRow, view: RideView) -> bool:
    if view == "admin":
        return True
    return (
        view == "driver"
        and ride.driver_id is not None
        and RideStatus(ride.status) in PASSENGER_PHONE_VISIBLE
    )


def _passenger_info(
    ride: RideRow, view: RideView, user: User | None, rating: float | None
) -> RidePassengerInfo:
    return RidePassengerInfo(
        id=ride.passenger_id,
        full_name=(user.full_name if user else None) or "Pasażer",
        phone=user.phone if user is not None and passenger_phone_visible(ride, view) else None,
        rating_avg=rating,
    )


async def to_schema(session: AsyncSession, ride: RideRow, view: RideView) -> Ride:
    """`view`: see `RideView`. The passenger's phone only per `passenger_phone_visible`."""
    return (await to_schemas(session, [ride], view))[0]


async def to_schemas(session: AsyncSession, rides: Sequence[RideRow], view: RideView) -> list[Ride]:
    """Many rides in a fixed number of queries: drivers, passengers and ratings are loaded
    for the whole list at once (no per-ride lookups)."""
    from app.modules.drivers import service as drivers_service  # avoid an import cycle

    drivers = await drivers_service.ride_driver_infos(
        session, {ride.driver_id for ride in rides if ride.driver_id is not None}
    )
    passengers: dict[str, User] = {}
    passenger_ratings: dict[str, float] = {}
    if view != "passenger" and rides:
        passenger_ids = {ride.passenger_id for ride in rides}
        passengers = await users_service.users_by_id(session, passenger_ids)
        passenger_ratings = await average_ratings(session, passenger_ids, ActorRole.PASSENGER)
    return [
        Ride(
            id=ride.id,
            status=RideStatus(ride.status),
            region_id=ride.region_id,
            pickup=_place(ride.pickup_location, ride.pickup_address, ride.pickup_place_id),
            destination=_place(
                ride.destination_location, ride.destination_address, ride.destination_place_id
            ),
            scheduled_at=ride.scheduled_at,
            requested_at=ride.requested_at,
            accepted_at=ride.accepted_at,
            started_at=ride.started_at,
            completed_at=ride.completed_at,
            cancelled_at=ride.cancelled_at,
            cancel_reason=ride.cancel_reason,
            price=ride.price,
            currency=ride.currency,
            payment_method=PaymentMethod(ride.payment_method),
            payment_status=PaymentStatus(ride.payment_status),
            distance_m=ride.distance_m,
            duration_s=ride.duration_s,
            route_polyline=ride.route_polyline,
            passenger_note=ride.passenger_note,
            driver=drivers.get(ride.driver_id) if ride.driver_id is not None else None,
            passenger=(
                None
                if view == "passenger"
                else _passenger_info(
                    ride,
                    view,
                    passengers.get(ride.passenger_id),
                    passenger_ratings.get(ride.passenger_id),
                )
            ),
        )
        for ride in rides
    ]


async def created_response(
    session: AsyncSession, ride: RideRow, payment: StripePaymentInit | None
) -> RideCreated:
    return RideCreated(ride=await to_schema(session, ride, "passenger"), payment=payment)
