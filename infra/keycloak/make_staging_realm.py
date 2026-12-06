"""Generate the staging realm from the local one.

    python infra/keycloak/make_staging_realm.py          # writes infra/keycloak/staging/...
    python infra/keycloak/make_staging_realm.py --check  # CI/pre-commit: fail if out of date

Removes everything that is local-only (client `dev-cli`, test users with a shared password,
`dev-backend-secret`, SMTP via mailpit) and replaces secrets with Keycloak placeholders
`${ENV_VAR}`, resolved from the Keycloak container's environment when the realm is imported
(see https://www.keycloak.org/server/importExport). The values come from Azure Container Apps
secrets (infra/azure), never from the repository.

Import happens only on the first start (an existing realm is skipped): changing a secret later
requires changing it in the Keycloak admin console as well.
"""

import argparse
import copy
import json
import sys
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
SOURCE = HERE / "realm-podwozka.json"
TARGET = HERE / "staging" / "realm-podwozka.json"

LOCAL_ONLY_CLIENTS = {"dev-cli"}
BACKEND_CLIENT = "podwozka-backend"
ADMIN_PANEL_CLIENT = "admin-panel"

# Demo accounts on staging: username, names, realm roles, env var with the password.
# The driver starts as a passenger: the `driver` role is granted by the backend when an admin
# approves the application (scripts/demo_flow.py does that on its first run).
DEMO_USERS = (
    ("pasazer@podwozka.test", "Paweł", "Pasażer", ["passenger"], "DEMO_PASSENGER_PASSWORD"),
    ("kierowca@podwozka.test", "Krzysztof", "Kierowca", ["passenger"], "DEMO_DRIVER_PASSWORD"),
    ("admin@podwozka.test", "Anna", "Admin", ["admin"], "DEMO_ADMIN_PASSWORD"),
)


# Realm settings forced on staging (no SMTP there). Brute-force detection stays on (inherited
# from the local realm and checked in check_staging_settings).
STAGING_REALM_SETTINGS = {
    "registrationAllowed": False,
    "verifyEmail": False,
    "resetPasswordAllowed": False,
}


def placeholder(name: str) -> str:
    return "${" + name + "}"


def make_staging(realm: dict[str, Any]) -> dict[str, Any]:
    staging = copy.deepcopy(realm)
    staging.pop("smtpServer", None)
    staging["sslRequired"] = "external"
    # Staging has no SMTP: self-registration would create accounts stuck on "verify your e-mail"
    # (verifyEmail) and "forgot password" could never send a mail. Accounts on staging are the
    # demo users below (or created by an admin), so all three flows are off.
    staging.update(STAGING_REALM_SETTINGS)

    clients = [c for c in staging["clients"] if c["clientId"] not in LOCAL_ONLY_CLIENTS]
    for client in clients:
        if client["clientId"] == BACKEND_CLIENT:
            client["secret"] = placeholder("KC_BACKEND_CLIENT_SECRET")
            client["description"] = (
                "Konto serwisowe backendu: nadawanie roli driver, usuwanie kont."
            )
            # Without this scope Keycloak 26.8 answers 403 to the service account (Admin API).
            if "kc-admin-api" not in client.get("defaultClientScopes", []):
                raise SystemExit(f"{BACKEND_CLIENT} must keep the kc-admin-api client scope")
        if client["clientId"] == ADMIN_PANEL_CLIENT:
            panel = placeholder("ADMIN_PANEL_URL")
            client["redirectUris"] = [f"{panel}/*"]
            client["webOrigins"] = [panel]
            client["attributes"]["post.logout.redirect.uris"] = f"{panel}/*"
    staging["clients"] = clients

    service_accounts = [u for u in staging.get("users", []) if "serviceAccountClientId" in u]
    demo = [
        {
            "username": username,
            "email": username,
            "emailVerified": True,
            "enabled": True,
            "firstName": first,
            "lastName": last,
            "credentials": [{"type": "password", "value": placeholder(env), "temporary": False}],
            "realmRoles": [*roles, "default-roles-podwozka"],
        }
        for username, first, last, roles, env in DEMO_USERS
    ]
    staging["users"] = demo + service_accounts
    check_staging_settings(staging)
    return staging


def check_staging_settings(staging: dict[str, Any]) -> None:
    if not staging.get("bruteForceProtected"):
        raise SystemExit("staging realm must keep bruteForceProtected = true")
    for key, value in STAGING_REALM_SETTINGS.items():
        if staging.get(key) != value:
            raise SystemExit(f"staging realm must have {key} = {value}")


def check_clean(text: str) -> None:
    for forbidden in ("dev-cli", "Test1234!", "dev-backend-secret", "mailpit"):
        if forbidden in text:
            raise SystemExit(f"staging realm still contains {forbidden!r}")


def render() -> str:
    realm = json.loads(SOURCE.read_text(encoding="utf-8"))
    text = json.dumps(make_staging(realm), ensure_ascii=False, indent=2) + "\n"
    check_clean(text)
    return text


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true", help="fail if the file is out of date")
    args = parser.parse_args()
    text = render()
    if args.check:
        current = TARGET.read_text(encoding="utf-8") if TARGET.exists() else ""
        if current != text:
            print(f"{TARGET} is out of date: run {Path(__file__).name}", file=sys.stderr)
            return 1
        return 0
    TARGET.parent.mkdir(exist_ok=True)
    TARGET.write_text(text, encoding="utf-8", newline="\n")
    print(f"written {TARGET}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
