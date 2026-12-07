"""The real StripeGateway + official SDK over a fake HTTP transport (no calls to Stripe)."""

import uuid
from collections.abc import Callable, Iterator
from typing import Any
from urllib.parse import parse_qs

import pytest
import stripe

from app.core.config import get_settings
from app.modules.payments.gateway import (
    PaymentGatewayError,
    StripeGateway,
    get_payment_gateway,
    set_payment_gateway,
)
from app.modules.rides.schemas import PaymentMethod

pytestmark = pytest.mark.unit


class FakeStripeApi:
    """Records requests; answers with `reply(request) -> (status, json)`."""

    def __init__(self) -> None:
        self.requests: list[Any] = []
        self.reply: Callable[[Any], tuple[int, dict[str, Any]]] = self.ok

    @staticmethod
    def ok(request: Any) -> tuple[int, dict[str, Any]]:
        if request.url.path.startswith("/v1/refunds"):
            return 200, {"id": "re_1", "object": "refund", "status": "pending"}
        return 200, {
            "id": "pi_123",
            "object": "payment_intent",
            "client_secret": "pi_123_secret_abc",
            "status": "requires_payment_method",
        }

    def factory(self) -> stripe.HTTPXClient:
        http = stripe.HTTPXClient()
        lib = http.httpx  # httpx2 or httpx, whichever the SDK picked

        def handle(request: Any) -> Any:
            self.requests.append(request)
            code, body = self.reply(request)
            return lib.Response(code, json=body)

        http._client_async = lib.AsyncClient(transport=lib.MockTransport(handle))
        return http

    def form(self, index: int = -1) -> dict[str, list[str]]:
        return parse_qs(self.requests[index].content.decode())


@pytest.fixture
def api() -> FakeStripeApi:
    return FakeStripeApi()


@pytest.fixture
def gateway(api: FakeStripeApi) -> StripeGateway:
    return StripeGateway("sk_test_fake", http_client_factory=api.factory, max_network_retries=0)


async def test_card_intent_holds_funds(api: FakeStripeApi, gateway: StripeGateway) -> None:
    ride_id = uuid.uuid4()
    intent = await gateway.create_intent(
        ride_id=ride_id,
        amount=6696,
        currency="pln",
        method=PaymentMethod.CARD,
        idempotency_key=f"ride-{ride_id}-intent",
    )
    assert (intent.id, intent.client_secret) == ("pi_123", "pi_123_secret_abc")
    request = api.requests[0]
    assert request.method == "POST" and request.url.path == "/v1/payment_intents"
    assert request.headers["Idempotency-Key"] == f"ride-{ride_id}-intent"
    assert request.headers["Authorization"] == "Bearer sk_test_fake"
    form = api.form()
    assert form["amount"] == ["6696"]
    assert form["currency"] == ["pln"]
    assert form["capture_method"] == ["manual"]
    assert form["allowed_payment_method_types[0]"] == ["card"]
    assert form["metadata[ride_id]"] == [str(ride_id)]
    assert "idempotency_key" not in form  # request option, not an API parameter


async def test_blik_intent_is_charged_at_once(api: FakeStripeApi, gateway: StripeGateway) -> None:
    ride_id = uuid.uuid4()
    await gateway.create_intent(
        ride_id=ride_id,
        amount=2500,
        currency="pln",
        method=PaymentMethod.BLIK,
        idempotency_key="k-blik",
    )
    form = api.form()
    assert form["allowed_payment_method_types[0]"] == ["blik"]
    assert "capture_method" not in form  # BLIK has no manual capture
    assert form["metadata[ride_id]"] == [str(ride_id)]
    assert api.requests[0].headers["Idempotency-Key"] == "k-blik"


async def test_capture_cancel_refund(api: FakeStripeApi, gateway: StripeGateway) -> None:
    await gateway.capture("pi_123", "k-capture")
    await gateway.cancel("pi_123", "k-cancel")
    await gateway.refund("pi_123", "k-refund")
    calls = [(r.method, r.url.path, r.headers["Idempotency-Key"]) for r in api.requests]
    assert calls == [
        ("POST", "/v1/payment_intents/pi_123/capture", "k-capture"),
        ("POST", "/v1/payment_intents/pi_123/cancel", "k-cancel"),
        ("POST", "/v1/refunds", "k-refund"),
    ]
    assert api.form(1)["cancellation_reason"] == ["abandoned"]
    assert api.form(2)["payment_intent"] == ["pi_123"]
    assert api.form(2)["reason"] == ["requested_by_customer"]


async def test_stripe_errors_become_gateway_errors(
    api: FakeStripeApi, gateway: StripeGateway
) -> None:
    def unexpected_state(request: Any) -> tuple[int, dict[str, Any]]:
        return 400, {
            "error": {
                "type": "invalid_request_error",
                "code": "payment_intent_unexpected_state",
                "message": "This PaymentIntent could not be captured",
            }
        }

    api.reply = unexpected_state
    with pytest.raises(PaymentGatewayError, match="could not be captured"):
        await gateway.capture("pi_123", "k")

    def auth_error(request: Any) -> tuple[int, dict[str, Any]]:
        return 401, {"error": {"type": "invalid_request_error", "message": "Invalid API Key"}}

    api.reply = auth_error
    with pytest.raises(PaymentGatewayError, match="Invalid API Key"):
        await gateway.create_intent(
            ride_id=uuid.uuid4(),
            amount=1000,
            currency="pln",
            method=PaymentMethod.CARD,
            idempotency_key="k",
        )


async def test_network_error_becomes_gateway_error(
    api: FakeStripeApi, gateway: StripeGateway
) -> None:
    def down(request: Any) -> tuple[int, dict[str, Any]]:
        raise OSError("connection refused")

    api.reply = down
    with pytest.raises(PaymentGatewayError, match="communicating with Stripe"):
        await gateway.refund("pi_123", "k")


async def test_intent_without_client_secret_is_an_error(
    api: FakeStripeApi, gateway: StripeGateway
) -> None:
    api.reply = lambda request: (
        200,
        {"id": "pi_1", "object": "payment_intent", "client_secret": None},
    )
    with pytest.raises(PaymentGatewayError, match="client_secret"):
        await gateway.create_intent(
            ride_id=uuid.uuid4(),
            amount=1000,
            currency="pln",
            method=PaymentMethod.CARD,
            idempotency_key="k",
        )


@pytest.fixture
def no_gateway() -> Iterator[None]:
    set_payment_gateway(None)
    yield
    set_payment_gateway(None)


def test_gateway_is_stripe_when_configured(
    monkeypatch: pytest.MonkeyPatch, no_gateway: None
) -> None:
    assert get_payment_gateway() is None  # no keys in the test environment
    settings = get_settings()
    monkeypatch.setattr(settings, "stripe_secret_key", "sk_test_fake")
    monkeypatch.setattr(settings, "stripe_publishable_key", "pk_test_fake")
    monkeypatch.setattr(settings, "stripe_webhook_secret", "whsec_fake")
    gateway = get_payment_gateway()
    assert isinstance(gateway, StripeGateway)
    assert get_payment_gateway() is gateway  # one instance
