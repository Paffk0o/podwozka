"""Tests for sync_admin_panel_client.py (standard library only).

python -m unittest discover -s infra/keycloak -p "test_*.py"
"""

import json
import os
import unittest
from typing import Any
from unittest import mock

import sync_admin_panel_client as sync_module

PANEL = "https://ca-admin.example.azurecontainerapps.io"
ADMIN_PASSWORD = "test-only"  # noqa: S105 - fake credential for FakeKeycloak


def local_client() -> dict[str, Any]:
    return {
        "id": "uuid-1",
        "clientId": "admin-panel",
        "publicClient": True,
        "redirectUris": ["http://localhost:5173/*"],
        "webOrigins": ["http://localhost:5173"],
        "attributes": {
            "pkce.code.challenge.method": "S256",
            "post.logout.redirect.uris": "http://localhost:5173/*",
        },
    }


class FakeKeycloak:
    """Records requests; answers like the Keycloak Admin API."""

    def __init__(self, client: dict[str, Any] | None = None, login_status: int = 200) -> None:
        self.client = client if client is not None else local_client()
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
        if method == "GET" and "clientId=admin-panel" in url:
            return 200, [self.client] if self.client else []
        if method == "PUT" and url.endswith(f"/clients/{self.client['id']}"):
            self.client = json.loads(body or b"{}")
            return 204, None
        return 404, None

    def methods(self) -> list[str]:
        return [method for method, *_ in self.requests]


def run(fake: FakeKeycloak, panel: str = PANEL) -> bool:
    return sync_module.sync(
        keycloak_url="https://kc.example/",
        admin_user="admin",
        admin_password=ADMIN_PASSWORD,
        panel_url=panel,
        transport=fake,
    )


class SyncTest(unittest.TestCase):
    def test_updates_only_the_panel_address_fields(self) -> None:
        fake = FakeKeycloak()
        self.assertTrue(run(fake, PANEL + "/"))
        self.assertEqual(fake.methods(), ["POST", "GET", "PUT"])
        self.assertEqual(fake.client["redirectUris"], [f"{PANEL}/*"])
        self.assertEqual(fake.client["webOrigins"], [PANEL])
        self.assertEqual(fake.client["attributes"]["post.logout.redirect.uris"], f"{PANEL}/*")
        # Everything else is kept.
        self.assertEqual(fake.client["attributes"]["pkce.code.challenge.method"], "S256")
        self.assertTrue(fake.client["publicClient"])
        login_body = fake.requests[0][3] or b""
        self.assertIn(b"client_id=admin-cli", login_body)
        self.assertIn(f"password={ADMIN_PASSWORD}".encode(), login_body)
        self.assertTrue(fake.requests[1][1].startswith("https://kc.example/admin/realms/podwozka/"))

    def test_second_run_changes_nothing(self) -> None:
        fake = FakeKeycloak()
        run(fake)
        fake.requests.clear()
        self.assertFalse(run(fake))
        self.assertEqual(fake.methods(), ["POST", "GET"])

    def test_client_without_attributes(self) -> None:
        client = local_client()
        del client["attributes"]
        fake = FakeKeycloak(client)
        self.assertTrue(run(fake))
        self.assertEqual(fake.client["attributes"], {"post.logout.redirect.uris": f"{PANEL}/*"})

    def test_bad_login_is_an_error(self) -> None:
        fake = FakeKeycloak(login_status=401)
        with self.assertRaisesRegex(sync_module.SyncError, "admin login failed"):
            run(fake)

    def test_blocked_master_realm_explains_break_glass(self) -> None:
        fake = FakeKeycloak(login_status=404)
        with self.assertRaisesRegex(sync_module.SyncError, "break-glass"):
            run(fake)
        self.assertEqual(fake.methods(), ["POST"])

    def test_missing_client_is_an_error(self) -> None:
        fake = FakeKeycloak(client={})
        with self.assertRaisesRegex(sync_module.SyncError, "not found"):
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
                panel_url=PANEL,
                transport=put_fails,
            )

    def test_panel_url_must_be_an_origin(self) -> None:
        for bad in ("ca-admin.example", "ftp://x", "https://x/panel", ""):
            with self.subTest(bad=bad), self.assertRaises(sync_module.SyncError):
                sync_module.panel_settings(bad)

    def test_transport_rejects_non_http_urls(self) -> None:
        with self.assertRaises(sync_module.SyncError):
            sync_module.http_transport("GET", "file:///etc/passwd", {}, None)


class MainTest(unittest.TestCase):
    def test_missing_variables(self) -> None:
        with mock.patch.dict(os.environ, {}, clear=True):
            self.assertEqual(sync_module.main(), 1)

    def test_runs_sync_with_environment(self) -> None:
        env = {
            "KEYCLOAK_URL": "https://kc.example",
            "KEYCLOAK_ADMIN_PASSWORD": ADMIN_PASSWORD,
            "ADMIN_PANEL_URL": PANEL,
        }
        with (
            mock.patch.dict(os.environ, env, clear=True),
            mock.patch.object(sync_module, "sync", return_value=True) as sync,
        ):
            self.assertEqual(sync_module.main(), 0)
        sync.assert_called_once_with(
            keycloak_url="https://kc.example",
            admin_user="admin",
            admin_password=ADMIN_PASSWORD,
            panel_url=PANEL,
            realm="podwozka",
        )

    def test_sync_error_exit_code(self) -> None:
        env = {"KEYCLOAK_URL": "x", "KEYCLOAK_ADMIN_PASSWORD": "y", "ADMIN_PANEL_URL": "z"}
        with mock.patch.dict(os.environ, env, clear=True):
            self.assertEqual(sync_module.main(), 1)


if __name__ == "__main__":
    unittest.main()
