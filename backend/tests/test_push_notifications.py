from datetime import UTC, datetime, timedelta
from typing import Any

import pytest
from httpx import AsyncClient
from sqlalchemy import select, update

from app import worker
from app.core.db import get_sessionmaker
from app.modules.rides import reservations
from app.modules.rides.models import Ride
from app.modules.users.models import DeviceToken
from tests.conftest import KRAKOW, WIELICZKA, TokenFactory, auth
from tests.dispatch_helpers import current, driver_headers, make_driver, order_now
from tests.fakes import FakeQueue

pytestmark = pytest.mark.integration

TOKEN = "fcm-token-" + "x" * 30


async def tokens_in_db() -> list[tuple[str, str, str]]:
    async with get_sessionmaker()() as session:
        rows = await session.execute(
            select(DeviceToken.token, DeviceToken.user_id, DeviceToken.app).order_by(
                DeviceToken.token
            )
        )
        return [tuple(r) for r in rows]  # type: ignore[misc]


async def test_device_token_registration_and_handover(
    client: AsyncClient, make_token: TokenFactory
) -> None:
    alice, bob = auth(make_token(sub="alice")), auth(make_token(sub="bob"))
    body = {"token": TOKEN, "platform": "android", "app": "passenger"}
    assert (await client.put("/me/device-tokens", headers=alice, json=body)).status_code == 204
    assert (await client.put("/me/device-tokens", headers=alice, json=body)).status_code == 204
    assert await tokens_in_db() == [(TOKEN, "alice", "passenger")]

    # The same phone logs into another account: the token follows the new user.
    moved = {**body, "app": "driver"}
    assert (await client.put("/me/device-tokens", headers=bob, json=moved)).status_code == 204
    assert await tokens_in_db() == [(TOKEN, "bob", "driver")]


async def test_device_token_validation(client: AsyncClient, make_token: TokenFactory) -> None:
    headers = auth(make_token())
    for body in (
        {"token": "short", "platform": "android", "app": "passenger"},
        {"token": TOKEN, "platform": "symbian", "app": "passenger"},
        {"token": TOKEN, "platform": "ios", "app": "other"},
    ):
        assert (
            await client.put("/me/device-tokens", headers=headers, json=body)
        ).status_code == 422
    assert (await client.put("/me/device-tokens", json={})).status_code == 401


@pytest.mark.usefixtures("seeded")
async def test_ride_events_push_to_closed_apps(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    make_token: TokenFactory,
    task_queue: FakeQueue,
) -> None:
    await make_driver("d1")
    ride = await order_now(client, passenger_headers)
    assert task_queue.push_titles("d1") == ["Nowe zlecenie"]
    assert task_queue.pushes[0][3]["ride_id"] == ride["id"]

    headers = driver_headers(make_token, "d1")
    offer = (await current(client, headers))["pending_offer"]
    await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=headers)
    late = await client.post(f"/drivers/me/offers/{offer['id']}/accept", headers=headers)
    assert late.status_code == 409
    for action in ("depart", "arrived"):
        await client.post(
            f"/drivers/me/rides/{ride['id']}/actions", headers=headers, json={"action": action}
        )
    # Exactly one push per event: the failed second accept did not queue anything.
    assert task_queue.push_titles("passenger-1") == ["Kierowca w drodze", "Kierowca na miejscu"]
    # `data` tells the app where to go when the notification is tapped.
    data = {(uid, title): d for uid, title, _, d in task_queue.pushes}
    assert data[("d1", "Nowe zlecenie")] == {
        "type": "offer.new",
        "offer_id": offer["id"],
        "ride_id": ride["id"],
    }
    assert data[("passenger-1", "Kierowca w drodze")] == {
        "type": "ride.driver_assigned",
        "ride_id": ride["id"],
    }
    assert data[("passenger-1", "Kierowca na miejscu")] == {
        "type": "ride.status",
        "ride_id": ride["id"],
        "status": "arrived",
    }
    # FCM accepts only string values in `data`.
    assert all(type(v) is str for _, _, _, d in task_queue.pushes for v in d.values())


@pytest.mark.usefixtures("seeded")
async def test_reservation_events_push(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    make_token: TokenFactory,
    task_queue: FakeQueue,
) -> None:
    await make_driver("d1")
    quote = await client.post(
        "/quotes",
        headers=passenger_headers,
        json={
            "pickup": WIELICZKA,
            "destination": KRAKOW,
            "scheduled_at": (datetime.now(UTC) + timedelta(hours=3)).isoformat(),
        },
    )
    ride = (
        await client.post(
            "/rides",
            headers=passenger_headers,
            json={"quote_id": quote.json()["id"], "payment_method": "cash"},
        )
    ).json()["ride"]
    await client.post(
        f"/drivers/me/scheduled-board/{ride['id']}/claim", headers=driver_headers(make_token, "d1")
    )
    assert task_queue.push_titles("passenger-1") == ["Kierowca przyjął rezerwację"]

    async with get_sessionmaker()() as session:
        await session.execute(
            update(Ride)
            .where(Ride.id == ride["id"])
            .values(scheduled_at=datetime.now(UTC) + timedelta(minutes=50))
        )
        await session.commit()
        await reservations.tick(session)
    assert task_queue.push_titles("d1") == ["Przypomnienie o rezerwacji"]


class RecordingSender:
    def __init__(self, invalid: list[str]) -> None:
        self.invalid = invalid
        self.sent: list[tuple[list[str], str]] = []

    def send(self, tokens: list[str], title: str, body: str, data: dict[str, str]) -> list[str]:
        self.sent.append((tokens, title))
        return self.invalid


async def test_delivery_sends_to_all_devices_and_forgets_dead_tokens(
    client: AsyncClient, make_token: TokenFactory, monkeypatch: pytest.MonkeyPatch
) -> None:
    headers = auth(make_token(sub="u1"))
    for token in ("token-phone-aaaaaaaa", "token-tablet-bbbbbbbb"):
        await client.put(
            "/me/device-tokens",
            headers=headers,
            json={"token": token, "platform": "android", "app": "passenger"},
        )
    sender = RecordingSender(invalid=["token-tablet-bbbbbbbb"])
    monkeypatch.setattr(worker, "get_push_sender", lambda: sender)
    async with get_sessionmaker()() as session:
        assert await worker.deliver_push(session, "u1", "Tytuł", "Treść", {"a": "b"}) == 1
        assert await worker.deliver_push(session, "nobody", "T", "B", {}) == 0
    assert sorted(sender.sent[0][0]) == ["token-phone-aaaaaaaa", "token-tablet-bbbbbbbb"]
    assert [t for t, _, _ in await tokens_in_db()] == ["token-phone-aaaaaaaa"]


def test_push_task_runs_in_its_own_loop(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(worker, "get_push_sender", lambda: RecordingSender([]))
    assert worker.send_push("nobody", "T", "B", {}) == 0


async def test_device_token_unregistration(client: AsyncClient, make_token: TokenFactory) -> None:
    alice, bob = auth(make_token(sub="alice")), auth(make_token(sub="bob"))
    body = {"token": TOKEN, "platform": "android", "app": "passenger"}
    await client.put("/me/device-tokens", headers=alice, json=body)

    # Someone else's token is not removed (and the answer does not reveal that it exists).
    assert (await client.delete(f"/me/device-tokens/{TOKEN}", headers=bob)).status_code == 204
    assert await tokens_in_db() == [(TOKEN, "alice", "passenger")]

    assert (await client.delete(f"/me/device-tokens/{TOKEN}", headers=alice)).status_code == 204
    assert await tokens_in_db() == []
    # Idempotent: a repeated logout is fine.
    assert (await client.delete(f"/me/device-tokens/{TOKEN}", headers=alice)).status_code == 204
    assert (await client.delete("/me/device-tokens/short", headers=alice)).status_code == 422
    assert (await client.delete(f"/me/device-tokens/{TOKEN}")).status_code == 401


@pytest.mark.usefixtures("seeded")
async def test_broker_outage_does_not_fail_the_request(
    client: AsyncClient,
    passenger_headers: dict[str, str],
    task_queue: FakeQueue,
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
) -> None:
    async def broken_send_push(*args: Any) -> None:
        raise ConnectionError("broker down")

    monkeypatch.setattr(task_queue, "send_push", broken_send_push)
    await make_driver("d1")

    ride = await order_now(client, passenger_headers)  # the push to d1 cannot be queued

    assert task_queue.pushes == []
    assert "could not queue push for d1" in caplog.text
    fetched = await client.get(f"/rides/{ride['id']}", headers=passenger_headers)
    assert fetched.status_code == 200
    assert fetched.json()["id"] == ride["id"]
