import os

os.environ.setdefault("ENVIRONMENT", "test")
os.environ.setdefault(
    "DATABASE_URL", "postgresql+asyncpg://podwozka:podwozka@localhost:5432/podwozka_test"
)
os.environ.setdefault("OIDC_ISSUER", "http://keycloak.test/realms/podwozka")
os.environ.setdefault("REDIS_URL", "redis://localhost:6379/15")

import time
import uuid
from collections.abc import AsyncIterator, Callable, Iterator
from datetime import datetime
from pathlib import Path
from typing import Any

import jwt
import pytest
from alembic import command
from alembic.config import Config
from cryptography.hazmat.primitives.asymmetric import rsa
from httpx import ASGITransport, AsyncClient
from jwt.algorithms import RSAAlgorithm
from sqlalchemy import text

from app.common.schemas import GeoPoint
from app.core import security
from app.core.config import get_settings
from app.core.db import dispose_engine, get_engine, get_sessionmaker
from app.core.redis import close_redis, get_redis
from app.main import app
from app.models import Base
from app.modules.dispatch.queue import set_task_queue
from app.modules.pricing.routing import Route, get_routing_provider
from app.seed import seed
from tests.fakes import FakeQueue

BACKEND_DIR = Path(__file__).resolve().parents[1]
KID = "test-key-1"
_private_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)


def _jwks() -> dict[str, Any]:
    public_jwk = RSAAlgorithm.to_jwk(_private_key.public_key(), as_dict=True)
    public_jwk.update({"kid": KID, "use": "sig", "alg": "RS256"})
    return {"keys": [public_jwk]}


TokenFactory = Callable[..., str]


@pytest.fixture(scope="session")
def make_token() -> TokenFactory:
    settings = get_settings()

    def factory(
        *,
        sub: str | None = None,
        roles: tuple[str, ...] = ("passenger",),
        client: str = "passenger-app",
        audience: str | None = None,
        issuer: str | None = None,
        expires_in: int = 300,
        email: str | None = "jan@podwozka.test",
        name: str | None = "Jan Kowalski",
        key: Any = None,
        kid: str = KID,
    ) -> str:
        now = int(time.time())
        claims = {
            "sub": sub or str(uuid.uuid4()),
            "iss": issuer or settings.oidc_issuer,
            "aud": audience or settings.oidc_audience,
            "azp": client,
            "iat": now,
            "exp": now + expires_in,
            "realm_access": {"roles": list(roles)},
            "email": email,
            "name": name,
        }
        return jwt.encode(claims, key or _private_key, algorithm="RS256", headers={"kid": kid})

    return factory


@pytest.fixture(scope="session", autouse=True)
def _test_verifier() -> None:
    async def fetch() -> dict[str, Any]:
        return _jwks()

    security._verifier = security.TokenVerifier(get_settings(), security.JwksCache(fetch))


@pytest.fixture(scope="session", autouse=True)
def _migrate_db(request: pytest.FixtureRequest) -> None:
    # Unit tests need no database: skip migrations when the selection holds nothing else.
    if all(item.get_closest_marker("unit") for item in request.session.items):
        return
    cfg = Config(str(BACKEND_DIR / "alembic.ini"))
    command.upgrade(cfg, "head")


@pytest.fixture(autouse=True)
async def _clean_db(request: pytest.FixtureRequest) -> AsyncIterator[None]:
    yield
    if request.node.get_closest_marker("unit"):
        return  # unit tests never touch Postgres or Redis
    tables = ", ".join(t.name for t in Base.metadata.sorted_tables)
    async with get_engine().begin() as conn:
        await conn.execute(text(f"TRUNCATE {tables} CASCADE"))
    await get_redis().flushdb()


@pytest.fixture(scope="session", autouse=True)
async def _dispose() -> AsyncIterator[None]:
    yield
    await dispose_engine()
    await close_redis()


@pytest.fixture
async def client() -> AsyncIterator[AsyncClient]:
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as c:
        yield c


def auth(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


@pytest.fixture
def admin_headers(make_token: TokenFactory) -> dict[str, str]:
    return auth(make_token(sub="admin-1", roles=("admin",), client="admin-panel"))


@pytest.fixture
def passenger_headers(make_token: TokenFactory) -> dict[str, str]:
    return auth(make_token(sub="passenger-1"))


class FixedRouting:
    """Deterministic routing for tests (10 km, 15 min unless told otherwise)."""

    def __init__(self, route: Route | None = None) -> None:
        self.fixed = route or Route(10_000, 900)

    async def route(
        self, origin: GeoPoint, destination: GeoPoint, departure: datetime | None = None
    ) -> Route:
        return self.fixed


@pytest.fixture
async def seeded() -> AsyncIterator[None]:
    """Two demo regions with tariffs + fixed routing."""
    async with get_sessionmaker()() as session:
        await seed(session)
    app.dependency_overrides[get_routing_provider] = lambda: FixedRouting()
    yield
    app.dependency_overrides.pop(get_routing_provider, None)


def place(lat: float, lng: float, address: str = "ul. Testowa 1") -> dict[str, Any]:
    return {"location": {"lat": lat, "lng": lng}, "address": address}


WIELICZKA = place(49.99, 20.06, "Rynek Górny, Wieliczka")
NIEPOLOMICE = place(50.03, 20.22, "Plac Zwycięstwa, Niepołomice")
KRAKOW = place(50.06, 19.94, "Rynek Główny, Kraków")


@pytest.fixture(autouse=True)
def task_queue() -> Iterator[FakeQueue]:
    """Background jobs are recorded, never sent to Celery."""
    fake = FakeQueue()
    set_task_queue(fake)
    yield fake
    set_task_queue(None)
