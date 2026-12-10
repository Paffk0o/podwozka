"""POST /api/v1/auth/register: no secret leaks, Keycloak outages, phone formats, Redis outage,
and the rule that registration never grants roles (real Postgres/Redis, Keycloak faked)."""

import json
from collections.abc import Callable, Iterator
from typing import Any

import httpx
import pytest
from httpx import AsyncClient
from sqlalchemy import func, select

from app.core.db import get_sessionmaker
from app.core.keycloak_admin import KeycloakAdmin, get_identity_admin_or_503
from app.main import app
from app.modules.auth import router as auth_router
from app.modules.users.models import User
from tests.conftest import TokenFactory, auth
from tests.fakes import FakeIdentity

pytestmark = pytest.mark.integration

URL = "/api/v1/auth/register"
PASSWORD = "Sekret-Haslo-9137"
BODY: dict[str, Any] = {
    "email": "anna@example.com",
    "password": PASSWORD,
    "first_name": "Anna",
    "last_name": "Nowak",
    "phone": "+48 600 100 200",
}
KC_HOST = "kc-internal.invalid"


@pytest.fixture
def identity() -> Iterator[FakeIdentity]:
    fake = FakeIdentity()
    app.dependency_overrides[get_identity_admin_or_503] = lambda: fake
    yield fake
    app.dependency_overrides.pop(get_identity_admin_or_503, None)


def _use_keycloak(handler: Callable[[httpx.Request], httpx.Response]) -> None:
    admin = KeycloakAdmin(
        f"http://{KC_HOST}:8080",
        "podwozka",
        "podwozka-backend",
        "svc-secret-0042",
        transport=httpx.MockTransport(handler),
    )
    app.dependency_overrides[get_identity_admin_or_503] = lambda: admin


@pytest.fixture(autouse=True)
def _reset_override() -> Iterator[None]:
    yield
    app.dependency_overrides.pop(get_identity_admin_or_503, None)


async def _user_count() -> int:
    async with get_sessionmaker()() as session:
        return (await session.execute(select(func.count()).select_from(User))).scalar_one()


# --- the password never comes back in a 422 ---


def _without(key: str) -> dict[str, Any]:
    return {k: v for k, v in BODY.items() if k != key}


@pytest.mark.parametrize(
    "body",
    [
        {**BODY, "password": "samelitery"},  # weak: no digit
        {**BODY, "password": "a1"},  # too short
        _without("phone"),
        _without("email"),
        {**BODY, "email": "zly"},
        {**BODY, "phone": "12ab"},
        {**BODY, "unknown_field": "x"},
        {**BODY, "role": "driver"},
    ],
    ids=[
        "weak-password",
        "short-password",
        "missing-phone",
        "missing-email",
        "bad-email",
        "bad-phone",
        "unknown-field",
        "role-field",
    ],
)
async def test_register_422_never_echoes_password_or_input(
    client: AsyncClient, identity: FakeIdentity, body: dict[str, Any]
) -> None:
    response = await client.post(URL, json=body)
    assert response.status_code == 422
    assert body.get("password", "unused-marker") not in response.text
    assert PASSWORD not in response.text
    detail = response.json()["detail"]
    assert isinstance(detail, list) and detail
    for error in detail:
        assert set(error) == {"loc", "msg", "type"}
    assert identity.created == []


async def test_register_422_keeps_location_and_message_of_each_error(
    client: AsyncClient, identity: FakeIdentity
) -> None:
    response = await client.post(URL, json={**BODY, "phone": "12ab"})
    error = response.json()["detail"][0]
    assert error["loc"] == ["body", "phone"]
    assert "Nieprawidłowy numer telefonu" in error["msg"]


# --- roles are never granted by registration ---


@pytest.mark.parametrize(
    "extra",
    [
        {"role": "driver"},
        {"roles": ["driver"]},
        {"realm_access": {"roles": ["admin"]}},
    ],
    ids=["role", "roles", "realm_access"],
)
async def test_register_rejects_role_fields_without_calling_keycloak(
    client: AsyncClient, identity: FakeIdentity, extra: dict[str, Any]
) -> None:
    response = await client.post(URL, json={**BODY, **extra})
    assert response.status_code == 422
    assert identity.created == [] and identity.granted == []
    assert await _user_count() == 0


async def test_freshly_registered_account_cannot_use_driver_endpoints(
    client: AsyncClient, identity: FakeIdentity, make_token: TokenFactory
) -> None:
    response = await client.post(URL, json=BODY)
    assert response.status_code == 201
    assert identity.granted == []
    # Keycloak gives a new account only default-roles-podwozka (= passenger).
    token = make_token(sub=response.json()["user_id"], roles=("passenger",))
    assert (await client.get("/me", headers=auth(token))).status_code == 200
    assert (await client.get("/drivers/me/current", headers=auth(token))).status_code == 403


# --- Keycloak outage and conflicts leave no half-created account ---


async def test_register_during_keycloak_outage_returns_503_then_succeeds_after_recovery(
    client: AsyncClient,
) -> None:
    up = False
    users_calls = 0

    def handler(request: httpx.Request) -> httpx.Response:
        nonlocal users_calls
        if not up:
            raise httpx.ConnectError(f"connect failed to {KC_HOST}")
        if request.url.path.endswith("/token"):
            return httpx.Response(200, json={"access_token": "t"})
        users_calls += 1
        return httpx.Response(201, headers={"Location": f"http://{KC_HOST}/users/kc-1"})

    _use_keycloak(handler)
    down = await client.post(URL, json=BODY)
    assert down.status_code == 503
    for secret in (KC_HOST, PASSWORD, "ConnectError", "svc-secret-0042"):
        assert secret not in down.text
    assert await _user_count() == 0

    up = True
    retry = await client.post(URL, json=BODY)
    assert retry.status_code == 201
    assert retry.json() == {"user_id": "kc-1"}
    assert users_calls == 1
    assert await _user_count() == 1


async def test_register_keycloak_login_failure_returns_503_without_details(
    client: AsyncClient,
) -> None:
    _use_keycloak(lambda request: httpx.Response(200, text="<html>not json</html>"))
    response = await client.post(URL, json=BODY)
    assert response.status_code == 503
    assert "html" not in response.text and KC_HOST not in response.text
    assert await _user_count() == 0


async def test_register_duplicate_email_through_real_adapter_returns_409_without_row(
    client: AsyncClient,
) -> None:
    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.path.endswith("/token"):
            return httpx.Response(200, json={"access_token": "t"})
        return httpx.Response(409, json={"errorMessage": "User exists with same username"})

    _use_keycloak(handler)
    response = await client.post(URL, json=BODY)
    assert response.status_code == 409
    assert response.json()["detail"] == "Konto z tym adresem e-mail już istnieje"
    assert PASSWORD not in response.text
    assert await _user_count() == 0


async def test_register_real_adapter_sends_password_only_to_keycloak(client: AsyncClient) -> None:
    seen: list[dict[str, Any]] = []

    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.path.endswith("/token"):
            return httpx.Response(200, json={"access_token": "t"})
        seen.append(json.loads(request.content))
        return httpx.Response(201, headers={"Location": "http://kc/users/kc-9"})

    _use_keycloak(handler)
    response = await client.post(URL, json=BODY)
    assert response.status_code == 201
    assert "realmRoles" not in seen[0] and "roles" not in seen[0]
    assert seen[0]["credentials"][0]["value"] == PASSWORD
    assert PASSWORD not in response.text


# --- the same phone in a different notation ---


@pytest.mark.parametrize("second", ["600100200", "600-100-200", "+48 600 100 200"])
async def test_register_same_phone_in_other_notation_returns_409_without_calling_keycloak(
    client: AsyncClient, identity: FakeIdentity, second: str
) -> None:
    first = await client.post(URL, json={**BODY, "phone": "+48600100200"})
    assert first.status_code == 201
    response = await client.post(URL, json={**BODY, "email": "inna@example.com", "phone": second})
    assert response.status_code == 409
    assert response.json()["detail"] == "Konto z tym numerem telefonu już istnieje"
    assert len(identity.created) == 1
    assert await _user_count() == 1


# --- Redis failure in the rate limiter ---


async def test_register_works_when_redis_rate_limiter_fails(
    client: AsyncClient, identity: FakeIdentity, monkeypatch: pytest.MonkeyPatch
) -> None:
    class BrokenRedis:
        async def incr(self, key: str) -> int:
            raise ConnectionError("redis down")

        async def expire(self, key: str, seconds: int) -> None:
            raise ConnectionError("redis down")

    monkeypatch.setattr(auth_router, "get_redis", lambda: BrokenRedis())
    response = await client.post(URL, json=BODY)
    assert response.status_code == 201
    assert len(identity.created) == 1


# --- signup_app is informational only ---


async def _signup_app() -> str | None:
    async with get_sessionmaker()() as session:
        return (await session.execute(select(User.signup_app))).scalar_one()


@pytest.mark.parametrize("value", ["driver", "passenger"])
async def test_register_stores_signup_app(
    client: AsyncClient, identity: FakeIdentity, value: str
) -> None:
    assert (await client.post(URL, json={**BODY, "signup_app": value})).status_code == 201
    assert await _signup_app() == value


async def test_register_without_signup_app_stores_null(
    client: AsyncClient, identity: FakeIdentity
) -> None:
    assert (await client.post(URL, json=BODY)).status_code == 201
    assert await _signup_app() is None


async def test_register_rejects_unknown_signup_app_without_calling_keycloak(
    client: AsyncClient, identity: FakeIdentity
) -> None:
    response = await client.post(URL, json={**BODY, "signup_app": "admin"})
    assert response.status_code == 422
    assert identity.created == [] and identity.granted == []
    assert await _user_count() == 0


async def test_signup_app_driver_grants_no_role_and_driver_endpoints_stay_forbidden(
    client: AsyncClient, identity: FakeIdentity, make_token: TokenFactory
) -> None:
    response = await client.post(URL, json={**BODY, "signup_app": "driver"})
    assert response.status_code == 201
    assert identity.granted == []
    token = make_token(sub=response.json()["user_id"], roles=("passenger",))
    me = await client.get("/me", headers=auth(token))
    assert me.status_code == 200 and "signup_app" not in me.json()
    assert (await client.get("/drivers/me/current", headers=auth(token))).status_code == 403
