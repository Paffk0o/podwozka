from typing import Any

import pytest

from app.core import events
from app.core.redis import get_redis

pytestmark = pytest.mark.integration


async def test_publish_delivers_to_subscribers() -> None:
    pubsub = get_redis().pubsub()
    await pubsub.subscribe("ride:2")
    await pubsub.get_message(timeout=1)  # subscribe confirmation

    await events.publish("ride:2", {"type": "ok"})

    message: Any = await pubsub.get_message(timeout=1)
    assert message is not None
    assert '"ok"' in message["data"]
    await pubsub.aclose()
