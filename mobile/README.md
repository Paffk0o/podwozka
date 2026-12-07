# Podwózka — aplikacje Flutter

Pub workspace: jedno `flutter pub get` w tym katalogu rozwiązuje zależności dla wszystkich pakietów.

```
apps/passenger      aplikacja pasażera (Android/iOS)
apps/driver         aplikacja kierowcy (Android/iOS)
apps/admin_web      panel admina (Flutter Web, tylko web) — obszar Agenta DevOps
packages/core       logowanie (Keycloak, PKCE), Dio z tokenem, router, motyw
packages/api_client klient API GENEROWANY z openapi/openapi.json (nie edytować ręcznie)
```

## Pierwsze uruchomienie (jednorazowo)

Wymagane: Flutter **3.47.1**, Android Studio, na Macu Xcode. Sprawdź: `flutter doctor`.

```bash
cd mobile
./scripts/setup_platforms.sh      # generuje android/ i ios/ + konfiguruje logowanie
# Windows (Git Bash): PYTHON=python ./scripts/setup_platforms.sh
# (foldery android/ i ios/ są już w repo — skrypt potrzebny tylko przy ich odtwarzaniu)
cd .. && ./scripts/gen-api-client.sh   # generuje packages/api_client (wymaga Dockera)
```

Oba wyniki commitujemy (to jednorazowa konfiguracja, potem zwykła praca).

**Bez lokalnego Fluttera/Dockera:** wypchnij gałąź o nazwie `regen/<coś>` — workflow „Regeneracja klienta API” wygeneruje klienta, uruchomi `dart format`, zacommituje wynik na tę gałąź i pokaże błędy `dart analyze` / `flutter test` jako adnotacje w zakładce Actions. Uwaga: commit bota nie uruchamia CI — po nim wypchnij dowolny commit albo otwórz PR.

## Uruchomienie na emulatorze / telefonie

1. Backend lokalnie: `docker compose up -d` w katalogu głównym.
   **Emulator:** używaj obrazu **Android 16 (API 36)**, np. `Pixel_API_36` (Google Play, x86_64). Na podglądzie
   Androida 17 (API 37) logowanie nie wraca do aplikacji (`AppAuth: No stored state` w logcat) — system otwiera
   przekierowanie z Chrome'a w nowym zadaniu. Pierwszy build pobiera NDK; na Windows z nowym Android CLI:
   `"%LOCALAPPDATA%\Android\sdk\cmdline-tools\latest\bin\android.exe" sdk install ndk/28.2.13676358`.
   Na świeżym emulatorze najpierw otwórz raz Chrome i zamknij jego kreator powitalny — inaczej przerwie pierwsze logowanie.
2. **Android** (emulator lub telefon po USB) — przekieruj porty, żeby `localhost` w telefonie trafiał do komputera:
   ```bash
   adb reverse tcp:8000 tcp:8000 && adb reverse tcp:8080 tcp:8080
   adb reverse tcp:10000 tcp:10000   # Azurite — zdjęcia dokumentów we wniosku kierowcy
   ```
   Pozycję emulatora ustawisz poleceniem `adb emu geo fix 20.0553 49.9837` (Wieliczka, gmina z seeda).
   Na świeżym emulatorze włącz też *Ustawienia → Lokalizacja → Usługi lokalizacyjne → Dokładność lokalizacji
   Google*. Bez tej opcji usługi Google zgłaszają lokalizację jako wyłączoną i kierowca nie przejdzie online
   (aplikacja pokaże „Lokalizacja w telefonie jest wyłączona”). Na prawdziwych telefonach jest zwykle włączona.
   Dwa urządzenia naraz (test pasażer ↔ kierowca): przy każdym `adb` podawaj `-s emulator-5554` / `-s emulator-5556`,
   a `adb reverse` ustaw dla każdego osobno. Przebieg testu: [`docs/screenshots/README.md`](../docs/screenshots/README.md).
   **iOS Simulator** widzi `localhost` komputera bez dodatkowych kroków.
3. Uruchom:
   ```bash
   cd apps/passenger && flutter run --dart-define=ALLOW_INSECURE_HTTP=true
   cd apps/driver && flutter run --dart-define=ALLOW_INSECURE_HTTP=true
   ```
   Lokalny backend działa po `http://localhost`, a AppAuth (Android) domyślnie odrzuca http — dlatego lokalnie trzeba
   jawnie dodać `--dart-define=ALLOW_INSECURE_HTTP=true` (bez tego logowanie kończy się błędem połączenia). Domyślnie
   (też w buildach release/staging po https) jest `false`.
4. Zaloguj się: `pasazer@podwozka.test` / `Test1234!` (kierowca: `kierowca@podwozka.test` — już zatwierdzony; wniosek kierowcy sprawdzisz na nowym koncie). Można też założyć konto — mail weryfikacyjny zobaczysz w Mailpit: http://localhost:8025.

Inny backend (np. staging):

```bash
flutter run --dart-define=API_BASE_URL=https://... --dart-define=OIDC_ISSUER=https://.../realms/podwozka
```

## Płatności kartą i BLIK (aplikacja pasażera)

Zależność **`flutter_stripe`** (14.x) — tylko w `apps/passenger`: pokazuje Stripe PaymentSheet (karta, BLIK) z `client_secret` z `POST /rides`. Kierowca nie płaci, więc nie ma jej w `apps/driver`.

- Dostępne metody czytamy z `GET /config` (`payment_methods`); bez nich (lub gdy `/config` nie odpowiada) zostaje gotówka. Klucz publiczny bierzemy z odpowiedzi `POST /rides` (`payment.publishable_key`, ten sam co w `/config`).
- Przepływ: `POST /rides` → subskrypcja kursu na WebSocket → PaymentSheet → „Potwierdzamy płatność…” → `ride.payment` (`authorized` dla karty / `paid` dla BLIK) → zwykły ekran „Szukamy kierowcy…”. **Wynik PaymentSheet nie jest dowodem zapłaty** — aplikacja pokazuje tylko `payment_status` z API/WS (stan płatności ustala webhook Stripe).
- Zamknięcie arkusza lub błąd Stripe → komunikat po polsku + „Spróbuj ponownie” (ten sam `client_secret`, kurs nadal `pending`) albo „Anuluj przejazd”. `failed` z serwera → to samo. Brak potwierdzenia w 15 min → serwer anuluje kurs (komunikat „nic nie pobraliśmy”). Po restarcie aplikacji `client_secret` nie jest znany (nie zapisujemy go) — ekran pokazuje „Nie można wznowić płatności po ponownym uruchomieniu aplikacji — anuluj zamówienie i zamów ponownie” i zostaje tylko „Anuluj przejazd”. Anulowanie po limicie 15 min rozpoznajemy po `cancel_reason` równym stałej `paymentNotConfirmedReason` (musi się zgadzać z `backend/app/modules/payments/service.py`; inne anulowania nie dostają komunikatu „nic nie pobraliśmy”).
- PaymentSheet jest za interfejsem `PaymentSheetService` (`lib/features/payment/`), w testach fake.
- Android wymaga dla `flutter_stripe`: `MainActivity` jako `FlutterFragmentActivity`, motywu `Theme.AppCompat.*` (także nocnego) i reguł ProGuard (`android/app/proguard-rules.pro`). Po zmianie zrób pełną przebudowę (nie hot reload). Język arkusza wybiera Stripe wg języka telefonu. Bez Apple Pay/Google Pay w MVP.
- Aplikacja kierowcy: dla kursów kartą/BLIK pokazuje „opłacone w aplikacji” i nie ma kroku „Pobierz gotówkę”.

## Powiadomienia push (FCM)

Zależności (w `packages/core`, bo obie aplikacje robią to samo): **`firebase_messaging` 16.7.1** (wersja z `AGENTS.md`; 17.x zmienia API i wymaga `firebase_core` 5) i **`firebase_core` 4.15.2** — najnowsze 4.x, którego wymaga `firebase_messaging` 16.7.1 (`^4.15.1`); obie stabilne, Dart `^3.12`, Flutter `>=3.44`, Android minSdk 23 (Flutter domyślnie 24). Plugin Gradle `com.google.gms.google-services` 4.6.0 (`settings.gradle.kts`), stosowany w `app/build.gradle.kts` **tylko gdy istnieje `android/app/google-services.json`** — bez pliku (CI Mobile, inni deweloperzy) aplikacja się buduje i działa bez push (`Firebase.initializeApp()` rzuca → log, brak rejestracji). `applicationId`: `pl.podwozka.passenger` / `pl.podwozka.driver` (pod tymi nazwami są zarejestrowane w Firebase; pakiet Kotlin `pl.podwozka.podwozka_*` bez zmian, schematy przekierowań OIDC te same). Skąd plik i jak na stagingu/CI: README w katalogu głównym, „Powiadomienia push (FCM)”.

- `PushMessaging` (interfejs; `FirebasePushMessaging` nadpisywany w `main()`, domyślnie `DisabledPushMessaging` — testy i panel admina), `PushService` (rejestracja tokenu po zalogowaniu `PUT /me/device-tokens` + każdy `onTokenRefresh`, przy wylogowaniu `DELETE /me/device-tokens/{token}` z limitem 5 s i `deleteToken()` w FCM; po wygaśnięciu sesji tylko `deleteToken()`), `PushNotificationListener` w `MaterialApp.router(builder: …)`.
- Zgoda na powiadomienia (Android 13+, `POST_NOTIFICATIONS`) — `requestPermission()` zaraz po zalogowaniu (kierowca potrzebuje jej do ofert, pasażer do „Kierowca w drodze/na miejscu”). Odmowa nie blokuje aplikacji — token i tak jest rejestrowany (zgodę można dać później w ustawieniach), ale aplikacja pokazuje komunikat, co użytkownik straci (kierowca: oferty w tle). Po wygaśnięciu sesji (także gdy aplikacja była zamknięta) token FCM jest kasowany, więc poprzednie konto nie dostaje już pushy; kolejne logowanie rejestruje nowy token. Wylogowanie kierowcy online najpierw ustawia go offline (`beforeLogoutProvider`, błąd sieci nie blokuje wylogowania).
- Na pierwszym planie Android nie pokazuje powiadomienia: SnackBar z „Pokaż” (stan i tak przychodzi z WebSocketu). Kliknięcie (także z zamkniętej aplikacji — `getInitialMessage`; cel jest pamiętany do końca przywracania sesji): pasażer → ekran główny z kursem (`ride.driver_assigned`, `ride.status`) albo szczegóły rezerwacji (`ride_id` bez `type`), odświeżenie kursu z REST; kierowca → zakładka „Praca” (`offer.new`, odświeżenie `GET /drivers/me/current`) albo „Giełda” (przypomnienie o rezerwacji).
- Powiadomienia w tle wyświetla system z części `notification` wiadomości (bez własnego handlera w tle i bez `flutter_local_notifications`).

## Panel admina (`apps/admin_web`, Flutter Web)

Ekrany (NavigationRail, Material 3): **Wnioski kierowców** (filtr statusu `pending`/`approved`/`rejected`/`suspended`, szczegóły z pojazdem i gminą, podgląd dokumentów przez `view-url`, zatwierdź / odrzuć z powodem / zawieś z potwierdzeniem), **Kursy** (wszystkie filtry `GET /admin/rides`: status, gmina, zakres dat zamówienia; paginacja; kwoty w zł, statusy kursu i płatności po polsku), **Gminy i cenniki** (tylko odczyt: gminy, aktywny cennik, wersje). Dostęp tylko dla roli `admin` — inny użytkownik widzi „Brak uprawnień” i przycisk wylogowania.

**Jedna karta:** tokeny są w `sessionStorage` każdej karty, a Keycloak rotuje refresh token — drugi egzemplarz panelu (np. „Duplikuj kartę”) może wylogować pierwszy przy odświeżeniu sesji. Wygaśnięcie sesji kończy się spokojnie ekranem logowania (bez błędu); ekran logowania przypomina, żeby używać jednej karty. Powrót przyciskiem „wstecz” z Keycloaka (bfcache) odblokowuje przycisk logowania, a błąd z callbacku (`error=…`, nieaktualny `state`) jest pokazany na ekranie logowania.

Uruchomienie lokalnie (stack z `docker compose up -d`, adres musi być `http://localhost:5173` — redirect klienta `admin-panel` i CORS API):

```bash
cd mobile/apps/admin_web
flutter run -d chrome --web-port 5173          # albo -d web-server --web-port 5173
# ten sam obraz co na Azure: docker compose --profile admin up -d --build admin  (z katalogu głównego)
```

Konfiguracja: **runtime `config.json`** obok `index.html` (`{"apiBaseUrl": …, "oidcIssuer": …}`), generowany przy starcie kontenera ze zmiennych `API_BASE_URL` i `OIDC_ISSUER` (`docker/40-admin-config.sh`). Jeden obraz działa lokalnie i na stagingu; budowanie obrazu per środowisko (`--dart-define`) wymagałoby osobnego builda dla każdego adresu. Bez `config.json` (`flutter run`) aplikacja bierze `--dart-define=API_BASE_URL=… --dart-define=OIDC_ISSUER=…`, domyślnie adresy lokalnego stacku.

### Logowanie OIDC na web — `openid_client` 0.4.10

`flutter_appauth` nie obsługuje web, więc panel ma własną implementację `OidcClient` z `packages/core` (`lib/auth/`): pełne przekierowanie do Keycloaka (Authorization Code + PKCE S256, klient publiczny `admin-panel`), powrót na `/` z `?code=…`, wymiana kodu, odświeżanie refresh tokenem (interceptor Dio z core), wylogowanie przez `end_session_endpoint` Keycloaka. `state` i `code_verifier` żyją w `sessionStorage` tylko na czas przekierowania; tokeny w `sessionStorage` (przeżywają odświeżenie strony, nie zamknięcie karty, nie są współdzielone między kartami).

Pakiet **[`openid_client`](https://pub.dev/packages/openid_client) 0.4.10+2** (BSD-3, wydawca appsup.be, platform:web, wasm-ready, Dart `>=3.0 <4.0`): czysty Dart (bez pluginu natywnego), discovery, generowanie URL z PKCE, wymiana kodu i odświeżanie z parsowaniem błędów OAuth (`invalid_grant` → wygasła sesja). Część przeglądarkowa (przekierowanie, `sessionStorage`, czyszczenie `?code` z paska adresu) jest nasza i stoi za interfejsem `BrowserEnvironment`, a protokół za `OidcProtocol` — testy działają na Dart VM z fake'ami, bez pluginów.

Odrzucone: **`oidc`** 5.x (bdaya-dev) — pełny menedżer sesji z własnym magazynem, plikiem `redirect.html` i pluginami per platforma; dla jednego klienta web to dużo zależności (dodatkowe pakiety `oidc_*`), a jego stan trudno zastąpić fake'iem w testach widgetów. `openid_client` z jego `browser.dart` (`Authenticator` w popupie/`window.location`) — sterowanie przekierowaniem i miejscem przechowywania tokenów wolimy mieć u siebie (sessionStorage, test), więc używamy tylko jego części protokołowej. Ręczna implementacja całego OAuth (bez pakietu) — więcej kodu bezpieczeństwa do utrzymania.

Obraz: `apps/admin_web/Dockerfile` (kontekst `mobile/`, bo workspace): build z oficjalnego archiwum Fluttera 3.47.1 (suma SHA-256 sprawdzana; obrazów Dockera z 3.47.1 nie ma), `flutter build web --release --no-web-resources-cdn` (CanvasKit z naszego serwera, nie z gstatic), potem `nginxinc/nginx-unprivileged:1.30.1-alpine` (bez roota, port 8080): fallback SPA na `index.html`, brak cache dla `index.html`/`config.json`/bootstrapu, cache 1 h dla assetów, nagłówki bezpieczeństwa i CSP (`connect-src` tylko API i Keycloak z env).

## Motyw / design system z Figmy

Źródło: plik Figma „Podwozka - UI”, strona „Styles” (ramka „Foundations” — kolory jasne i ciemne, typografia, odstępy, zaokrąglenia; sekcja „Komponenty”). Wdrożenie jest w `packages/core/lib/src/ui/` i obejmuje tylko wygląd:

- `theme.dart` — `podwozkaTheme(Brightness, {compact})` (Material 3): `ColorScheme` jasny/ciemny z zmiennych `color/*` (pola, których Figma nie definiuje — `surfaceContainerLowest`, `surfaceDim`, `surfaceBright`, `inversePrimary` — wyprowadzone w tej samej rodzinie), `TextTheme` z `Headline/Title/Body/Label`, motywy komponentów (przyciski Filled/Elevated/Outlined/Text, `InputDecorationTheme`, karty, chipy, AppBar, NavigationBar/Rail, SnackBar, dialog, bottom sheet). `compact: true` = przyciski „desktopowe” panelu admina.
- `tokens.dart` — stałe `Space.*` (`space/*`: 4, 8, 12, 16, 24, 32, 48), `Radii.*` (`radius/*`: 8, 12, 16, 28, 999) oraz `ThemeExtension` `PodwozkaTokens` (`context.tokens`): kolory mapy (`map/*`), `star`, `success`, style `Display/Countdown` i `Display/Price`.
- Aplikacje (`passenger`, `driver`, `admin_web`) używają `theme`/`darkTheme` (`themeMode` domyślnie systemowy); ekrany sięgają po kolory z `Theme.of(context).colorScheme` i `context.tokens`, nie po stałych.
- Font: **Atkinson Hyperlegible Next** (licencja SIL OFL 1.1, `packages/core/assets/fonts/`, plik zmiennej czcionki z `google/fonts` + `OFL.txt`). Dołączony jako asset zamiast `google_fonts`, żeby aplikacja nie pobierała fontu z sieci w czasie działania; nowych zależności pub nie ma.

Jak zaktualizować: w Figmie pobierz zmienne (`get_variable_defs` ramki „Foundations” i „Colors Dark”), przepisz wartości do `podwozkaLightScheme`/`podwozkaDarkScheme`, `_textTheme`, `tokens.dart`, popraw `test/theme_test.dart` i uruchom testy aplikacji (większa czcionka przesuwa układ — asercje na przyciskach poza ekranem wymagają `ensureVisible`/`scrollUntilVisible`).

## Testy i analiza

```bash
cd mobile
dart format --set-exit-if-changed .
flutter analyze
(cd packages/core && flutter test)
(cd apps/passenger && flutter test)
(cd apps/driver && flutter test)
(cd apps/admin_web && flutter test && flutter build web --release --no-web-resources-cdn)
```

### Co sprawdzają testy

Bez prawdziwych pluginów i sieci — mapy, lokalizacja, WebSocket, Keycloak i API są za interfejsami, w testach fake'i. Testy widgetów używają motywu aplikacji (`podwozkaTheme`) i rozmiaru telefonu, żeby łapać błędy układu.

| Pakiet | Logika (jednostkowe) | Ekrany (widgetowe) |
|---|---|---|
| `packages/core` | klient WebSocket (auth, ping/pong, backoff 1–30 s, resubskrypcje, `token_expired`, wygasła sesja), parser zdarzeń, `driver.location`, formatowanie zł/czasu/odległości/dat, błędy API po polsku, telefon E.164, dekoder polyline, sesja OIDC | `ProfileGate` + formularz profilu, mapa (znaczniki, atrybucja, tap) |
| `apps/passenger` | zamawianie (pozycja/pinezka/wyszukiwarka, wycena, nieaktualne odpowiedzi, rezerwacje 30 min–14 dni, wygasła wycena), wyszukiwarka (debounce, token sesji), etapy kursu, kontroler kursu (restart, WS → REST, reconnect, rezerwacja przejmuje ekran, anulowanie, ocena, płatność PaymentSheet), historia z paginacją | zamawianie z wyceną i wyborem metody wg `/config`, płatność kartą/BLIK (arkusz → oczekiwanie → `ride.payment`, ponowienie, `failed`, timeout), kurs po restarcie, anulowanie z powodem, szczegóły rezerwacji |
| `apps/driver` | reguły wniosku, wysyłka dokumentu przez SAS bez tokenu API, etapy kursu i nawigacja, odliczanie oferty, `LocationPublisher` (throttling, heartbeat), kontroler pracy (online, oferta → kurs → gotówka → ocena, anulowanie przez pasażera, reconnect), giełda, okresy zarobków | wniosek, oferta i panel kursu, przełącznik online z wyjaśnieniem, giełda, zarobki, wybór ekranu (wniosek / praca / zawieszony) |

## Testy: piramida

Trzy poziomy, od najtańszego i najliczniejszego do najdroższego:

| Poziom | Co to jest we Flutterze | Gdzie | Tag | Szybkość |
|---|---|---|---|---|
| **Jednostkowe** | czysta logika bez widgetów: formatery, walidacje, maszyny stanów, kontrolery na `ProviderContainer`, klient WebSocket, klient API (fake'i zamiast pluginów) | `test/` | `unit` | ułamki sekundy |
| **Integracyjne (widgetowe)** | ekran + kontroler + fake repozytorium w `testWidgets` — kilka warstw naraz, ale bez urządzenia | `test/` | `widget` | sekundy |
| **End-to-end** | cała aplikacja (router, logowanie, ekrany, WebSocket) na prawdziwym silniku Fluttera; poza aplikacją tylko fake'i (Keycloak, backend, GPS, Stripe, FCM) | `integration_test/` | — | kilkanaście sekund |

Każdy plik w `test/` ma na górze `@Tags(['unit'])` albo `@Tags(['widget'])` (tagi opisane w `dart_test.yaml` każdego pakietu), a nazwy mają postać `group('<Funkcja>: …')` → `test('<kto/co> robi … gdy …')`, więc w raporcie od razu widać funkcję biznesową.

```bash
cd mobile/packages/core            # albo apps/passenger, apps/driver, apps/admin_web
flutter test                       # wszystko (tak robi CI)
flutter test --tags unit           # tylko jednostkowe
flutter test --tags widget         # tylko ekrany
flutter test --coverage            # pokrycie → coverage/lcov.info (nie commitujemy)
```

Liczba testów (jednostkowe + widgetowe): `core` 93 + 50, `passenger` 63 + 22, `driver` 47 + 18, `admin_web` 35 + 16. Pokrycie linii (`flutter test --coverage`): `core` 85 %, `passenger` 75 %, `driver` 78 %, `admin_web` 99 %.

### End-to-end (`apps/passenger`, `apps/driver`)

Scenariusze są w `integration_test/ride_flow_test.dart` (pakiet `integration_test` z SDK Fluttera). Backend, Keycloak i Stripe są podstawione tymi samymi fake'ami co w testach widgetów (`ProviderScope(overrides: …)`), więc nie trzeba Dockera ani sieci.

- pasażer: logowanie → wybór celu → wycena → zamówienie gotówką → „Szukamy kierowcy…” → kierowca przyjmuje, jedzie, kończy kurs; drugi scenariusz: anulowanie kursu z powodem,
- kierowca: logowanie → przejście online (okno z wyjaśnieniem) → oferta → przyjęcie → „Jadę po pasażera” → „Jestem na miejscu” → start → koniec → potwierdzenie gotówki; drugi scenariusz: odrzucenie oferty.

```bash
cd mobile/apps/passenger           # albo apps/driver
flutter devices                    # np. emulator-5556 (Pixel_API_36_B)
flutter test integration_test/ride_flow_test.dart -d emulator-5556

# bez urządzenia: te same scenariusze na hoście (flutter_tester)
flutter test tool/e2e_host_test.dart
```

`flutter test integration_test/…` zawsze wymaga urządzenia (emulator, telefon). `tool/e2e_host_test.dart` to cienki plik opakowujący, który uruchamia te same scenariusze bez urządzenia — dobry do szybkiej kontroli. Zwykłe `flutter test` (CI) uruchamia wyłącznie `test/`, więc `integration_test/` i `tool/` nie wpływają na CI.
