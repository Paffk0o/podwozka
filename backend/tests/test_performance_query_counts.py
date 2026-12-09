"""Lists are serialised in a fixed number of SQL queries, whatever the page size (no N+1).

Each scenario counts the statements of one request with 1 and with 3 rows to serialise; the
counts must be equal.
"""

import uuid
import zlib
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from datetime import UTC, datetime, timedelta
from typing import Any

import pytest
from httpx import AsyncClient
from sqlalchemy import event, select

from app.common.geo import point_wkt
from app.core.db import get_engine, get_sessionmaker
from app.modules.pricing.models import QuoteRecord, Tariff
from app.modules.rides.models import Rating, Ride
from app.modules.users.models import User
from tests.conftest import TokenFactory, auth
from tests.dispatch_helpers import driver_headers, make_driver, region_id

pytestmark = [pytest.mark.integration, pytest.mark.usefixtures("seeded")]


@contextmanager
def count_queries() -> Iterator[Callable[[], int]]:
    statements: list[str] = []

    def record(*args: Any) -> None:
        statements.append(args[2])

    engine = get_engine().sync_engine
    event.listen(engine, "before_cursor_execute", record)
    try:
        yield lambda: len(statements)
    finally:
        event.remove(engine, "before_cursor_execute", record)


async def add_rides(n: int, passenger: str, driver: str | None, scheduled: bool = False) -> None:
    """Rides inserted directly (each with its own passenger/driver block to serialise)."""
    rid = await region_id()
    async with get_sessionmaker()() as session:
        tariff_id = (
            await session.execute(select(Tariff.id).where(Tariff.region_id == rid).limit(1))
        ).scalar_one()
        if await session.get(User, passenger) is None:
            session.add(
                User(
                    id=passenger,
                    full_name="Pasażer",
                    phone=f"+48600{zlib.crc32(passenger.encode()) % 1_000_000:06d}",
                )
            )
        now = datetime.now(UTC)
        for i in range(n):
            ride_id = uuid.uuid4()
            # Every ride needs its own (used) quote: rides.quote_id is a unique FK.
            quote = QuoteRecord(
                id=uuid.uuid4(),
                passenger_id=passenger,
                region_id=rid,
                tariff_id=tariff_id,
                pickup_lat=49.99,
                pickup_lng=20.06,
                pickup_address="A",
                destination_lat=50.06,
                destination_lng=19.94,
                destination_address="B",
                price=1000,
                distance_m=1000,
                duration_s=100,
                expires_at=now,
                used_at=now,
            )
            session.add(quote)
            await session.flush()
            session.add(
                Ride(
                    id=ride_id,
                    passenger_id=passenger,
                    driver_id=None if scheduled else driver,
                    region_id=rid,
                    quote_id=quote.id,
                    tariff_id=tariff_id,
                    status="scheduled" if scheduled else "completed",
                    pickup_location=point_wkt(49.99, 20.06),
                    pickup_address="A",
                    destination_location=point_wkt(50.06, 19.94),
                    destination_address="B",
                    scheduled_at=now + timedelta(hours=3 + i) if scheduled else None,
                    requested_at=now - timedelta(minutes=i),
                    price=1000,
                    currency="PLN",
                    payment_method="cash",
                    payment_status="cash_due",
                    distance_m=1000,
                    duration_s=100,
                )
            )
            await session.flush()
            if driver is not None and not scheduled:
                session.add(
                    Rating(
                        ride_id=ride_id,
                        from_user_id=passenger,
                        to_user_id=driver,
                        from_role="passenger",
                        stars=5,
                    )
                )
        await session.commit()


async def queries_for(client: AsyncClient, url: str, headers: dict[str, str], items: int) -> int:
    with count_queries() as counted:
        response = await client.get(url, headers=headers)
    assert response.status_code == 200, response.text
    body = response.json()
    assert len(body if isinstance(body, list) else body["items"]) == items
    return counted()


async def test_ride_lists_do_not_query_per_ride(
    client: AsyncClient, admin_headers: dict[str, str], make_token: TokenFactory
) -> None:
    await make_driver("d1")
    await make_driver("d2")
    await add_rides(1, "p1", "d1")
    await add_rides(1, "p2", "d2")
    passenger = auth(make_token(sub="p1"))
    driver = driver_headers(make_token, "d1")

    one = {
        "passenger": await queries_for(client, "/rides", passenger, 1),
        "driver": await queries_for(client, "/drivers/me/rides", driver, 1),
        "admin": await queries_for(client, "/admin/rides", admin_headers, 2),
    }
    await add_rides(2, "p1", "d1")
    await add_rides(2, "p3", "d2")
    many = {
        "passenger": await queries_for(client, "/rides", passenger, 3),
        "driver": await queries_for(client, "/drivers/me/rides", driver, 3),
        "admin": await queries_for(client, "/admin/rides", admin_headers, 6),
    }
    assert many == one


async def test_board_and_admin_drivers_do_not_query_per_row(
    client: AsyncClient, admin_headers: dict[str, str], make_token: TokenFactory
) -> None:
    await make_driver("d1")
    await add_rides(1, "p1", None, scheduled=True)
    driver = driver_headers(make_token, "d1")
    board_one = await queries_for(client, "/drivers/me/scheduled-board", driver, 1)
    drivers_one = await queries_for(client, "/admin/drivers", admin_headers, 1)

    await add_rides(2, "p2", None, scheduled=True)
    await make_driver("d2")
    await make_driver("d3")
    assert await queries_for(client, "/drivers/me/scheduled-board", driver, 3) == board_one
    assert await queries_for(client, "/admin/drivers", admin_headers, 3) == drivers_one
