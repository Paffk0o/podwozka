"""End-to-end business scenarios: several roles and endpoints on a real database.

Only the outside world is faked (Stripe gateway, task queue, routing); the API, the state
machine, dispatch, payments webhook and earnings ledger are the real code paths.
"""

from collections.abc import Iterator
from datetime import UTC, datetime, timedelta

import pytest
from httpx import AsyncClient
from sqlalchemy import select

from app.core.config import get_settings
from app.core.db import get_sessionmaker
from app.modules.earnings.models import LedgerEntry
from app.modules.earnings.service import LOCAL_TZ
from app.modules.payments.gateway import set_payment_gateway
from app.modules.rides.models import RideEvent
from tests.conftest import KRAKOW, WIELICZKA, TokenFactory, auth
from tests.dispatch_helpers import current, driver_headers, make_driver
from tests.fakes import FakePaymentGateway
from tests.test_payments_flow import SECRET, intent_event, order, send
from tests.test_rides_in_progress import act

pytestmark = [pytest.mark.e2e, pytest.mark.usefixtures("seeded")]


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


async def status_of(client: AsyncClient, headers: dict[str, str], ride_id: str) -> str:
    response = await client.get(f"/rides/{ride_id}", headers=headers)
    assert response.status_code == 200, response.text
    return str(response.json()["status"])


async def event_trail(ride_id: str) -> list[str]:
    async with get_sessionmaker()() as session:
        rows = await session.execute(
            select(RideEvent.to_status).where(RideEvent.ride_id == ride_id).order_by(RideEvent.id)
        )
        return list(rows.scalars())


async def test_cash_ride_from_quote_to_driver_earnings_and_ratings(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    admin_headers: dict[str, str],
    make_token: TokenFactory,
) -> None:
    await make_driver("d1")
    driver = driver_headers(make_token, "d1")

    # Passenger: only cash is offered without Stripe keys, then quote -> order.
    assert (await client.get("/config")).json()["payment_methods"] == ["cash"]
    quote = await client.post(
        "/quotes", headers=passenger_headers, json={"pickup": WIELICZKA, "destination": KRAKOW}
    )
    assert quote.status_code == 201, quote.text
    price = quote.json()["price"]
    created = await client.post(
        "/rides",
        headers=passenger_headers,
        json={"quote_id": quote.json()["id"], "payment_method": "cash"},
    )
    assert created.status_code == 201, created.text
    ride = created.json()["ride"]
    assert (ride["status"], ride["price"], ride["payment_status"]) == (
        "dispatching",
        price,
        "cash_due",
    )

    # Driver: gets the offer (without the passenger's phone), accepts it.
    offer = (await current(client, driver))["pending_offer"]
    assert offer["ride"]["id"] == ride["id"]
    assert offer["ride"]["passenger"].get("phone") is None
    accepted = await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=driver)
    assert accepted.status_code == 200, accepted.text
    assert await status_of(client, passenger_headers, ride["id"]) == "accepted"

    # The ride follows the state machine; the passenger watches every step.
    for action, expected in [
        ("depart", "driver_arriving"),
        ("arrived", "arrived"),
        ("start", "in_progress"),
        ("complete", "completed"),
    ]:
        assert (await act(client, driver, ride["id"], action)).status_code == 200
        assert await status_of(client, passenger_headers, ride["id"]) == expected
    # An action out of order is refused once the ride is over.
    assert (await act(client, driver, ride["id"], "start")).status_code == 409

    # Driver: cash is collected, earnings reflect the ride's own tariff (10 % commission).
    cash = await client.post(f"/drivers/me/rides/{ride['id']}/cash-collected", headers=driver)
    assert cash.json()["payment_status"] == "cash_collected"
    today = datetime.now(LOCAL_TZ).date().isoformat()
    earnings = (
        await client.get(f"/drivers/me/earnings?date_from={today}&date_to={today}", headers=driver)
    ).json()
    commission = (price * 10 + 50) // 100
    assert earnings["rides_count"] == 1
    assert (earnings["gross"], earnings["commission"]) == (price, commission)
    assert earnings["net"] == price - commission
    assert earnings["cash_collected"] == price

    # Ratings both ways; each side sees the other's average.
    rate_driver = await client.post(
        f"/rides/{ride['id']}/rating", headers=passenger_headers, json={"stars": 5}
    )
    assert rate_driver.status_code in (200, 201, 204), rate_driver.text
    rate_passenger = await client.post(
        f"/drivers/me/rides/{ride['id']}/rating", headers=driver, json={"stars": 4}
    )
    assert rate_passenger.status_code == 204
    assert (await client.get("/drivers/me", headers=driver)).json()["rating_avg"] == 5.0

    # Admin sees the finished ride; the passenger's history has it, the driver is free again.
    admin_list = (await client.get("/admin/rides?status=completed", headers=admin_headers)).json()
    assert [r["id"] for r in admin_list["items"]] == [ride["id"]]
    history = (await client.get("/rides", headers=passenger_headers)).json()
    assert [r["id"] for r in history["items"]] == [ride["id"]]
    assert (await current(client, driver))["active_ride"] is None
    assert await event_trail(ride["id"]) == [
        "requested",
        "dispatching",
        "accepted",
        "driver_arriving",
        "arrived",
        "in_progress",
        "completed",
    ]


async def test_card_ride_payment_is_decided_by_the_signed_webhook_only(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    make_token: TokenFactory,
    gateway: FakePaymentGateway,
) -> None:
    await make_driver("d1")
    driver = driver_headers(make_token, "d1")
    assert "card" in (await client.get("/config")).json()["payment_methods"]

    created = await order(client, passenger_headers, "card")
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    assert created["ride"]["payment_status"] == "pending"
    assert (await current(client, driver))["pending_offer"] is None  # unpaid: not dispatched

    # A forged or unsigned webhook changes nothing.
    forged = await send(
        client, intent_event("payment_intent.succeeded", intent_id), signature="t=1,v1=bad"
    )
    assert forged.status_code >= 400
    assert await status_of(client, passenger_headers, ride_id) == "requested"

    # The hold is confirmed by Stripe: the ride goes to dispatch.
    held = await send(
        client, intent_event("payment_intent.amount_capturable_updated", intent_id, amount=1)
    )
    assert held.status_code == 200
    state = (await client.get(f"/rides/{ride_id}", headers=passenger_headers)).json()
    assert (state["status"], state["payment_status"]) == ("dispatching", "authorized")

    offer = (await current(client, driver))["pending_offer"]
    assert (
        await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=driver)
    ).is_success
    for action in ("depart", "arrived", "start", "complete"):
        assert (await act(client, driver, ride_id, action)).status_code == 200

    # Completion only asks Stripe to capture; the app does not mark it paid itself.
    assert gateway.calls == [("capture", intent_id, f"ride-{ride_id}-capture-1")]
    state = (await client.get(f"/rides/{ride_id}", headers=passenger_headers)).json()
    assert (state["status"], state["payment_status"]) == ("completed", "authorized")
    async with get_sessionmaker()() as session:
        assert (await session.execute(select(LedgerEntry))).first() is None  # nothing earned yet

    # Stripe confirms the capture: now the ride is paid and the driver earns.
    assert (
        await send(client, intent_event("payment_intent.succeeded", intent_id))
    ).status_code == 200
    state = (await client.get(f"/rides/{ride_id}", headers=passenger_headers)).json()
    assert state["payment_status"] == "paid"
    async with get_sessionmaker()() as session:
        entry = (await session.execute(select(LedgerEntry))).scalar_one()
    assert (entry.gross, entry.payment_method) == (state["price"], "card")


async def test_reservation_is_claimed_from_the_board_and_dispatched_by_the_driver_flow(
    client: AsyncClient, passenger_headers: dict[str, str], make_token: TokenFactory
) -> None:
    await make_driver("d1")
    await make_driver("d2")
    d1, d2 = driver_headers(make_token, "d1"), driver_headers(make_token, "d2")
    pickup_at = datetime.now(UTC) + timedelta(hours=3)

    # Passenger books a ride for later (cash): it waits as `scheduled`, no offer is sent.
    quote = await client.post(
        "/quotes",
        headers=passenger_headers,
        json={"pickup": WIELICZKA, "destination": KRAKOW, "scheduled_at": pickup_at.isoformat()},
    )
    assert quote.status_code == 201, quote.text
    created = await client.post(
        "/rides",
        headers=passenger_headers,
        json={"quote_id": quote.json()["id"], "payment_method": "cash"},
    )
    ride = created.json()["ride"]
    assert ride["status"] == "scheduled" and ride["driver"] is None
    assert (await current(client, d1))["pending_offer"] is None

    # Both drivers of the region see it on the board, without the passenger's phone.
    for headers in (d1, d2):
        board = (await client.get("/drivers/me/scheduled-board", headers=headers)).json()
        assert [r["id"] for r in board] == [ride["id"]]
        assert board[0]["passenger"].get("phone") is None

    # d1 claims it; d2 is too late and the board empties.
    claim = await client.post(f"/drivers/me/scheduled-board/{ride['id']}/claim", headers=d1)
    assert claim.status_code == 200 and claim.json()["status"] == "accepted"
    late = await client.post(f"/drivers/me/scheduled-board/{ride['id']}/claim", headers=d2)
    assert late.status_code == 409
    assert (await client.get("/drivers/me/scheduled-board", headers=d2)).json() == []

    # The passenger sees who is coming; the driver sees it as the next scheduled ride.
    seen = (await client.get(f"/rides/{ride['id']}", headers=passenger_headers)).json()
    assert (seen["status"], seen["driver"]["id"]) == ("accepted", "d1")
    assert (await current(client, d1))["next_scheduled_ride"]["id"] == ride["id"]

    # Another passenger cannot touch the booking.
    stranger = auth(make_token(sub="passenger-2"))
    assert (await client.get(f"/rides/{ride['id']}", headers=stranger)).status_code == 404
    assert (
        await client.post(f"/rides/{ride['id']}/cancel", headers=stranger, json={})
    ).status_code == 404

    # The ride then runs like any other.
    for action in ("depart", "arrived", "start", "complete"):
        assert (await act(client, d1, ride["id"], action)).status_code == 200
    assert await status_of(client, passenger_headers, ride["id"]) == "completed"
