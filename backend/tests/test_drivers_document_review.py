from collections.abc import Iterator
from datetime import date, timedelta

import pytest
from httpx import AsyncClient

from app.core.keycloak_admin import get_identity_admin_or_503
from app.main import app
from app.modules.drivers import service
from app.modules.drivers.storage import get_storage_or_503
from tests.conftest import TokenFactory, auth
from tests.fakes import FakeIdentity, FakeStorage
from tests.test_drivers_onboarding import DOC_TYPES, apply, submitted, upload

pytestmark = [pytest.mark.integration, pytest.mark.usefixtures("seeded")]


@pytest.fixture
def storage() -> Iterator[FakeStorage]:
    fake = FakeStorage()
    app.dependency_overrides[get_storage_or_503] = lambda: fake
    yield fake
    app.dependency_overrides.pop(get_storage_or_503, None)


@pytest.fixture
def identity() -> Iterator[FakeIdentity]:
    fake = FakeIdentity()
    app.dependency_overrides[get_identity_admin_or_503] = lambda: fake
    yield fake
    app.dependency_overrides.pop(get_identity_admin_or_503, None)


@pytest.fixture
def applicant(make_token: TokenFactory) -> dict[str, str]:
    return auth(make_token(sub="applicant-1", client="driver-app", name="Adam Kierowca"))


def reject_url(document_id: str, user_id: str = "applicant-1") -> str:
    return f"/admin/drivers/{user_id}/documents/{document_id}/reject"


def doc_of(profile: dict, doc_type: str) -> dict:
    return next(d for d in profile["documents"] if d["type"] == doc_type)


async def reject_doc(
    client: AsyncClient, admin: dict[str, str], document_id: str, reason: str = "nieczytelna"
) -> dict:
    response = await client.post(reject_url(document_id), headers=admin, json={"reason": reason})
    assert response.status_code == 200, response.text
    return response.json()


# --- Bug: resubmission from REJECTED ---


async def test_rejected_driver_can_resubmit_after_replacing_document_without_editing_application(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    await submitted(client, applicant, storage)
    rejected = await client.post(
        "/admin/drivers/applicant-1/reject", headers=admin_headers, json={"reason": "Zdjęcie"}
    )
    assert rejected.json()["status"] == "rejected"
    await upload(client, applicant, storage, "driver_photo")

    response = await client.post("/drivers/me/application/submit", headers=applicant)
    assert response.status_code == 200, response.text
    assert response.json()["status"] == "pending"
    assert response.json()["rejection_reason"] is None


# --- Permissions ---


async def test_reject_document_requires_admin(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    passenger_headers: dict[str, str],
) -> None:
    profile = await submitted(client, applicant, storage)
    url = reject_url(doc_of(profile, "insurance_oc")["id"])
    body = {"reason": "nieczytelna"}
    assert (await client.post(url, json=body)).status_code == 401
    assert (await client.post(url, headers=passenger_headers, json=body)).status_code == 403
    assert (await client.post(url, headers=applicant, json=body)).status_code == 403


# --- Rejecting documents ---


async def test_admin_rejects_one_document_and_driver_sees_comment(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    profile = await submitted(client, applicant, storage)
    body = await reject_doc(client, admin_headers, doc_of(profile, "insurance_oc")["id"])
    assert body["status"] == "rejected"
    assert body["rejection_reason"] == "Popraw dokumenty: Polisa OC (nieczytelna)"
    oc = doc_of(body, "insurance_oc")
    assert oc["status"] == "rejected" and oc["review_comment"] == "nieczytelna"
    assert doc_of(body, "driver_photo")["status"] == "uploaded"

    mine = (await client.get("/drivers/me", headers=applicant)).json()
    assert doc_of(mine, "insurance_oc")["review_comment"] == "nieczytelna"
    assert mine["rejection_reason"] == "Popraw dokumenty: Polisa OC (nieczytelna)"


async def test_admin_rejects_two_documents_in_a_row(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    profile = await submitted(client, applicant, storage)
    await reject_doc(client, admin_headers, doc_of(profile, "insurance_oc")["id"], "nieczytelna")
    body = await reject_doc(
        client, admin_headers, doc_of(profile, "driving_license")["id"], "ucięty róg"
    )
    assert body["status"] == "rejected"
    reason = body["rejection_reason"]
    assert reason.startswith("Popraw dokumenty: ")
    assert "Polisa OC (nieczytelna)" in reason and "Prawo jazdy (ucięty róg)" in reason


async def test_document_reason_is_truncated_to_500_characters(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    profile = await submitted(client, applicant, storage)
    await reject_doc(client, admin_headers, doc_of(profile, "insurance_oc")["id"], "a" * 500)
    body = await reject_doc(client, admin_headers, doc_of(profile, "driver_photo")["id"], "b" * 500)
    assert len(body["rejection_reason"]) == 500


async def test_document_rejection_keeps_the_admins_own_reason(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    profile = await submitted(client, applicant, storage)
    await client.post(
        "/admin/drivers/applicant-1/reject",
        headers=admin_headers,
        json={"reason": "Brak zgody gminy"},
    )
    first = await reject_doc(client, admin_headers, doc_of(profile, "insurance_oc")["id"])
    assert "Brak zgody gminy" in first["rejection_reason"]
    assert "Polisa OC (nieczytelna)" in first["rejection_reason"]
    second = await reject_doc(
        client, admin_headers, doc_of(profile, "driver_photo")["id"], "ciemne"
    )
    reason = second["rejection_reason"]
    assert reason.count("Brak zgody gminy") == 1
    assert "Polisa OC (nieczytelna)" in reason and "Zdjęcie kierowcy (ciemne)" in reason


async def test_reject_unknown_or_foreign_document_is_404(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
    make_token: TokenFactory,
) -> None:
    profile = await submitted(client, applicant, storage)
    other = auth(make_token(sub="applicant-2", client="driver-app"))
    await submitted(client, other, storage)
    body = {"reason": "nieczytelna"}
    missing = await client.post(
        reject_url("00000000-0000-0000-0000-000000000000"), headers=admin_headers, json=body
    )
    assert missing.status_code == 404
    foreign = await client.post(
        reject_url(doc_of(profile, "insurance_oc")["id"], "applicant-2"),
        headers=admin_headers,
        json=body,
    )
    assert foreign.status_code == 404
    no_driver = await client.post(
        reject_url(doc_of(profile, "insurance_oc")["id"], "nobody"),
        headers=admin_headers,
        json=body,
    )
    assert no_driver.status_code == 404


async def test_reject_replaced_or_not_uploaded_or_rejected_document_is_409(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    profile = await submitted(client, applicant, storage)
    old_photo = doc_of(profile, "driver_photo")["id"]
    oc = doc_of(profile, "insurance_oc")["id"]
    await reject_doc(client, admin_headers, oc)
    again = await client.post(reject_url(oc), headers=admin_headers, json={"reason": "jeszcze raz"})
    assert again.status_code == 409  # already rejected

    await reject_doc(client, admin_headers, old_photo)
    new_photo = await upload(client, applicant, storage, "driver_photo")
    replaced = await client.post(
        reject_url(old_photo), headers=admin_headers, json={"reason": "stare"}
    )
    assert replaced.status_code == 409  # replaced, not current any more

    slot = await client.post(
        "/drivers/me/documents",
        headers=applicant,
        json={"type": "driver_photo", "content_type": "image/jpeg", "size_bytes": 10},
    )
    waiting = await client.post(
        reject_url(slot.json()["document_id"]), headers=admin_headers, json={"reason": "puste"}
    )
    assert waiting.status_code == 409  # not uploaded yet
    assert new_photo["status"] == "uploaded"


async def test_reject_document_of_approved_driver_is_409(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    identity: FakeIdentity,
    admin_headers: dict[str, str],
) -> None:
    profile = await submitted(client, applicant, storage)
    await client.post("/admin/drivers/applicant-1/approve", headers=admin_headers)
    response = await client.post(
        reject_url(doc_of(profile, "insurance_oc")["id"]),
        headers=admin_headers,
        json={"reason": "nieczytelna"},
    )
    assert response.status_code == 409


# --- Replacing and resubmitting ---


async def test_driver_replaces_only_rejected_document_and_resubmits(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    admin_headers: dict[str, str],
) -> None:
    profile = await submitted(client, applicant, storage)
    license_before = doc_of(profile, "driving_license")["id"]
    await reject_doc(client, admin_headers, doc_of(profile, "insurance_oc")["id"])

    response = await client.post("/drivers/me/application/submit", headers=applicant)
    assert response.status_code == 422  # rejected document is still missing
    assert "insurance_oc" in response.json()["detail"]

    await upload(client, applicant, storage, "insurance_oc")
    response = await client.post("/drivers/me/application/submit", headers=applicant)
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["status"] == "pending" and body["rejection_reason"] is None
    assert doc_of(body, "driving_license")["id"] == license_before
    assert {d["status"] for d in body["documents"]} == {"uploaded"}


async def test_full_cycle_application_rejection_replacement_and_approval(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    identity: FakeIdentity,
    admin_headers: dict[str, str],
) -> None:
    profile = await submitted(client, applicant, storage)
    await reject_doc(client, admin_headers, doc_of(profile, "driver_photo")["id"], "za ciemne")
    await upload(client, applicant, storage, "driver_photo")
    assert (
        await client.post("/drivers/me/application/submit", headers=applicant)
    ).status_code == 200

    approved = await client.post("/admin/drivers/applicant-1/approve", headers=admin_headers)
    assert approved.status_code == 200, approved.text
    assert approved.json()["status"] == "approved"
    assert {d["status"] for d in approved.json()["documents"]} == {"accepted"}
    assert identity.granted == [("applicant-1", "driver")]


# --- Expiry ---


@pytest.fixture
def today(monkeypatch: pytest.MonkeyPatch) -> date:
    fixed = date(2030, 6, 15)
    monkeypatch.setattr(service, "today", lambda: fixed)
    return fixed


async def upload_all(
    client: AsyncClient, headers: dict[str, str], storage: FakeStorage, oc_expires: date | None
) -> None:
    await apply(client, headers)
    for doc_type in DOC_TYPES:
        extra = (
            {"expires_on": oc_expires.isoformat()}
            if doc_type == "insurance_oc" and oc_expires
            else {}
        )
        await upload(client, headers, storage, doc_type, **extra)


async def set_expiry(document_id: str, value: date | None) -> None:
    import uuid

    from app.core.db import get_sessionmaker
    from app.modules.drivers.models import DriverDocument as DocumentRow

    async with get_sessionmaker()() as session:
        row = await session.get(DocumentRow, uuid.UUID(document_id))
        assert row is not None
        row.expires_on = value
        await session.commit()


async def test_submit_expiry_boundary(
    client: AsyncClient, applicant: dict[str, str], storage: FakeStorage, today: date
) -> None:
    await upload_all(client, applicant, storage, today)  # valid through today
    profile = (await client.get("/drivers/me", headers=applicant)).json()
    oc = doc_of(profile, "insurance_oc")["id"]

    await set_expiry(oc, today - timedelta(days=1))
    expired = await client.post("/drivers/me/application/submit", headers=applicant)
    assert expired.status_code == 422
    assert "Polisa OC" in expired.json()["detail"]

    await set_expiry(oc, today)
    ok = await client.post("/drivers/me/application/submit", headers=applicant)
    assert ok.status_code == 200, ok.text


async def test_submit_allows_documents_without_expiry(
    client: AsyncClient, applicant: dict[str, str], storage: FakeStorage, today: date
) -> None:
    await upload_all(client, applicant, storage, None)
    response = await client.post("/drivers/me/application/submit", headers=applicant)
    assert response.status_code == 200


async def test_approve_refuses_expired_document_without_calling_keycloak(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    identity: FakeIdentity,
    admin_headers: dict[str, str],
    today: date,
) -> None:
    await upload_all(client, applicant, storage, today)
    profile = (await client.post("/drivers/me/application/submit", headers=applicant)).json()
    oc = doc_of(profile, "insurance_oc")["id"]

    await set_expiry(oc, today - timedelta(days=1))
    refused = await client.post("/admin/drivers/applicant-1/approve", headers=admin_headers)
    assert refused.status_code == 409
    assert "Polisa OC" in refused.json()["detail"]
    assert identity.granted == []
    details = (await client.get("/admin/drivers/applicant-1", headers=admin_headers)).json()
    assert details["status"] == "pending"

    await set_expiry(oc, today)  # valid through today
    ok = await client.post("/admin/drivers/applicant-1/approve", headers=admin_headers)
    assert ok.status_code == 200, ok.text
    assert identity.granted == [("applicant-1", "driver")]


async def test_approve_allows_document_without_expiry(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    identity: FakeIdentity,
    admin_headers: dict[str, str],
    today: date,
) -> None:
    await submitted(client, applicant, storage)
    ok = await client.post("/admin/drivers/applicant-1/approve", headers=admin_headers)
    assert ok.status_code == 200


async def test_suspended_driver_with_expired_document_can_be_restored(
    client: AsyncClient,
    applicant: dict[str, str],
    storage: FakeStorage,
    identity: FakeIdentity,
    admin_headers: dict[str, str],
    today: date,
) -> None:
    await upload_all(client, applicant, storage, today)
    profile = (await client.post("/drivers/me/application/submit", headers=applicant)).json()
    await client.post("/admin/drivers/applicant-1/approve", headers=admin_headers)
    await client.post(
        "/admin/drivers/applicant-1/suspend", headers=admin_headers, json={"reason": "Skargi"}
    )
    await set_expiry(doc_of(profile, "insurance_oc")["id"], today - timedelta(days=30))

    restored = await client.post("/admin/drivers/applicant-1/approve", headers=admin_headers)
    assert restored.status_code == 200, restored.text
    assert restored.json()["status"] == "approved"
