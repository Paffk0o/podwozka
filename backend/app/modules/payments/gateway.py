"""Stripe calls behind an interface (tests use a fake, never the network).

Every call carries an idempotency key, so a retried request never charges, captures or refunds
twice. The result of capture / cancel / refund is NOT trusted here: the payment state changes
only when the webhook confirms it.
"""

import uuid
from collections.abc import AsyncIterator, Callable
from contextlib import asynccontextmanager
from dataclasses import dataclass
from typing import Protocol

import stripe

from app.core.config import get_settings
from app.modules.rides.schemas import PaymentMethod


class PaymentGatewayError(Exception):
    """The payment provider refused the call or could not be reached."""


@dataclass(frozen=True, slots=True)
class CreatedIntent:
    id: str
    client_secret: str


class PaymentGateway(Protocol):
    async def create_intent(
        self,
        *,
        ride_id: uuid.UUID,
        amount: int,
        currency: str,
        method: PaymentMethod,
        idempotency_key: str,
    ) -> CreatedIntent: ...

    async def capture(self, intent_id: str, idempotency_key: str) -> None: ...

    async def cancel(self, intent_id: str, idempotency_key: str) -> None: ...

    async def refund(self, intent_id: str, idempotency_key: str) -> None: ...


class StripeGateway:
    """Stripe API through the official SDK's async methods (HTTPX client).

    `http_client_factory` lets tests put a fake HTTP transport under the real SDK."""

    def __init__(
        self,
        secret_key: str,
        http_client_factory: Callable[[], stripe.HTTPXClient] = stripe.HTTPXClient,
        max_network_retries: int = 2,
    ) -> None:
        self._secret_key = secret_key
        self._http_client_factory = http_client_factory
        self._max_network_retries = max_network_retries

    @asynccontextmanager
    async def _stripe(self) -> AsyncIterator[stripe.StripeClient]:
        # A client per call: Celery runs every task in a new event loop and an HTTPX pool
        # must not outlive the loop that created it.
        http = self._http_client_factory()
        try:
            yield stripe.StripeClient(
                self._secret_key,
                http_client=http,
                max_network_retries=self._max_network_retries,
            )
        except stripe.StripeError as exc:
            raise PaymentGatewayError(str(exc)) from exc
        finally:
            await http.close_async()  # type: ignore[no-untyped-call]

    async def create_intent(
        self,
        *,
        ride_id: uuid.UUID,
        amount: int,
        currency: str,
        method: PaymentMethod,
        idempotency_key: str,
    ) -> CreatedIntent:
        async with self._stripe() as client:
            if method == PaymentMethod.CARD:
                # Card + Google Pay / Apple Pay (wallets are cards): hold now, capture after
                # the ride.
                intent = await client.v1.payment_intents.create_async(
                    {
                        "amount": amount,
                        "currency": currency,
                        "capture_method": "manual",
                        "allowed_payment_method_types": ["card"],
                        "metadata": {"ride_id": str(ride_id)},
                        "description": f"Podwózka — kurs {ride_id}",
                    },
                    {"idempotency_key": idempotency_key},
                )
            else:
                # BLIK has no manual capture: charged at order, refunded on cancellation.
                intent = await client.v1.payment_intents.create_async(
                    {
                        "amount": amount,
                        "currency": currency,
                        "allowed_payment_method_types": ["blik"],
                        "metadata": {"ride_id": str(ride_id)},
                        "description": f"Podwózka — kurs {ride_id}",
                    },
                    {"idempotency_key": idempotency_key},
                )
        if not intent.client_secret:
            raise PaymentGatewayError("PaymentIntent without client_secret")
        return CreatedIntent(id=intent.id, client_secret=intent.client_secret)

    async def capture(self, intent_id: str, idempotency_key: str) -> None:
        async with self._stripe() as client:
            await client.v1.payment_intents.capture_async(
                intent_id, None, {"idempotency_key": idempotency_key}
            )

    async def cancel(self, intent_id: str, idempotency_key: str) -> None:
        async with self._stripe() as client:
            await client.v1.payment_intents.cancel_async(
                intent_id,
                {"cancellation_reason": "abandoned"},
                {"idempotency_key": idempotency_key},
            )

    async def refund(self, intent_id: str, idempotency_key: str) -> None:
        async with self._stripe() as client:
            await client.v1.refunds.create_async(
                {
                    "payment_intent": intent_id,
                    "reason": "requested_by_customer",
                },
                {"idempotency_key": idempotency_key},
            )


_gateway: PaymentGateway | None = None


def get_payment_gateway() -> PaymentGateway | None:
    """None when Stripe is not configured (only cash is offered then)."""
    global _gateway
    if _gateway is None:
        settings = get_settings()
        if not settings.online_payments_enabled or not settings.stripe_secret_key:
            return None
        _gateway = StripeGateway(settings.stripe_secret_key)
    return _gateway


def set_payment_gateway(gateway: PaymentGateway | None) -> None:
    """Tests replace the gateway with a fake."""
    global _gateway
    _gateway = gateway
