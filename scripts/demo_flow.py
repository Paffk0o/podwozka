"""End-to-end demo of a cash ride through the real API (no shortcuts into the database).

    docker compose up -d
    uv run --project backend python scripts/demo_flow.py

Against staging (Azure):

    uv run --project backend python scripts/demo_flow.py --api https://<api> --keycloak https://<kc>

Logins: locally the `dev-cli` client (password grant, local only); where it does not exist
(staging) the script logs in like the apps do: Authorization Code + PKCE through the Keycloak
login form of the public clients (no realm changes needed). Credentials: DEMO_PASSENGER /
DEMO_DRIVER / DEMO_ADMIN (usernames) and DEMO_PASSENGER_PASSWORD / DEMO_DRIVER_PASSWORD /
DEMO_ADMIN_PASSWORD (fallback DEMO_PASSWORD, locally Test1234!).

Scenario:
1. driver application in gmina Wieliczka: vehicle, 4 documents uploaded to Azurite via SAS,
   submit -> admin approves (driver role via Keycloak Admin API) — only on the first run;
2. driver goes online and sends positions over the WebSocket (Redis GEO);
3. passenger: quote -> cash order -> follows the ride over the WebSocket;
4. driver: offer -> accept -> depart / arrived / start / complete -> cash collected;
5. ratings both ways -> driver's earnings for today.

Re-runnable: leftovers of an interrupted run are finished or cancelled first.
Exit code 0 = the whole scenario passed.

Registration smoke test (`--register-smoke`, runs ONLY this, not the ride demo):

    uv run --project backend python scripts/demo_flow.py --register-smoke [--api ..] [--keycloak ..]

Registers a brand-new account (random `smoke.<hex>@example.com`, random strong password, random
Polish phone) through POST /api/v1/auth/register without any login, logs in with the password
grant on `passenger-app` and `driver-app`, and checks GET /me: e-mail, phone and name match and the
roles contain `passenger` but not `driver`. Passwords, tokens and secrets are never printed, not
even in error messages. A 429 (per-IP limit) gets a readable message.

Cleanup (always, also after a failure that follows the registration): only when
DEMO_KEYCLOAK_BACKEND_SECRET is set, the script logs in as the `podwozka-backend` service account
(client_credentials), fetches the user by the id returned by the registration (by the e-mail
when the response was lost, e.g. a timeout) and deletes it ONLY if its e-mail is exactly the
generated one. Without that variable the script prints which account
(e-mail) was left behind. A failed cleanup is only a warning and does not change the result.
The API has no account deletion, so the row in the `users` table stays (only Keycloak is cleaned).
"""

import argparse
import asyncio
import base64
import hashlib
import html
import io
import json
import os
import re
import secrets
import sys
import time
from datetime import date
from typing import Any
from urllib.parse import parse_qs, urljoin, urlsplit

import httpx
from websockets.asyncio.client import ClientConnection, connect

API = os.environ.get("DEMO_API", "http://localhost:8000")
WS = API.replace("http", "ws", 1) + "/ws"
KEYCLOAK = os.environ.get("DEMO_KEYCLOAK", "http://localhost:8080")
# Password of the local test users from infra/keycloak (README) — not a secret. Staging demo
# accounts have their own generated passwords (README, "Staging na Azure").
PASSWORD = os.environ.get("DEMO_PASSWORD", "Test1234!")

# Public PKCE clients of the realm and their registered redirect URIs. The redirect is never
# followed: the authorization code is read from the Location header.
PKCE_CLIENTS = {
    "passenger": ("passenger-app", "pl.podwozka.passenger:/oauthredirect"),
    "driver": ("driver-app", "pl.podwozka.driver:/oauthredirect"),
}
_dev_cli_available: bool | None = None

PICKUP = {"location": {"lat": 49.9837, "lng": 20.0553}, "address": "Rynek Górny 1, Wieliczka"}
DESTINATION = {"location": {"lat": 50.0617, "lng": 19.9373}, "address": "Rynek Główny, Kraków"}
DRIVER_START = {"lat": 49.9905, "lng": 20.0640}  # ~1 km from the pickup, inside Wieliczka
DOCUMENTS = ("driving_license", "vehicle_registration", "insurance_oc", "driver_photo")
# A real (tiny) JPEG, so the admin panel can preview demo documents.
DEMO_DOCUMENT_JPEG = base64.b64decode(
    "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAA0JCgsKCA0LCgsODg0PEyAVExISEyccHhcgLikxMC4pLSwzOko+MzZGNy"
    "wtQFdBRkxOUlNSMj5aYVpQYEpRUk//2wBDAQ4ODhMREyYVFSZPNS01T09PT09PT09PT09PT09PT09PT09PT09PT09P"
    "T09PT09PT09PT09PT09PT09PT09PT0//wAARCAA8AGADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAw"
    "QFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkK"
    "FhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmq"
    "KjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEB"
    "AQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRob"
    "HBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOE"
    "hYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+P"
    "n6/9oADAMBAAIRAxEAPwCjaWs97cpbWyb5XztXIGcDPU+wrT/4RbW/+fL/AMip/jR4S/5GW0/4H/6A1Y1fTSlNzcYt"
    "KyXS+9/NdjykoqN2bP8Awi2t/wDPl/5FT/Gj/hFtb/58v/Iqf41jUU+Wr/Mvuf8AmF4dn9//AADZ/wCEW1v/AJ8v/I"
    "qf40f8Itrf/Pl/5FT/ABrGoo5av8y+5/5heHZ/f/wDZ/4RbW/+fL/yKn+NH/CLa3/z5f8AkVP8axqKOWr/ADL7n/mF"
    "4dn9/wDwDZ/4RbW/+fL/AMip/jR/wi2t/wDPl/5FT/Gsaijlq/zL7n/mF4dn9/8AwDZ/4RbW/wDny/8AIqf41mXdrP"
    "ZXL21ymyVMblyDjIz1HsahrZ8W/wDIy3f/AAD/ANAWlGU1NRk07p9LbW833BqLjdB4S/5GW0/4H/6A1Y1bPhL/AJGW"
    "0/4H/wCgNWNTj/Fl6L82D+Ber/QKKs6dEk+pWsMq7o5JkVhnGQSAavWEFveKZTbRoY942b2CP+7dhkk5GCvPPeqnUU"
    "dxKNzIorWjtYZrO+ZoIknTZ5XlSFlHDs3c5yFqS9s7W0t0mEAdkjRHRmbBk3SBmODnHydBjqKn20b2HyPcxaKtXsca"
    "eRJEuxZot+zOdpyR37cZ/Gqtap3VyWrBRRRTEFbPi3/kZbv/AIB/6AtY1bPi3/kZbv8A4B/6AtYy/ix9H+aLXwP1X6"
    "h4S/5GW0/4H/6A1Y1bPhL/AJGW0/4H/wCgNWNRH+LL0X5sH8C9X+g+GV4JkmibbJGwZTjOCDkVONQuQ6srIu0MAoiU"
    "L8wwflxg5HFVaK0cU90Sm0Wkv7mN90bIh3K+FjUDK5xwBj+I/nSLfXII/eBgFKYZQwILFuQRg8knmq1FHJHsHMySaa"
    "SeQyStlsAdMAAdAAOgqOiimlYQUUUUwCtnxb/yMt3/AMA/9AWsatnxb/yMt3/wD/0Baxl/Fj6P80Wvgfqv1IfDt1BZ"
    "a5b3Ny+yJN25sE4ypHQe5qb+ztE/6D//AJJv/jWNRTlSvLmUmvu/VPuClZWaNn+ztE/6D/8A5Jv/AI0f2don/Qf/AP"
    "JN/wDGsail7OX87/D/ACDmX8q/H/M2f7O0T/oP/wDkm/8AjR/Z2if9B/8A8k3/AMaxqKPZy/nf4f5BzL+Vfj/mbP8A"
    "Z2if9B//AMk3/wAaP7O0T/oP/wDkm/8AjWNRR7OX87/D/IOZfyr8f8zZ/s7RP+g//wCSb/40f2don/Qf/wDJN/8AGs"
    "aij2cv53+H+Qcy/lX4/wCZs/2don/Qf/8AJN/8ah8RXUF7rlxc2z74n27WwRnCgdD7isyinGlaXM5N/d+iXYHK6skf"
    "/9k="
)
FINAL = {"completed", "cancelled_by_passenger", "cancelled_by_driver", "no_driver"}


class DemoError(Exception):
    pass


def zl(grosze: int) -> str:
    return f"{grosze / 100:.2f} zł"


def step(text: str) -> None:
    print(f"\n▶ {text}", flush=True)


def ok(text: str) -> None:
    print(f"  ✓ {text}", flush=True)


def expect(condition: bool, message: str) -> None:
    if not condition:
        raise DemoError(message)


def password_for(role: str) -> str:
    return os.environ.get(f"DEMO_{role.upper()}_PASSWORD") or PASSWORD


def token_url() -> str:
    return f"{KEYCLOAK}/realms/podwozka/protocol/openid-connect/token"


def token_dev_cli(username: str, password: str) -> str | None:
    """Password grant via `dev-cli` (local realm only). None = the client does not exist."""
    response = httpx.post(
        token_url(),
        data={
            "grant_type": "password",
            "client_id": "dev-cli",
            "username": username,
            "password": password,
        },
        timeout=20,
    )
    if response.status_code in (400, 401) and response.json().get("error") in (
        "invalid_client",
        "unauthorized_client",
    ):
        return None
    if response.status_code != 200:
        raise DemoError(f"Keycloak login {username}: {response.status_code} {response.text}")
    access: str = response.json()["access_token"]
    return access


def token_pkce(username: str, password: str, client_id: str, redirect_uri: str) -> str:
    """Authorization Code + PKCE through the Keycloak login form, like the mobile apps."""
    verifier = secrets.token_urlsafe(48)
    digest = hashlib.sha256(verifier.encode()).digest()
    challenge = base64.urlsafe_b64encode(digest).rstrip(b"=").decode()
    with httpx.Client(timeout=20, follow_redirects=False) as browser:
        form = browser.get(
            f"{KEYCLOAK}/realms/podwozka/protocol/openid-connect/auth",
            params={
                "client_id": client_id,
                "redirect_uri": redirect_uri,
                "response_type": "code",
                "scope": "openid",
                "state": secrets.token_urlsafe(16),
                "code_challenge": challenge,
                "code_challenge_method": "S256",
            },
        )
        match = re.search(r'<form[^>]*id="kc-form-login"[^>]*action="([^"]+)"', form.text)
        if form.status_code != 200 or match is None:
            raise DemoError(f"Keycloak login form for {client_id}: HTTP {form.status_code}")
        action = urljoin(str(form.url), html.unescape(match.group(1)))
        # Explicit Cookie header: Keycloak marks its cookies Secure, which httpx would not send
        # back over plain http (local Keycloak).
        session = "; ".join(f"{name}={value}" for name, value in form.cookies.items())
        sent = browser.post(
            action,
            data={"username": username, "password": password},
            headers={"Cookie": session},
        )
        code = parse_qs(urlsplit(sent.headers.get("location", "")).query).get("code", [""])[0]
        if sent.status_code not in (302, 303) or not code:
            raise DemoError(f"Keycloak login {username}: wrong credentials? ({sent.status_code})")
        response = browser.post(
            token_url(),
            data={
                "grant_type": "authorization_code",
                "client_id": client_id,
                "code": code,
                "redirect_uri": redirect_uri,
                "code_verifier": verifier,
            },
        )
    if response.status_code != 200:
        raise DemoError(f"Keycloak token {username}: {response.status_code} {response.text}")
    access: str = response.json()["access_token"]
    return access


def token(username: str, role: str) -> str:
    """dev-cli where it exists (local), otherwise PKCE (staging)."""
    global _dev_cli_available
    password = password_for(role)
    if _dev_cli_available is not False:
        access = token_dev_cli(username, password)
        _dev_cli_available = access is not None
        if access is not None:
            return access
    client_id, redirect_uri = PKCE_CLIENTS.get(role, PKCE_CLIENTS["passenger"])
    return token_pkce(username, password, client_id, redirect_uri)


class User:
    def __init__(self, name: str, username: str, role: str) -> None:
        self.name = name
        self.username = username
        self.role = role
        self.refresh()

    def refresh(self) -> None:
        """Access tokens live 5 min; the driver gets a fresh one after approval (new role)."""
        self.token = token(self.username, self.role)
        self.http = httpx.Client(
            base_url=API, headers={"Authorization": f"Bearer {self.token}"}, timeout=20
        )

    def call(self, method: str, path: str, expected: int | tuple[int, ...] = 200, **kw: Any) -> Any:
        response = self.http.request(method, path, **kw)
        codes = (expected,) if isinstance(expected, int) else expected
        if response.status_code not in codes:
            raise DemoError(
                f"{self.name}: {method} {path} -> {response.status_code} {response.text[:300]}"
            )
        return response.json() if response.content else None


async def ws_open(user: User) -> ClientConnection:
    ws = await connect(WS, proxy=None, open_timeout=10)
    await ws.send(json.dumps({"type": "auth", "token": user.token}))
    reply = json.loads(await asyncio.wait_for(ws.recv(), 10))
    expect(reply.get("type") == "auth_ok", f"{user.name}: WebSocket auth failed: {reply}")
    return ws


async def collect(ws: ClientConnection, into: list[dict[str, Any]]) -> None:
    """Background reader: keeps every message the server pushes."""
    try:
        async for raw in ws:
            into.append(json.loads(raw))
    except Exception:  # connection closed at the end of the demo
        return


async def wait_for(
    messages: list[dict[str, Any]], predicate: Any, what: str, seconds: float = 15
) -> dict[str, Any]:
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        for message in messages:
            if predicate(message):
                return message
        await asyncio.sleep(0.2)
    raise DemoError(f"Timed out waiting for {what}")


# --- steps ---


def profiles(passenger: User, driver: User, admin: User) -> None:
    step("Profile użytkowników (PUT /me)")
    passenger.call("PUT", "/me", json={"full_name": "Anna Pasażerka", "phone": "+48600100200"})
    driver.call("PUT", "/me", json={"full_name": "Jan Kierowca", "phone": "+48600100300"})
    admin.call("PUT", "/me", json={"full_name": "Admin Gminy"})
    ok("pasażer, kierowca i admin mają profile")


def region_id(user: User, name: str) -> str:
    regions = user.call("GET", "/regions")
    for region in regions:
        if region["name"] == name:
            return str(region["id"])
    raise DemoError(f"Region {name} not found — did the seed run? ({[r['name'] for r in regions]})")


def driver_onboarding(driver: User, admin: User, wieliczka: str) -> None:
    step("Kierowca: wniosek, dokumenty, zatwierdzenie")
    me = driver.http.get("/drivers/me")
    status = me.json()["status"] if me.status_code == 200 else None
    if status == "approved":
        ok("kierowca już zatwierdzony (poprzedni bieg) — pomijam wniosek")
        return
    if status in (None, "draft", "rejected"):
        driver.call(
            "PUT",
            "/drivers/me/application",
            json={
                "region_id": wieliczka,
                "vehicle": {
                    "make": "Skoda",
                    "model": "Octavia",
                    "color": "szary",
                    "plate": "KWI 12345",
                    "seats": 4,
                },
            },
        )
        ok("wniosek: Gmina Wieliczka, Skoda Octavia KWI12345")
        for doc_type in DOCUMENTS:
            content = DEMO_DOCUMENT_JPEG
            slot = driver.call(
                "POST",
                "/drivers/me/documents",
                201,
                json={"type": doc_type, "content_type": "image/jpeg", "size_bytes": len(content)},
            )
            upload = httpx.put(
                slot["upload_url"], content=content, headers=slot["required_headers"]
            )
            expect(upload.status_code == 201, f"Blob upload {doc_type}: {upload.status_code}")
            driver.call("POST", f"/drivers/me/documents/{slot['document_id']}/complete")
        ok("4 dokumenty wysłane bezpośrednio do Blob Storage linkami SAS")
        submitted = driver.call("POST", "/drivers/me/application/submit")
        expect(submitted["status"] == "pending", f"submit -> {submitted['status']}")
        ok("wniosek wysłany do weryfikacji (pending)")

    sub = driver.call("GET", "/me")["id"]
    pending = admin.call("GET", "/admin/drivers", params={"status": "pending"})
    if any(d["user_id"] == sub for d in pending["items"]):
        doc = admin.call("GET", f"/admin/drivers/{sub}")["documents"][0]
        view = admin.call("GET", f"/admin/drivers/{sub}/documents/{doc['id']}/view-url")
        expect(httpx.get(view["url"]).status_code == 200, "admin cannot open the document")
        ok("admin otwiera dokument linkiem tylko do odczytu")
    approved = admin.call("POST", f"/admin/drivers/{sub}/approve")
    expect(approved["status"] == "approved", f"approve -> {approved['status']}")
    driver.refresh()  # the token now carries the `driver` role from Keycloak
    ok("admin zatwierdził kierowcę — rola driver nadana w Keycloaku")


def clean_leftovers(passenger: User, driver: User) -> None:
    """A previous run may have stopped half-way: finish or cancel what is still open."""
    state = driver.call("GET", "/drivers/me/current")
    ride = state["active_ride"]
    if ride:
        actions = {
            "accepted": ["depart", "arrived", "start", "complete"],
            "driver_arriving": ["arrived", "start", "complete"],
            "arrived": ["start", "complete"],
            "in_progress": ["complete"],
        }[ride["status"]]
        for action in actions:
            driver.call("POST", f"/drivers/me/rides/{ride['id']}/actions", json={"action": action})
        ok(f"dokończono kurs z poprzedniego biegu ({ride['id'][:8]}…)")
    if state["pending_offer"]:
        driver.call("POST", f"/drivers/me/offers/{state['pending_offer']['id']}/decline", 204)
    active = passenger.call("GET", "/rides", params={"active": "true", "limit": 100})["items"]
    for leftover in active:
        if leftover["scheduled_at"] is None:
            passenger.call("POST", f"/rides/{leftover['id']}/cancel", (200, 409), json={})
            ok(f"anulowano niedokończone zamówienie pasażera ({leftover['id'][:8]}…)")


async def send_position(ws: ClientConnection, lat: float, lng: float) -> None:
    await ws.send(
        json.dumps(
            {
                "type": "driver.location",
                "location": {"lat": lat, "lng": lng},
                "heading": 270,
                "speed_mps": 11.0,
                "accuracy_m": 5,
            }
        )
    )


async def ride(passenger: User, driver: User) -> None:
    step("Kierowca online")
    driver.call("PUT", "/drivers/me/availability", json={"online": True})
    driver_ws = await ws_open(driver)
    driver_events: list[dict[str, Any]] = []
    driver_reader = asyncio.create_task(collect(driver_ws, driver_events))
    await send_position(driver_ws, **DRIVER_START)
    await asyncio.sleep(1)  # let the API store the position (Redis GEO)
    ok("online, pozycja wysłana przez WebSocket (~1 km od punktu odbioru)")

    step("Pasażer: wycena i zamówienie za gotówkę")
    quote = passenger.call(
        "POST", "/quotes", 201, json={"pickup": PICKUP, "destination": DESTINATION}
    )
    ok(
        f"wycena {quote['price'] / 100:.2f} zł · {quote['distance_m'] / 1000:.1f} km · "
        f"{quote['duration_s'] // 60} min · {quote['region_name']} (ważna 5 min)"
    )
    created = passenger.call(
        "POST",
        "/rides",
        201,
        json={"quote_id": quote["id"], "payment_method": "cash", "passenger_note": "Demo"},
    )
    ride_id = created["ride"]["id"]
    expect(
        created["ride"]["status"] == "dispatching",
        f"ride status {created['ride']['status']} — no driver found (is the worker running?)",
    )
    ok(f"zamówiono kurs {ride_id[:8]}… — dyspozycja szuka kierowcy")

    passenger_ws = await ws_open(passenger)
    passenger_events: list[dict[str, Any]] = []
    passenger_reader = asyncio.create_task(collect(passenger_ws, passenger_events))
    await passenger_ws.send(json.dumps({"type": "subscribe", "ride_id": ride_id}))
    await wait_for(passenger_events, lambda m: m["type"] == "subscribed", "subscription")
    ok("pasażer śledzi kurs przez WebSocket")

    step("Kierowca: oferta i przyjęcie")
    offer_event = await wait_for(
        driver_events,
        lambda m: m["type"] == "offer.new" and m["ride_id"] == ride_id,
        "offer.new",
    )
    offer = driver.call("GET", "/drivers/me/current")["pending_offer"]
    expect(offer is not None and offer["id"] == offer_event["offer_id"], "offer not in /current")
    ok(
        f"oferta przez WebSocket: odbiór za ~{offer['pickup_eta_s'] // 60 + 1} min, "
        f"pasażer {offer['ride']['passenger']['full_name']}"
    )
    accepted = driver.call("POST", f"/drivers/me/offers/{offer['id']}/accept")
    expect(accepted["status"] == "accepted", f"accept -> {accepted['status']}")
    await wait_for(
        passenger_events, lambda m: m["type"] == "ride.driver_assigned", "driver_assigned"
    )
    seen = passenger.call("GET", f"/rides/{ride_id}")
    ok(
        f"przyjęte — pasażer widzi: {seen['driver']['full_name']}, "
        f"{seen['driver']['vehicle']['make']} {seen['driver']['vehicle']['plate']}"
    )

    step("Kurs: dojazd, na miejscu, start, koniec")
    await driver_ws.send(json.dumps({"type": "subscribe", "ride_id": ride_id}))
    driver.call("POST", f"/drivers/me/rides/{ride_id}/actions", json={"action": "depart"})
    await asyncio.sleep(3.2)  # location broadcasts are throttled to one per 3 s
    await send_position(driver_ws, 49.9860, 20.0590)
    location = await wait_for(
        passenger_events, lambda m: m["type"] == "ride.driver_location", "driver location"
    )
    ok(f"pasażer widzi kierowcę na mapie, ETA {location['eta_s']} s")
    for action, label in (
        ("arrived", "na miejscu"),
        ("start", "w trasie"),
        ("complete", "zakończony"),
    ):
        updated = driver.call(
            "POST", f"/drivers/me/rides/{ride_id}/actions", json={"action": action}
        )
        ok(f"{label} ({updated['status']})")

    step("Gotówka i oceny")
    paid = driver.call("POST", f"/drivers/me/rides/{ride_id}/cash-collected")
    expect(paid["payment_status"] == "cash_collected", "cash not confirmed")
    ok(f"kierowca potwierdził gotówkę: {paid['price'] / 100:.2f} zł")
    driver.call("POST", f"/drivers/me/rides/{ride_id}/rating", 204, json={"stars": 5})
    passenger.call(
        "POST", f"/rides/{ride_id}/rating", 204, json={"stars": 5, "comment": "Punktualnie"}
    )
    ok("oceny wystawione w obie strony")

    try:
        await wait_for(
            passenger_events,
            lambda m: m["type"] == "ride.status" and m["status"] == "completed",
            "status completed over WebSocket",
            seconds=10,
        )
    finally:
        statuses = [m["status"] for m in passenger_events if m["type"] == "ride.status"]
        print(f"  · statusy odebrane przez pasażera: {statuses}", flush=True)
    ok("statusy na żywo u pasażera: " + " → ".join(statuses))
    await wait_for(passenger_events, lambda m: m["type"] == "ride.payment", "ride.payment")

    step("Zarobki kierowcy (dziś)")
    today = date.today().isoformat()
    earnings = driver.call(
        "GET", "/drivers/me/earnings", params={"date_from": today, "date_to": today}
    )
    expect(any(i["ride_id"] == ride_id for i in earnings["items"]), "ride missing in earnings")
    entry = next(i for i in earnings["items"] if i["ride_id"] == ride_id)
    ok(
        f"ten kurs: brutto {zl(entry['gross'])}, prowizja {zl(entry['commission'])}, "
        f"netto {zl(entry['net'])}"
    )
    ok(
        f"dziś razem: {earnings['rides_count']} kurs(y), gotówka {zl(earnings['cash_collected'])}, "
        f"prowizja do rozliczenia {zl(earnings['commission_due_from_cash'])}"
    )

    final = passenger.call("GET", f"/rides/{ride_id}")
    expect(
        final["status"] == "completed" and final["payment_status"] == "cash_collected",
        f"final ride: {final['status']} / {final['payment_status']}",
    )
    driver.call("PUT", "/drivers/me/availability", json={"online": False})
    for ws, reader in ((driver_ws, driver_reader), (passenger_ws, passenger_reader)):
        await ws.close()
        await reader


def _scrub(text: str, secrets_: list[str]) -> str:
    for secret in secrets_:
        if secret:
            text = text.replace(secret, "***")
    return text


def _password_grant(client: httpx.Client, client_id: str, email: str, password: str) -> str:
    """Password grant for a public app client. Errors mention only client and status."""
    response = client.post(
        token_url(),
        data={
            "grant_type": "password",
            "client_id": client_id,
            "username": email,
            "password": password,
        },
    )
    if response.status_code != 200:
        raise DemoError(f"login on {client_id} failed: HTTP {response.status_code}")
    try:
        access: str = response.json()["access_token"]
    except ValueError, KeyError, TypeError:
        raise DemoError(f"login on {client_id}: no access_token in the response") from None
    return access


def _smoke_cleanup(client: httpx.Client, user_id: str, email: str, backend_secret: str) -> None:
    """Deletes the smoke account in Keycloak, only if its e-mail is exactly `email`.
    Empty `user_id` = the registration response was lost: the account is looked up by e-mail."""
    login = client.post(
        token_url(),
        data={
            "grant_type": "client_credentials",
            "client_id": "podwozka-backend",
            "client_secret": backend_secret,
        },
    )
    if login.status_code != 200:
        raise DemoError(f"service account login: HTTP {login.status_code}")
    headers = {"Authorization": f"Bearer {login.json()['access_token']}"}
    users = f"{KEYCLOAK}/admin/realms/podwozka/users"
    if not user_id:
        search = client.get(users, params={"email": email, "exact": "true"}, headers=headers)
        if search.status_code != 200:
            raise DemoError(f"searching for the user: HTTP {search.status_code}")
        if not search.json():
            return  # the registration did not create anything
        user_id = str(search.json()[0]["id"])
    url = f"{users}/{user_id}"
    found = client.get(url, headers=headers)
    if found.status_code == 404:
        return
    if found.status_code != 200:
        raise DemoError(f"fetching the user: HTTP {found.status_code}")
    actual = found.json().get("email")
    if actual != email:
        raise DemoError("refusing to delete: the user's e-mail differs from the generated one")
    deleted = client.delete(url, headers=headers)
    if deleted.status_code not in (204, 404):
        raise DemoError(f"deleting the user: HTTP {deleted.status_code}")


def register_smoke(transport: httpx.BaseTransport | None = None) -> int:
    """See the module docstring. Returns the process exit code; never prints secrets."""
    email = f"smoke.{secrets.token_hex(6)}@example.com"
    password = f"Sm{secrets.token_urlsafe(12)}9x!"
    phone = f"+48{secrets.choice('45678')}{secrets.randbelow(10**8):08d}"
    first_name, last_name = "Smoke", "Test"
    backend_secret = os.environ.get("DEMO_KEYCLOAK_BACKEND_SECRET", "")
    hidden = [password, backend_secret]
    user_id = ""
    may_exist = False  # the account was, or may have been, created
    result = 1
    started = time.monotonic()
    with httpx.Client(timeout=20, transport=transport) as client:
        try:
            # Staging scales to zero: a cold start must not eat the registration timeout.
            health = client.get(f"{API}/health", timeout=120)
            expect(health.status_code == 200, f"API not healthy: HTTP {health.status_code}")
            step(f"Rejestracja konta {email}")
            may_exist = True
            response = client.post(
                f"{API}/api/v1/auth/register",
                json={
                    "email": email,
                    "password": password,
                    "first_name": first_name,
                    "last_name": last_name,
                    "phone": phone,
                },
                timeout=60,
            )
            may_exist = response.status_code == 201 or response.status_code >= 500
            if response.status_code == 429:
                raise DemoError(
                    "HTTP 429: limit rejestracji z jednego adresu IP (1 h) wyczerpany. "
                    "Spróbuj później albo z innego adresu IP."
                )
            expect(response.status_code == 201, f"register: HTTP {response.status_code}")
            try:
                user_id = str(response.json()["user_id"])
            except ValueError, KeyError, TypeError:
                raise DemoError("register: 201 without user_id") from None
            ok("konto utworzone (201)")

            for client_id in ("passenger-app", "driver-app"):
                step(f"Logowanie hasłem na {client_id} i GET /me")
                access = _password_grant(client, client_id, email, password)
                hidden.append(access)
                me = client.get(f"{API}/me", headers={"Authorization": f"Bearer {access}"})
                expect(me.status_code == 200, f"GET /me ({client_id}): HTTP {me.status_code}")
                profile = me.json()
                expect(profile.get("email") == email, f"/me ({client_id}): e-mail differs")
                expect(profile.get("phone") == phone, f"/me ({client_id}): phone differs")
                expect(
                    profile.get("full_name") == f"{first_name} {last_name}",
                    f"/me ({client_id}): name differs",
                )
                roles = profile.get("roles") or []
                expect("passenger" in roles, f"/me ({client_id}): no passenger role")
                expect("driver" not in roles, f"/me ({client_id}): unexpected driver role")
                ok(f"{client_id}: e-mail, telefon, imię i nazwisko zgodne, role {sorted(roles)}")
            result = 0
        except (DemoError, httpx.HTTPError, OSError, TimeoutError, ValueError) as exc:
            print(f"\n✗ SMOKE REJESTRACJI NIEUDANY: {_scrub(str(exc), hidden)}", file=sys.stderr)
        finally:
            if not may_exist:
                pass  # nothing was created
            elif not backend_secret:
                left = "zostało" if user_id else "mogło zostać"
                print(
                    f"\n⚠ Konto {email} {left} w Keycloaku — "
                    "ustaw DEMO_KEYCLOAK_BACKEND_SECRET, żeby sprzątać automatycznie.",
                    flush=True,
                )
            else:
                try:
                    _smoke_cleanup(client, user_id, email, backend_secret)
                    print(f"\n  ✓ sprzątanie: konto {email} usunięte z Keycloaka", flush=True)
                except (DemoError, httpx.HTTPError, OSError, KeyError, ValueError) as exc:
                    print(
                        f"\n⚠ Sprzątanie nieudane ({_scrub(str(exc), hidden)}); "
                        f"konto {email} (user_id {user_id}) może zostać w Keycloaku.",
                        file=sys.stderr,
                    )
    if result == 0:
        print(f"\n✔ Smoke rejestracji zakończony powodzeniem w {time.monotonic() - started:.0f} s")
    return result


def main() -> int:
    started = time.monotonic()
    try:
        health = httpx.get(f"{API}/health", timeout=5)
        expect(health.status_code == 200, f"API {API} not healthy")
        passenger = User(
            "pasażer", os.environ.get("DEMO_PASSENGER", "pasazer@podwozka.test"), "passenger"
        )
        driver = User("kierowca", os.environ.get("DEMO_DRIVER", "kierowca@podwozka.test"), "driver")
        admin = User("admin", os.environ.get("DEMO_ADMIN", "admin@podwozka.test"), "admin")
        profiles(passenger, driver, admin)
        driver_onboarding(driver, admin, region_id(passenger, "Gmina Wieliczka"))
        clean_leftovers(passenger, driver)
        asyncio.run(ride(passenger, driver))
    except (DemoError, httpx.HTTPError, OSError, TimeoutError) as exc:
        print(f"\n✗ DEMO NIEUDANE: {exc}", file=sys.stderr)
        print(
            "  Czy działa `docker compose up -d` (api, worker, keycloak, azurite)?", file=sys.stderr
        )
        return 1
    print(f"\n✔ Demo zakończone powodzeniem w {time.monotonic() - started:.0f} s")
    return 0


def parse_args() -> bool:
    """Sets the target URLs; returns True for `--register-smoke`."""
    global API, WS, KEYCLOAK
    parser = argparse.ArgumentParser(description="Podwózka end-to-end demo (cash ride).")
    parser.add_argument("--api", default=API, help="API base URL (env DEMO_API)")
    parser.add_argument("--keycloak", default=KEYCLOAK, help="Keycloak URL (env DEMO_KEYCLOAK)")
    parser.add_argument(
        "--register-smoke",
        action="store_true",
        help="only the registration smoke test (see the module docstring)",
    )
    args = parser.parse_args()
    API = args.api.rstrip("/")
    WS = API.replace("http", "ws", 1) + "/ws"
    KEYCLOAK = args.keycloak.rstrip("/")
    return bool(args.register_smoke)


if __name__ == "__main__":
    smoke_only = parse_args()
    if isinstance(sys.stdout, io.TextIOWrapper):
        sys.stdout.reconfigure(encoding="utf-8")  # Windows consoles default to cp1250
        sys.stderr.reconfigure(encoding="utf-8")  # type: ignore[union-attr]
    sys.exit(register_smoke() if smoke_only else main())
