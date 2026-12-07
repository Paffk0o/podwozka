from collections.abc import Iterator

import pytest
from httpx import AsyncClient

from app.common.schemas import GeoPoint, Place
from app.main import app
from app.modules.places.providers import (
    PlacesUnavailableError,
    get_places_provider,
)
from app.modules.places.schemas import PlaceSuggestion

pytestmark = pytest.mark.integration


TOKEN = "session-token-123"


class FakePlaces:
    def __init__(self, fail: bool = False) -> None:
        self.fail = fail

    def _check(self) -> None:
        if self.fail:
            raise PlacesUnavailableError("down")

    async def autocomplete(
        self, text: str, session_token: str, near: GeoPoint | None
    ) -> list[PlaceSuggestion]:
        self._check()
        hint = f"{near.lat},{near.lng}" if near else None
        return [PlaceSuggestion(place_id="p1", primary_text=text, secondary_text=hint)]

    async def details(self, place_id: str, session_token: str) -> Place | None:
        self._check()
        if place_id != "p1":
            return None
        return Place(location=GeoPoint(lat=50, lng=20), address="Adres 1", place_id="p1")

    async def reverse(self, point: GeoPoint) -> Place | None:
        self._check()
        if point.lat == 0:
            return None
        return Place(location=point, address="Adres 2")


@pytest.fixture
def fake_places() -> Iterator[FakePlaces]:
    fake = FakePlaces()
    app.dependency_overrides[get_places_provider] = lambda: fake
    yield fake
    app.dependency_overrides.pop(get_places_provider, None)


async def test_places_endpoints(
    client: AsyncClient, fake_places: FakePlaces, passenger_headers: dict[str, str]
) -> None:
    response = await client.get(
        "/places/autocomplete",
        headers=passenger_headers,
        params={"input": "Rynek", "session_token": TOKEN, "lat": 50.1, "lng": 20.2},
    )
    assert response.json() == [
        {"place_id": "p1", "primary_text": "Rynek", "secondary_text": "50.1,20.2"}
    ]
    details = await client.get(
        "/places/p1", headers=passenger_headers, params={"session_token": TOKEN}
    )
    assert details.json()["address"] == "Adres 1"
    missing = await client.get(
        "/places/zzz", headers=passenger_headers, params={"session_token": TOKEN}
    )
    assert missing.status_code == 404
    reverse = await client.get(
        "/places/reverse", headers=passenger_headers, params={"lat": 49.9, "lng": 20.1}
    )
    assert reverse.json()["location"] == {"lat": 49.9, "lng": 20.1}
    nothing = await client.get(
        "/places/reverse", headers=passenger_headers, params={"lat": 0, "lng": 0}
    )
    assert nothing.status_code == 404


async def test_places_upstream_failure_is_503(
    client: AsyncClient, fake_places: FakePlaces, passenger_headers: dict[str, str]
) -> None:
    fake_places.fail = True
    for path, params in (
        ("/places/autocomplete", {"input": "abc", "session_token": TOKEN}),
        ("/places/p1", {"session_token": TOKEN}),
        ("/places/reverse", {"lat": 1, "lng": 1}),
    ):
        response = await client.get(path, headers=passenger_headers, params=params)
        assert response.status_code == 503, path


async def test_places_require_login(client: AsyncClient, fake_places: FakePlaces) -> None:
    response = await client.get("/places/reverse", params={"lat": 1, "lng": 1})
    assert response.status_code == 401
