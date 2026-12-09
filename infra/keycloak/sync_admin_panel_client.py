"""Point the Keycloak client `admin-panel` at the admin panel's address (idempotent).

    KEYCLOAK_URL=https://ca-keycloak.<domain> KEYCLOAK_ADMIN_PASSWORD=... \\
    ADMIN_PANEL_URL=https://ca-admin.<domain> python infra/keycloak/sync_admin_panel_client.py

Why: the staging realm is imported only on Keycloak's first start (IGNORE_EXISTING), so a new
ADMIN_PANEL_URL never reaches the existing client. This script sets `redirectUris`,
`webOrigins` and `post.logout.redirect.uris` through the Keycloak Admin API; the rest of the
client stays untouched. Run it once after the first `azd provision` that creates `ca-admin`
(the address is fixed afterwards) — README, "Panel admina".

On staging the public Keycloak address does not serve the master realm or /admin (edge proxy,
infra/keycloak/edge-nginx.conf): run the script inside the break-glass window, when the ingress
points straight at Keycloak (README, "Keycloak: konsola administracyjna"). Same KEYCLOAK_URL.

Environment:
    KEYCLOAK_URL             Keycloak base address (no /realms/...)
    KEYCLOAK_ADMIN_USER      master realm admin (default: admin)
    KEYCLOAK_ADMIN_PASSWORD  its password (azd env: KEYCLOAK_ADMIN_PASSWORD / ACA secret)
    ADMIN_PANEL_URL          panel address, e.g. https://ca-admin.<domain>
    KEYCLOAK_REALM           default: podwozka

Standard library only (runs anywhere Python 3 does: laptop, GitHub Actions, azd hook).
Exit code 0 = client already correct or updated; 1 = error.
"""

import os
import sys
import urllib.parse
from typing import Any

from keycloak_admin import SyncError, Transport, admin_login, http_transport, update_client

CLIENT_ID = "admin-panel"
LOGOUT_ATTRIBUTE = "post.logout.redirect.uris"


def panel_settings(panel_url: str) -> dict[str, Any]:
    """The client fields that depend on the panel's address."""
    url = panel_url.strip().rstrip("/")
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme not in ("http", "https") or not parsed.netloc or parsed.path:
        raise SyncError(f"ADMIN_PANEL_URL must be an origin like https://host, got {panel_url!r}")
    return {
        "redirectUris": [f"{url}/*"],
        "webOrigins": [url],
        LOGOUT_ATTRIBUTE: f"{url}/*",
    }


def apply_settings(client: dict[str, Any], settings: dict[str, Any]) -> dict[str, Any] | None:
    """Client representation with [settings] applied, or None when nothing would change."""
    attributes = dict(client.get("attributes") or {})
    unchanged = (
        client.get("redirectUris") == settings["redirectUris"]
        and client.get("webOrigins") == settings["webOrigins"]
        and attributes.get(LOGOUT_ATTRIBUTE) == settings[LOGOUT_ATTRIBUTE]
    )
    if unchanged:
        return None
    attributes[LOGOUT_ATTRIBUTE] = settings[LOGOUT_ATTRIBUTE]
    return {
        **client,
        "redirectUris": settings["redirectUris"],
        "webOrigins": settings["webOrigins"],
        "attributes": attributes,
    }


def sync(
    *,
    keycloak_url: str,
    admin_user: str,
    admin_password: str,
    panel_url: str,
    realm: str = "podwozka",
    transport: Transport = http_transport,
) -> bool:
    """Returns True when the client was updated, False when it was already correct."""
    settings = panel_settings(panel_url)
    base = keycloak_url.rstrip("/")

    auth = admin_login(transport, base, admin_user, admin_password)
    return update_client(
        transport, base, auth, realm, CLIENT_ID, lambda client: apply_settings(client, settings)
    )


def main() -> int:
    missing = [
        name
        for name in ("KEYCLOAK_URL", "KEYCLOAK_ADMIN_PASSWORD", "ADMIN_PANEL_URL")
        if not os.environ.get(name)
    ]
    if missing:
        print(f"Missing environment variables: {', '.join(missing)}", file=sys.stderr)
        return 1
    try:
        changed = sync(
            keycloak_url=os.environ["KEYCLOAK_URL"],
            admin_user=os.environ.get("KEYCLOAK_ADMIN_USER") or "admin",
            admin_password=os.environ["KEYCLOAK_ADMIN_PASSWORD"],
            panel_url=os.environ["ADMIN_PANEL_URL"],
            realm=os.environ.get("KEYCLOAK_REALM") or "podwozka",
        )
    except SyncError as error:
        print(f"sync_admin_panel_client: {error}", file=sys.stderr)
        return 1
    panel = os.environ["ADMIN_PANEL_URL"].rstrip("/")
    print(f"{CLIENT_ID}: {'updated for' if changed else 'already set to'} {panel}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
