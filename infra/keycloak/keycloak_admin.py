"""Shared Keycloak Admin API helpers for the sync_*.py scripts (standard library only)."""

import json
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable
from typing import Any

# (method, url, headers, body) -> (status, parsed JSON body or None)
Transport = Callable[[str, str, dict[str, str], bytes | None], tuple[int, Any]]


class SyncError(Exception):
    pass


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


def admin_login(
    transport: Transport, base: str, admin_user: str, admin_password: str
) -> dict[str, str]:
    """Authorization header of the master realm admin (admin-cli password grant)."""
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
    return {"Authorization": f"Bearer {token['access_token']}"}


def update_client(
    transport: Transport,
    base: str,
    auth: dict[str, str],
    realm: str,
    client_id: str,
    apply: Callable[[dict[str, Any]], dict[str, Any] | None],
) -> bool:
    """Fetch the client, let [apply] return a changed representation (None = no change), PUT it.

    Returns True when the client was updated, False when it was already correct.
    """
    clients_url = f"{base}/admin/realms/{urllib.parse.quote(realm)}/clients"
    status, found = transport("GET", f"{clients_url}?clientId={client_id}", auth, None)
    if status != 200 or not isinstance(found, list) or len(found) != 1:
        raise SyncError(f"client {client_id} not found in realm {realm} (HTTP {status})")
    client = found[0]

    updated = apply(client)
    if updated is None:
        return False
    status, _ = transport(
        "PUT",
        f"{clients_url}/{client['id']}",
        {**auth, "Content-Type": "application/json"},
        json.dumps(updated).encode(),
    )
    if status != 204:
        raise SyncError(f"updating client {client_id} failed (HTTP {status})")
    return True
