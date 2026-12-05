"""Driver-side operations on an assigned ride. Status changes go through service.transition()."""

import uuid
from datetime import UTC, datetime, timedelta

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.modules.drivers.schemas import DriverRideAction
from app.modules.earnings import service as earnings
from app.modules.notifications.service import notify
from app.modules.rides import service
from app.modules.rides.models import Ride
from app.modules.rides.schemas import (
    PaymentMethod,
    PaymentStatus,
    RatingCreate,
    RidePage,
    RideStatus,
)

S = RideStatus

ACTION_TARGETS = {
    DriverRideAction.DEPART: S.DRIVER_ARRIVING,
    DriverRideAction.ARRIVED: S.ARRIVED,
    DriverRideAction.START: S.IN_PROGRESS,
    DriverRideAction.COMPLETE: S.COMPLETED,
}
# A claimed reservation given back at least this long before pickup returns to the board.
RETURN_TO_BOARD_BEFORE = timedelta(minutes=30)


async def get_driver_ride(
    session: AsyncSession, driver_id: str, ride_id: uuid.UUID, for_update: bool = True
) -> Ride:
    ride = await (service.get_ride_for_update if for_update else service.get_ride)(session, ride_id)
    if ride is None or ride.driver_id != driver_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Ride not found")
    return ride


async def perform_action(
    session: AsyncSession, driver_id: str, ride_id: uuid.UUID, action: DriverRideAction
) -> Ride:
    ride = await get_driver_ride(session, driver_id, ride_id)
    actor = service.Actor(driver_id, service.ActorRole.DRIVER)
    service.transition(session, ride, ACTION_TARGETS[action], actor)
    if action == DriverRideAction.COMPLETE:
        # Cash and BLIK (charged at order) now; card after the capture webhook (`paid`).
        await earnings.record_if_earned(session, ride)
    if action == DriverRideAction.ARRIVED:
        notify(
            session,
            ride.passenger_id,
            "Kierowca na miejscu",
            f"Kierowca czeka: {ride.pickup_address}",
            {"type": "ride.status", "ride_id": str(ride.id), "status": str(ride.status)},
            push_only=True,
        )
    await service.commit(session)
    return ride


async def confirm_cash(session: AsyncSession, driver_id: str, ride_id: uuid.UUID) -> Ride:
    ride = await get_driver_ride(session, driver_id, ride_id)
    if ride.payment_method != PaymentMethod.CASH:
        raise HTTPException(status.HTTP_409_CONFLICT, "Kurs nie jest płatny gotówką")
    if ride.status != S.COMPLETED:
        raise HTTPException(status.HTTP_409_CONFLICT, "Gotówkę potwierdza się po zakończeniu kursu")
    if ride.payment_status == PaymentStatus.CASH_COLLECTED:
        await session.commit()  # releases the row lock; commit keeps loaded attributes
        return ride  # idempotent
    service.change_payment_status(session, ride, PaymentStatus.CASH_COLLECTED)
    await earnings.mark_cash_collected(session, ride)
    await service.commit(session)
    return ride


async def cancel_by_driver(
    session: AsyncSession, driver_id: str, ride_id: uuid.UUID, reason: str | None
) -> Ride:
    """A reservation given back early returns to the board; otherwise the ride is cancelled."""
    ride = await get_driver_ride(session, driver_id, ride_id)
    actor = service.Actor(driver_id, service.ActorRole.DRIVER)
    now = datetime.now(UTC)
    if (
        ride.status == S.ACCEPTED
        and ride.scheduled_at is not None
        and ride.scheduled_at - now > RETURN_TO_BOARD_BEFORE
    ):
        return_to_board(session, ride, actor, reason)
    else:
        ride.cancel_reason = reason
        service.transition(session, ride, S.CANCELLED_BY_DRIVER, actor, note=reason)
    await service.commit(session)
    return ride


def return_to_board(
    session: AsyncSession, ride: Ride, actor: service.Actor, note: str | None
) -> None:
    """A claimed reservation goes back to the board, as if nobody had taken it yet."""
    service.transition(session, ride, S.SCHEDULED, actor, note=note)
    ride.driver_id = None
    ride.accepted_at = None
    ride.reminder_sent_at = None  # the next driver gets their own T-60 reminder
    service.board_updated(session, ride.region_id)


# Assigned rides the driver has not started yet.
NOT_STARTED = (S.ACCEPTED, S.DRIVER_ARRIVING, S.ARRIVED)
SUSPENSION_NOTE = "Kierowca zawieszony"


async def release_rides_of_suspended_driver(session: AsyncSession, driver_id: str) -> None:
    """Inside the caller's transaction (driver profile already locked), before the suspension
    is committed. Claimed reservations go back to the board; other assigned rides that have
    not started are cancelled (the passenger is notified, an online payment is cancelled or
    refunded by `commit()`). A ride in progress cannot be cancelled (in_progress -> completed
    only) and the suspended driver's app no longer shows it, so the suspension is refused
    (409) until that ride ends."""
    result = await session.execute(
        select(Ride)
        .where(Ride.driver_id == driver_id, Ride.status.in_((*NOT_STARTED, S.IN_PROGRESS)))
        .order_by(Ride.id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    assigned = list(result.scalars())
    if any(ride.status == S.IN_PROGRESS for ride in assigned):
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            "Kierowca ma kurs w toku — zawieś go po zakończeniu tego kursu",
        )
    actor = service.Actor(None, service.ActorRole.ADMIN)
    for ride in assigned:
        data = {"type": "ride.status", "ride_id": str(ride.id)}
        if ride.status == S.ACCEPTED and ride.scheduled_at is not None:
            return_to_board(session, ride, actor, SUSPENSION_NOTE)
            notify(
                session,
                ride.passenger_id,
                "Zmiana kierowcy",
                "Kierowca nie zrealizuje Twojej rezerwacji — szukamy innego kierowcy",
                {**data, "status": str(ride.status)},
            )
        else:
            ride.cancel_reason = "Kierowca nie może zrealizować kursu"
            service.transition(session, ride, S.CANCELLED_BY_DRIVER, actor, note=SUSPENSION_NOTE)
            notify(
                session,
                ride.passenger_id,
                "Kurs anulowany",
                "Kierowca nie może zrealizować kursu — zamów nowy",
                {**data, "status": str(ride.status)},
            )


async def rate_passenger(
    session: AsyncSession, driver_id: str, ride_id: uuid.UUID, data: RatingCreate
) -> None:
    ride = await get_driver_ride(session, driver_id, ride_id, for_update=False)
    await service.rate(session, ride, driver_id, service.ActorRole.DRIVER, data)


async def list_driver_rides(
    session: AsyncSession, driver_id: str, active: bool | None, limit: int, offset: int
) -> RidePage:
    query = service.filter_active(select(Ride).where(Ride.driver_id == driver_id), active)
    return await service.page_rides(session, query, limit, offset, view="driver")
