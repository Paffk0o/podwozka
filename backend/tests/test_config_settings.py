import pytest

from app.core.config import Settings

pytestmark = pytest.mark.unit


def test_database_dsn_requires_database_url() -> None:
    settings = Settings(_env_file=None, database_url=None)
    with pytest.raises(RuntimeError, match="DATABASE_URL is not set"):
        _ = settings.database_dsn


def test_database_dsn_returns_configured_url() -> None:
    url = "postgresql+asyncpg://user@db:5432/app"
    assert Settings(_env_file=None, database_url=url).database_dsn == url
