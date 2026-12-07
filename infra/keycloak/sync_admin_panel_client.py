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

import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable
from typing import Any

CLIENT_ID = "admin-panel"
LOGOUT_ATTRIBUTE = "post.logout.redirect.uris"

# (method, url, headers, body) -> (status, parsed JSON body or None)
Transport = Callable[[str, str, dict[str, str], bytes | None], tuple[int, Any]]


class SyncError(Exception):
    pass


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


def http_transport(
    method: str, url: str, headers: dict[str, str], body: bytes | None
) -> tuple[int, Any]:
    if not url.startswith(("http://", "https://")):
        raise SyncError(f"refusing non-HTTP URL {url!r}")
    request = urllib.request.Request(url, data=body, headers=headers, method=method)  # noqa: S310
    try:
        with urllib.request.urlopen(request, timeout=30) as response:  # noqa: S310
            raw = response.read()
            return response.status, json.loads(raw) if raw else None
    except urllib.error.HTTPError as error:
        return error.code, None
    except urllib.error.URLError as error:
        raise SyncError(f"{method} {url}: {error.reason}") from error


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

    form = urllib.parse.urlencode(
        {
            "grant_type": "password",
            "client_id": "admin-cli",
            "username": admin_user,
            "password": admin_password,
        }
    ).encode()
    status, token = transport(
        "POST",
        f"{base}/realms/master/protocol/openid-connect/token",
        {"Content-Type": "application/x-www-form-urlencoded"},
        form,
    )
    if status == 404:
        raise SyncError(
            "the master realm is not reachable at KEYCLOAK_URL (HTTP 404): on staging the edge "
            "proxy blocks /realms/master and /admin publicly. Open the break-glass window first "
            "(README, 'Keycloak: konsola administracyjna') or use kcadm.sh via az containerapp exec"
        )
    if status != 200 or not isinstance(token, dict) or "access_token" not in token:
        raise SyncError(f"admin login failed (HTTP {status}): check KEYCLOAK_ADMIN_* variables")
    auth = {"Authorization": f"Bearer {token['access_token']}"}

    clients_url = f"{base}/admin/realms/{urllib.parse.quote(realm)}/clients"
    status, found = transport("GET", f"{clients_url}?clientId={CLIENT_ID}", auth, None)
    if status != 200 or not isinstance(found, list) or len(found) != 1:
        raise SyncError(f"client {CLIENT_ID} not found in realm {realm} (HTTP {status})")
    client = found[0]

    updated = apply_settings(client, settings)
    if updated is None:
        return False
    status, _ = transport(
        "PUT",
        f"{clients_url}/{client['id']}",
        {**auth, "Content-Type": "application/json"},
        json.dumps(updated).encode(),
    )
    if status != 204:
        raise SyncError(f"updating client {CLIENT_ID} failed (HTTP {status})")
    return True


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
