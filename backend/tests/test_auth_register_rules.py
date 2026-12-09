"""Self-registration: schema rules, service error mapping, Keycloak adapter (no network)."""

import json
from typing import Any

import httpx
import pytest
from fastapi import HTTPException
from pydantic import ValidationError

from app.core.keycloak_admin import (
    IdentityAdminError,
    KeycloakAdmin,
    PasswordRejectedError,
    UserAlreadyExistsError,
)
from app.modules.auth import service
from app.modules.auth.schemas import RegisterRequest
from tests.fakes import FakeIdentity

pytestmark = pytest.mark.unit

VALID: dict[str, Any] = {
    "email": "  Jan.Kowalski@Example.COM ",
    "password": "tajne1234",
    "first_name": " Jan ",
    "last_name": "Kowalski",
}


def test_schema_normalizes_email_and_names() -> None:
    body = RegisterRequest(**VALID)
    assert body.email == "jan.kowalski@example.com"
    assert body.first_name == "Jan"
    assert body.phone is None


@pytest.mark.parametrize("password", ["krotk1", "samelitery", "12345678", "a1"])
def test_schema_rejects_weak_passwords(password: str) -> None:
    with pytest.raises(ValidationError):
        RegisterRequest(**{**VALID, "password": password})


@pytest.mark.parametrize(
    "field,value",
    [("email", "nie-email"), ("first_name", "   "), ("last_name", "x" * 101), ("phone", "12ab")],
)
def test_schema_rejects_invalid_fields(field: str, value: str) -> None:
    with pytest.raises(ValidationError):
        RegisterRequest(**{**VALID, field: value})


def test_schema_accepts_polish_phone_formats() -> None:
    assert RegisterRequest(**{**VALID, "phone": "+48 600 100 200"}).phone == "+48 600 100 200"
    assert RegisterRequest(**{**VALID, "phone": "600100200"}).phone == "600100200"


async def test_service_returns_new_user_id() -> None:
    identity = FakeIdentity()
    result = await service.register(identity, RegisterRequest(**VALID))
    assert result.user_id == "kc-user-1"
    assert identity.created[0]["email"] == "jan.kowalski@example.com"


@pytest.mark.parametrize(
    "error,code",
    [
        (UserAlreadyExistsError("x"), 409),
        (PasswordRejectedError("x"), 422),
        (IdentityAdminError("secret keycloak detail"), 503),
    ],
)
async def test_service_maps_identity_errors(error: Exception, code: int) -> None:
    identity = FakeIdentity()
    identity.create_error = error
    with pytest.raises(HTTPException) as exc:
        await service.register(identity, RegisterRequest(**VALID))
    assert exc.value.status_code == code
    assert "keycloak" not in str(exc.value.detail).lower()


def _admin(handler: Any) -> KeycloakAdmin:
    return KeycloakAdmin(
        "http://kc", "podwozka", "svc", "s", transport=httpx.MockTransport(handler)
    )


def _handler(users_response: httpx.Response, seen: list[dict[str, Any]]) -> Any:
    def handle(request: httpx.Request) -> httpx.Response:
        if request.url.path.endswith("/token"):
            return httpx.Response(200, json={"access_token": "t"})
        assert request.url.path == "/admin/realms/podwozka/users"
        assert request.headers["Authorization"] == "Bearer t"
        seen.append(json.loads(request.content))
        return users_response

    return handle


async def test_keycloak_create_user_sends_permanent_password_and_returns_id() -> None:
    seen: list[dict[str, Any]] = []
    location = {"Location": "http://kc/admin/realms/podwozka/users/abc-123"}
    admin = _admin(_handler(httpx.Response(201, headers=location), seen))
    user_id = await admin.create_user("a@b.pl", "tajne1234", "Jan", "Kowalski", "+48600100200")
    assert user_id == "abc-123"
    sent = seen[0]
    assert sent["username"] == sent["email"] == "a@b.pl"
    assert sent["enabled"] is True and sent["emailVerified"] is True
    assert sent["credentials"] == [{"type": "password", "value": "tajne1234", "temporary": False}]
    assert sent["attributes"] == {"phone": ["+48600100200"]}
    assert "realmRoles" not in sent


async def test_keycloak_create_user_omits_phone_attribute_when_absent() -> None:
    seen: list[dict[str, Any]] = []
    location = {"Location": "http://kc/x/users/u1"}
    await _admin(_handler(httpx.Response(201, headers=location), seen)).create_user(
        "a@b.pl", "tajne1234", "Jan", "Kowalski"
    )
    assert "attributes" not in seen[0]


@pytest.mark.parametrize(
    "status_code,error",
    [(409, UserAlreadyExistsError), (400, PasswordRejectedError), (500, IdentityAdminError)],
)
async def test_keycloak_create_user_maps_status_codes(
    status_code: int, error: type[Exception]
) -> None:
    admin = _admin(_handler(httpx.Response(status_code), []))
    with pytest.raises(error) as exc:
        await admin.create_user("a@b.pl", "tajne1234", "Jan", "Kowalski")
    assert "tajne1234" not in str(exc.value)


async def test_keycloak_create_user_fails_without_location_header() -> None:
    with pytest.raises(IdentityAdminError):
        await _admin(_handler(httpx.Response(201), [])).create_user("a@b.pl", "x1x1x1x1", "J", "K")


@pytest.mark.parametrize("email", ["jan@", "jan@gmina", "jan kowalski@gmina.pl", "a@b@c.pl"])
def test_schema_rejects_malformed_email_with_polish_message(email: str) -> None:
    with pytest.raises(ValidationError, match="Nieprawidłowy adres e-mail"):
        RegisterRequest(**{**VALID, "email": email})


def test_schema_accepts_demo_domain_reserved_for_testing() -> None:
    # *.test is used by the demo accounts; EmailStr would reject it as a special-use domain.
    assert RegisterRequest(**{**VALID, "email": "nowy@podwozka.test"}).email == "nowy@podwozka.test"
