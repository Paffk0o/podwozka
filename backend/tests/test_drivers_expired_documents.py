"""An expired accepted document blocks new work (going online, offers, claiming a reservation)
but never the rides the driver has already taken."""

from collections.abc import Iterator
from datetime import UTC, date, datetime, timedelta
from typing import Any

import pytest
from httpx import AsyncClient
from sqlalchemy import select

from app.core.db import get_sessionmaker
from app.modules.drivers import service
from app.modules.drivers.models import DriverDocument
from app.modules.rides.models import Ride
from tests.conftest import TokenFactory
from tests.dispatch_helpers import current, driver_headers, make_driver, order_now
from tests.fakes import FakeQueue
from tests.test_reservations_board import reserve
from tests.test_rides_in_progress import drive_to_completion

pytestmark = [pytest.mark.integration, pytest.mark.usefixtures("seeded")]

TODAY = date(2030, 6, 15)


@pytest.fixture(autouse=True)
def today(monkeypatch: pytest.MonkeyPatch) -> Iterator[date]:
    monkeypatch.setattr(service, "today", lambda: TODAY)
    yield TODAY


async def add_document(
    user_id: str,
    expires_on: date | None,
    status: str = "accepted",
    doc_type: str = "insurance_oc",
    replaced: bool = False,
) -> None:
    async with get_sessionmaker()() as session:
        session.add(
            DriverDocument(
                driver_id=user_id,
                type=doc_type,
                status=status,
                content_type="image/jpeg",
                size_bytes=10,
                blob_path=f"drivers/{user_id}/{doc_type}-{status}",
                expires_on=expires_on,
                uploaded_at=datetime.now(UTC),
                replaced_at=datetime.now(UTC) if replaced else None,
            )
        )
        await session.commit()


async def set_online(client: AsyncClient, headers: dict[str, str], online: bool) -> Any:
    return await client.put("/drivers/me/availability", headers=headers, json={"online": online})


async def test_going_online_boundary_yesterday_today_and_no_date(
    client: AsyncClient, make_token: TokenFactory
) -> None:
    await make_driver("d1", online=False, km_from_pickup=None)
    headers = driver_headers(make_token, "d1")
    await add_document("d1", TODAY - timedelta(days=1))
    refused = await set_online(client, headers, True)
    assert refused.status_code == 409
    assert "Polisa OC" in refused.json()["detail"]
    assert (await set_online(client, headers, False)).status_code == 200  # offline always allowed

    async with get_sessionmaker()() as session:
        row = (await session.execute(select(DriverDocument))).scalar_one()
        row.expires_on = TODAY
        await session.commit()
    assert (await set_online(client, headers, True)).status_code == 200
    assert (await set_online(client, headers, False)).status_code == 200

    async with get_sessionmaker()() as session:
        row = (await session.execute(select(DriverDocument))).scalar_one()
        row.expires_on = None
        await session.commit()
    assert (await set_online(client, headers, True)).status_code == 200


async def test_pending_replacement_does_not_block_or_unblock(
    client: AsyncClient, make_token: TokenFactory
) -> None:
    await make_driver("d1", online=False, km_from_pickup=None)
    headers = driver_headers(make_token, "d1")
    await add_document("d1", TODAY - timedelta(days=1))
    await add_document("d1", TODAY + timedelta(days=300), status="uploaded")
    assert (await set_online(client, headers, True)).status_code == 409  # still the old one

    await add_document("d1", TODAY - timedelta(days=1), doc_type="driver_photo", status="uploaded")
    async with get_sessionmaker()() as session:
        rows = (await session.execute(select(DriverDocument))).scalars().all()
        for row in rows:
            if row.status == "accepted":
                row.replaced_at = datetime.now(UTC)  # superseded: no longer current
        await session.commit()
    assert (await set_online(client, headers, True)).status_code == 200  # expired upload only


async def test_replaced_expired_document_does_not_block(
    client: AsyncClient, make_token: TokenFactory
) -> None:
    await make_driver("d1", online=False, km_from_pickup=None)
    await add_document("d1", TODAY - timedelta(days=30), replaced=True)
    await add_document("d1", TODAY + timedelta(days=30))
    assert (await set_online(client, driver_headers(make_token, "d1"), True)).status_code == 200


async def test_dispatch_skips_online_driver_with_expired_document(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    make_token: TokenFactory,
    task_queue: FakeQueue,
) -> None:
    await make_driver("near", km_from_pickup=1)
    await make_driver("far", km_from_pickup=5)
    await add_document("near", TODAY - timedelta(days=1))
    await add_document("far", TODAY)
    ride = await order_now(client, passenger_headers)
    assert (await current(client, driver_headers(make_token, "near")))["pending_offer"] is None
    assert (await current(client, driver_headers(make_token, "far")))["pending_offer"] is not None
    assert ride["status"] == "dispatching"


async def test_ride_without_other_drivers_gets_no_driver_when_only_candidate_is_blocked(
    client: AsyncClient, passenger_headers: dict[str, str], task_queue: FakeQueue
) -> None:
    await make_driver("near", km_from_pickup=1)
    await add_document("near", TODAY - timedelta(days=1))
    ride = await order_now(client, passenger_headers)
    seen = (await client.get(f"/rides/{ride['id']}", headers=passenger_headers)).json()
    assert seen["status"] == "no_driver"


async def test_claim_refused_with_expired_document_and_allowed_after_replacement(
    client: AsyncClient, passenger_headers: dict[str, str], make_token: TokenFactory
) -> None:
    await make_driver("d1")
    headers = driver_headers(make_token, "d1")
    await add_document("d1", TODAY - timedelta(days=1))
    ride = await reserve(client, passenger_headers, hours=5)
    url = f"/drivers/me/scheduled-board/{ride['id']}/claim"
    refused = await client.post(url, headers=headers)
    assert refused.status_code == 409
    assert "Polisa OC" in refused.json()["detail"]

    async with get_sessionmaker()() as session:
        old = (await session.execute(select(DriverDocument))).scalar_one()
        old.replaced_at = datetime.now(UTC)
        await session.commit()
    await add_document("d1", TODAY + timedelta(days=365))
    assert (await client.post(url, headers=headers)).status_code == 200


async def test_ride_in_progress_and_accepted_reservation_can_be_finished_with_expired_document(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    make_token: TokenFactory,
    task_queue: FakeQueue,
) -> None:
    await make_driver("d1")
    await add_document("d1", TODAY + timedelta(days=1))
    headers = driver_headers(make_token, "d1")
    reservation = await reserve(client, passenger_headers, hours=5)
    claim = await client.post(
        f"/drivers/me/scheduled-board/{reservation['id']}/claim", headers=headers
    )
    assert claim.status_code == 200, claim.text
    ride = await order_now(client, passenger_headers)
    offer = (await current(client, headers))["pending_offer"]
    assert offer is not None

    async with get_sessionmaker()() as session:
        doc = (await session.execute(select(DriverDocument))).scalar_one()
        doc.expires_on = TODAY - timedelta(days=1)  # expires while the offer is pending
        await session.commit()

    accepted = await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=headers)
    assert accepted.status_code == 200, accepted.text
    finished = await drive_to_completion(client, headers, ride["id"])
    assert finished["status"] == "completed"

    cancelled = await client.post(
        f"/drivers/me/rides/{reservation['id']}/cancel", headers=headers, json={}
    )
    assert cancelled.status_code == 200
    async with get_sessionmaker()() as session:
        stored = await session.get(Ride, reservation["id"])
        assert stored is not None and stored.driver_id is None  # went back to the board
