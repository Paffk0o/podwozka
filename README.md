# Podwózka

Mobilna platforma przewozów na żądanie dla małych miejscowości i gmin (projekt na przedmiot *Technologie Usługowe i Mobilne*). Pasażer zamawia kurs „teraz” albo z wyprzedzeniem, widzi stałą cenę i dojazd kierowcy na żywo, płaci gotówką, kartą lub BLIK-iem; kierowca przyjmuje zlecenia w osobnej aplikacji; administrator zatwierdza kierowców w panelu webowym. Każda gmina to osobny region z własną strefą (PostGIS) i cennikiem.

- **Mobile:** Flutter 3.47 — aplikacje Pasażer i Kierowca (Android) oraz panel admina (Flutter Web) — katalog `mobile/`
- **Backend:** Python 3.14, FastAPI, SQLAlchemy 2.1, PostgreSQL 18 + PostGIS, Redis, Celery — katalog `backend/`
- **Tożsamość:** Keycloak 26.8 (OIDC + PKCE) — katalog `infra/keycloak/`; logowanie administratorów przez Microsoft Entra ID nie jest realizowane — decyzja właściciela (2026-12-03): Keycloak wystarcza
- **DevOps:** Docker Compose, GitHub Actions, SonarQube Cloud, Azure Container Apps (Bicep + `azd`) — katalogi `infra/` i `.github/`

Dokumentacja: [zarys i status realizacji](docs/zarys-projektu.md) · [scenariusz pokazu](docs/demo.md) · [pytania na obronę](docs/obrona.md) · [dziennik pracy z AI](docs/ai-log.md) · [protokół WebSocket](docs/ws-protocol.md) · [plan tygodnia](docs/plan-tygodnia.md) · [postęp etapów](docs/etapy/postep.md) · [zrzuty z testu akceptacyjnego](docs/screenshots/README.md)

## Architektura

```mermaid
flowchart LR
    subgraph Klienci
        PA["Aplikacja Pasażer<br/>Flutter / Android"]
        DA["Aplikacja Kierowca<br/>Flutter / Android"]
        AW["Panel admina<br/>Flutter Web"]
    end

    subgraph ACA["Azure Container Apps (staging, francecentral)"]
        WEB["ca-admin<br/>nginx + Flutter Web"]
        API["ca-api<br/>FastAPI: REST + WebSocket /ws"]
        WK["ca-worker<br/>Celery worker + beat"]
        KC["ca-keycloak<br/>Keycloak 26.8"]
        RD[("ca-redis<br/>GEO, pub/sub, broker")]
        PG[("ca-postgres<br/>PostgreSQL 18 + PostGIS<br/>dane na Azure Files")]
        JOB["job-migrate<br/>Alembic + seed"]
    end

    BLOB[("Azure Blob Storage<br/>dokumenty kierowców")]
    STRIPE["Stripe (tryb testowy)"]
    OSM["OpenStreetMap<br/>kafelki mapy"]

    PA & DA & AW -->|"OIDC + PKCE"| KC
    AW --> WEB
    PA & DA & AW -->|"REST / WS + JWT"| API
    API -->|"JWKS, Admin API"| KC
    API <--> RD
    WK <--> RD
    API --> PG
    WK --> PG
    KC --> PG
    JOB --> PG
    API -->|"link SAS"| BLOB
    DA -->|"upload dokumentów"| BLOB
    PA & DA -->|"kafelki"| OSM
    PA -->|"PaymentSheet"| STRIPE
    API -->|"PaymentIntent"| STRIPE
    STRIPE -->|"webhook (podpis, idempotencja)"| API
```

Najważniejsze zasady: kontrakt API to `openapi/openapi.json` generowany z kodu FastAPI (klient Dart jest generowany z niego, a CI pilnuje zgodności); stan kursu jest zawsze w PostgreSQL (Redis to dane ulotne); stan płatności online ustala wyłącznie webhook Stripe, nie aplikacja. Pełny opis: [`docs/zarys-projektu.md`](docs/zarys-projektu.md), zasady dla agentów AI: [`AGENTS.md`](AGENTS.md).

## Struktura repozytorium

```
backend/        FastAPI (modularny monolit), Alembic, testy
mobile/         Flutter pub workspace: apps/passenger, apps/driver, apps/admin_web, packages/core, packages/api_client
infra/          Keycloak (realm jako kod), Azure (Bicep), obraz PostGIS
openapi/        openapi.json — kontrakt API (źródło prawdy dla klienta Dart)
scripts/        demo_flow.py, demo_payments.py, gen-api-client.sh
docs/           zarys, plan, postęp, demo, obrona, protokół WebSocket, dziennik pracy z AI, zrzuty ekranu
.github/        CI/CD (ci.yml, deploy.yml, release-apk.yml, regen.yml)
```

## Uruchomienie lokalne

Wymagane: Git, Docker Desktop (lub Docker Engine + Compose v2). Dla backendu: [uv](https://docs.astral.sh/uv/). Dla aplikacji: Flutter 3.47.1.

```bash
cp .env.example .env          # Windows (cmd): copy .env.example .env
docker compose up -d
```

To wszystko — bez kluczy i ręcznych kroków. Pierwszy start trwa ok. 1,5 min (budowa obrazu, start Keycloaka). `docker compose up -d` stawia i przygotowuje:

- **db** — PostgreSQL 18 + PostGIS (bazy `podwozka`, `keycloak`, `podwozka_test`),
- **redis**, **keycloak** (realm `podwozka` importowany z `infra/keycloak/`), **mailpit**, **azurite** (emulator Azure Blob Storage na dokumenty kierowców),
- **migrate** — przy każdym starcie: migracje Alembica, potem dane demo (gminy Wieliczka i Niepołomice z różnymi cennikami). Seed jest idempotentny — kolejne starty niczego nie duplikują,
- **api** (FastAPI), **worker** i **beat** (Celery: limit 20 s na ofertę, rezerwacje, push).

Profile opcjonalne: `stripe` (usługa `stripe-cli`, patrz niżej) i `admin` (panel admina).

| Usługa | Adres | Dane logowania |
|---|---|---|
| API (Swagger) | http://localhost:8000/docs | — |
| Keycloak | http://localhost:8080 | konsola: `admin` / `admin` |
| Mailpit (podgląd maili) | http://localhost:8025 | — |
| Azurite (Blob) | http://localhost:10000 | konto deweloperskie `devstoreaccount1` |
| Panel admina (profil `admin`) | http://localhost:5173 | `admin@podwozka.test` |

Porty są publikowane tylko na `127.0.0.1` (domyślne hasła deweloperskie nie mogą być widoczne w sieci lokalnej). Emulator (`10.0.2.2`) i telefon przez `adb reverse` łączą się z `localhost` komputera, więc działają bez zmian; telefon w tej samej sieci Wi-Fi (bez USB) nie dosięgnie stosu — użyj `adb reverse`.

Bez kluczy Google adresy idą przez Nominatim, a wycena liczy trasę po prostej. Push FCM bez klucza jest tylko logowany przez workera (z kluczem: sekcja „Powiadomienia push (FCM)”). Opcjonalne klucze: `.env.example`, `secrets/README.md`.

Reset do stanu „po sklonowaniu” (baza, realm, pliki): `docker compose down -v`.

**Zmiana realmu na istniejącym lokalnym Keycloaku.** Realm jest importowany tylko przy pierwszym starcie (`--import-realm`, IGNORE_EXISTING), więc po `git pull` ze zmianą `infra/keycloak/realm-podwozka.json` (np. logowanie w aplikacji: `directAccessGrantsEnabled` dla `passenger-app` i `driver-app`) działający stos jej nie zobaczy. Zalecany sposób, bez utraty danych: `KEYCLOAK_URL=http://localhost:8080 KEYCLOAK_ADMIN_PASSWORD=admin python infra/keycloak/sync_mobile_clients.py`. Ostateczność (**destrukcyjna**): `docker compose down -v` usuwa wszystkie wolumeny, także bazę aplikacji i `podwozka_test` (Keycloak dzieli kontener Postgresa `db`, osobnego wolumenu Keycloaka nie ma). Konta tworzone przez `POST /api/v1/auth/register` mają `emailVerified=true`, więc `verifyEmail: true` w lokalnym realmie nie blokuje logowania hasłem; konta założone ręcznie w konsoli muszą mieć zweryfikowany e-mail.

### Konta testowe (tylko lokalnie)

Użytkownicy testowi w realmie `podwozka` (hasło dla wszystkich: `Test1234!`):

| Login | Role |
|---|---|
| `pasazer@podwozka.test` | passenger |
| `kierowca@podwozka.test` | passenger, driver |
| `admin@podwozka.test` | admin |

**Token do Swaggera** (przycisk *Authorize*), tylko lokalnie:

```bash
curl -s -X POST http://localhost:8080/realms/podwozka/protocol/openid-connect/token   -d grant_type=password -d client_id=dev-cli   -d username=pasazer@podwozka.test -d 'password=Test1234!'
```

Na stagingu nie ma klienta `dev-cli` ani haseł `Test1234!` — hasła kont demo są generowane (patrz „Staging na Azure”).

### Demo end-to-end (kurs za gotówkę)

Po `docker compose up -d`:

```bash
uv run --project backend python scripts/demo_flow.py
```

Skrypt przechodzi cały scenariusz przez prawdziwe API (tokeny z klienta `dev-cli`, bez skrótów do bazy):

1. kierowca składa wniosek w gminie Wieliczka i wysyła 4 dokumenty do Azurite linkami SAS;
2. admin podgląda dokument i zatwierdza kierowcę (rola `driver` nadana przez Keycloak Admin API);
3. kierowca przechodzi online i wysyła pozycję przez WebSocket;
4. pasażer robi wycenę i zamawia kurs za gotówkę, a potem śledzi go przez WebSocket;
5. kierowca dostaje ofertę, przyjmuje ją, wykonuje dojazd → na miejscu → start → koniec i potwierdza gotówkę;
6. obie strony wystawiają oceny, a na końcu skrypt sprawdza zarobki kierowcy.

Trwa ok. 10 s. Można go uruchamiać wielokrotnie: wniosek kierowcy idzie tylko przy pierwszym biegu, a niedokończony kurs z przerwanego biegu jest domykany. Kod wyjścia 0 oznacza, że cały scenariusz przeszedł. Scenariusz pokazu na żywo (z aplikacjami i planem awaryjnym): [`docs/demo.md`](docs/demo.md).

### Płatności Stripe lokalnie (karta, BLIK — tryb testowy)

Bez kluczy Stripe API oferuje tylko gotówkę (`GET /config` → `payment_methods: ["cash"]`). Żeby włączyć kartę i BLIK:

1. W `.env` wpisz klucze testowe z https://dashboard.stripe.com/test/apikeys: `STRIPE_PUBLISHABLE_KEY` (`pk_test_…`) i `STRIPE_SECRET_KEY` (`sk_test_…`).
2. Pobierz sekret webhooka z Stripe CLI (w kontenerze, bo natywny `stripe.exe` blokuje Windows Application Control) i wpisz go do `.env` jako `STRIPE_WEBHOOK_SECRET`:

   ```bash
   docker compose run --rm --no-deps stripe-cli listen --print-secret   # wypisuje whsec_…
   ```

   Sekret jest stały dla danego klucza API, więc wystarczy zrobić to raz.
3. Uruchom stack z profilem `stripe` (usługa `stripe-cli` przekazuje webhooki do `api:8000/payments/stripe/webhook`):

   ```bash
   docker compose --profile stripe up -d --build
   uv run --project backend python scripts/demo_payments.py
   ```

`demo_payments.py` symuluje PaymentSheet po stronie serwera (karta `pm_card_visa`, BLIK z dowolnym 6-cyfrowym kodem w sandboxie): karta — zamówienie → blokada (`authorized`) → kurs → `complete` → capture → `paid`; BLIK — zamówienie → `paid` → kierowca anuluje → zwrot → `refunded`. Stan płatności zmienia wyłącznie webhook. Zwykłe `docker compose up -d` (bez profilu) działa jak wcześniej, bez `stripe-cli`. Uproszczenie: bez opłat za anulowanie.

### Backend bez Dockera

```bash
docker compose up -d db redis keycloak azurite
cd backend
uv sync
uv run alembic upgrade head && uv run python scripts/seed.py
uv run fastapi dev app/main.py
uv run pytest                 # baza podwozka_test istnieje od pierwszego startu db
```

### Aplikacje Flutter

Patrz [`mobile/README.md`](mobile/README.md) — przy pierwszym uruchomieniu trzeba jednorazowo wygenerować katalogi platform (`flutter create`).

### Panel admina lokalnie

Panel (Flutter Web, `mobile/apps/admin_web`) musi działać pod `http://localhost:5173` — taki adres ma klient Keycloaka `admin-panel` (redirect, web origin, wylogowanie) i lista CORS API.

```bash
docker compose --profile admin up -d --build admin   # ten sam obraz co na Azure (nginx), pierwszy build ~5 min
# albo z hot reload: cd mobile/apps/admin_web && flutter run -d chrome --web-port 5173
```

Logowanie: `admin@podwozka.test` / `Test1234!`. Konto bez roli `admin` (np. `pasazer@`) zobaczy „Brak uprawnień”. Adresy API i Keycloaka obraz bierze ze zmiennych `API_BASE_URL` i `OIDC_ISSUER` (plik `/config.json` generowany przy starcie kontenera), więc jeden obraz działa lokalnie i na stagingu. Ekrany: wnioski kierowców (podgląd dokumentów, zatwierdź / odrzuć / zawieś / przywróć), kursy z filtrami, gminy i cenniki (odczyt). Szczegóły i wybór pakietu OIDC: [`mobile/README.md`](mobile/README.md#panel-admina-appsadmin_web-flutter-web).

## Testy i lint

Komendy z plików `AGENTS.md` obszarów ([backend](backend/AGENTS.md), [mobile](mobile/AGENTS.md), [infra](infra/AGENTS.md)). Dokładnie te same kontrole uruchamia CI.

```bash
# Backend (wymaga Postgresa z PostGIS na localhost:5432 i Redisa: docker compose up -d db redis keycloak)
cd backend
uv run ruff check . && uv run ruff format --check . && uv run mypy app
uv run pytest

# Mobile (z katalogu mobile/)
flutter pub get
dart format --set-exit-if-changed . && flutter analyze
(cd packages/core && flutter test) ; (cd apps/passenger && flutter test) ; (cd apps/driver && flutter test) ; (cd apps/admin_web && flutter test)

# Infra: skrypty Keycloaka, realm stagingu, Bicep
python3 -m unittest discover -s infra/keycloak -p "test_*.py"
python3 infra/keycloak/make_staging_realm.py --check
az bicep build --file infra/azure/main.bicep --stdout > /dev/null

# Kontrakt API po zmianie schematów backendu (eksport openapi.json + regeneracja klienta Dart; wymaga Dockera)
./scripts/gen-api-client.sh
```

Testy backendu używają bazy `podwozka_test` i Redisa w bazie 15, integracje (Stripe, Blob, FCM, Keycloak Admin) są podmieniane na fake'i — żadnych prawdziwych wywołań sieciowych.

## Staging na Azure

Infrastruktura jako kod: [`azure.yaml`](azure.yaml) + [`infra/azure/`](infra/azure) (Bicep). Wszystko trafia do **jednej** grupy zasobów `rg-podwozka-<env>` (np. `rg-podwozka-staging`); nic poza nią nie jest tworzone ani usuwane.

Adresy (środowisko `staging`, region francecentral; aktualne wartości: `azd env get-value API_URL`, `KEYCLOAK_URL`, `ADMIN_PANEL_URL`):

| Co | Adres |
|---|---|
| API (Swagger) | `https://ca-api.politepebble-5f8692da.francecentral.azurecontainerapps.io/docs` |
| Keycloak | `https://ca-keycloak.politepebble-5f8692da.francecentral.azurecontainerapps.io` |
| Panel admina | `https://ca-admin.politepebble-5f8692da.francecentral.azurecontainerapps.io` |
| APK | [GitHub Releases](https://github.com/Paffk0o/podwozka/releases) (pre-release `staging-…`) |

API skaluje się do zera, więc pierwsze żądanie po przerwie trwa kilkanaście sekund (zimny start) — przed pokazem „obudź” je wywołaniem `/health`.

| Usługa | Zasób | Uwagi |
|---|---|---|
| API (`ca-api`) | Container App, obraz z `backend/Dockerfile` | ingress HTTPS (+ WebSocket `/ws`), min. replik `API_MIN_REPLICAS` (domyślnie 0), sondy startup/readiness/liveness na `GET /health` |
| Worker + beat (`ca-worker`) | Container App, ten sam obraz | `celery … worker -B`, dokładnie 1 replika (beat nie może się dublować), bez ingressu, 0,5 vCPU / 1 GiB, bez sond (brak portu HTTP, a ACA nie ma sond `exec`) |
| Keycloak (`ca-keycloak`) | Container App, obraz z `infra/keycloak/Dockerfile` + sidecar `edge` (nginx) | `kc.sh build` (postgres, health) + `start --optimized --import-realm`, 1 replika, Keycloak 0,5 vCPU / 1 GiB + `edge` 0,25 vCPU / 0,5 GiB; ingress → `edge:8081`, który blokuje `/admin` i `/realms/master` (sekcja „Keycloak: konsola administracyjna”); sondy na porcie zarządzania 9000 (`/health/started`, `/health/ready`, `/health/live`) |
| Redis (`ca-redis`) | Container App `redis:8.10.3-alpine` | wewnętrzny ingress TCP 6379 (tylko w środowisku), hasło, bez persystencji |
| Panel admina (`ca-admin`) | Container App, obraz z `mobile/apps/admin_web/Dockerfile` (nginx bez roota, port 8080) | ingress HTTPS, 0–1 replik (skaluje do zera), 0,25 vCPU / 0,5 GiB, sondy na `/healthz`; adres `https://ca-admin.<domena środowiska>` wyliczany w Bicepie (`ADMIN_PANEL_URL`) i podawany do Keycloaka, CORS API i CORS Blob Storage (GET dokumentów) |
| Migracje + seed (`job-migrate`) | Container Apps Job (manual) | uruchamiany przez hook `postdeploy` usługi `worker` (wdrażanej jako ostatnia); błąd joba = błąd deployu |
| Kopie bazy (`job-pg-backup`) | Container Apps Job (harmonogram `0 3 * * *` UTC) | `pg_dump -Fc` baz `podwozka` i `keycloak` do kontenera Blob `db-backups` (`daily/<znacznik UTC>/<baza>.dump`), retencja 14 dni (lifecycle policy), upload tożsamością `id-podwozka-backup` bez kluczy; sekcja „Kopie zapasowe bazy” |
| Baza (`ca-postgres`) | Container App, obraz z `infra/postgres/Dockerfile` (`postgis/postgis:18-3.6`) | wewnętrzny ingress TCP 5432, 1 replika, 0,5 vCPU / 1 GiB, bazy `podwozka` i `keycloak`, dane na udziale Azure Files `pgdata` (16 GiB), bez TLS (ruch tylko wewnątrz środowiska). Szczegóły i plan przejścia na Flexible Server: sekcja „Baza danych na stagingu” poniżej |
| Dokumenty kierowców | Storage Account Standard_LRS, kontener `driver-documents` | prywatny, linki SAS z backendu |
| Obrazy | Container Registry Basic | pull przez tożsamość `id-podwozka-apps` (AcrPull) |
| Logi | Log Analytics | retencja 30 dni, limit 0,2 GB/dzień |
| CI/CD | tożsamość `id-podwozka-github` | federated credential dla `main` (subject w formacie niezmiennym GitHuba: `repo:Paffk0o@<id>/podwozka@<id>:ref:refs/heads/main`), wąskie role niestandardowe + AcrPush (sekcja „Tożsamość deployu”; awaryjnie Contributor na RG: `DEPLOY_IDENTITY_ROLE=contributor`) |

### Pierwszy deploy

Wymagane: Azure CLI, [azd](https://aka.ms/azd), Docker Desktop, Python 3.

```bash
azd auth login                      # albo: azd config set auth.useAzCliAuth true (po az login)
azd env new staging --location francecentral --subscription <id-subskrypcji>
azd up
```

Region: **francecentral**. Polityka subskrypcji dopuszcza tylko kilka regionów UE. W swedencentral Azure odrzuca utworzenie środowiska Container Apps (`MaxNumberOfEnvironmentsInSubExceeded`, brak pojemności ACA dla subskrypcji studenckiej), a w germanywestcentral subskrypcja nie może tworzyć serwerów PostgreSQL Flexible („Provisioning is restricted in this region”). francecentral obsługuje obie usługi (PG 18, Burstable), więc cały staging jest w jednym regionie.

`azd up` niczego nie pyta, jeśli ustawiono env jak wyżej. Sekrety (hasło Postgresa, Redisa, admina Keycloaka, sekret klienta `podwozka-backend`, hasła kont demo) **generuje azd** przy pierwszym `azd provision` (`@metadata({azd: {type: 'generate'}})` w `main.bicep`) i zapisuje lokalnie w `.azure/staging/config.json` (katalog `.azure/` jest w `.gitignore`). Do Azure trafiają jako sekrety Container Apps. **Nie usuwaj `.azure/`** — ponowne wygenerowanie haseł rozjechałoby się z realmem Keycloaka (import tylko przy pierwszym starcie).

Adresy: `azd env get-value API_URL`, `azd env get-value KEYCLOAK_URL`. Hasła kont demo (`pasazer@`, `kierowca@`, `admin@podwozka.test`):

```bash
azd env config get infra.parameters.demoPassengerPassword   # też demoDriverPassword, demoAdminPassword, keycloakAdminPassword
```

Realm staging (`infra/keycloak/staging/realm-podwozka.json`) jest generowany z lokalnego: `python infra/keycloak/make_staging_realm.py` (bez `dev-cli`, użytkowników z `Test1234!`, `dev-backend-secret` i mailpit; sekrety jako `${ENV}` podstawiane przez Keycloak przy imporcie). Po każdej zmianie lokalnego realmu uruchom skrypt ponownie — workflow deployu sprawdza to (`--check`). Kierowca demo startuje jako pasażer; rolę `driver` dostaje przy zatwierdzeniu wniosku (pierwszy bieg demo).

Demo przeciw staging (logowanie Authorization Code + PKCE przez formularz Keycloaka, bo `dev-cli` tu nie ma):

```bash
export DEMO_PASSENGER_PASSWORD=… DEMO_DRIVER_PASSWORD=… DEMO_ADMIN_PASSWORD=…
uv run --project backend python scripts/demo_flow.py --api "$(azd env get-value API_URL)" --keycloak "$(azd env get-value KEYCLOAK_URL)"
```

### Kolejne deploye (CI → Azure przez OIDC)

Merge do `main` → po zielonym CI workflow [`deploy.yml`](.github/workflows/deploy.yml) loguje się do Azure przez OIDC (bez haseł) i robi `azd deploy` usług `api`, `keycloak`, `worker` + migracje, a na końcu `admin` (panel to tylko pliki statyczne; jego błąd nie może zatrzymać migracji po wdrożeniu nowego API). Usługi `postgres` CI nie wdraża: nowa rewizja kontenera bazy na chwilę nakładałaby się na starą na tym samym wolumenie danych (ryzyko uszkodzenia danych); zmianę obrazu bazy wdraża się świadomie `azd deploy postgres`. Jednorazowo ustaw zmienne repozytorium (wartości z `azd env get-values`):

```bash
gh variable set AZURE_CLIENT_ID --body "$(azd env get-value GITHUB_DEPLOY_CLIENT_ID)"
gh variable set AZURE_TENANT_ID --body "$(azd env get-value AZURE_TENANT_ID)"
gh variable set AZURE_SUBSCRIPTION_ID --body "$(azd env get-value AZURE_SUBSCRIPTION_ID)"
gh variable set AZURE_ENV_NAME --body staging
gh variable set AZURE_LOCATION --body "$(azd env get-value AZURE_LOCATION)"
gh variable set AZURE_CONTAINER_REGISTRY_ENDPOINT --body "$(azd env get-value AZURE_CONTAINER_REGISTRY_ENDPOINT)"
```

Zmiany w `infra/azure` (Bicep) workflow nie wdraża — po merge uruchom lokalnie `azd provision` (albo `azd up`). Sondy (probes) dostają tylko aplikacje, które mają już prawdziwy obraz (`SERVICE_<NAZWA>_RESOURCE_EXISTS=true`): przy pierwszym `azd up` od zera obraz zastępczy (port 80) nie przeszedłby sond, więc pojawią się one przy następnym `azd provision`.

### Tożsamość deployu (GitHub OIDC)

`id-podwozka-github` nie ma już roli Contributor na grupie zasobów (mogła czytać wszystkie sekrety i klucze storage oraz usuwać zasoby). Domyślnie (`DEPLOY_IDENTITY_ROLE=custom`) Bicep tworzy trzy role niestandardowe (zakres przypisania: tylko ta grupa) dokładnie pod [`deploy.yml`](.github/workflows/deploy.yml):

| Rola | Gdzie przypisana | Akcje |
|---|---|---|
| `Podwozka deploy reader (…)` | grupa `rg-podwozka-<env>` | odczyt grupy i listy jej zasobów (azd szuka aplikacji po tagu), `containerApps` / `revisions` / `replicas` read, `jobs` + `executions` read, `managedEnvironments` read + `join/action`, `registries` read, `deployments` read/write + `operationstatuses` read (wdrożenia w grupie), statusy operacji Container Apps (`locations/containerappOperationResults`, `containerappOperationStatuses`, `jobOperationResults`, `jobOperationStatuses` read) |
| `Podwozka deploy updater (…)` | `ca-api`, `ca-worker`, `ca-keycloak`, `ca-admin`, `job-migrate` | `containerApps/write`, `jobs/write`, `jobs/start/action` |
| `Podwozka deploy app secrets (…)` | `ca-keycloak`, `ca-admin` | `containerApps/listSecrets/action` (`azd deploy` odczytuje sekrety, żeby odesłać całą aplikację) |

Do tego role wbudowane: AcrPush na rejestrze (jak dotąd) i Managed Identity Operator na `id-podwozka-apps` (ARM sprawdza `assign` przy każdym zapisie aplikacji z tą tożsamością). Tożsamość deployu **nie może** już: tworzyć ani usuwać zasobów, zmieniać `ca-postgres` i `ca-redis`, czytać kluczy konta storage ani sekretów `ca-api` / `ca-worker` / jobów (Stripe, FCM, connection string storage), zmieniać tożsamości ani przypisań ról. Nadal może czytać sekrety `ca-keycloak` (w tym hasło bazy) — tego wymaga `azd deploy keycloak`; zawęzi to dopiero przejście deployu Keycloaka na `az containerapp update --image` (jak backend). `azd provision` i tak uruchamia właściciel ze swojego konta.

Na istniejącym stagingu `azd provision` tworzy role i przypisania, ale **nie usuwa** starego przypisania Contributor (wdrożenia Bicepa są przyrostowe). Test deployu przy wciąż przypisanym Contributorze niczego nie sprawdzi (uprawnienia się sumują), dlatego kolejność: usuń Contributor, uruchom deploy (Actions → Deploy staging → Run workflow), w razie błędu wróć (niżej):

```bash
principal=$(az identity show -g rg-podwozka-staging -n id-podwozka-github --query principalId -o tsv)
az role assignment list --assignee "$principal" --all -o table        # Contributor + nowe role
az role assignment delete --assignee "$principal" --role Contributor --scope "$(az group show -n rg-podwozka-staging --query id -o tsv)"
```

Gdy deploy z nowymi rolami nie przechodzi (`AuthorizationFailed` z nazwą akcji w logu), szybki powrót: `azd env set DEPLOY_IDENTITY_ROLE contributor && azd provision` (przypisuje Contributor ponownie), a brakującą akcję dopisz do roli w `infra/azure/resources.bicep`. Role niestandardowe są obiektami tenanta: `azd down` usuwa przypisania razem z grupą, ale nie definicje ról (lista: `az role definition list --custom-role-only true --query "[?starts_with(roleName, 'Podwozka')].roleName"`, usunięcie: `az role definition delete --name "<nazwa>"`).

### Stripe na stagingu

Płatności online (karta, BLIK) działają na stagingu w trybie testowym Stripe. Bez kluczy staging oferuje tylko gotówkę (jak wcześniej). Klucze to dane z zewnętrznego serwisu, więc azd ich **nie generuje**: parametry `stripePublishableKey`, `stripeSecretKey` i `stripeWebhookSecret` (dwa ostatnie `@secure()`) mają w Bicepie domyślną wartość pustą, a `main.parameters.json` mapuje je na zmienne środowiska azd `STRIPE_PUBLISHABLE_KEY`, `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET` (`${NAZWA=}` = pusty ciąg, gdy zmiennej brak — dlatego `azd up --no-prompt` nie pyta). Wartości leżą lokalnie w `.azure/staging/.env` (poza gitem). Sekrety Container Apps `stripe-secret-key` i `stripe-webhook-secret` powstają w `ca-api` i `ca-worker` tylko dla niepustych wartości.

1. W [Stripe Dashboard](https://dashboard.stripe.com/test/webhooks) (tryb testowy) dodaj endpoint `https://<API_URL>/payments/stripe/webhook` (`azd env get-value API_URL`) ze zdarzeniami: `payment_intent.amount_capturable_updated`, `payment_intent.succeeded`, `payment_intent.payment_failed`, `payment_intent.canceled`, `refund.created`, `refund.updated`, `refund.failed`.
2. Skopiuj jego podpisujący sekret `whsec_…`. To inny sekret niż lokalny z `stripe listen` (stripe-cli) — nie używaj go na stagingu.
3. Ustaw wartości i zastosuj je:

```bash
azd env set STRIPE_PUBLISHABLE_KEY pk_test_…
azd env set STRIPE_SECRET_KEY sk_test_…
azd env set STRIPE_WEBHOOK_SECRET whsec_…
azd provision
# zmiana WARTOŚCI sekretu Container Apps nie tworzy nowej rewizji — działające kontenery
# mają starą wartość do restartu:
az containerapp revision restart -g rg-podwozka-staging -n ca-api --revision "$(az containerapp revision list -g rg-podwozka-staging -n ca-api --query '[?properties.active].name | [0]' -o tsv)"
az containerapp revision restart -g rg-podwozka-staging -n ca-worker --revision "$(az containerapp revision list -g rg-podwozka-staging -n ca-worker --query '[?properties.active].name | [0]' -o tsv)"
```

Uwaga: sekret wklejony ze spacją na końcu daje na każdy webhook `400` (zły podpis) — `whsec_…` ma 38 znaków.

Demo płatności przeciw staging (skrypt czyta `STRIPE_SECRET_KEY` z env, tylko klucze `sk_test_`; hasła kont demo jak w `demo_flow.py`):

```bash
export STRIPE_SECRET_KEY=sk_test_… DEMO_PASSENGER_PASSWORD=… DEMO_DRIVER_PASSWORD=… DEMO_ADMIN_PASSWORD=…
uv run --project backend python scripts/demo_payments.py --api "$(azd env get-value API_URL)" --keycloak "$(azd env get-value KEYCLOAK_URL)"
```

### Panel admina na stagingu

Adres: `azd env get-value ADMIN_PANEL_URL` (`https://ca-admin.<domena>`), logowanie kontem `admin@podwozka.test` z hasłem `demoAdminPassword` (wyżej). Pierwsze wdrożenie (jednorazowo, po merge zmian Bicepa):

```bash
azd provision              # tworzy ca-admin, ustawia CORS API/Blob i ADMIN_PANEL_URL w Keycloaku
azd deploy admin           # buduje obraz (kontekst mobile/) i wdraża go
# Realm stagingu był zaimportowany wcześniej (IGNORE_EXISTING), więc klient admin-panel ma jeszcze
# stary adres — jednorazowo ustaw redirect/web origin/wylogowanie przez Admin API (skrypt idempotentny):
KEYCLOAK_URL="$(azd env get-value KEYCLOAK_URL)" ADMIN_PANEL_URL="$(azd env get-value ADMIN_PANEL_URL)" KEYCLOAK_ADMIN_PASSWORD="$(azd env config get infra.parameters.keycloakAdminPassword)" python infra/keycloak/sync_admin_panel_client.py
```

Na stagingu publiczny adres Keycloaka nie obsługuje realmu `master` ani `/admin` (sidecar `edge`), więc skrypt uruchamiaj w oknie „break-glass” (sekcja „Keycloak: konsola administracyjna” niżej), z tym samym `KEYCLOAK_URL`; bez tego kończy się błędem `HTTP 404` z podpowiedzią.

Skrypt trzeba uruchomić ponownie tylko wtedy, gdy zmieni się adres panelu (nowe środowisko ACA) albo realm zostanie zaimportowany od nowa z innym `ADMIN_PANEL_URL`. Nie jest hookiem `postdeploy`, bo wymagałby hasła admina realmu `master` w GitHub Actions — adres panelu jest stały, więc wystarcza jedno uruchomienie z laptopa. Na nowym środowisku (`azd up` od zera) nie jest potrzebny: realm importuje się już z właściwym `ADMIN_PANEL_URL`.

### Logowanie w aplikacji (hasło wprost do Keycloaka)

Aplikacje pasażera i kierowcy logują formularzem w aplikacji (OAuth password grant na `/realms/podwozka/protocol/openid-connect/token`), a konta zakłada backend (`POST /api/v1/auth/register`, konto serwisowe `podwozka-backend`). Klienci `passenger-app` i `driver-app` mają więc `directAccessGrantsEnabled: true` (`admin-panel` nadal tylko przeglądarka + PKCE). Realm stagingu był zaimportowany wcześniej (IGNORE_EXISTING), więc flagę trzeba ustawić jednorazowo przez Admin API, w oknie „break-glass” (sekcja niżej), tak samo jak `sync_admin_panel_client.py`:

```bash
KEYCLOAK_URL="$(azd env get-value KEYCLOAK_URL)" KEYCLOAK_ADMIN_PASSWORD="$(azd env config get infra.parameters.keycloakAdminPassword)" python infra/keycloak/sync_mobile_clients.py
```

Skrypt jest idempotentny i zmienia tylko tę flagę. Na nowym środowisku (`azd up` od zera) nie jest potrzebny — realm importuje się już z flagą. Backend za ingressem ACA dostaje `FORWARDED_ALLOW_IPS=*` (Bicep), żeby limit rejestracji liczył prawdziwe adresy klientów z `X-Forwarded-For`.

### Keycloak: konsola administracyjna

Konsola admina i realm `master` nie są dostępne publicznie. Ingress ACA nie filtruje ścieżek (`ipSecurityRestrictions` działa na całą aplikację, więc zablokowałby też logowanie użytkowników), a `KC_HOSTNAME_ADMIN` w Keycloaku 26 zmienia tylko adresy konsoli i według dokumentacji nie blokuje Admin API pod adresem publicznym („restrict … on the reverse proxy level”). Dlatego w `ca-keycloak` działa sidecar `edge` (nginx, [`infra/keycloak/edge-nginx.conf`](infra/keycloak/edge-nginx.conf)) i to na niego (port 8081) kieruje ingress:

| Ścieżka | Publicznie | Kto używa |
|---|---|---|
| `/realms/podwozka/…`, `/resources/…`, `/.well-known/…` | tak | logowanie PKCE aplikacji i panelu, JWKS backendu, `demo_flow.py` |
| `/admin/realms/podwozka/…` | tak (wymaga tokenu realmu `podwozka`) | konto serwisowe backendu (`podwozka-backend`: nadanie roli `driver`) |
| `/admin/…` (konsola, Admin API innych realmów) | nie (404) | — |
| `/realms/master/…` (logowanie admina, token `admin-cli`) | nie (404) | — |
| `/health/…`, `/metrics` | nie (tylko port zarządzania 9000, sondy ACA) | — |

nginx dopasowuje znormalizowaną ścieżkę, więc warianty typu `/realms/%6Daster/` czy `/realms/podwozka/../master/` też są blokowane (sprawdzone lokalnie w Dockerze).

**Administracja bez otwierania konsoli** — `kcadm.sh` w kontenerze Keycloaka, z pominięciem `edge` (`localhost:8080`); hasło admina jest w zmiennej kontenera:

```bash
az containerapp exec -g rg-podwozka-staging -n ca-keycloak --container keycloak   # otwiera powłokę w kontenerze
# w kontenerze:
K=/opt/keycloak/bin/kcadm.sh; C="--config /tmp/kcadm.config"
$K config credentials $C --server http://localhost:8080 --realm master --user admin --password "$KC_BOOTSTRAP_ADMIN_PASSWORD"
$K get realms/podwozka $C --fields registrationAllowed,verifyEmail,resetPasswordAllowed,bruteForceProtected
```

**Break-glass (konsola w przeglądarce, `sync_admin_panel_client.py`)** — na chwilę skieruj ingress prosto na Keycloak i zaraz przywróć. Zmiana ingressu nie tworzy nowej rewizji (Keycloak się nie restartuje), a `azd provision` i tak ustawia z powrotem port 8081.

```bash
az containerapp ingress update -g rg-podwozka-staging -n ca-keycloak --target-port 8080   # otwarte
# ... konsola: $(azd env get-value KEYCLOAK_URL)/admin/  albo  python infra/keycloak/sync_admin_panel_client.py ...
az containerapp ingress update -g rg-podwozka-staging -n ca-keycloak --target-port 8081   # zamknięte
```

**Ochrona przed zgadywaniem haseł i ustawienia realmu.** Realm `podwozka` ma `bruteForceProtected` z pliku realmu (10 prób, blokada czasowa). Realm `master` nie jest importowany z repo (tworzy go Keycloak przy pierwszym starcie), więc ustaw go raz ręcznie. Tak samo ustawienia realmu `podwozka` zmienione w generatorze po pierwszym imporcie (import działa tylko przy pierwszym starcie): bez SMTP na stagingu samodzielna rejestracja, weryfikacja e-maila i reset hasła nie mogą działać, więc są wyłączone — konta to konta demo albo zakładane przez admina. W powłoce kontenera (jak wyżej, po `config credentials`):

```bash
$K update realms/master $C -s bruteForceProtected=true -s failureFactor=5 -s permanentLockout=false
$K update realms/podwozka $C -s registrationAllowed=false -s verifyEmail=false -s resetPasswordAllowed=false
```

(Jeśli hasło admina `master` zmieniono w konsoli, podaj je zamiast `$KC_BOOTSTRAP_ADMIN_PASSWORD`.)

### Pobranie APK (aplikacje na staging)

Workflow [`release-apk.yml`](.github/workflows/release-apk.yml) po każdym udanym „Deploy staging” na `main` (albo ręcznie: Actions → Release APK (staging) → Run workflow) buduje podpisane APK aplikacji pasażera i kierowcy skierowane na staging i publikuje je jako **pre-release** w zakładce [Releases](https://github.com/Paffk0o/podwozka/releases) (tag `staging-<data>-<nr uruchomienia>`, pliki `podwozka-pasazer-<wersja>.apk` i `podwozka-kierowca-<wersja>.apk`). Nazwa wersji pochodzi z `pubspec.yaml` aplikacji (obie muszą być równe), numer builda (`versionCode`) to `github.run_number`. Nic nie trafia do Google Play. Klucz publiczny Stripe aplikacja pobiera z `GET /config`, więc nie jest wkompilowany.

Jednorazowa konfiguracja (bez niej workflow kończy się czytelnym błędem). Keystore generujesz raz i **przechowujesz kopię poza repo** (np. menedżer haseł) — utrata klucza uniemożliwia aktualizowanie zainstalowanych aplikacji; wszystkie wydania muszą być podpisane tym samym kluczem:

```bash
keytool -genkeypair -v -keystore podwozka-release.jks -alias podwozka -keyalg RSA -keysize 2048 -validity 10000
# (keytool pyta o hasło i dane; hasło klucza = hasło keystore'a, jeśli zostawisz domyślne)
gh secret set ANDROID_KEYSTORE_BASE64 --body "$(base64 -w0 podwozka-release.jks)"
gh secret set ANDROID_KEYSTORE_PASSWORD --body '<hasło keystore>'
gh secret set ANDROID_KEY_ALIAS --body podwozka
gh secret set ANDROID_KEY_PASSWORD --body '<hasło klucza>'
gh secret set GOOGLE_SERVICES_JSON_BASE64 --body "$(base64 -w0 secrets/google-services.json)"   # push FCM
gh variable set STAGING_API_URL --body "$(azd env get-value API_URL)"
gh variable set STAGING_OIDC_ISSUER --body "$(azd env get-value KEYCLOAK_URL)/realms/podwozka"
```

Lokalnie bez keystore'a `flutter build apk --release` działa jak dotąd (podpis kluczem debug). Własny podpis lokalnie: plik `mobile/apps/<app>/android/key.properties` (poza gitem; `storeFile`, `storePassword`, `keyAlias`, `keyPassword`) albo te same dane w zmiennych `ANDROID_KEYSTORE_FILE`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. Klienci `passenger-app` i `driver-app` w realmie stagingu mają już przekierowania `pl.podwozka.passenger:/oauthredirect` i `pl.podwozka.driver:/oauthredirect` (oraz `:/logout`), więc logowanie działa bez zmian w Keycloaku.

### Usuwanie i koszty

`azd down --purge` usuwa grupę `rg-podwozka-staging` ze wszystkim w środku (łącznie z tożsamościami); `--purge` od razu czyści też miękko usunięte zasoby. Usuwanie i tworzenie zasobów to operacje na koncie Azure właściciela — wykonuj je świadomie.

Szacunek miesięczny (ceny PAYG, przy minimalnym ruchu): Container Apps (Postgres, Keycloak + sidecar `edge`, worker 0,5 vCPU / 1 GiB, Redis stale włączone; API skaluje do zera; job kopii kilka minut dziennie) ≈ 30–45 USD, ACR Basic ≈ 5 USD, Azure Files 16 GiB + Log Analytics/Storage (z kopiami bazy, 14 dni) ≈ 1–3 USD — **razem ok. 40–55 USD/mies.** (w trybie `flexible`: Postgres B1ms + 32 GB ≈ 16 USD, reszta bez zmian). Gdy staging nie jest potrzebny:

```bash
az containerapp update -g rg-podwozka-staging -n ca-keycloak --min-replicas 0   # tak samo ca-worker, ca-redis
# ca-postgres: min-replicas 0 zatrzymuje bazę (dane zostają na Azure Files); przed użyciem wróć do 1
az containerapp update -g rg-podwozka-staging -n ca-postgres --min-replicas 0 --max-replicas 1
```

albo po prostu `azd down --purge` i później `azd up` od zera (pusta baza i świeży import realmu).

### Baza danych na stagingu: PostGIS jako kontener (świadome odstępstwo)

Docelowo (zarys, §3.7) baza to Azure Database for PostgreSQL Flexible Server. Subskrypcja **Azure for Students** nie dostaje jednak Burstable B1ms w żadnym dopuszczonym regionie: `SkuNotAvailable` we francecentral (strefy 1, 2, 3), switzerlandnorth, swedencentral i denmarkeast, a w germanywestcentral tworzenie PG Flexible jest zablokowane. Dlatego domyślny tryb (`POSTGRES_MODE=container`) uruchamia **PostgreSQL 18 + PostGIS 3.6 jako kontener w Azure Container Apps** (`ca-postgres`, ten sam obraz co w `docker-compose.yml`, plus init bazy `keycloak`). Dane leżą na udziale Azure Files `pgdata` (konto storage ze stagingu), zamontowanym z `uid=999,gid=999` i prawami 0700, których wymaga Postgres.

Konsekwencje: **brak zarządzanych kopii zapasowych i automatycznych aktualizacji** — kopie robi codziennie job `job-pg-backup` (sekcja „Kopie zapasowe bazy” niżej), jedna replika bez HA, wydajność ograniczona przez SMB (Azure Files) — wystarcza dla stagingu, nie dla produkcji. Zmiana hasła admina (`postgresAdminPassword`) nie zmienia hasła w istniejącej bazie (`POSTGRES_PASSWORD` działa tylko przy pierwszym starcie na pustym katalogu). `azd down --purge` kasuje też dane.

**Przejście na Flexible Server** (gdy subskrypcja to umożliwi):

```bash
# 1. kopia z kontenera (w terminalu kontenera; ścieżka na wolumenie Azure Files)
az containerapp exec -g rg-podwozka-staging -n ca-postgres --command "sh -c 'pg_dump -U podwozka -Fc podwozka > /var/lib/postgresql/data/podwozka.dump && pg_dump -U podwozka -Fc keycloak > /var/lib/postgresql/data/keycloak.dump'"
# 2. pobierz oba pliki z udziału pgdata (portal Azure -> Storage -> Udziały plików, albo az storage file download)
# 3. przełącz tryb i utwórz serwer (tu ewentualnie region z dostępnym B1ms)
azd env set POSTGRES_MODE flexible
azd env set POSTGRES_LOCATION <region>        # opcjonalnie
azd provision                                  # tworzy serwer i bazy, przestawia DATABASE_URL / KC_DB_URL
# 4. wgraj dane (host: psql-podwozka-<token>.postgres.database.azure.com; dodaj swoje IP w firewallu serwera)
pg_restore -h <host> -U podwozka -d podwozka --no-owner --clean --if-exists podwozka.dump
pg_restore -h <host> -U podwozka -d keycloak --no-owner --clean --if-exists keycloak.dump
# 5. posprzątaj (wdrożenia Bicepa są przyrostowe, więc kontenera i udziału same nie znikną)
az containerapp delete -g rg-podwozka-staging -n ca-postgres
az storage share delete --account-name <stpodwozka…> -n pgdata
```

Migracje Alembica nie są potrzebne ponownie (schemat jest w zrzucie); po przełączeniu API, worker i Keycloak dostają nowe adresy bazy przy `azd provision`, a kolejny `azd deploy` uruchomi migrację jako no-op.

### Kopie zapasowe bazy

Job `job-pg-backup` (Container Apps Job, harmonogram `0 3 * * *` UTC, parametr `backupCron`) robi `pg_dump -Fc` baz `podwozka` i `keycloak` z `ca-postgres` i wgrywa je do prywatnego kontenera Blob `db-backups` na koncie storage stagingu jako `daily/<RRRR-MM-DDTHHMMSSZ>/<baza>.dump`. Dwa kroki na wspólnym wolumenie `EmptyDir`: init container `postgres:18.7-alpine` (`pg_dump` tej samej wersji głównej co serwer, PostgreSQL 18) i kontener `azure-cli`, który loguje się tożsamością zarządzaną `id-podwozka-backup` (Storage Blob Data Contributor **tylko** na kontenerze `db-backups`) — bez kluczy i SAS. Logowanie: `az login --identity --client-id … --allow-no-subscriptions` — tożsamość nie ma żadnej roli na subskrypcji, a bez tej flagi azure-cli kończy się błędem „No access was configured for the managed identity”. Hasło bazy: ten sam parametr `postgresAdminPassword` co w `DATABASE_URL` API. Retencja: lifecycle policy konta storage usuwa bloby z prefiksu `db-backups/daily/` po 14 dniach (`backupRetentionDays`; Azure wykonuje politykę raz na dobę, więc kopia może przeżyć dzień dłużej; dokumentów kierowców filtr nie obejmuje). Tylko w trybie `container` — Flexible Server ma własne kopie.

```bash
rg=rg-podwozka-staging; st=$(azd env get-value AZURE_STORAGE_ACCOUNT_NAME)
# ręczne uruchomienie (np. przed zmianą szablonu bazy) i wynik
az containerapp job start -g $rg -n job-pg-backup
az containerapp job execution list -g $rg -n job-pg-backup --query "[].{name:name, status:properties.status, start:properties.startTime}" -o table
# lista kopii (klucz konta az pobiera uprawnieniami właściciela)
az storage blob list --account-name $st -c db-backups --prefix daily/ --auth-mode key --query "[].{name:name, size:properties.contentLength}" -o table
```

Logi wykonania: portal → `job-pg-backup` → Execution history, albo Log Analytics `ContainerAppConsoleLogs_CL` (kontenery `dump` i `upload`). Nieudany `pg_dump` kończy wykonanie błędem, zanim cokolwiek zostanie wgrane.

**Odtworzenie.** Baza jest dostępna tylko wewnątrz środowiska, więc `pg_restore` uruchamiasz w kontenerze `ca-postgres`, a zrzut podajesz przez udział `pgdata` (w kontenerze `/var/lib/postgresql/data`):

```bash
rg=rg-podwozka-staging; st=$(azd env get-value AZURE_STORAGE_ACCOUNT_NAME); stamp=<RRRR-MM-DDTHHMMSSZ>
# 1. pobierz zrzut i połóż go na udziale pgdata
az storage blob download --account-name $st -c db-backups -n daily/$stamp/podwozka.dump -f podwozka.dump --auth-mode key
az storage file upload --account-name $st --share-name pgdata --source podwozka.dump --path restore-podwozka.dump
# 2. zatrzymaj zapisy do bazy: worker bez replik, API bez ingressu
az containerapp update -g $rg -n ca-worker --min-replicas 0 --max-replicas 1
az containerapp ingress disable -g $rg -n ca-api
# 3. odtwórz w powłoce kontenera bazy: nowa, pusta baza i pg_restore (PostGIS odtwarza się ze zrzutu)
az containerapp exec -g $rg -n ca-postgres
#    dropdb --force -U podwozka podwozka && createdb -U podwozka podwozka
#    pg_restore -U podwozka -d podwozka --no-owner --exit-on-error /var/lib/postgresql/data/restore-podwozka.dump
#    rm /var/lib/postgresql/data/restore-podwozka.dump; exit
# 4. przywróć ustawienia z Bicepa (repliki workera, ingress API) i sprawdź /health
azd provision
```

Bazę `keycloak` odtwarza się tak samo (`keycloak.dump`, `dropdb … keycloak`), ale przy zatrzymanym Keycloaku (`az containerapp update -g $rg -n ca-keycloak --min-replicas 0 --max-replicas 1` w kroku 2; logowanie nie działa do kroku 4). Sekwencję `pg_dump` → `dropdb`/`createdb` → `pg_restore` na bazie z PostGIS sprawdzono lokalnie (`postgis/postgis:18-3.6`); na stagingu przećwicz ją, zanim będzie potrzebna.

### Zmiana szablonu `ca-postgres`

Każda zmiana `properties.template` bazy (obraz — także `azd deploy postgres` — zmienne, zasoby, wolumeny, skala, sondy) tworzy **nową rewizję**, a Container Apps nawet w trybie `Single` uruchamia nową rewizję i trzyma starą, dopóki nowa nie będzie gotowa. Przez tę chwilę dwa serwery PostgreSQL pracują na tym samym `PGDATA` na Azure Files (blokada `postmaster.pid` nie chroni między kontenerami — w obu PID = 1) → **ryzyko uszkodzenia danych**. ACA nie ma strategii „najpierw zatrzymaj starą” i nie da się jej wymusić w Bicepie; `ca-postgres` ma jawnie `activeRevisionsMode: 'Single'` i dokładnie 1 replikę (min = max = 1). Zwykłe `azd provision` bez zmian w bloku `postgresContainer` jest bezpieczne: szablon się nie zmienia (obraz zachowuje lookup), rewizja nie powstaje. Zmiany w `configuration` (sekrety, ingress, tryb rewizji) też nie tworzą rewizji.

Zmiana szablonu bazy — zawsze tak:

```bash
rg=rg-podwozka-staging; id=$(az containerapp show -g $rg -n ca-postgres --query id -o tsv)
az containerapp job start -g $rg -n job-pg-backup          # 1. świeża kopia; poczekaj na Succeeded (sekcja wyżej)
az rest --method post --url "https://management.azure.com$id/stop?api-version=2025-07-01"   # 2. zatrzymaj bazę
az containerapp show -g $rg -n ca-postgres --query properties.runningStatus -o tsv           #    -> Stopped
az containerapp replica list -g $rg -n ca-postgres -o table                                   #    -> pusto
azd provision        # albo: azd deploy postgres            # 3. zmiana szablonu (nowa rewizja)
az rest --method post --url "https://management.azure.com$id/start?api-version=2025-07-01"  # 4. start
az containerapp revision list -g $rg -n ca-postgres --query "[?properties.active].name" -o tsv  # 5. dokładnie jedna aktywna
```

W krokach 2–4 API, worker i Keycloak nie mają bazy (przestój kilka minut). Operacji `stop`/`start` (REST API Container Apps) nie ćwiczono jeszcze na tym stagingu — przy pierwszym użyciu sprawdzaj statusy jak wyżej; kopia z kroku 1 jest zabezpieczeniem.

### Gdy coś nie działa na stagingu

- **Pierwsze żądanie wolne / timeout:** API i panel skalują się do zera — odczekaj ok. 15–30 s (zimny start) albo ustaw `API_MIN_REPLICAS=1` i `azd provision`.
- **Webhook Stripe zwraca 400 lub płatność wisi w `pending`:** sprawdź sekret `whsec_…` (bez spacji, 38 znaków) i zrestartuj rewizje `ca-api` oraz `ca-worker` (komendy w „Stripe na stagingu”) — zmiana wartości sekretu ACA nie tworzy nowej rewizji.
- **Panel admina: błąd logowania po zmianie adresu:** uruchom ponownie `sync_admin_panel_client.py` w oknie break-glass (sekcje „Panel admina na stagingu” i „Keycloak: konsola administracyjna”).
- **Konsola Keycloaka albo `/realms/master` zwraca 404:** celowo (sidecar `edge`); administracja przez `kcadm.sh` w `az containerapp exec` albo break-glass.
- **Deploy w Actions: `AuthorizationFailed`:** brakuje akcji w roli niestandardowej tożsamości deployu (sekcja „Tożsamość deployu”); awaryjnie `DEPLOY_IDENTITY_ROLE=contributor` + `azd provision`.
- **Hasła kont demo:** `azd env config get infra.parameters.demo…Password`; katalog `.azure/` jest tylko lokalnie — nie usuwaj go.

## Powiadomienia push (FCM)

Trzy powiadomienia, wysyłane przez workera Celery (zadanie `push.send`, firebase-admin, FCM HTTP v1) do wszystkich urządzeń użytkownika:

| Zdarzenie | Do kogo | Treść | `data` (nawigacja po kliknięciu) |
|---|---|---|---|
| nowa oferta kursu | kierowca | „Nowe zlecenie” — „Odbiór: … — masz 20 s na decyzję” | `type=offer.new`, `offer_id`, `ride_id` → zakładka „Praca” |
| kierowca przyjął kurs | pasażer | „Kierowca w drodze” | `type=ride.driver_assigned`, `ride_id` → ekran kursu |
| kierowca na miejscu | pasażer | „Kierowca na miejscu” — „Kierowca czeka: …” | `type=ride.status`, `status=arrived`, `ride_id` → ekran kursu |

Te same kanały niosą przypomnienia o rezerwacjach (`ride_id` bez `type` → szczegóły rezerwacji / „Giełda”). Aplikacje rejestrują token po zalogowaniu (`PUT /me/device-tokens`, też przy `onTokenRefresh`), a przy wylogowaniu wyrejestrowują go (`DELETE /me/device-tokens/{token}`) i usuwają w FCM. Tokeny, które FCM zgłosi jako nieważne (`UNREGISTERED`, `SENDER_ID_MISMATCH`), worker usuwa z bazy. Na pierwszym planie system nie pokazuje powiadomienia — aplikacja pokazuje pasek (SnackBar) z przyciskiem „Pokaż”.

Projekt Firebase: `podwozka-cae5b`, aplikacje Android `pl.podwozka.passenger` i `pl.podwozka.driver` (to są `applicationId` aplikacji). Dwa pliki — **nigdy w repo** (oba są w `.gitignore`), lokalnie w `secrets/`:

- `secrets/firebase-service-account.json` — klucz konta serwisowego dla backendu (Konsola Firebase → Ustawienia projektu → Konta usługi → Wygeneruj nowy klucz prywatny).
- `secrets/google-services.json` — konfiguracja obu aplikacji Android (Ustawienia projektu → Twoje aplikacje → pobierz `google-services.json`; jeden plik z oboma klientami).

**Lokalnie:** worker montuje `./secrets` jako `/run/secrets` i domyślnie szuka `/run/secrets/firebase-service-account.json` — jest plik, są prawdziwe pushe; nie ma, worker tylko je loguje (`docker compose logs worker`). Aplikacje: skopiuj plik do obu aplikacji i zbuduj od nowa (bez pliku plugin Gradle `com.google.gms.google-services` nie jest stosowany, aplikacja działa bez push):

```bash
cp secrets/google-services.json mobile/apps/passenger/android/app/
cp secrets/google-services.json mobile/apps/driver/android/app/
```

Emulator musi mieć obraz z Google Play (np. `Pixel_API_36`). Zgoda na powiadomienia (Android 13+) jest pytana zaraz po zalogowaniu.

**Staging:** klucz konta serwisowego jako base64 w zmiennej azd (Bicep: parametr `@secure() firebaseCredentialsJsonBase64` → sekret Container Apps `firebase-credentials` → wolumen typu Secret w `ca-worker` pod `/mnt/firebase/firebase-service-account.json` + `FIREBASE_CREDENTIALS_FILE`; pusta wartość = pushe tylko logowane). API pushy nie wysyła (tylko kolejkuje), więc klucz ma tylko worker.

```bash
azd env set FIREBASE_CREDENTIALS_JSON_BASE64 "$(base64 -w0 secrets/firebase-service-account.json)"
azd provision
# zmiana WARTOŚCI sekretu nie tworzy nowej rewizji — zrestartuj workera jak przy Stripe (niżej)
```

**CI (APK):** `release-apk.yml` dekoduje sekret repozytorium `GOOGLE_SERVICES_JSON_BASE64` do `android/app/google-services.json` obu aplikacji przed buildem; bez sekretu (albo gdy plik nie zawiera obu aplikacji) workflow kończy się błędem. Ustawienie: `gh secret set GOOGLE_SERVICES_JSON_BASE64 --body "$(base64 -w0 secrets/google-services.json)"`. CI Mobile (testy) pliku nie potrzebuje — Firebase jest w testach za interfejsem `PushMessaging`.

iOS: wymaga jeszcze klucza APNs w Firebase (konto Apple Developer) i `GoogleService-Info.plist` — poza zakresem etapu 3; bez nich aplikacja na iOS działa bez push.

## CI/CD i jakość

Pull request do `main` przechodzi workflow [`ci.yml`](.github/workflows/ci.yml): joby **backend** (ruff, mypy, pytest z Postgres+PostGIS i Redis, pokrycie XML), **contract** (eksport OpenAPI + klient Dart; rozjazd z commitem = błąd), **mobile** (format, analiza, testy z lcov dla pakietów i aplikacji, `flutter build web` panelu), **infra** (testy skryptów Keycloaka, realm stagingu, `az bicep build`) i **sonar** (SonarQube Cloud — Python + Dart, **Quality Gate** jako wymagany status; pokrycie nowego kodu ≥ 80%). `main` jest chroniona rulesetem (wymagane statusy, zakaz force-push).

Po zielonym CI na `main`: [`deploy.yml`](.github/workflows/deploy.yml) wdraża staging (OIDC, bez haseł), a po nim [`release-apk.yml`](.github/workflows/release-apk.yml) publikuje APK. Narzędzie pomocnicze: [`regen.yml`](.github/workflows/regen.yml) (regeneracja klienta API na gałęzi `regen/**`). Projekt w SonarQube Cloud: `Paffk0o_podwozka` (konfiguracja: [`sonar-project.properties`](sonar-project.properties)). Dependabot aktualizuje zależności (major wyłączone).

## Zasady pracy

1. Każda zmiana przez PR do `main`, wymagane zielone CI i 1 review.
2. Kontrakt API zmieniamy tylko przez PR, który aktualizuje `openapi/openapi.json` i regeneruje `mobile/packages/api_client`.
3. Kod pisany z AI — zasady dla agentów są w plikach `AGENTS.md` (root i każdy obszar); dziennik pracy: [`docs/ai-log.md`](docs/ai-log.md).
