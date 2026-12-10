"""scripts/demo_flow.py --register-smoke against a fake API + Keycloak (httpx.MockTransport):
no secret on the output, cleanup deletes only the account it created."""

import importlib.util
import json
import sys
from collections.abc import Iterator
from pathlib import Path
from types import ModuleType
from typing import Any
from urllib.parse import parse_qs

import httpx
import pytest

pytestmark = pytest.mark.unit

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "demo_flow.py"
BACKEND_SECRET = "backend-secret-xyz-123"
USER_ID = "kc-smoke-1"


@pytest.fixture
def demo(monkeypatch: pytest.MonkeyPatch) -> Iterator[ModuleType]:
    spec = importlib.util.spec_from_file_location("demo_flow_under_test", SCRIPT)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    monkeypatch.setattr(module, "API", "http://api.test")
    monkeypatch.setattr(module, "KEYCLOAK", "http://kc.test")
    yield module
    sys.modules.pop(spec.name, None)


class FakeBackend:
    """Fake API + Keycloak. `stored_email` is what Keycloak returns for the user id."""

    def __init__(self) -> None:
        self.register_status = 201
        self.lose_register_response = False  # account created, but the client times out
        self.login_status = 200
        self.cleanup_login_status = 200
        self.me_overrides: dict[str, Any] = {}
        self.stored_email: str | None = None  # None = the registered e-mail
        self.registered: dict[str, Any] = {}
        self.deleted: list[str] = []
        self.leak_password_in_errors = False

    def handle(self, request: httpx.Request) -> httpx.Response:
        path = request.url.path
        if path == "/health":
            return httpx.Response(200)
        if path == "/admin/realms/podwozka/users":
            params = request.url.params
            assert params["exact"] == "true"
            hit = params["email"] == self.registered["email"]
            return httpx.Response(200, json=[{"id": USER_ID}] if hit else [])
        if path == "/api/v1/auth/register":
            self.registered = json.loads(request.content)
            if self.lose_register_response:
                raise httpx.ReadTimeout("The read operation timed out", request=request)
            if self.register_status != 201:
                return httpx.Response(self.register_status, json={"detail": "x"})
            return httpx.Response(201, json={"user_id": USER_ID})
        if path == "/realms/podwozka/protocol/openid-connect/token":
            form = {k: v[0] for k, v in parse_qs(request.content.decode()).items()}
            if form["grant_type"] == "client_credentials":
                assert form["client_id"] == "podwozka-backend"
                if self.cleanup_login_status != 200:
                    return httpx.Response(self.cleanup_login_status)
                return httpx.Response(200, json={"access_token": "svc-token-abc"})
            if self.login_status != 200:
                body = (
                    {"error_description": form["password"]} if self.leak_password_in_errors else {}
                )
                return httpx.Response(self.login_status, json=body)
            return httpx.Response(200, json={"access_token": f"user-token-{form['client_id']}"})
        if path == "/me":
            profile = {
                "email": self.registered["email"],
                "full_name": f"{self.registered['first_name']} {self.registered['last_name']}",
                "phone": "+48" + self.registered["phone"].removeprefix("+48"),
                "roles": ["passenger"],
                **self.me_overrides,
            }
            return httpx.Response(200, json=profile)
        if path == f"/admin/realms/podwozka/users/{USER_ID}":
            assert request.headers["Authorization"] == "Bearer svc-token-abc"
            if request.method == "GET":
                email = self.stored_email or self.registered["email"]
                return httpx.Response(200, json={"id": USER_ID, "email": email})
            if request.method == "DELETE":
                self.deleted.append(USER_ID)
                return httpx.Response(204)
        raise AssertionError(f"unexpected request {request.method} {request.url}")

    def transport(self) -> httpx.MockTransport:
        return httpx.MockTransport(self.handle)


def _run(
    demo: ModuleType, backend: FakeBackend, capsys: pytest.CaptureFixture[str]
) -> tuple[int, str]:
    code: int = demo.register_smoke(backend.transport())
    captured = capsys.readouterr()
    return code, captured.out + captured.err


def _assert_no_secrets(output: str, backend: FakeBackend) -> None:
    assert backend.registered["password"] not in output
    assert BACKEND_SECRET not in output
    assert "token" not in output.lower().replace("access_token", "")


def test_smoke_registers_logs_in_and_cleans_up(
    demo: ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setenv("DEMO_KEYCLOAK_BACKEND_SECRET", BACKEND_SECRET)
    backend = FakeBackend()
    code, output = _run(demo, backend, capsys)
    assert code == 0
    sent = backend.registered
    assert sent["email"].startswith("smoke.") and sent["email"].endswith("@example.com")
    assert sent["phone"].startswith("+48") and len(sent["phone"]) == 12
    assert backend.deleted == [USER_ID]
    _assert_no_secrets(output, backend)


def test_smoke_uses_fresh_credentials_each_run(
    demo: ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.delenv("DEMO_KEYCLOAK_BACKEND_SECRET", raising=False)
    first, second = FakeBackend(), FakeBackend()
    _run(demo, first, capsys)
    _run(demo, second, capsys)
    assert first.registered["email"] != second.registered["email"]
    assert first.registered["password"] != second.registered["password"]


def test_cleanup_does_not_delete_account_with_other_email(
    demo: ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setenv("DEMO_KEYCLOAK_BACKEND_SECRET", BACKEND_SECRET)
    backend = FakeBackend()
    backend.stored_email = "someone.else@example.com"
    code, output = _run(demo, backend, capsys)
    assert code == 0  # a failed cleanup does not change the result
    assert backend.deleted == []
    assert "Sprzątanie nieudane" in output
    _assert_no_secrets(output, backend)


def test_without_backend_secret_nothing_is_deleted_and_the_account_is_reported(
    demo: ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.delenv("DEMO_KEYCLOAK_BACKEND_SECRET", raising=False)
    backend = FakeBackend()
    code, output = _run(demo, backend, capsys)
    assert code == 0
    assert backend.deleted == []
    assert backend.registered["email"] in output
    _assert_no_secrets(output, backend)


def test_failed_login_still_cleans_up_and_never_prints_password(
    demo: ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setenv("DEMO_KEYCLOAK_BACKEND_SECRET", BACKEND_SECRET)
    backend = FakeBackend()
    backend.login_status = 401
    backend.leak_password_in_errors = True
    code, output = _run(demo, backend, capsys)
    assert code == 1
    assert backend.deleted == [USER_ID]
    _assert_no_secrets(output, backend)


def test_unexpected_role_driver_fails_the_smoke(
    demo: ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setenv("DEMO_KEYCLOAK_BACKEND_SECRET", BACKEND_SECRET)
    backend = FakeBackend()
    backend.me_overrides = {"roles": ["passenger", "driver"]}
    code, output = _run(demo, backend, capsys)
    assert code == 1
    assert "unexpected driver role" in output
    assert backend.deleted == [USER_ID]


def test_failed_cleanup_login_is_only_a_warning(
    demo: ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setenv("DEMO_KEYCLOAK_BACKEND_SECRET", BACKEND_SECRET)
    backend = FakeBackend()
    backend.cleanup_login_status = 401
    code, output = _run(demo, backend, capsys)
    assert code == 0
    assert "Sprzątanie nieudane" in output
    _assert_no_secrets(output, backend)


def test_rate_limit_gets_a_readable_message_and_no_cleanup(
    demo: ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setenv("DEMO_KEYCLOAK_BACKEND_SECRET", BACKEND_SECRET)
    backend = FakeBackend()
    backend.register_status = 429
    code, output = _run(demo, backend, capsys)
    assert code == 1
    assert "limit rejestracji" in output
    assert backend.deleted == []
    _assert_no_secrets(output, backend)


def test_lost_registration_response_finds_the_account_by_email_and_deletes_it(
    demo: ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setenv("DEMO_KEYCLOAK_BACKEND_SECRET", BACKEND_SECRET)
    backend = FakeBackend()
    backend.lose_register_response = True
    code, output = _run(demo, backend, capsys)
    assert code == 1
    assert backend.deleted == [USER_ID]
    _assert_no_secrets(output, backend)


def test_lost_response_never_deletes_an_account_with_other_email(
    demo: ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setenv("DEMO_KEYCLOAK_BACKEND_SECRET", BACKEND_SECRET)
    backend = FakeBackend()
    backend.lose_register_response = True
    backend.stored_email = "someone.else@example.com"
    code, _ = _run(demo, backend, capsys)
    assert code == 1
    assert backend.deleted == []
