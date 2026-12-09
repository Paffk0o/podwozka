"""Test doubles for external integrations (no network in tests)."""

import uuid
from datetime import UTC, datetime, timedelta

from app.core.keycloak_admin import IdentityAdminError
from app.modules.drivers.storage import SignedUpload, StoredBlob
from app.modules.payments.gateway import CreatedIntent, PaymentGatewayError
from app.modules.rides.schemas import PaymentMethod


class FakeStorage:
    """`uploaded` = paths the app PUT a file to (as announced); `blobs` overrides what is
    stored at a path (e.g. a wrong type or size)."""

    def __init__(self) -> None:
        self.uploaded: set[str] = set()
        self.blobs: dict[str, StoredBlob] = {}
        self.announced: dict[str, str] = {}
        self.deleted: list[str] = []

    def upload_url(self, path: str, content_type: str, ttl: timedelta) -> SignedUpload:
        self.announced[path] = content_type
        return SignedUpload(
            url=f"https://blob.test/{path}?sp=c",
            headers={"x-ms-blob-type": "BlockBlob", "Content-Type": content_type},
            expires_at=datetime.now(UTC) + ttl,
        )

    def view_url(self, path: str, ttl: timedelta) -> tuple[str, datetime]:
        return f"https://blob.test/{path}?sp=r", datetime.now(UTC) + ttl

    async def stat(self, path: str) -> StoredBlob | None:
        if path in self.blobs:
            return self.blobs[path]
        if path in self.uploaded:
            return StoredBlob(size_bytes=1000, content_type=self.announced.get(path))
        return None

    async def delete(self, path: str) -> None:
        self.deleted.append(path)
        self.uploaded.discard(path)
        self.blobs.pop(path, None)

    async def ensure_container(self) -> None:
        return None


class FakeIdentity:
    def __init__(self) -> None:
        self.granted: list[tuple[str, str]] = []
        self.fail = False
        self.created: list[dict[str, str | None]] = []
        self.create_error: Exception | None = None
        self.deleted: list[str] = []
        self.delete_error: Exception | None = None

    async def create_user(
        self,
        email: str,
        password: str,
        first_name: str,
        last_name: str,
    ) -> str:
        if self.create_error is not None:
            raise self.create_error
        self.created.append(
            {
                "email": email,
                "password": password,
                "first_name": first_name,
                "last_name": last_name,
            }
        )
        return f"kc-user-{len(self.created)}"

    async def delete_user(self, user_id: str) -> None:
        if self.delete_error is not None:
            raise self.delete_error
        self.deleted.append(user_id)

    async def grant_realm_role(self, user_id: str, role: str) -> None:
        if self.fail:
            raise IdentityAdminError("keycloak down")
        self.granted.append((user_id, role))


class FakeQueue:
    def __init__(self) -> None:
        self.expiries: list[tuple[str, float]] = []
        self.pushes: list[tuple[str, str, str, dict[str, str]]] = []

    async def expire_offer_at(self, offer_id: object, delay_s: float) -> None:
        self.expiries.append((str(offer_id), delay_s))

    async def send_push(self, user_id: str, title: str, body: str, data: dict[str, str]) -> None:
        self.pushes.append((user_id, title, body, data))

    def push_titles(self, user_id: str) -> list[str]:
        return [title for uid, title, _, _ in self.pushes if uid == user_id]


class FakePaymentGateway:
    """Records Stripe calls; `fail` makes the next calls raise like a Stripe error."""

    def __init__(self) -> None:
        self.intents: dict[str, dict[str, object]] = {}
        self.calls: list[tuple[str, str, str]] = []  # (action, intent_id, idempotency_key)
        self.fail = False

    async def create_intent(
        self,
        *,
        ride_id: uuid.UUID,
        amount: int,
        currency: str,
        method: PaymentMethod,
        idempotency_key: str,
    ) -> CreatedIntent:
        if self.fail:
            raise PaymentGatewayError("stripe down")
        intent_id = f"pi_test_{uuid.uuid4().hex[:16]}"
        self.intents[intent_id] = {
            "ride_id": str(ride_id),
            "amount": amount,
            "currency": currency,
            "method": method,
            "idempotency_key": idempotency_key,
        }
        return CreatedIntent(id=intent_id, client_secret=f"{intent_id}_secret_x")

    async def _record(self, action: str, intent_id: str, idempotency_key: str) -> None:
        self.calls.append((action, intent_id, idempotency_key))
        if self.fail:
            raise PaymentGatewayError("stripe down")

    async def capture(self, intent_id: str, idempotency_key: str) -> None:
        await self._record("capture", intent_id, idempotency_key)

    async def cancel(self, intent_id: str, idempotency_key: str) -> None:
        await self._record("cancel", intent_id, idempotency_key)

    async def refund(self, intent_id: str, idempotency_key: str) -> None:
        await self._record("refund", intent_id, idempotency_key)

    def actions(self) -> list[str]:
        return [action for action, _, _ in self.calls]
