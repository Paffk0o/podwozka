# Scenariusz pokazu na żywo (10–15 min)

Pokaz działa na **stagingu w Azure** (aplikacje z APK, panel w przeglądarce). Plan awaryjny: skrypty `scripts/demo_flow.py` i `scripts/demo_payments.py`, albo wersja lokalna (`docker compose up -d`, patrz [README](../README.md#uruchomienie-lokalne)). Zrzuty z wcześniejszego testu na emulatorach: [`docs/screenshots/README.md`](screenshots/README.md).

## Przygotowanie (15 min przed pokazem)

1. **Adresy** (środowisko `staging`; aktualne: `azd env get-value API_URL`, `KEYCLOAK_URL`, `ADMIN_PANEL_URL`):
   - API: `https://ca-api.politepebble-5f8692da.francecentral.azurecontainerapps.io` (Swagger: `/docs`, zdrowie: `/health`)
   - Keycloak: `https://ca-keycloak.politepebble-5f8692da.francecentral.azurecontainerapps.io`
   - Panel admina: `https://ca-admin.politepebble-5f8692da.francecentral.azurecontainerapps.io`
   - APK: https://github.com/Paffk0o/podwozka/releases (najnowszy pre-release `staging-…`: `podwozka-pasazer-*.apk`, `podwozka-kierowca-*.apk`)
2. **Obudź staging** (API i panel skalują się do zera, zimny start trwa kilkanaście sekund): otwórz `…/health` i stronę panelu; sprawdź, że Keycloak odpowiada (`…/realms/podwozka/.well-known/openid-configuration`).
3. **Hasła kont demo** (bez haseł w repo — z lokalnego środowiska azd, katalog `.azure/` jest poza gitem):

   ```bash
   azd env config get infra.parameters.demoPassengerPassword   # pasazer@podwozka.test
   azd env config get infra.parameters.demoDriverPassword      # kierowca@podwozka.test
   azd env config get infra.parameters.demoAdminPassword       # admin@podwozka.test
   ```

   Zapisz je w menedżerze haseł / notatniku poza ekranem pokazu.
4. **Dwa urządzenia** (albo emulatory API 36): zainstaluj APK pasażera na jednym i kierowcy na drugim (zainstalowanie APK „z nieznanego źródła” wymaga zgody w systemie). Zaloguj oba konta wcześniej, żeby na pokazie pominąć pierwsze logowanie i uzupełnienie profilu (imię, telefon).
5. **Kierowca zatwierdzony?** Jeśli konto `kierowca@` jest już zatwierdzone (po wcześniejszym `demo_flow.py` lub z panelu), pomiń krok „wniosek”. Jeśli nie — pokaż go na żywo (krok 5) albo uruchom `demo_flow.py` raz przed pokazem.
6. **Płatności online**: sprawdź, że `GET /config` zwraca `payment_methods` z kartą i BLIK-iem (wtedy klucze Stripe i webhook są poprawne). Gdy zwraca tylko gotówkę — patrz „Gdy coś padnie”.
7. Karta testowa Stripe: `4242 4242 4242 4242`, dowolna przyszła data ważności, dowolny CVC. BLIK w sandboxie przyjmuje dowolny 6-cyfrowy kod.

## Scenariusz

### 1. Wstęp i architektura (1–2 min)

Pokaż diagram z [README](../README.md#architektura): aplikacje Flutter i panel → API (REST + WebSocket) → PostgreSQL/PostGIS, Redis, worker Celery, Keycloak, Blob, Stripe. Jedno zdanie: staging w Azure Container Apps, wdrażany z `main` przez OIDC bez haseł.

### 2. Pasażer zamawia kurs (3–4 min) — aplikacja Pasażer

1. Ekran startowy: punkt odbioru z GPS (adres z odwrotnego geokodowania), wybór celu w wyszukiwarce (np. „Rynek Główny Kraków”) albo pinezką na mapie.
2. **Wycena z góry**: cena stała, dystans i czas. Zwróć uwagę: cena liczona na serwerze, ważna 5 min, region wyznaczony z punktu odbioru (PostGIS).
3. **Zamówienie za gotówkę** (najprostsza ścieżka): „Zamów przejazd” → „Szukamy kierowcy…”.

### 3. Kierowca przyjmuje i kończy kurs (3–4 min) — aplikacja Kierowca

1. Kierowca jest **online** (przełącznik; foreground service z powiadomieniem „Jesteś online”; pozycja idzie przez WebSocket).
2. **Oferta** z odliczaniem 20 s (odległość do odbioru, cena, trasa) → „Przyjmij”. Gdyby kierowca nie zdążył, oferta przechodzi do następnego (Celery).
3. Po stronie pasażera: „Kierowca przyjął kurs” (imię, auto, tablica, telefon), pozycja kierowcy i ETA na żywo.
4. Kierowca: „Jadę po pasażera” → „Jestem na miejscu” → „Pasażer wsiadł — ruszamy” → „Zakończ kurs”. Przy gotówce: „Pobierz od pasażera: … zł” i potwierdzenie.
5. Pasażer: podsumowanie, ocena kierowcy (gwiazdki). Kierowca: ocena pasażera, a w zakładce **Zarobki** — brutto, prowizja, na rękę.

### 4. Płatność kartą i BLIK-iem (2–3 min)

1. Pasażer zamawia kolejny kurs, wybiera **kartę**: otwiera się PaymentSheet Stripe → `4242 4242 4242 4242`. Pasażer widzi „Potwierdzamy płatność…” — aplikacja **nie** decyduje, czy płatność się udała; czeka na webhook Stripe (`ride.payment` przez WebSocket). Dopiero po `authorized` kurs trafia do dyspozycji; środki są tylko zablokowane, pobranie (capture) następuje po zakończeniu kursu (`paid`).
2. Pokaż w statusie płatności: zablokowano → pobrano. Kierowca przy płatności online nie ma kroku „pobierz gotówkę”.
3. **BLIK**: pobranie od razu przy zamówieniu (BLIK nie ma blokady środków); jeśli kierowca anuluje albo nikt nie przyjmie kursu — automatyczny **zwrot** (`refunded`).
4. Jeśli czas na żywo jest krótki, pokaż to samo skryptem (sekcja „Plan awaryjny”) i omów wynik.

### 5. Panel admina (2–3 min) — przeglądarka

1. Otwórz panel → logowanie przez Keycloak kontem `admin@podwozka.test` (Authorization Code + PKCE). Pokaż, że konto pasażera dostaje „Brak uprawnień” (opcjonalnie, w drugim oknie prywatnym).
2. **Wnioski kierowców**: lista z filtrem statusu → szczegóły → **podgląd dokumentu** (link SAS do odczytu, ważny kilka minut) → zatwierdź / odrzuć / zawieś / przywróć. Zatwierdzenie nadaje rolę `driver` w Keycloaku; zawieszenie działa natychmiast (status sprawdzany w bazie, nie tylko w tokenie).
3. **Kursy**: filtry (region, status, zakres dat), paginacja; statusy płatności po polsku — znajdź kursy z kroków 2–4.
4. **Gminy i cenniki**: odczyt (Wieliczka i Niepołomice z różnymi cennikami).

### 6. Zakończenie (1 min)

Pokaż w GitHubie zielone CI, Quality Gate w SonarQube Cloud, workflow „Deploy staging” (OIDC) i pre-release z APK. Odnieś się do [`docs/zarys-projektu.md`](zarys-projektu.md) (status i odstępstwa) i [`docs/obrona.md`](obrona.md).

## Plan awaryjny: skrypty end-to-end

Skrypty przechodzą przez prawdziwe API (tak jak aplikacje) i potrafią zastąpić aplikacje, gdy emulator lub telefon zawiedzie. Hasła kont demo — jak wyżej.

```bash
export DEMO_PASSENGER_PASSWORD="$(azd env config get infra.parameters.demoPassengerPassword)"
export DEMO_DRIVER_PASSWORD="$(azd env config get infra.parameters.demoDriverPassword)"
export DEMO_ADMIN_PASSWORD="$(azd env config get infra.parameters.demoAdminPassword)"

# Kurs za gotówkę: wniosek kierowcy (tylko 1. raz), zatwierdzenie, dyspozycja, WS, gotówka, oceny, zarobki (ok. 40 s na stagingu)
uv run --project backend python scripts/demo_flow.py --api "$(azd env get-value API_URL)" --keycloak "$(azd env get-value KEYCLOAK_URL)"

# Płatności: karta (authorized -> paid) i BLIK (paid -> refunded); wymaga klucza testowego Stripe
export STRIPE_SECRET_KEY=sk_test_…
uv run --project backend python scripts/demo_payments.py --api "$(azd env get-value API_URL)" --keycloak "$(azd env get-value KEYCLOAK_URL)"
```

Kod wyjścia 0 = scenariusz przeszedł. Skrypty są powtarzalne (kolejne uruchomienia nie duplikują wniosku kierowcy, niedokończony kurs jest domykany) — po uruchomieniu pokaż wynik w panelu admina (kursy). Wersja lokalna bez Azure: `docker compose up -d` i `uv run --project backend python scripts/demo_flow.py` (konta `…@podwozka.test` / `Test1234!`; płatności: `docker compose --profile stripe up -d --build`).

## Gdy coś padnie

| Objaw | Co zrobić |
|---|---|
| Pierwsze żądanie wolne, timeout, aplikacja „nie łączy” | zimny start po scale-to-zero: odczekaj 15–30 s, odśwież `…/health`; przed pokazem zawsze „obudź” staging (Przygotowanie, pkt 2). Na stałe: `API_MIN_REPLICAS=1` + `azd provision` |
| Logowanie nie wraca do aplikacji (emulator) | użyj emulatora API 36 (na API 37 przekierowanie trafia do nowego zadania — znany problem); na telefonie powinno działać |
| `GET /config` pokazuje tylko gotówkę / płatność wisi w `pending` | sekret Stripe: zrestartuj rewizje `ca-api` i `ca-worker` (komendy w README, „Stripe na stagingu”); sprawdź `whsec_…` (bez spacji) i endpoint w Dashboard Stripe. Wtedy pokaż kartę/BLIK skryptem lub przejdź na gotówkę |
| Webhook Stripe 400 | zły lub ze spacją `whsec_…`; po poprawce `azd provision` i restart rewizji |
| Kierowca nie dostaje oferty | czy jest **online** w gminie z pozycją GPS (emulator: ustaw lokalizację); czy konto jest zatwierdzone; worker (`ca-worker`) musi działać — `az containerapp revision restart` dla `ca-worker` |
| Panel admina: błąd logowania | po zmianie adresu panelu uruchom `infra/keycloak/sync_admin_panel_client.py` (README, „Panel admina na stagingu”) |
| Brak sieci / Azure niedostępny | wersja lokalna: `docker compose up -d` (1,5 min) + `demo_flow.py`; aplikacje na emulatorze z `adb reverse` 8000/8080 (patrz [`mobile/README.md`](../mobile/README.md)); zrzuty z [`docs/screenshots/README.md`](screenshots/README.md) jako ostatnia deska ratunku |
| Restart usługi po zmianie sekretu | `az containerapp revision restart -g rg-podwozka-staging -n ca-api --revision "$(az containerapp revision list -g rg-podwozka-staging -n ca-api --query '[?properties.active].name | [0]' -o tsv)"` (tak samo `ca-worker`) |
