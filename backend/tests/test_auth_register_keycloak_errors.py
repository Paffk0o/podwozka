"""KeycloakAdmin failure handling used by registration: transport errors and a broken
service-account login must surface as IdentityAdminError (-> 503), never leak host or password."""

from typing import Any

import httpx
import pytest

from app.core.keycloak_admin import IdentityAdminError, KeycloakAdmin

pytestmark = pytest.mark.unit

HOST = "kc-internal.invalid"
PASSWORD = "Sekret-Haslo-9137"
SERVICE_SECRET = "svc-secret-0042"


def _admin(handler: Any) -> KeycloakAdmin:
    return KeycloakAdmin(
        f"http://{HOST}:8080",
        "podwozka",
        "podwozka-backend",
        SERVICE_SECRET,
        transport=httpx.MockTransport(handler),
    )


def _assert_no_leak(error: BaseException) -> None:
    text = repr(error) + str(error)
    for secret in (HOST, PASSWORD, SERVICE_SECRET):
        assert secret not in text


async def _create(admin: KeycloakAdmin) -> str:
    return await admin.create_user("a@b.pl", PASSWORD, "Jan", "Kowalski")


@pytest.mark.parametrize(
    "error",
    [
        httpx.ConnectError(f"cannot connect to {HOST}"),
        httpx.ConnectTimeout(f"timeout {HOST}"),
        httpx.ReadTimeout(f"timeout {HOST}"),
    ],
    ids=["connect-error", "connect-timeout", "read-timeout"],
)
@pytest.mark.parametrize("failing", ["token", "users"])
@pytest.mark.parametrize("action", ["create", "delete"])
async def test_transport_errors_become_identity_admin_error_without_leaks(
    error: Exception, failing: str, action: str
) -> None:
    def handle(request: httpx.Request) -> httpx.Response:
        if request.url.path.endswith("/token"):
            if failing == "token":
                raise error
            return httpx.Response(200, json={"access_token": "t"})
        raise error

    admin = _admin(handle)
    with pytest.raises(IdentityAdminError) as exc:
        if action == "create":
            await _create(admin)
        else:
            await admin.delete_user("abc-123")
    _assert_no_leak(exc.value)


@pytest.mark.parametrize("status_code", [400, 401, 403, 500])
async def test_service_account_login_failure_becomes_identity_admin_error(
    status_code: int,
) -> None:
    calls: list[str] = []

    def handle(request: httpx.Request) -> httpx.Response:
        calls.append(request.url.path)
        return httpx.Response(status_code, json={"error": "unauthorized_client"})

    admin = _admin(handle)
    with pytest.raises(IdentityAdminError) as exc:
        await _create(admin)
    _assert_no_leak(exc.value)
    assert calls == ["/realms/podwozka/protocol/openid-connect/token"]  # no admin call after it


@pytest.mark.parametrize(
    "response",
    [
        httpx.Response(200, text="<html>proxy error</html>"),
        httpx.Response(200, text=""),
        httpx.Response(200, json={"token_type": "Bearer"}),
        httpx.Response(200, json=["access_token"]),
        httpx.Response(200, json={"access_token": None}),
    ],
    ids=["html", "empty", "no-access-token", "json-list", "null-token"],
)
@pytest.mark.parametrize("action", ["create", "delete", "grant"])
async def test_service_account_login_with_unusable_200_becomes_identity_admin_error(
    response: httpx.Response, action: str
) -> None:
    admin = _admin(lambda request: response)
    with pytest.raises(IdentityAdminError) as exc:
        if action == "create":
            await _create(admin)
        elif action == "delete":
            await admin.delete_user("abc-123")
        else:
            await admin.grant_realm_role("abc-123", "driver")
    _assert_no_leak(exc.value)
