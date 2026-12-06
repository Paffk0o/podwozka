"""The passenger's phone (personal data) reaches only the assigned driver during the ride."""

from typing import Any

import pytest
from httpx import AsyncClient
from sqlalchemy import update

from app.core.db import get_sessionmaker
from app.modules.rides.models import Ride as RideRow
from app.modules.rides.schemas import RideStatus
from app.modules.rides.service import PASSENGER_PHONE_VISIBLE, passenger_phone_visible
from app.modules.users.models import User
from tests.conftest import TokenFactory
from tests.dispatch_helpers import current, driver_headers, make_driver, order_now
from tests.test_reservations import reserve
from tests.test_ride_in_progress import act

pytestmark = pytest.mark.usefixtures("seeded")

PHONE = "+48500600700"


async def give_passenger_a_phone() -> None:
    async with get_sessionmaker()() as session:
        await session.execute(update(User).where(User.id == "passenger-1").values(phone=PHONE))
        await session.commit()


def phone_of(ride: dict[str, Any]) -> Any:
    return ride["passenger"]["phone"]


async def test_offer_hides_the_phone_until_the_driver_accepts(
    client: AsyncClient, passenger_headers: dict[str, str], make_token: TokenFactory
) -> None:
    await make_driver("d1")
    ride = await order_now(client, passenger_headers)
    await give_passenger_a_phone()
    headers = driver_headers(make_token, "d1")

    offer = (await current(client, headers))["pending_offer"]
    assert offer["ride"]["passenger"]["id"] == "passenger-1"
    assert phone_of(offer["ride"]) is None

    accepted = await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=headers)
    assert accepted.status_code == 200, accepted.text
    assert phone_of(accepted.json()) == PHONE
    assert phone_of((await current(client, headers))["active_ride"]) == PHONE

    for action in ("depart", "arrived", "start"):
        response = await act(client, headers, ride["id"], action)
        assert response.status_code == 200, (action, response.text)
        assert phone_of(response.json()) == PHONE, action
    active = (await client.get("/drivers/me/rides?active=true", headers=headers)).json()
    assert [phone_of(r) for r in active["items"]] == [PHONE]

    done = await act(client, headers, ride["id"], "complete")
    assert done.json()["status"] == "completed"
    assert phone_of(done.json()) is None
    history = (await client.get("/drivers/me/rides?active=false", headers=headers)).json()
    assert [phone_of(r) for r in history["items"]] == [None]
    assert (await current(client, headers))["active_ride"] is None


async def test_other_drivers_never_get_the_phone(
    client: AsyncClient, passenger_headers: dict[str, str], make_token: TokenFactory
) -> None:
    await make_driver("d1", km_from_pickup=1)
    await make_driver("d2", km_from_pickup=3)
    ride = await order_now(client, passenger_headers)
    await give_passenger_a_phone()
    d1 = driver_headers(make_token, "d1")
    d2 = driver_headers(make_token, "d2")
    offer = (await current(client, d1))["pending_offer"]
    await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=d1)

    state = await current(client, d2)
    assert state["pending_offer"] is None and state["active_ride"] is None
    mine = (await client.get("/drivers/me/rides", headers=d2)).json()
    assert mine["items"] == []
    assert (await act(client, d2, ride["id"], "depart")).status_code == 404


async def test_board_hides_the_phone_and_claim_reveals_it(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    admin_headers: dict[str, str],
    make_token: TokenFactory,
) -> None:
    await make_driver("d1")
    await make_driver("d2")
    ride = await reserve(client, passenger_headers)
    await give_passenger_a_phone()
    d1 = driver_headers(make_token, "d1")
    d2 = driver_headers(make_token, "d2")

    for headers in (d1, d2):
        board = (await client.get("/drivers/me/scheduled-board", headers=headers)).json()
        assert [r["id"] for r in board] == [ride["id"]]
        assert phone_of(board[0]) is None

    claimed = await client.post(f"/drivers/me/scheduled-board/{ride['id']}/claim", headers=d1)
    assert claimed.status_code == 200, claimed.text
    assert phone_of(claimed.json()) == PHONE
    assert phone_of((await current(client, d1))["next_scheduled_ride"]) == PHONE
    assert (await client.get("/drivers/me/scheduled-board", headers=d2)).json() == []

    # Handed back to the board: nobody is assigned, so nobody gets the phone.
    returned = await client.post(f"/drivers/me/rides/{ride['id']}/cancel", headers=d1, json={})
    assert returned.json()["status"] == "scheduled"
    assert phone_of(returned.json()) is None
    board = (await client.get("/drivers/me/scheduled-board", headers=d2)).json()
    assert phone_of(board[0]) is None

    admin = (await client.get("/admin/rides", headers=admin_headers)).json()
    assert [phone_of(r) for r in admin["items"]] == [PHONE]


async def test_cancelled_ride_hides_the_phone(
    client: AsyncClient, passenger_headers: dict[str, str], make_token: TokenFactory
) -> None:
    await make_driver("d1")
    ride = await order_now(client, passenger_headers)
    await give_passenger_a_phone()
    headers = driver_headers(make_token, "d1")
    offer = (await current(client, headers))["pending_offer"]
    await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=headers)

    cancelled = await client.post(
        f"/drivers/me/rides/{ride['id']}/cancel", headers=headers, json={"reason": "Awaria"}
    )
    assert cancelled.json()["status"] == "cancelled_by_driver"
    assert phone_of(cancelled.json()) is None


@pytest.mark.parametrize("ride_status", list(RideStatus))
def test_phone_rule_for_every_status_and_view(ride_status: RideStatus) -> None:
    assigned = RideRow(status=ride_status, driver_id="d1")
    unassigned = RideRow(status=ride_status, driver_id=None)
    assert passenger_phone_visible(assigned, "driver") is (ride_status in PASSENGER_PHONE_VISIBLE)
    assert passenger_phone_visible(unassigned, "driver") is False
    assert passenger_phone_visible(assigned, "driver_preview") is False
    assert passenger_phone_visible(assigned, "passenger") is False
    assert passenger_phone_visible(assigned, "admin") is True
