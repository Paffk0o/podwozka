"""End-to-end demo of online payments (Stripe test mode) through the real API.

    # .env in the repo root: STRIPE_PUBLISHABLE_KEY / STRIPE_SECRET_KEY (pk_test / sk_test) and
    # STRIPE_WEBHOOK_SECRET from `docker compose run --rm stripe-cli listen --print-secret`
    docker compose --profile stripe up -d --build
    uv run --project backend python scripts/demo_payments.py

Against staging: `--api https://<api> --keycloak https://<kc>` (STRIPE_SECRET_KEY in the
environment, the same test account as the API).

The script plays the passenger's PaymentSheet on the server side with Stripe test methods:
card `pm_card_visa`, BLIK with any 6-digit code (Stripe sandbox). Payment states come ONLY from
Stripe webhooks (stripe-cli forwards them to the local API); the script just waits for them.

Scenario (logins, onboarding and clean-up shared with scripts/demo_flow.py):
1. card: order -> PaymentSheet (hold) -> webhook `authorized` -> dispatch -> driver accepts ->
   ride -> complete -> capture -> webhook `paid`;
2. BLIK: order -> payment -> webhook `paid` -> dispatch -> driver accepts and cancels ->
   refund -> webhook `refunded`.
Exit code 0 = both scenarios passed.
"""

import argparse
import asyncio
import io
import json
import os
import sys
import time
from pathlib import Path
from typing import Any

import demo_flow as demo
import httpx
import stripe
from demo_flow import DemoError, User, expect, ok, step

ROOT = Path(__file__).resolve().parents[1]


def stripe_secret_key() -> str:
    """STRIPE_SECRET_KEY from the environment or the repo-root .env (never printed)."""
    key = os.environ.get("STRIPE_SECRET_KEY")
    env_file = ROOT / ".env"
    if not key and env_file.exists():
        for line in env_file.read_text(encoding="utf-8").splitlines():
            name, _, value = line.partition("=")
            if name.strip() == "STRIPE_SECRET_KEY":
                key = value.strip()
    if not key or not key.startswith("sk_test_"):
        raise DemoError("STRIPE_SECRET_KEY (sk_test_…) missing — the demo runs in test mode only")
    return key


class PaymentSheet:
    """What flutter_stripe does in the app, done with the secret key and test methods."""

    def __init__(self, secret_key: str) -> None:
        self.client = stripe.StripeClient(secret_key)

    def pay_card(self, intent_id: str) -> str:
        intent = self.client.v1.payment_intents.confirm(
            intent_id, {"payment_method": "pm_card_visa"}
        )
        return intent.status

    def pay_blik(self, intent_id: str) -> str:
        intent = self.client.v1.payment_intents.confirm(
            intent_id,
            {
                "payment_method_data": {"type": "blik"},
                "payment_method_options": {"blik": {"code": "123456"}},
            },
        )
        return intent.status


async def follow(passenger: User, ride_id: str) -> tuple[Any, list[dict[str, Any]], Any]:
    ws = await demo.ws_open(passenger)
    events: list[dict[str, Any]] = []
    reader = asyncio.create_task(demo.collect(ws, events))
    await ws.send(json.dumps({"type": "subscribe", "ride_id": ride_id}))
    await demo.wait_for(events, lambda m: m["type"] == "subscribed", "subscription")
    return ws, events, reader


async def payment_status(events: list[dict[str, Any]], status: str, seconds: float = 30) -> None:
    await demo.wait_for(
        events,
        lambda m: m["type"] == "ride.payment" and m["payment_status"] == status,
        f"ride.payment {status} (is stripe-cli forwarding webhooks?)",
        seconds,
    )


def order(passenger: User, method: str) -> dict[str, Any]:
    quote = passenger.call(
        "POST", "/quotes", 201, json={"pickup": demo.PICKUP, "destination": demo.DESTINATION}
    )
    created: dict[str, Any] = passenger.call(
        "POST", "/rides", 201, json={"quote_id": quote["id"], "payment_method": method}
    )
    ride, payment = created["ride"], created["payment"]
    expect(payment is not None, f"{method}: no PaymentSheet data — Stripe keys missing in the API?")
    expect(
        ride["status"] == "requested" and ride["payment_status"] == "pending",
        f"{method}: ride {ride['status']} / {ride['payment_status']}",
    )
    ok(
        f"zamówiono kurs {ride['id'][:8]}… za {demo.zl(ride['price'])} — czeka na płatność "
        f"(requested / pending), PaymentIntent {payment['payment_intent_id'][:14]}…"
    )
    return created


async def accept_offer(driver: User, ride_id: str, events: list[dict[str, Any]]) -> None:
    await demo.wait_for(
        events, lambda m: m["type"] == "offer.new" and m["ride_id"] == ride_id, "offer.new"
    )
    offer = driver.call("GET", "/drivers/me/current")["pending_offer"]
    expect(offer is not None and offer["ride"]["id"] == ride_id, "offer not in /current")
    accepted = driver.call("POST", f"/drivers/me/offers/{offer['id']}/accept")
    expect(accepted["status"] == "accepted", f"accept -> {accepted['status']}")
    ok("kierowca przyjął ofertę")


async def card_ride(passenger: User, driver: User, sheet: PaymentSheet, de: list[Any]) -> None:
    step("Karta: zamówienie i PaymentSheet (blokada środków)")
    created = order(passenger, "card")
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    ws, events, reader = await follow(passenger, ride_id)
    status = sheet.pay_card(intent_id)
    expect(status == "requires_capture", f"card PaymentIntent: {status}")
    ok("karta testowa pm_card_visa — środki zablokowane (requires_capture)")
    await payment_status(events, "authorized")
    ok("webhook → authorized → kurs idzie do dyspozycji")

    step("Karta: kurs")
    await accept_offer(driver, ride_id, de)
    for action in ("depart", "arrived", "start", "complete"):
        driver.call("POST", f"/drivers/me/rides/{ride_id}/actions", json={"action": action})
    ok("dojazd → na miejscu → start → koniec; backend zleca capture")
    await payment_status(events, "paid")
    final = passenger.call("GET", f"/rides/{ride_id}")
    expect(
        final["status"] == "completed" and final["payment_status"] == "paid",
        f"card ride: {final['status']} / {final['payment_status']}",
    )
    ok(f"webhook → paid: pobrano {demo.zl(final['price'])}")
    await ws.close()
    await reader


async def blik_ride(passenger: User, driver: User, sheet: PaymentSheet, de: list[Any]) -> None:
    step("BLIK: zamówienie i płatność od razu")
    created = order(passenger, "blik")
    ride_id, intent_id = created["ride"]["id"], created["payment"]["payment_intent_id"]
    ws, events, reader = await follow(passenger, ride_id)
    status = sheet.pay_blik(intent_id)
    ok(f"kod BLIK 123456 (sandbox) — PaymentIntent {status}")
    await payment_status(events, "paid", seconds=60)
    ok("webhook → paid → kurs idzie do dyspozycji")

    step("BLIK: kierowca anuluje → zwrot")
    await accept_offer(driver, ride_id, de)
    cancelled = driver.call(
        "POST", f"/drivers/me/rides/{ride_id}/cancel", json={"reason": "Demo: awaria auta"}
    )
    expect(cancelled["status"] == "cancelled_by_driver", f"cancel -> {cancelled['status']}")
    ok("anulowanie bez winy pasażera — backend zleca zwrot")
    await payment_status(events, "refunded", seconds=60)
    final = passenger.call("GET", f"/rides/{ride_id}")
    expect(final["payment_status"] == "refunded", f"BLIK ride: {final['payment_status']}")
    ok(f"webhook → refunded: zwrócono {demo.zl(final['price'])}")
    await ws.close()
    await reader


async def scenarios(passenger: User, driver: User, sheet: PaymentSheet) -> None:
    step("Kierowca online")
    driver.call("PUT", "/drivers/me/availability", json={"online": True})
    driver_ws = await demo.ws_open(driver)
    driver_events: list[dict[str, Any]] = []
    driver_reader = asyncio.create_task(demo.collect(driver_ws, driver_events))
    await demo.send_position(driver_ws, **demo.DRIVER_START)
    await asyncio.sleep(1)
    ok("online, pozycja wysłana")
    try:
        await card_ride(passenger, driver, sheet, driver_events)
        await demo.send_position(driver_ws, **demo.DRIVER_START)  # fresh position for dispatch
        await blik_ride(passenger, driver, sheet, driver_events)
    finally:
        driver.call("PUT", "/drivers/me/availability", json={"online": False})
        await driver_ws.close()
        await driver_reader


def main() -> int:
    started = time.monotonic()
    try:
        sheet = PaymentSheet(stripe_secret_key())
        health = httpx.get(f"{demo.API}/health", timeout=5)
        expect(health.status_code == 200, f"API {demo.API} not healthy")
        config = httpx.get(f"{demo.API}/config", timeout=5).json()
        expect(
            "card" in config.get("payment_methods", []),
            "API offers no online payments — STRIPE_* keys missing in .env?",
        )
        passenger = User(
            "pasażer", os.environ.get("DEMO_PASSENGER", "pasazer@podwozka.test"), "passenger"
        )
        driver = User("kierowca", os.environ.get("DEMO_DRIVER", "kierowca@podwozka.test"), "driver")
        admin = User("admin", os.environ.get("DEMO_ADMIN", "admin@podwozka.test"), "admin")
        demo.profiles(passenger, driver, admin)
        demo.driver_onboarding(driver, admin, demo.region_id(passenger, "Gmina Wieliczka"))
        demo.clean_leftovers(passenger, driver)
        asyncio.run(scenarios(passenger, driver, sheet))
    except (DemoError, httpx.HTTPError, stripe.StripeError, OSError, TimeoutError) as exc:
        print(f"\n✗ DEMO NIEUDANE: {exc}", file=sys.stderr)
        print(
            "  Czy działa `docker compose --profile stripe up -d` (api, worker, stripe-cli)?",
            file=sys.stderr,
        )
        return 1
    print(f"\n✔ Demo płatności zakończone powodzeniem w {time.monotonic() - started:.0f} s")
    return 0


def parse_args() -> None:
    parser = argparse.ArgumentParser(description="Podwózka: online payments demo (Stripe test).")
    parser.add_argument("--api", default=demo.API, help="API base URL (env DEMO_API)")
    parser.add_argument(
        "--keycloak", default=demo.KEYCLOAK, help="Keycloak URL (env DEMO_KEYCLOAK)"
    )
    args = parser.parse_args()
    demo.API = args.api.rstrip("/")
    demo.WS = demo.API.replace("http", "ws", 1) + "/ws"
    demo.KEYCLOAK = args.keycloak.rstrip("/")


if __name__ == "__main__":
    parse_args()
    if isinstance(sys.stdout, io.TextIOWrapper):
        sys.stdout.reconfigure(encoding="utf-8")  # Windows consoles default to cp1250
        sys.stderr.reconfigure(encoding="utf-8")  # type: ignore[union-attr]
    sys.exit(main())
