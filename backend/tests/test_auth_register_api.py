"""POST /api/v1/auth/register through the HTTP client (public endpoint, fake Keycloak)."""

from collections.abc import Iterator
from typing import Any

import pytest
from httpx import AsyncClient
from sqlalchemy import func, select

from app.core import keycloak_admin
from app.core.db import get_sessionmaker
from app.core.keycloak_admin import (
    IdentityAdminError,
    PasswordRejectedError,
    UserAlreadyExistsError,
    get_identity_admin_or_503,
)
from app.main import app
from app.modules.users import service as users_service
from app.modules.users.models import User
from tests.conftest import TokenFactory, auth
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
    assert identity.granted == []  # roles come from default-roles-podwozka, never from here


async def test_register_returns_409_when_email_taken(
    client: AsyncClient, identity: FakeIdentity
) -> None:
    identity.create_error = UserAlreadyExistsError("dup")
    response = await client.post(URL, json=BODY)
    assert response.status_code == 409
    assert response.json()["detail"] == "Konto z tym adresem e-mail już istnieje"


async def test_register_returns_409_when_phone_taken_without_calling_keycloak(
    client: AsyncClient, identity: FakeIdentity
) -> None:
    async with get_sessionmaker()() as session:
        session.add(User(id="other", phone="+48600100200", phone_verified=False))
        await session.commit()
    response = await client.post(URL, json=BODY)
    assert response.status_code == 409
    assert response.json()["detail"] == "Konto z tym numerem telefonu już istnieje"
    assert identity.created == []


async def test_register_phone_race_deletes_keycloak_user_and_returns_409(
    client: AsyncClient, identity: FakeIdentity, monkeypatch: pytest.MonkeyPatch
) -> None:
    async with get_sessionmaker()() as session:
        session.add(User(id="other", phone="+48600100200", phone_verified=False))
        await session.commit()

    async def not_taken(*args: Any, **kwargs: Any) -> bool:
        return False  # the check passed, the concurrent insert wins afterwards

    monkeypatch.setattr(users_service, "phone_taken", not_taken)
    response = await client.post(URL, json=BODY)
    assert response.status_code == 409
    assert response.json()["detail"] == "Konto z tym numerem telefonu już istnieje"
    assert identity.deleted == ["kc-user-1"]
    async with get_sessionmaker()() as session:
        assert await session.get(User, "kc-user-1") is None


async def test_register_allows_phone_of_deleted_account(
    client: AsyncClient, identity: FakeIdentity
) -> None:
    async with get_sessionmaker()() as session:
        session.add(
            User(id="gone", phone="+48600100200", phone_verified=False, deleted_at=func.now())
        )
        await session.commit()
    assert (await client.post(URL, json=BODY)).status_code == 201


async def test_register_returns_422_when_keycloak_rejects_password(
    client: AsyncClient, identity: FakeIdentity
) -> None:
    identity.create_error = PasswordRejectedError("policy")
    response = await client.post(URL, json=BODY)
    assert response.status_code == 422
    assert "Hasło" in response.json()["detail"]


@pytest.mark.parametrize(
    "patch",
    [
        {"password": "same-litery"},
        {"password": "1234567"},
        {"email": "zly"},
        {"first_name": " "},
        {"phone": "12ab"},
    ],
)
async def test_register_returns_422_for_invalid_input_without_calling_keycloak(
    client: AsyncClient, identity: FakeIdentity, patch: dict[str, str]
) -> None:
    response = await client.post(URL, json={**BODY, **patch})
    assert response.status_code == 422
    assert identity.created == []


async def test_register_requires_phone(client: AsyncClient, identity: FakeIdentity) -> None:
    body = {k: v for k, v in BODY.items() if k != "phone"}
    response = await client.post(URL, json=body)
    assert response.status_code == 422
    assert identity.created == []


async def test_register_rejects_invalid_phone_with_polish_message(
    client: AsyncClient, identity: FakeIdentity
) -> None:
    response = await client.post(URL, json={**BODY, "phone": "abc"})
    assert response.status_code == 422
    assert "Nieprawidłowy numer telefonu" in response.text


@pytest.mark.parametrize("phone", ["600700800", "600-700-800", "+48 600 700 800"])
async def test_register_creates_complete_profile_readable_through_me(
    client: AsyncClient, identity: FakeIdentity, make_token: TokenFactory, phone: str
) -> None:
    response = await client.post(URL, json={**BODY, "phone": phone})
    assert response.status_code == 201
    user_id = response.json()["user_id"]
    async with get_sessionmaker()() as session:
        row = (await session.execute(select(User).where(User.id == user_id))).scalar_one()
    assert (row.email, row.full_name, row.phone, row.phone_verified) == (
        "anna@example.com",
        "Anna Nowak",
        "+48600700800",
        False,
    )
    token = make_token(sub=user_id, email="anna@example.com", name=None)
    me = await client.get("/me", headers=auth(token))
    assert me.status_code == 200
    assert me.json()["full_name"] == "Anna Nowak"
    assert me.json()["phone"] == "+48600700800"


async def test_register_returns_201_when_profile_insert_fails(
    client: AsyncClient, identity: FakeIdentity, monkeypatch: pytest.MonkeyPatch
) -> None:
    async def broken(*args: Any, **kwargs: Any) -> None:
        raise RuntimeError("db down")

    monkeypatch.setattr(users_service, "create_registered_user", broken)
    response = await client.post(URL, json=BODY)
    assert response.status_code == 201
    assert response.json() == {"user_id": "kc-user-1"}
    async with get_sessionmaker()() as session:
        assert await session.get(User, "kc-user-1") is None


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
        ok = await client.post(
            URL, json={**BODY, "email": f"u{i}@example.com", "phone": f"60010030{i}"}
        )
        assert ok.status_code == 201
    blocked = await client.post(URL, json={**BODY, "email": "u6@example.com"})
    assert blocked.status_code == 429
    assert blocked.json()["detail"] == "Zbyt wiele prób rejestracji. Spróbuj później."
    assert len(identity.created) == 5
