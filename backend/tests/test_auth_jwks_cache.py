from typing import Any

import pytest

from app.core.security import JwksCache, TokenError

pytestmark = pytest.mark.unit


async def test_jwks_cache_refetches_on_key_rotation() -> None:
    calls = 0
    keysets: list[dict[str, Any]] = [{"keys": []}, {"keys": []}]

    async def fetch() -> dict[str, Any]:
        nonlocal calls
        calls += 1
        return keysets[min(calls - 1, 1)]

    cache = JwksCache(fetch, min_refresh=0)
    with pytest.raises(TokenError):
        await cache.get_key("rotated")
    with pytest.raises(TokenError):
        await cache.get_key("rotated")
    assert calls == 2  # unknown kid triggered a second fetch


async def test_jwks_cache_rate_limits_refetch() -> None:
    calls = 0

    async def fetch() -> dict[str, Any]:
        nonlocal calls
        calls += 1
        return {"keys": []}

    cache = JwksCache(fetch, min_refresh=60)
    for _ in range(3):
        with pytest.raises(TokenError):
            await cache.get_key("missing")
    assert calls == 1  # an attacker sending random kids cannot hammer Keycloak
