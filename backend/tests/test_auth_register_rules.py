"""Self-registration: schema rules, service error mapping, Keycloak adapter (no network)."""

import json
from typing import Any
from unittest.mock import AsyncMock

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
from app.modules.users import service as users_service
from tests.fakes import FakeIdentity

pytestmark = pytest.mark.unit


@pytest.fixture(autouse=True)
def _phone_free(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(users_service, "phone_taken", AsyncMock(return_value=False))


VALID: dict[str, Any] = {
    "email": "  Jan.Kowalski@Example.COM ",
    "password": "tajne1234",
    "first_name": " Jan ",
    "last_name": "Kowalski",
    "phone": "600 100 200",
}


def test_schema_normalizes_email_and_names() -> None:
    body = RegisterRequest(**VALID)
    assert body.email == "jan.kowalski@example.com"
    assert body.first_name == "Jan"
    assert body.phone == "+48600100200"


@pytest.mark.parametrize("password", ["krotk1", "samelitery", "12345678", "a1"])
def test_schema_rejects_weak_passwords(password: str) -> None:
    with pytest.raises(ValidationError):
        RegisterRequest(**{**VALID, "password": password})


@pytest.mark.parametrize(
    "field,value",
    [
        ("email", "nie-email"),
        ("first_name", "   "),
        ("last_name", "x" * 101),
        ("phone", "12ab"),
        ("phone", "   "),
        ("phone", "+0600100200"),
        ("phone", "12345"),
    ],
)
def test_schema_rejects_invalid_fields(field: str, value: str) -> None:
    with pytest.raises(ValidationError):
        RegisterRequest(**{**VALID, field: value})


@pytest.mark.parametrize(
    "raw,expected",
    [
        ("+48 600 700 800", "+48600700800"),
        ("600700800", "+48600700800"),
        ("600-700-800", "+48600700800"),
        (" 600 700-800 ", "+48600700800"),
        ("+44 20 7946 0958", "+442079460958"),
    ],
)
def test_schema_normalizes_phone_to_e164(raw: str, expected: str) -> None:
    assert RegisterRequest(**{**VALID, "phone": raw}).phone == expected


def test_schema_requires_phone() -> None:
    data = {k: v for k, v in VALID.items() if k != "phone"}
    with pytest.raises(ValidationError, match="phone"):
        RegisterRequest(**data)


@pytest.mark.parametrize(
    "phone", ["12ab", "12345", "+0600100200", "600 700 80", "+48 600 700 8000000000"]
)
def test_schema_rejects_invalid_phone_with_polish_message(phone: str) -> None:
    with pytest.raises(ValidationError, match="Nieprawidłowy numer telefonu"):
        RegisterRequest(**{**VALID, "phone": phone})


async def test_service_returns_new_user_id(monkeypatch: pytest.MonkeyPatch) -> None:
    identity = FakeIdentity()
    create_profile = AsyncMock()
    monkeypatch.setattr(users_service, "create_registered_user", create_profile)
    session = AsyncMock()
    result = await service.register(identity, session, RegisterRequest(**VALID))
    assert result.user_id == "kc-user-1"
    assert identity.created[0]["email"] == "jan.kowalski@example.com"
    assert "phone" not in identity.created[0]  # Keycloak does not store it
    create_profile.assert_awaited_once_with(
        session, "kc-user-1", "jan.kowalski@example.com", "Jan Kowalski", "+48600100200", None
    )


async def test_service_still_returns_user_id_when_profile_insert_fails(
    monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    monkeypatch.setattr(
        users_service, "create_registered_user", AsyncMock(side_effect=RuntimeError("db down"))
    )
    session = AsyncMock()
    result = await service.register(FakeIdentity(), session, RegisterRequest(**VALID))
    assert result.user_id == "kc-user-1"
    session.rollback.assert_awaited_once()
    assert "tajne1234" not in caplog.text and "600" not in caplog.text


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
        await service.register(identity, AsyncMock(), RegisterRequest(**VALID))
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
    user_id = await admin.create_user("a@b.pl", "tajne1234", "Jan", "Kowalski")
    assert user_id == "abc-123"
    sent = seen[0]
    assert sent["username"] == sent["email"] == "a@b.pl"
    assert sent["enabled"] is True and sent["emailVerified"] is True
    assert sent["credentials"] == [{"type": "password", "value": "tajne1234", "temporary": False}]
    assert "attributes" not in sent  # phone lives only in users.phone
    assert "realmRoles" not in sent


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


async def test_service_does_not_call_keycloak_when_phone_taken(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(users_service, "phone_taken", AsyncMock(return_value=True))
    identity = FakeIdentity()
    with pytest.raises(HTTPException) as exc:
        await service.register(identity, AsyncMock(), RegisterRequest(**VALID))
    assert exc.value.status_code == 409
    assert exc.value.detail == "Konto z tym numerem telefonu już istnieje"
    assert identity.created == []


async def test_service_removes_keycloak_user_when_phone_race_lost(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(
        users_service,
        "create_registered_user",
        AsyncMock(side_effect=users_service.PhoneTakenError("+48600100200")),
    )
    identity = FakeIdentity()
    with pytest.raises(HTTPException) as exc:
        await service.register(identity, AsyncMock(), RegisterRequest(**VALID))
    assert exc.value.status_code == 409
    assert identity.deleted == ["kc-user-1"]


async def test_service_returns_409_even_if_compensating_delete_fails(
    monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    monkeypatch.setattr(
        users_service,
        "create_registered_user",
        AsyncMock(side_effect=users_service.PhoneTakenError("+48600100200")),
    )
    identity = FakeIdentity()
    identity.delete_error = IdentityAdminError("kc down")
    with pytest.raises(HTTPException) as exc:
        await service.register(identity, AsyncMock(), RegisterRequest(**VALID))
    assert exc.value.status_code == 409
    assert "kc-user-1" in caplog.text and "600" not in caplog.text


@pytest.mark.parametrize("status_code,ok", [(204, True), (404, True), (500, False)])
async def test_keycloak_delete_user(status_code: int, ok: bool) -> None:
    calls: list[tuple[str, str]] = []

    def handle(request: httpx.Request) -> httpx.Response:
        if request.url.path.endswith("/token"):
            return httpx.Response(200, json={"access_token": "t"})
        calls.append((request.method, request.url.path))
        assert request.headers["Authorization"] == "Bearer t"
        return httpx.Response(status_code)

    admin = _admin(handle)
    if ok:
        await admin.delete_user("abc-123")
    else:
        with pytest.raises(IdentityAdminError):
            await admin.delete_user("abc-123")
    assert calls == [("DELETE", "/admin/realms/podwozka/users/abc-123")]


@pytest.mark.parametrize("value", ["passenger", "driver", None])
def test_schema_accepts_signup_app(value: str | None) -> None:
    assert RegisterRequest(**{**VALID, "signup_app": value}).signup_app == value


def test_schema_signup_app_defaults_to_none() -> None:
    assert RegisterRequest(**VALID).signup_app is None


@pytest.mark.parametrize("value", ["admin", "Driver", "", "web"])
def test_schema_rejects_unknown_signup_app(value: str) -> None:
    with pytest.raises(ValidationError):
        RegisterRequest(**{**VALID, "signup_app": value})
