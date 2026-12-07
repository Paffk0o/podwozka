import pytest

from app.core import events

pytestmark = pytest.mark.unit


class BrokenRedis:
    async def publish(self, channel: str, message: str) -> int:
        raise ConnectionError("redis down")


async def test_publish_swallows_redis_failure_and_logs(
    monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    monkeypatch.setattr(events, "get_redis", lambda: BrokenRedis())

    await events.publish("ride:1", {"type": "x"})  # must not raise

    assert "publish to ride:1 failed" in caplog.text
