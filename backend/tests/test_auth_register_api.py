"""POST /api/v1/auth/register through the HTTP client (public endpoint, fake Keycloak)."""

from collections.abc import Iterator
from typing import Any

import pytest
from httpx import AsyncClient

from app.core import keycloak_admin
from app.core.keycloak_admin import (
    IdentityAdminError,
    PasswordRejectedError,
    UserAlreadyExistsError,
    get_identity_admin_or_503,
)
from app.main import app
from tests.fakes import FakeIdentity

pytestmark = pytest.mark.integration

URL = "/api/v1/auth/register"
BODY: dict[str, Any] = {
    "email": "Anna@Example.com",
    "password": "tajne1234",
    "first_name": "Anna",
    "last_name": "Nowak",
    "phone": "+48 600 100 200",
}


@pytest.fixture
def identity() -> Iterator[FakeIdentity]:
    fake = FakeIdentity()
    app.dependency_overrides[get_identity_admin_or_503] = lambda: fake
    yield fake
    app.dependency_overrides.pop(get_identity_admin_or_503, None)


async def test_register_creates_account_without_authentication(
    client: AsyncClient, identity: FakeIdentity
) -> None:
    response = await client.post(URL, json=BODY)
    assert response.status_code == 201
    assert response.json() == {"user_id": "kc-user-1"}
    assert identity.created[0]["email"] == "anna@example.com"
    assert identity.created[0]["phone"] == "+48 600 100 200"
    assert identity.granted == []  # roles come from default-roles-podwozka, never from here


async def test_register_returns_409_when_email_taken(
    client: AsyncClient, identity: FakeIdentity
) -> None:
    identity.create_error = UserAlreadyExistsError("dup")
    response = await client.post(URL, json=BODY)
    assert response.status_code == 409
    assert response.json()["detail"] == "Konto z tym adresem e-mail już istnieje"


async def test_register_returns_422_when_keycloak_rejects_password(
    client: AsyncClient, identity: FakeIdentity
) -> None:
    identity.create_error = PasswordRejectedError("policy")
    response = await client.post(URL, json=BODY)
    assert response.status_code == 422
    assert "Hasło" in response.json()["detail"]


@pytest.mark.parametrize(
    "patch",
    [{"password": "same-litery"}, {"password": "1234567"}, {"email": "zly"}, {"first_name": " "}],
)
async def test_register_returns_422_for_invalid_input_without_calling_keycloak(
    client: AsyncClient, identity: FakeIdentity, patch: dict[str, str]
) -> None:
    response = await client.post(URL, json={**BODY, **patch})
    assert response.status_code == 422
    assert identity.created == []


async def test_register_hides_keycloak_failure_behind_503(
    client: AsyncClient, identity: FakeIdentity
) -> None:
    identity.create_error = IdentityAdminError("connect refused kc:8080")
    response = await client.post(URL, json=BODY)
    assert response.status_code == 503
    assert "kc:8080" not in response.text


async def test_register_returns_503_when_service_account_not_configured(
    client: AsyncClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    def unconfigured() -> None:
        raise IdentityAdminError("not set")

    monkeypatch.setattr(keycloak_admin, "get_identity_admin", unconfigured)
    response = await client.post(URL, json=BODY)
    assert response.status_code == 503


async def test_register_limits_attempts_per_ip(client: AsyncClient, identity: FakeIdentity) -> None:
    for i in range(5):
        ok = await client.post(URL, json={**BODY, "email": f"u{i}@example.com"})
        assert ok.status_code == 201
    blocked = await client.post(URL, json={**BODY, "email": "u6@example.com"})
    assert blocked.status_code == 429
    assert blocked.json()["detail"] == "Zbyt wiele prób rejestracji. Spróbuj później."
    assert len(identity.created) == 5
