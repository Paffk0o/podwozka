"""Suspending a driver releases everything they hold: offers, reservations, not-started rides."""

from datetime import UTC, datetime
from typing import Any

import pytest
from httpx import AsyncClient
from sqlalchemy import select, update

from app.core.db import get_sessionmaker
from app.core.redis import get_redis
from app.modules.dispatch import presence
from app.modules.drivers.models import DriverProfile
from app.modules.rides.models import Ride, RideEvent
from tests.conftest import TokenFactory
from tests.dispatch_helpers import current, driver_headers, make_driver, order_now, region_id
from tests.fakes import FakeQueue
from tests.test_dispatch_offers import offers_of
from tests.test_reservations_board import listen, reserve
from tests.test_rides_in_progress import accepted_ride, act

pytestmark = [pytest.mark.integration, pytest.mark.usefixtures("seeded")]


async def suspend(client: AsyncClient, admin_headers: dict[str, str], driver: str) -> Any:
    return await client.post(
        f"/admin/drivers/{driver}/suspend", headers=admin_headers, json={"reason": "Skargi"}
    )


async def ride_row(ride_id: str) -> Ride:
    async with get_sessionmaker()() as session:
        ride = await session.get(Ride, ride_id)
        assert ride is not None
        return ride


async def last_event(ride_id: str) -> RideEvent:
    async with get_sessionmaker()() as session:
        return (
            await session.execute(
                select(RideEvent)
                .where(RideEvent.ride_id == ride_id)
                .order_by(RideEvent.id.desc())
                .limit(1)
            )
        ).scalar_one()


async def test_claimed_reservation_returns_to_the_board(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    admin_headers: dict[str, str],
    make_token: TokenFactory,
    task_queue: FakeQueue,
) -> None:
    await make_driver("bad")
    await make_driver("other")
    ride = await reserve(client, passenger_headers)
    claimed = await client.post(
        f"/drivers/me/scheduled-board/{ride['id']}/claim", headers=driver_headers(make_token, "bad")
    )
    assert claimed.status_code == 200
    async with get_sessionmaker()() as session:  # the T-60 reminder already went out
        await session.execute(
            update(Ride).where(Ride.id == ride["id"]).values(reminder_sent_at=datetime.now(UTC))
        )
        await session.commit()

    async with listen(f"board:{await region_id()}", "user:passenger-1") as received:
        response = await suspend(client, admin_headers, "bad")
    assert response.status_code == 200, response.text
    assert response.json()["status"] == "suspended"

    row = await ride_row(ride["id"])
    assert row.status == "scheduled"
    assert row.driver_id is None and row.accepted_at is None
    assert row.reminder_sent_at is None  # the next driver gets their own reminder
    event = await last_event(ride["id"])
    assert (event.from_status, event.to_status, event.actor_role) == (
        "accepted",
        "scheduled",
        "admin",
    )
    types = {(m["channel"], m["type"]) for m in received}
    assert (f"board:{await region_id()}", "board.updated") in types
    assert ("user:passenger-1", "notification") in types
    assert "Zmiana kierowcy" in task_queue.push_titles("passenger-1")

    board = await client.get(
        "/drivers/me/scheduled-board", headers=driver_headers(make_token, "other")
    )
    assert [r["id"] for r in board.json()] == [ride["id"]]


async def test_not_started_ride_is_cancelled_and_passenger_notified(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    admin_headers: dict[str, str],
    make_token: TokenFactory,
    task_queue: FakeQueue,
) -> None:
    ride, headers = await accepted_ride(client, passenger_headers, make_token, driver="bad")
    assert (await act(client, headers, ride["id"], "depart")).status_code == 200

    response = await suspend(client, admin_headers, "bad")
    assert response.status_code == 200, response.text

    row = await ride_row(ride["id"])
    assert row.status == "cancelled_by_driver"
    assert row.cancelled_at is not None
    assert row.cancel_reason == "Kierowca nie może zrealizować kursu"  # not the admin's reason
    event = await last_event(ride["id"])
    assert (event.to_status, event.actor_role, event.note) == (
        "cancelled_by_driver",
        "admin",
        "Kierowca zawieszony",
    )
    assert "Kurs anulowany" in task_queue.push_titles("passenger-1")
    # The passenger is free to order again.
    again = await order_now(client, passenger_headers)
    assert again["status"] in ("dispatching", "no_driver")


async def test_ride_in_progress_blocks_the_suspension(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    admin_headers: dict[str, str],
    make_token: TokenFactory,
) -> None:
    ride, headers = await accepted_ride(client, passenger_headers, make_token, driver="bad")
    for action in ("depart", "arrived", "start"):
        assert (await act(client, headers, ride["id"], action)).status_code == 200

    response = await suspend(client, admin_headers, "bad")
    assert response.status_code == 409
    assert "kurs w toku" in response.json()["detail"]
    async with get_sessionmaker()() as session:
        profile = await session.get(DriverProfile, "bad")
        assert profile is not None and profile.status == "approved"
    assert (await ride_row(ride["id"])).status == "in_progress"

    # The driver finishes the ride; then the suspension goes through.
    assert (await act(client, headers, ride["id"], "complete")).status_code == 200
    assert (await suspend(client, admin_headers, "bad")).status_code == 200
    assert (await ride_row(ride["id"])).status == "completed"


async def test_pending_offer_moves_on_and_driver_leaves_the_map(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    admin_headers: dict[str, str],
    make_token: TokenFactory,
) -> None:
    await make_driver("bad", km_from_pickup=1)
    await make_driver("good", km_from_pickup=2)
    ride = await order_now(client, passenger_headers)
    assert await offers_of(ride["id"]) == [("bad", "pending")]

    assert (await suspend(client, admin_headers, "bad")).status_code == 200

    assert await offers_of(ride["id"]) == [("bad", "declined"), ("good", "pending")]
    members = await get_redis().zrange(presence.online_key(await region_id()), 0, -1)
    assert "bad" not in members
    assert await presence.lock_for_offer("bad", 5) is True  # offer lock released
    offer = (await current(client, driver_headers(make_token, "good")))["pending_offer"]
    assert offer["ride"]["id"] == ride["id"]
