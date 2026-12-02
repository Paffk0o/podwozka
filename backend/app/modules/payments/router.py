"""Stripe webhook — the ONLY source of truth for online payment state.

No JWT: the request is authenticated by the `Stripe-Signature` header (HMAC of the raw body
with STRIPE_WEBHOOK_SECRET). Idempotent per `event.id` (table `stripe_events`).
"""

import json
import logging

import stripe
from fastapi import APIRouter, HTTPException, Request, status

from app.core.config import get_settings
from app.core.db import SessionDep
from app.modules.payments import service

log = logging.getLogger(__name__)

router = APIRouter(prefix="/payments", tags=["payments"])


@router.post(
    "/stripe/webhook",
    status_code=status.HTTP_200_OK,
    summary="Webhook Stripe (bez autoryzacji JWT, weryfikacja podpisu)",
    description="Obsługiwane zdarzenia: `payment_intent.amount_capturable_updated`, "
    "`payment_intent.succeeded`, `payment_intent.payment_failed`, `payment_intent.canceled`, "
    "`refund.created`, `refund.updated`, `refund.failed`. Inne → 200 bez skutków. "
    "Powtórzone `event.id` → 200 bez skutków.",
    responses={
        400: {"description": "Brak lub błędny podpis `Stripe-Signature`, niepoprawne body"},
        503: {"description": "Stripe nieskonfigurowany (brak STRIPE_WEBHOOK_SECRET)"},
    },
)
async def stripe_webhook(request: Request, session: SessionDep) -> None:
    # Header read by hand: it is Stripe's, not part of the apps' API contract.
    stripe_signature = request.headers.get("stripe-signature")
    secret = get_settings().stripe_webhook_secret
    if not secret:
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, "Stripe is not configured")
    payload = await request.body()  # the raw body: the signature covers the exact bytes
    if not stripe_signature:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Missing Stripe-Signature")
    try:
        # Tolerance (5 min) rejects replayed old deliveries.
        stripe.WebhookSignature.verify_header(
            payload, stripe_signature, secret, tolerance=stripe.Webhook.DEFAULT_TOLERANCE
        )
        event = json.loads(payload)
    except stripe.SignatureVerificationError, ValueError:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Invalid signature") from None
    if not isinstance(event, dict) or "id" not in event or "type" not in event:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Not a Stripe event")
    processed = await service.handle_event(session, event)
    log.info("stripe event %s %s processed=%s", event["id"], event["type"], processed)
