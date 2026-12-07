from typing import Any

import pytest
from cryptography.hazmat.primitives.asymmetric import rsa
from httpx import AsyncClient

from tests.conftest import TokenFactory, auth

pytestmark = pytest.mark.integration


async def test_request_without_token_is_rejected_401(client: AsyncClient) -> None:
    response = await client.get("/me")
    assert response.status_code == 401
    assert response.headers["www-authenticate"].startswith("Bearer")


@pytest.mark.parametrize(
    "overrides",
    [
        pytest.param({"audience": "some-other-api"}, id="wrong-audience"),
        pytest.param({"issuer": "http://evil.example/realms/podwozka"}, id="wrong-issuer"),
        pytest.param({"expires_in": -120}, id="expired"),
        pytest.param({"client": "unknown-client"}, id="client-not-allowed"),
        pytest.param({"kid": "unknown-kid"}, id="unknown-kid"),
        pytest.param(
            {"key": rsa.generate_private_key(public_exponent=65537, key_size=2048)},
            id="bad-signature",
        ),
    ],
)
async def test_invalid_tokens_are_rejected(
    client: AsyncClient, make_token: TokenFactory, overrides: dict[str, Any]
) -> None:
    response = await client.get("/me", headers=auth(make_token(**overrides)))
    assert response.status_code == 401


async def test_request_with_garbage_token_is_rejected_401(client: AsyncClient) -> None:
    response = await client.get("/me", headers=auth("not-a-jwt"))
    assert response.status_code == 401


async def test_passenger_cannot_use_admin_endpoints(
    client: AsyncClient, make_token: TokenFactory
) -> None:
    response = await client.get("/admin/regions", headers=auth(make_token(roles=("passenger",))))
    assert response.status_code == 403


async def test_passenger_cannot_use_driver_endpoints(
    client: AsyncClient, make_token: TokenFactory
) -> None:
    response = await client.get(
        "/drivers/me/current", headers=auth(make_token(roles=("passenger",)))
    )
    assert response.status_code == 403


async def test_admin_role_can_use_admin_endpoints(
    client: AsyncClient, make_token: TokenFactory
) -> None:
    token = make_token(roles=("admin",), client="admin-panel")
    response = await client.get("/admin/regions", headers=auth(token))
    assert response.status_code == 200
