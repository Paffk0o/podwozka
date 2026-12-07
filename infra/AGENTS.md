# AGENTS.md — DevOps (infra, CI/CD, Keycloak, panel admina)

Przeczytaj najpierw `/AGENTS.md`. Twój obszar: `infra/`, `.github/`, `docker-compose.yml`, `sonar-project.properties`, `mobile/apps/admin_web`.

## Keycloak

- Realm jako kod: `infra/keycloak/realm-podwozka.json` (import przy starcie `--import-realm`, strategia IGNORE_EXISTING → po zmianie pliku: `docker compose down -v && docker compose up -d`).
- Zawartość: role `passenger` (domyślna), `driver`, `admin`; klienci publiczni z PKCE `passenger-app`, `driver-app`, `admin-panel`; poufny `podwozka-backend` (konto serwisowe: manage/view/query-users); mapper audience `podwozka-api`.
- **Tylko lokalnie** (usuń/podmień przy staging): klient `dev-cli` (password grant), użytkownicy testowi, sekret `dev-backend-secret`, SMTP `mailpit`. Na staging przygotuj osobny wariant realmu (np. skrypt, który wycina te elementy i wstawia sekrety z env) — nie commituj prawdziwych sekretów.
- Entra ID — **nie realizowane** (decyzja właściciela 2026-12-03: logowanie przez Keycloak wystarcza). Opis możliwego rozszerzenia: Identity Provider `entra` (OIDC, tenant z Azure for Students), mapper grupa `Podwozka-Admins` → rola `admin`, dla klienta `admin-panel` browser flow z samym „Identity Provider Redirector” → `entra`. Szczegóły: `docs/zarys-projektu.md` §5.3.
- Na Azure: obraz z `kc.sh build` (postgres, health), start `--optimized`, min. 1 replika, ~1,25 GB RAM. Ingress idzie przez sidecar `edge` (nginx, `infra/keycloak/edge-nginx.conf`), który blokuje publicznie `/admin` i `/realms/master`; administracja: `kcadm.sh` przez `az containerapp exec` albo break-glass (README, „Keycloak: konsola administracyjna”). Realm stagingu: bez samodzielnej rejestracji, weryfikacji e-maila i resetu hasła (brak SMTP).

## Lokalne środowisko

`docker compose up -d` → db (PostGIS 18), redis 8.10, keycloak 26.8, mailpit, migrate (Alembic), api. Healthchecki muszą przechodzić; `docker compose ps` bez `unhealthy`.

## CI/CD (GitHub Actions)

- `ci.yml` — jeden workflow (PR i push na `main`), joby będące wymaganymi statusami:
  - Backend: ruff, mypy, pytest z usługami Postgres+PostGIS i Redis, pokrycie XML;
  - Kontrakt API: eksport OpenAPI + porównanie z commitem i z klientem Dart (rozjazd = błąd);
  - Mobile: format, analyze, test z pokryciem (lcov) dla pakietów i aplikacji (także `admin_web` + `flutter build web`);
  - Infra: testy skryptów Keycloaka, realm stagingu, `az bicep build`;
  - SonarQube Cloud: analiza (Python + Dart), Quality Gate jako wymagany status.
- `deploy.yml`: po zielonym CI na `main` → OIDC (tożsamość `id-podwozka-github`) → `azd deploy` + ACA Job z migracjami. Infrastruktura: `azure.yaml` + `infra/azure/` (Bicep), opis w README („Staging na Azure”). Po zmianie `realm-podwozka.json` uruchom `python infra/keycloak/make_staging_realm.py`.
- `release-apk.yml`: po zielonym „Deploy staging” (i ręcznie) buduje podpisane APK pasażera i kierowcy na staging i publikuje GitHub pre-release (`gh release create`, `contents: write`). Adresy z `vars.STAGING_API_URL` / `vars.STAGING_OIDC_ISSUER`, podpis z sekretów `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` (keystore nigdy w repo; `signingConfigs` w `android/app/build.gradle.kts` obu aplikacji, bez danych podpis debug). Setup: README, „Pobranie APK”.
- Do zrobienia: Fastlane → Firebase App Distribution / TestFlight.

Sekrety wyłącznie w GitHub Secrets / Azure. Akcje przypinaj do wersji głównej (`@v4`) lub SHA.

## Panel admina (`mobile/apps/admin_web`, Flutter Web)

- Używa `packages/core` (interfejsy `OidcClient`/`TokenStorage`, Dio z tokenem) i `packages/api_client` (tag `admin`). Własny `OidcClient` dla web: `openid_client` (protokół, PKCE) + `BrowserEnvironment` (przekierowania, `sessionStorage`) — oba za interfejsami, testy na VM z fake'ami. Uzasadnienie pakietu: `mobile/README.md`.
- Ekrany: wnioski kierowców (filtr statusu, podgląd dokumentów przez `view-url`, zatwierdź / odrzuć / zawieś / przywróć), kursy (filtry `GET /admin/rides`, paginacja), gminy i cenniki (tylko odczyt). Bez edycji cenników i importu GeoJSON (poza zakresem etapu 3). Dostęp tylko z rolą `admin`.
- Obraz: `Dockerfile` (kontekst `mobile/`, workspace), nginx bez roota na 8080; `docker/40-admin-config.sh` generuje przy starcie `/config.json` i CSP z `API_BASE_URL` / `OIDC_ISSUER`. Lokalnie: `docker compose --profile admin up -d --build admin` → `http://localhost:5173`.
- Azure: `ca-admin` (Bicep, `azd deploy admin`), adres `https://ca-admin.<domena>` liczony w Bicepie → `ADMIN_PANEL_URL` Keycloaka, `CORS_ORIGINS` API, CORS Blob. Istniejący realm: `infra/keycloak/sync_admin_panel_client.py` (idempotentny, Admin API; testy: `python -m unittest discover -s infra/keycloak -p "test_*.py"`).
- CI: panel w jobie Mobile (format, analiza, testy z lcov, `flutter build web`), job Infra (testy skryptów Keycloaka, `make_staging_realm.py --check`, `az bicep build`). Zasady Fluttera: `mobile/AGENTS.md`.
