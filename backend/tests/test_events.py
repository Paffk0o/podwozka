from typing import Any

import pytest

from app.core import events
from app.core.redis import get_redis


class BrokenRedis:
    async def publish(self, channel: str, message: str) -> int:
        raise ConnectionError("redis down")


async def test_publish_swallows_redis_failure_and_logs(
    monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    monkeypatch.setattr(events, "get_redis", lambda: BrokenRedis())
    # alembic's fileConfig (run by the migration fixture) disables pre-existing loggers
    monkeypatch.setattr(events.log, "disabled", False)

    await events.publish("ride:1", {"type": "x"})  # must not raise

    assert "publish to ride:1 failed" in caplog.text


async def test_publish_delivers_to_subscribers() -> None:
    pubsub = get_redis().pubsub()
    await pubsub.subscribe("ride:2")
    await pubsub.get_message(timeout=1)  # subscribe confirmation

    await events.publish("ride:2", {"type": "ok"})

    message: Any = await pubsub.get_message(timeout=1)
    assert message is not None
    assert '"ok"' in message["data"]
    await pubsub.aclose()
