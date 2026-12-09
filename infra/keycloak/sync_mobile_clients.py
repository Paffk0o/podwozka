"""Enable the in-app login (password grant) on the mobile Keycloak clients (idempotent).

    KEYCLOAK_URL=https://ca-keycloak.<domain> KEYCLOAK_ADMIN_PASSWORD=... \\
    python infra/keycloak/sync_mobile_clients.py

Why: the passenger and driver apps log in with a form inside the app (OAuth password grant)
instead of the browser, so `passenger-app` and `driver-app` need `directAccessGrantsEnabled`.
The staging realm is imported only on Keycloak's first start (IGNORE_EXISTING), so the change in
realm-podwozka.json never reaches the existing clients. This script sets that one flag through
the Keycloak Admin API; the rest of each client stays untouched. `admin-panel` is not touched
(browser login with PKCE only). Run it once per environment — README, "Logowanie w aplikacji".

On staging the public Keycloak address does not serve the master realm or /admin (edge proxy,
infra/keycloak/edge-nginx.conf): run the script inside the break-glass window, when the ingress
points straight at Keycloak (README, "Keycloak: konsola administracyjna"). Same KEYCLOAK_URL.

Environment:
    KEYCLOAK_URL             Keycloak base address (no /realms/...)
    KEYCLOAK_ADMIN_USER      master realm admin (default: admin)
    KEYCLOAK_ADMIN_PASSWORD  its password (azd env: KEYCLOAK_ADMIN_PASSWORD / ACA secret)
    KEYCLOAK_REALM           default: podwozka

Standard library only (runs anywhere Python 3 does: laptop, GitHub Actions, azd hook).
Exit code 0 = clients already correct or updated; 1 = error.
"""

import os
import sys
from typing import Any

from keycloak_admin import SyncError, Transport, admin_login, http_transport, update_client

CLIENT_IDS = ("passenger-app", "driver-app")


def apply_settings(client: dict[str, Any]) -> dict[str, Any] | None:
    """Client representation with the password grant enabled, or None when already enabled."""
    if client.get("directAccessGrantsEnabled") is True:
        return None
    return {**client, "directAccessGrantsEnabled": True}


def sync(
    *,
    keycloak_url: str,
    admin_user: str,
    admin_password: str,
    realm: str = "podwozka",
    transport: Transport = http_transport,
) -> dict[str, bool]:
    """Per client id: True when the client was updated, False when it was already correct."""
    base = keycloak_url.rstrip("/")
    auth = admin_login(transport, base, admin_user, admin_password)
    return {
        client_id: update_client(transport, base, auth, realm, client_id, apply_settings)
        for client_id in CLIENT_IDS
    }


def main() -> int:
    missing = [
        name for name in ("KEYCLOAK_URL", "KEYCLOAK_ADMIN_PASSWORD") if not os.environ.get(name)
    ]
    if missing:
        print(f"Missing environment variables: {', '.join(missing)}", file=sys.stderr)
        return 1
    try:
        results = sync(
            keycloak_url=os.environ["KEYCLOAK_URL"],
            admin_user=os.environ.get("KEYCLOAK_ADMIN_USER") or "admin",
            admin_password=os.environ["KEYCLOAK_ADMIN_PASSWORD"],
            realm=os.environ.get("KEYCLOAK_REALM") or "podwozka",
        )
    except SyncError as error:
        print(f"sync_mobile_clients: {error}", file=sys.stderr)
        return 1
    for client_id, changed in results.items():
        print(f"{client_id}: {'password grant enabled' if changed else 'already enabled'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
