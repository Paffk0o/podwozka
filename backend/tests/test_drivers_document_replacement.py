"""An approved driver replaces a document; the old one stays in force until the admin accepts."""

import uuid
from collections.abc import Iterator
from datetime import date, timedelta

import pytest
from httpx import AsyncClient

from app.core.keycloak_admin import get_identity_admin_or_503
from app.main import app
from app.modules.drivers import service
from app.modules.drivers.storage import get_storage_or_503
from tests.conftest import TokenFactory, auth
from tests.dispatch_helpers import region_id
from tests.fakes import FakeIdentity, FakeStorage
from tests.test_drivers_document_review import doc_of, set_expiry
from tests.test_drivers_onboarding import submitted, upload

pytestmark = [pytest.mark.integration, pytest.mark.usefixtures("seeded")]


@pytest.fixture
def storage() -> Iterator[FakeStorage]:
    fake = FakeStorage()
    app.dependency_overrides[get_storage_or_503] = lambda: fake
    yield fake
    app.dependency_overrides.pop(get_storage_or_503, None)


@pytest.fixture(autouse=True)
def identity() -> Iterator[FakeIdentity]:
    fake = FakeIdentity()
    app.dependency_overrides[get_identity_admin_or_503] = lambda: fake
    yield fake
    app.dependency_overrides.pop(get_identity_admin_or_503, None)


@pytest.fixture
def today(monkeypatch: pytest.MonkeyPatch) -> date:
    fixed = date(2030, 6, 15)
    monkeypatch.setattr(service, "today", lambda: fixed)
    return fixed


@pytest.fixture
def applicant(make_token: TokenFactory) -> dict[str, str]:
    return auth(make_token(sub="applicant-1", client="driver-app", name="Adam Kierowca"))


def accept_url(document_id: str, user_id: str = "applicant-1") -> str:
    return f"/admin/drivers/{user_id}/documents/{document_id}/accept"


def reject_url(document_id: str) -> str:
    return f"/admin/drivers/applicant-1/documents/{document_id}/reject"


async def approved(
    client: AsyncClient, applicant: dict[str, str], storage: FakeStorage, admin: dict[str, str]
) -> dict:
    await submitted(client, applicant, storage)
    response = await client.post("/admin/drivers/applicant-1/approve", headers=admin)
    assert response.status_code == 200, response.text
    assert all(d["status"] == "accepted" for d in response.json()["documents"])
    return response.json()  # type: ignore[no-any-return]


def all_of(profile: dict, doc_type: str) -> list[dict]:
    return [d for d in profile["documents"] if d["type"] == doc_type]


async def test_full_replacement_cycle_keeps_old_document_until_accepted(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
    today: date,
) -> None:
    before = await approved(client, applicant, storage, admin_headers)
    old_id = doc_of(before, "insurance_oc")["id"]

    new = await upload(
        client,
        applicant,
        storage,
        "insurance_oc",
        expires_on=(today + timedelta(days=365)).isoformat(),
    )
    assert new["status"] == "uploaded"
    mine = (await client.get("/drivers/me", headers=applicant)).json()
    assert mine["status"] == "approved"
    states = {d["id"]: d["status"] for d in all_of(mine, "insurance_oc")}
    assert states == {old_id: "accepted", new["id"]: "uploaded"}
    seen_by_admin = (await client.get("/admin/drivers/applicant-1", headers=admin_headers)).json()
    assert len(all_of(seen_by_admin, "insurance_oc")) == 2

    accepted = await client.post(accept_url(new["id"]), headers=admin_headers)
    assert accepted.status_code == 200, accepted.text
    current = all_of(accepted.json(), "insurance_oc")
    assert [(d["id"], d["status"]) for d in current] == [(new["id"], "accepted")]
    assert accepted.json()["status"] == "approved"


async def test_new_upload_replaces_older_pending_and_rejected_replacements_only(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    before = await approved(client, applicant, storage, admin_headers)
    old_id = doc_of(before, "insurance_oc")["id"]
    first = await upload(client, applicant, storage, "insurance_oc")
    await client.post(reject_url(first["id"]), headers=admin_headers, json={"reason": "rozmyte"})
    second = await upload(client, applicant, storage, "insurance_oc")
    third = await upload(client, applicant, storage, "insurance_oc")

    mine = (await client.get("/drivers/me", headers=applicant)).json()
    ids = {d["id"] for d in all_of(mine, "insurance_oc")}
    assert ids == {old_id, third["id"]}
    assert second["id"] not in ids and first["id"] not in ids


async def test_rejecting_a_replacement_keeps_driver_status_and_old_document(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    before = await approved(client, applicant, storage, admin_headers)
    old_id = doc_of(before, "insurance_oc")["id"]
    new = await upload(client, applicant, storage, "insurance_oc")

    response = await client.post(
        reject_url(new["id"]), headers=admin_headers, json={"reason": "nieczytelna"}
    )
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["status"] == "approved" and body["rejection_reason"] is None
    by_id = {d["id"]: d for d in all_of(body, "insurance_oc")}
    assert by_id[old_id]["status"] == "accepted"
    assert by_id[new["id"]]["status"] == "rejected"
    assert by_id[new["id"]]["review_comment"] == "nieczytelna"
    assert (await client.get("/drivers/me", headers=applicant)).json()["status"] == "approved"


async def test_accepted_document_of_approved_driver_cannot_be_rejected(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    before = await approved(client, applicant, storage, admin_headers)
    response = await client.post(
        reject_url(doc_of(before, "insurance_oc")["id"]),
        headers=admin_headers,
        json={"reason": "nieczytelna"},
    )
    assert response.status_code == 409


async def test_accept_document_requires_admin(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
    passenger_headers: dict[str, str],
) -> None:
    await approved(client, applicant, storage, admin_headers)
    new = await upload(client, applicant, storage, "insurance_oc")
    url = accept_url(new["id"])
    assert (await client.post(url)).status_code == 401
    assert (await client.post(url, headers=passenger_headers)).status_code == 403
    assert (await client.post(url, headers=applicant)).status_code == 403


async def test_accept_document_unknown_or_foreign_is_404(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
    make_token: TokenFactory,
) -> None:
    await approved(client, applicant, storage, admin_headers)
    new = await upload(client, applicant, storage, "insurance_oc")
    missing = await client.post(accept_url(str(uuid.uuid4())), headers=admin_headers)
    assert missing.status_code == 404
    foreign = await client.post(accept_url(new["id"], "nobody"), headers=admin_headers)
    assert foreign.status_code == 404


async def test_accept_document_conflicts(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    before = await approved(client, applicant, storage, admin_headers)
    old_id = doc_of(before, "insurance_oc")["id"]
    assert (await client.post(accept_url(old_id), headers=admin_headers)).status_code == 409

    first = await upload(client, applicant, storage, "insurance_oc")
    await upload(client, applicant, storage, "insurance_oc")  # `first` is no longer current
    assert (await client.post(accept_url(first["id"]), headers=admin_headers)).status_code == 409


async def test_accept_document_refused_for_pending_profile(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    profile = await submitted(client, applicant, storage)
    response = await client.post(
        accept_url(doc_of(profile, "insurance_oc")["id"]), headers=admin_headers
    )
    assert response.status_code == 409


async def test_expired_replacement_cannot_be_accepted(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
    today: date,
) -> None:
    await approved(client, applicant, storage, admin_headers)
    new = await upload(client, applicant, storage, "insurance_oc", expires_on=today.isoformat())
    await set_expiry(new["id"], today - timedelta(days=1))
    response = await client.post(accept_url(new["id"]), headers=admin_headers)
    assert response.status_code == 409
    assert "Polisa OC" in response.json()["detail"]
    await set_expiry(new["id"], today)  # valid through today
    assert (await client.post(accept_url(new["id"]), headers=admin_headers)).status_code == 200


async def test_pending_and_suspended_driver_cannot_send_documents(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    body = {"type": "insurance_oc", "content_type": "image/jpeg", "size_bytes": 10}
    await submitted(client, applicant, storage)
    pending = await client.post("/drivers/me/documents", headers=applicant, json=body)
    assert pending.status_code == 409

    await client.post("/admin/drivers/applicant-1/approve", headers=admin_headers)
    suspended = await client.post(
        "/admin/drivers/applicant-1/suspend", headers=admin_headers, json={"reason": "skargi"}
    )
    assert suspended.status_code == 200, suspended.text
    assert (
        await client.post("/drivers/me/documents", headers=applicant, json=body)
    ).status_code == 409


async def test_approved_driver_cannot_edit_the_application(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    await approved(client, applicant, storage, admin_headers)
    response = await client.put(
        "/drivers/me/application",
        headers=applicant,
        json={
            "region_id": str(await region_id()),
            "vehicle": {"make": "A", "model": "B", "color": "c", "plate": "KR1", "seats": 4},
        },
    )
    assert response.status_code == 409


async def test_restoring_suspended_driver_leaves_pending_replacement_for_review(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    before = await approved(client, applicant, storage, admin_headers)
    old_id = doc_of(before, "insurance_oc")["id"]
    new = await upload(client, applicant, storage, "insurance_oc")
    suspended = await client.post(
        "/admin/drivers/applicant-1/suspend", headers=admin_headers, json={"reason": "skargi"}
    )
    assert suspended.status_code == 200, suspended.text

    restored = await client.post("/admin/drivers/applicant-1/approve", headers=admin_headers)
    assert restored.status_code == 200, restored.text
    states = {d["id"]: d["status"] for d in all_of(restored.json(), "insurance_oc")}
    assert states == {old_id: "accepted", new["id"]: "uploaded"}

    # A suspended driver's replacement can also be reviewed.
    again = await client.post(
        "/admin/drivers/applicant-1/suspend", headers=admin_headers, json={"reason": "skargi"}
    )
    assert again.status_code == 200
    accepted = await client.post(accept_url(new["id"]), headers=admin_headers)
    assert accepted.status_code == 200, accepted.text
    assert [d["id"] for d in all_of(accepted.json(), "insurance_oc")] == [new["id"]]
    assert accepted.json()["status"] == "suspended"


async def test_documents_to_review_filter_lists_only_drivers_with_pending_replacement(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    await approved(client, applicant, storage, admin_headers)
    url = "/admin/drivers?documents_to_review=true"
    empty = (await client.get(url, headers=admin_headers)).json()
    assert empty["total"] == 0 and empty["items"] == []

    new = await upload(client, applicant, storage, "insurance_oc")
    found = (await client.get(url, headers=admin_headers)).json()
    assert found["total"] == 1
    assert found["items"][0]["user_id"] == "applicant-1"
    wieliczka = str(await region_id())
    other = str(await region_id("Gmina Niepołomice"))
    assert (await client.get(f"{url}&region_id={wieliczka}", headers=admin_headers)).json()[
        "total"
    ] == 1
    assert (await client.get(f"{url}&region_id={other}", headers=admin_headers)).json()[
        "total"
    ] == 0
    everyone = (await client.get("/admin/drivers", headers=admin_headers)).json()
    assert everyone["total"] == 1

    await client.post(accept_url(new["id"]), headers=admin_headers)
    assert (await client.get(url, headers=admin_headers)).json()["total"] == 0
