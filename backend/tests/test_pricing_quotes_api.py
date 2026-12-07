from datetime import UTC, datetime, timedelta
from zoneinfo import ZoneInfo

import pytest
from httpx import AsyncClient

from tests.conftest import KRAKOW, NIEPOLOMICE, WIELICZKA, TokenFactory, auth, place

pytestmark = pytest.mark.integration


WARSAW = ZoneInfo("Europe/Warsaw")


def at_local(days: int, hour: int) -> str:
    local = (datetime.now(WARSAW) + timedelta(days=days)).replace(
        hour=hour, minute=0, second=0, microsecond=0
    )
    return local.isoformat()


async def test_quote_uses_tariff_of_pickup_region(
    client: AsyncClient, seeded: None, passenger_headers: dict[str, str]
) -> None:
    body = {"pickup": WIELICZKA, "destination": KRAKOW, "scheduled_at": at_local(1, 12)}
    response = await client.post("/quotes", headers=passenger_headers, json=body)
    assert response.status_code == 201, response.text
    quote = response.json()
    assert quote["region_name"] == "Gmina Wieliczka"
    assert quote["price"] == 4550
    assert quote["currency"] == "PLN"
    assert quote["distance_m"] == 10_000 and quote["duration_s"] == 900
    assert quote["pickup"]["address"] == "Rynek Górny, Wieliczka"

    body["pickup"] = NIEPOLOMICE
    other = (await client.post("/quotes", headers=passenger_headers, json=body)).json()
    assert other["region_name"] == "Gmina Niepołomice"
    assert other["price"] == 600 + 3500 + 600
    assert other["tariff_id"] != quote["tariff_id"]


async def test_quote_now_is_valid_for_five_minutes(
    client: AsyncClient, seeded: None, passenger_headers: dict[str, str]
) -> None:
    before = datetime.now(UTC)
    response = await client.post(
        "/quotes", headers=passenger_headers, json={"pickup": WIELICZKA, "destination": KRAKOW}
    )
    assert response.status_code == 201
    expires_at = datetime.fromisoformat(response.json()["expires_at"])
    assert timedelta(minutes=4, seconds=50) < expires_at - before <= timedelta(minutes=5, seconds=5)
    assert response.json()["scheduled_at"] is None


async def test_night_reservation_costs_more(
    client: AsyncClient, seeded: None, passenger_headers: dict[str, str]
) -> None:
    body = {"pickup": WIELICZKA, "destination": KRAKOW, "scheduled_at": at_local(2, 23)}
    response = await client.post("/quotes", headers=passenger_headers, json=body)
    assert response.json()["price"] == 5460


async def test_quote_rejections(
    client: AsyncClient, seeded: None, passenger_headers: dict[str, str]
) -> None:
    soon = (datetime.now(UTC) + timedelta(minutes=10)).isoformat()
    far = (datetime.now(UTC) + timedelta(days=15)).isoformat()
    cases = [
        {"pickup": KRAKOW, "destination": WIELICZKA},  # pickup outside regions
        {"pickup": WIELICZKA, "destination": KRAKOW, "scheduled_at": soon},
        {"pickup": WIELICZKA, "destination": KRAKOW, "scheduled_at": far},
        {"pickup": WIELICZKA, "destination": KRAKOW, "scheduled_at": "2030-01-01T10:00:00"},
        {"pickup": WIELICZKA, "destination": place(49.9901, 20.0601)},  # ~13 m away
    ]
    for body in cases:
        response = await client.post("/quotes", headers=passenger_headers, json=body)
        assert response.status_code == 422, body


async def test_place_id_longer_than_the_column_is_rejected(
    client: AsyncClient, seeded: None, passenger_headers: dict[str, str]
) -> None:
    """422 from validation, not 500 from the database (place_id columns are String(300))."""
    for place_id, expected in (("p" * 300, 201), ("p" * 301, 422)):
        body = {"pickup": {**WIELICZKA, "place_id": place_id}, "destination": KRAKOW}
        response = await client.post("/quotes", headers=passenger_headers, json=body)
        assert response.status_code == expected, response.text
    assert response.json()["detail"][0]["loc"] == ["body", "pickup", "place_id"]


async def test_region_without_tariff_cannot_be_quoted(
    client: AsyncClient, admin_headers: dict[str, str], passenger_headers: dict[str, str]
) -> None:
    from tests.test_regions_admin import create, square

    await create(client, admin_headers, name="Gmina Bez Cennika", area=square(18.0, 50.0))
    response = await client.post(
        "/quotes",
        headers=passenger_headers,
        json={"pickup": place(50.05, 18.05), "destination": place(50.08, 18.08)},
    )
    assert response.status_code == 422
    assert "cennika" in response.json()["detail"]


async def test_only_passengers_can_quote(
    client: AsyncClient, seeded: None, make_token: TokenFactory
) -> None:
    token = make_token(roles=("driver",), client="driver-app")
    response = await client.post(
        "/quotes", headers=auth(token), json={"pickup": WIELICZKA, "destination": KRAKOW}
    )
    assert response.status_code == 403
