"""Registration grants no roles, so the realm's default role decides what a new account can do:
passenger only; `driver` is granted by an admin after approval, `admin` never automatically."""

import json
from pathlib import Path
from typing import Any

import pytest

pytestmark = pytest.mark.unit

REALM = Path(__file__).resolve().parents[2] / "infra" / "keycloak" / "realm-podwozka.json"


def _realm() -> dict[str, Any]:
    data: dict[str, Any] = json.loads(REALM.read_text(encoding="utf-8"))
    return data


def test_default_role_composite_contains_only_passenger_among_app_roles() -> None:
    realm = _realm()
    assert realm["defaultRole"]["name"] == "default-roles-podwozka"
    default = next(r for r in realm["roles"]["realm"] if r["name"] == "default-roles-podwozka")
    granted = set(default["composites"]["realm"])
    assert "passenger" in granted
    assert not granted & {"driver", "admin"}
