import sys
from pathlib import Path
from types import ModuleType, SimpleNamespace
from typing import Any

import pytest

from app import worker
from app.core.config import get_settings
from app.modules.dispatch.queue import CeleryQueue
from app.modules.notifications import push
from app.modules.notifications.push import FcmPushSender, LoggingPushSender, get_push_sender

pytestmark = pytest.mark.unit


TOKEN = "fcm-token-" + "x" * 30


async def test_celery_queue_hands_push_to_the_worker(monkeypatch: pytest.MonkeyPatch) -> None:
    calls: list[tuple[Any, ...]] = []
    monkeypatch.setattr(worker.send_push, "delay", lambda *args: calls.append(args))
    await CeleryQueue().send_push("u1", "T", "B", {"k": "v"})
    assert calls == [("u1", "T", "B", {"k": "v"})]


class FakeMessaging:
    class UnregisteredError(Exception):
        pass

    class SenderIdMismatchError(Exception):
        pass

    def __init__(self) -> None:
        self.sent: list[Any] = []

    def MulticastMessage(self, **kwargs: Any) -> Any:
        return SimpleNamespace(**kwargs)

    def Notification(self, **kwargs: Any) -> Any:
        return SimpleNamespace(**kwargs)

    def AndroidConfig(self, **kwargs: Any) -> Any:
        return SimpleNamespace(**kwargs)

    def APNSConfig(self, **kwargs: Any) -> Any:
        return SimpleNamespace(**kwargs)

    def send_each_for_multicast(self, message: Any, app: Any = None) -> Any:
        self.sent.append(message)
        results = [
            SimpleNamespace(success=True, exception=None),
            SimpleNamespace(success=False, exception=self.UnregisteredError("gone")),
            SimpleNamespace(success=False, exception=RuntimeError("quota")),
        ]
        return SimpleNamespace(responses=results[: len(message.tokens)])


def test_fcm_sender_builds_message_and_reports_dead_tokens() -> None:
    fake = FakeMessaging()
    sender = FcmPushSender("unused.json", messaging=fake)
    invalid = sender.send(["ok", "gone", "busy"], "Nowe zlecenie", "Odbiór", {"ride_id": "1"})
    assert invalid == ["gone"]  # transient errors keep the token
    message = fake.sent[0]
    assert message.tokens == ["ok", "gone", "busy"]
    assert message.notification.title == "Nowe zlecenie"
    assert message.data == {"ride_id": "1"}
    assert message.android.priority == "high"


def test_sender_selection_without_credentials(monkeypatch: pytest.MonkeyPatch) -> None:
    get_push_sender.cache_clear()
    assert isinstance(get_push_sender(), LoggingPushSender)
    monkeypatch.setattr(get_settings(), "firebase_credentials_file", "/nope/firebase.json")
    get_push_sender.cache_clear()
    assert isinstance(push.get_push_sender(), LoggingPushSender)  # missing file: only logged
    get_push_sender.cache_clear()
    assert LoggingPushSender().send(["t"], "T", "B", {}) == []


def test_logging_sender_logs_no_personal_data(caplog: pytest.LogCaptureFixture) -> None:
    caplog.set_level("INFO", logger="app.modules.notifications.push")
    data = {"type": "offer.new", "ride_id": "r-1", "offer_id": "o-1", "phone": "+48600100200"}
    LoggingPushSender().send([TOKEN], "Jan Kowalski", "Odbiór: ul. Długa 5", data)
    assert "offer.new" in caplog.text and "r-1" in caplog.text and "o-1" in caplog.text
    for secret in (TOKEN, "Jan Kowalski", "ul. Długa 5", "+48600100200"):
        assert secret not in caplog.text


def test_fcm_sender_initialises_the_firebase_sdk(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """The real constructor path, with a fake `firebase_admin` package (no key, no network)."""
    calls: list[tuple[str, Any]] = []
    messaging = FakeMessaging()

    def certificate(path: str) -> str:
        calls.append(("certificate", path))
        return f"cert:{path}"

    def initialize_app(cred: str, name: str) -> str:
        calls.append(("initialize_app", (cred, name)))
        return "firebase-app"

    credentials_module = ModuleType("firebase_admin.credentials")
    credentials_module.Certificate = certificate  # type: ignore[attr-defined]
    firebase_admin = ModuleType("firebase_admin")
    firebase_admin.initialize_app = initialize_app  # type: ignore[attr-defined]
    firebase_admin.credentials = credentials_module  # type: ignore[attr-defined]
    firebase_admin.messaging = messaging  # type: ignore[attr-defined]
    monkeypatch.setitem(sys.modules, "firebase_admin", firebase_admin)
    monkeypatch.setitem(sys.modules, "firebase_admin.credentials", credentials_module)
    monkeypatch.setitem(sys.modules, "firebase_admin.messaging", messaging)  # type: ignore[arg-type]

    key = tmp_path / "firebase-service-account.json"
    key.write_text("{}")
    monkeypatch.setattr(get_settings(), "firebase_credentials_file", str(key))
    get_push_sender.cache_clear()
    try:
        sender = get_push_sender()
    finally:
        get_push_sender.cache_clear()

    assert isinstance(sender, FcmPushSender)
    assert calls == [
        ("certificate", str(key)),
        ("initialize_app", (f"cert:{key}", "podwozka-push")),
    ]
    assert sender.send(["ok"], "Nowe zlecenie", "Odbiór", {}) == []
    assert messaging.sent[0].tokens == ["ok"]
