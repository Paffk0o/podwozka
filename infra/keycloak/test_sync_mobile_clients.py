"""Tests for sync_mobile_clients.py (standard library only).

python -m unittest discover -s infra/keycloak -p "test_*.py"
"""

import json
import os
import unittest
from typing import Any
from unittest import mock

import sync_mobile_clients as sync_module

ADMIN_PASSWORD = "test-only"  # noqa: S105 - fake credential for FakeKeycloak


def mobile_client(client_id: str, grant: bool = False) -> dict[str, Any]:
    return {
        "id": f"uuid-{client_id}",
        "clientId": client_id,
        "publicClient": True,
        "directAccessGrantsEnabled": grant,
        "attributes": {"pkce.code.challenge.method": "S256"},
    }


class FakeKeycloak:
    """Records requests; answers like the Keycloak Admin API."""

    def __init__(self, grant: bool = False, login_status: int = 200) -> None:
        self.clients = {c: mobile_client(c, grant) for c in sync_module.CLIENT_IDS}
        self.clients["admin-panel"] = mobile_client("admin-panel")
        self.login_status = login_status
        self.requests: list[tuple[str, str, dict[str, str], bytes | None]] = []

    def __call__(
        self, method: str, url: str, headers: dict[str, str], body: bytes | None
    ) -> tuple[int, Any]:
        self.requests.append((method, url, headers, body))
        if url.endswith("/realms/master/protocol/openid-connect/token"):
            ok = self.login_status == 200
            return self.login_status, {"access_token": "tok"} if ok else None
        if headers.get("Authorization") != "Bearer tok":
            return 401, None
        if method == "GET" and "?clientId=" in url:
            found = self.clients.get(url.split("clientId=")[1])
            return 200, [found] if found else []
        if method == "PUT":
            for client_id, client in self.clients.items():
                if url.endswith(f"/clients/{client['id']}"):
                    self.clients[client_id] = json.loads(body or b"{}")
                    return 204, None
        return 404, None

    def methods(self) -> list[str]:
        return [method for method, *_ in self.requests]


def run(fake: FakeKeycloak) -> dict[str, bool]:
    return sync_module.sync(
        keycloak_url="https://kc.example/",
        admin_user="admin",
        admin_password=ADMIN_PASSWORD,
        transport=fake,
    )


class SyncTest(unittest.TestCase):
    def test_enables_password_grant_on_mobile_clients_only(self) -> None:
        fake = FakeKeycloak()
        self.assertEqual(run(fake), {"passenger-app": True, "driver-app": True})
        self.assertEqual(fake.methods(), ["POST", "GET", "PUT", "GET", "PUT"])
        for client_id in sync_module.CLIENT_IDS:
            self.assertTrue(fake.clients[client_id]["directAccessGrantsEnabled"])
            # Everything else is kept.
            self.assertTrue(fake.clients[client_id]["publicClient"])
            self.assertEqual(
                fake.clients[client_id]["attributes"], {"pkce.code.challenge.method": "S256"}
            )
        self.assertFalse(fake.clients["admin-panel"]["directAccessGrantsEnabled"])
        self.assertTrue(fake.requests[1][1].startswith("https://kc.example/admin/realms/podwozka/"))

    def test_second_run_changes_nothing(self) -> None:
        fake = FakeKeycloak()
        run(fake)
        fake.requests.clear()
        self.assertEqual(run(fake), {"passenger-app": False, "driver-app": False})
        self.assertEqual(fake.methods(), ["POST", "GET", "GET"])

    def test_bad_login_is_an_error(self) -> None:
        with self.assertRaisesRegex(sync_module.SyncError, "admin login failed"):
            run(FakeKeycloak(login_status=401))

    def test_blocked_master_realm_explains_break_glass(self) -> None:
        fake = FakeKeycloak(login_status=404)
        with self.assertRaisesRegex(sync_module.SyncError, "break-glass"):
            run(fake)
        self.assertEqual(fake.methods(), ["POST"])

    def test_missing_client_is_an_error(self) -> None:
        fake = FakeKeycloak()
        del fake.clients["driver-app"]
        with self.assertRaisesRegex(sync_module.SyncError, "driver-app not found"):
            run(fake)

    def test_failed_update_is_an_error(self) -> None:
        fake = FakeKeycloak()

        def put_fails(method: str, url: str, headers: dict[str, str], body: bytes | None):
            if method == "PUT":
                return 403, None
            return fake(method, url, headers, body)

        with self.assertRaisesRegex(sync_module.SyncError, "HTTP 403"):
            sync_module.sync(
                keycloak_url="https://kc.example",
                admin_user="admin",
                admin_password=ADMIN_PASSWORD,
                transport=put_fails,
            )

    def test_transport_rejects_non_http_urls(self) -> None:
        with self.assertRaises(sync_module.SyncError):
            sync_module.http_transport("GET", "file:///etc/passwd", {}, None)


class MainTest(unittest.TestCase):
    def test_missing_variables(self) -> None:
        with mock.patch.dict(os.environ, {}, clear=True):
            self.assertEqual(sync_module.main(), 1)

    def test_runs_sync_with_environment(self) -> None:
        env = {"KEYCLOAK_URL": "https://kc.example", "KEYCLOAK_ADMIN_PASSWORD": ADMIN_PASSWORD}
        with (
            mock.patch.dict(os.environ, env, clear=True),
            mock.patch.object(sync_module, "sync", return_value={"passenger-app": True}) as sync,
        ):
            self.assertEqual(sync_module.main(), 0)
        sync.assert_called_once_with(
            keycloak_url="https://kc.example",
            admin_user="admin",
            admin_password=ADMIN_PASSWORD,
            realm="podwozka",
        )

    def test_sync_error_exit_code(self) -> None:
        env = {"KEYCLOAK_URL": "x", "KEYCLOAK_ADMIN_PASSWORD": "y"}
        with mock.patch.dict(os.environ, env, clear=True):
            self.assertEqual(sync_module.main(), 1)


if __name__ == "__main__":
    unittest.main()
