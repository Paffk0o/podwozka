# Testy w Podwózce — ściąga na obronę

Dokument opisuje, jakie mamy testy, czym się różnią i co z nich wynika. Testy z podziałem na poziomy są w PR #101 (backend, gałąź `test/backend-piramida`) i PR #102 (Flutter, gałąź `test/flutter-piramida`); testy rejestracji i logowania w aplikacji — PR #109. Zakres: `backend/tests/`, `mobile/packages/core/test`, `mobile/apps/*/test`, `mobile/apps/*/integration_test`.

Prowadzący mówił o trzech rodzajach testów. U nas to **piramida: jednostkowe → integracyjne → end-to-end** (część 1). Osobno, poza piramidą, działają **kontrole jakości** (lint, typy, analiza, Quality Gate — część 2).

---

## 1. Piramida testów w Podwózce

```
            /\            E2E            najmniej, najwolniejsze, najbliżej użytkownika
           /  \           backend: 3 scenariusze przez wiele endpointów i ról
          /----\          Flutter: 8 scenariuszy na emulatorze (4 pasażer + 4 kierowca)
         /      \         INTEGRACYJNE   średnio, wolniejsze, sprawdzają współpracę warstw
        /--------\        backend: API + prawdziwy Postgres/Redis/WebSocket (264)
       /          \       Flutter: testy widgetów — ekran + kontroler + fałszywe repozytorium (239)
      /------------\      JEDNOSTKOWE    najwięcej, ułamki sekundy, czysta logika
     /              \     backend: 380, Flutter: 331
    /________________\
```

### Trzy poziomy — definicje (jak u nas)

| Poziom | Backend (pytest, znacznik `-m`) | Flutter (znacznik `@Tags`) |
|---|---|---|
| **Jednostkowy** (`unit`) | Czysta logika bez Postgresa, Redisa i HTTP: wycena, tabela stanów kursu, reguły płatności, schematy, geometria, adaptery z fałszywymi odpowiednikami (Stripe, FCM, Keycloak, magazyn). | Czysta logika bez widgetów: formatery, walidatory, maszyny stanów, kontrolery na `ProviderContainer`, klient WebSocket, `AuthService` (fałszywe wtyczki zamiast prawdziwych). |
| **Integracyjny** (`integration`; we Flutterze `widget`) | Żądanie przez klienta HTTP do prawdziwej aplikacji FastAPI na **prawdziwym Postgresie (PostGIS) i Redisie** (docker compose / usługi w CI) + prawdziwe połączenia WebSocket. Fałszywi są tylko zewnętrzni: Stripe, FCM, Keycloak, mapy. | Ekran + kontroler (Riverpod) + **fałszywe repozytorium** renderowane przez `testWidgets` — sprawdza współpracę warstw UI, bez urządzenia i bez sieci. |
| **End-to-end** (`e2e`; we Flutterze `integration_test`) | Pełny scenariusz biznesowy przez wiele endpointów i ról (pasażer + kierowca + admin + webhook) w jednym teście. | Cała aplikacja (`main`) uruchomiona na **emulatorze Androida**, z fałszywym backendem; test klika po prawdziwym UI i systemie. |

Znaczniki są zdefiniowane w `backend/pyproject.toml` (`markers`, `--strict-markers` — literówka w znaczniku to błąd) oraz w `dart_test.yaml` każdego pakietu (`unit`, `widget`).

### Dlaczego piramida

- Testy jednostkowe są szybkie (całe setki w kilka sekund), dokładnie wskazują winowajcę i pozwalają pokryć wszystkie przypadki brzegowe (np. wycena nocna przez północ, zaokrąglanie).
- Integracyjne wolniej (baza, Redis, WebSocket), ale łapią to, czego jednostkowe nie widzą: transakcje, blokady, wyścigi, uprawnienia na prawdziwych endpointach.
- E2E są wolne i kruche, dlatego jest ich mało — pilnują tylko, że główne ścieżki w ogóle działają „od ekranu do końca”.
- Odwrócona piramida (same E2E) byłaby wolna, niestabilna i trudna do diagnozy.

### Liczby

Backend (stan z 2026-12-10, PR #111; `pytest` liczy przypadki z `parametrize`, więc prosty grep po `def test_` daje mniej):

| Poziom | Liczba |
|---|---|
| unit | 380 |
| integration | 264 |
| e2e | 3 |
| **razem** | **647** |

Flutter (stan z 2026-12-10, PR #112; policzone uruchomieniem `flutter test --tags unit` i `--tags widget`, bo przypadków w pętlach nie widać w grepie):

| Pakiet | unit | widget | razem |
|---|---|---|---|
| `packages/core` | 143 | 111 | 254 |
| `apps/passenger` | 63 | 31 | 94 |
| `apps/driver` | 82 | 49 | 131 |
| `apps/admin_web` | 43 | 48 | 91 |
| **razem** | **331** | **239** | **570** |
| E2E (`integration_test`) | — | — | 8 (4 pasażer + 4 kierowca) |

---

## 2. Kontrole jakości (statyczne i ciągłe)

To **nie** jest piramida testów. Te narzędzia nie uruchamiają scenariuszy — analizują kod i pilnują standardu. Wszystko w `.github/workflows/ci.yml`.

| Narzędzie | Gdzie w CI (job → krok) | Co wykrywa |
|---|---|---|
| **ruff check** | `backend` → „Ruff” | błędy i złe praktyki w Pythonie (nieużywane importy, możliwe bugi, kolejność importów) |
| **ruff format --check** | `backend` → „Ruff” | niespójne formatowanie (CI odrzuca, nie poprawia) |
| **mypy** (`mypy app`) | `backend` → „Mypy” | niezgodności typów — np. `None` tam, gdzie oczekiwano wartości |
| **alembic upgrade head + alembic check** | `backend` → „Migracje zgodne z modelami” | model SQLAlchemy zmieniony bez migracji |
| **dart format --set-exit-if-changed** | `mobile` → „Format” | niesformatowany kod Darta |
| **flutter analyze** | `mobile` → „Analiza” | błędy statyczne i ostrzeżenia Darta/Fluttera |
| **Kontrola kontraktu API** | `contract` → „Wygeneruj kontrakt i klienta” + „Brak rozjazdu z commitem” | regeneruje `openapi/openapi.json` i `mobile/packages/api_client` z kodu backendu i porównuje z commitem — rozjazd backend ↔ klient Dart = czerwone CI |
| **Pokrycie kodu** | `backend` → „Testy” (`pytest --cov`), `mobile` → „Testy z pokryciem” (`flutter test --coverage`) | które linie/gałęzie nie są dotknięte żadnym testem |
| **SonarQube Cloud (Quality Gate)** | `sonar` | błędy, „code smells”, podatności, duplikaty, spadek pokrycia na nowym kodzie; bez `SONAR_TOKEN` job się wywala (poza PR z forka i Dependabotem) |
| **Bicep build, testy skryptów Keycloaka** | `infra` | błędy w infrastrukturze jako kodzie |

Pokrycie (backend, core, pasażer i kierowca: 2026-12-10, PR #109; admin: PR #102):

| Obszar | Pokrycie |
|---|---|
| backend | 97% (linie + gałęzie; `branch = true` w `pyproject.toml`) |
| Flutter `core` | 89,2% |
| Flutter pasażer | ok. 75% |
| Flutter kierowca | ok. 78% |
| Flutter admin | 98,6% |

---

## 3. Co jest co — mapa testów wg funkcji biznesowej

Skróty: **U** — jednostkowy, **I** — integracyjny (backend: API+baza; Flutter: widget), **E** — E2E. Wszystkie pliki backendu w `backend/tests/`, Flutter w `mobile/...`.

### 3.1 Zamawianie i wycena

| Plik | Poz. | Co sprawdza | Czego dowodzi |
|---|---|---|---|
| `test_pricing_calculator.py` | U | wzór ceny: bazowa + dystans + czas, mnożnik nocny, minimum, zaokrąglanie | cena liczona deterministycznie wg cennika; `test_night_multiplier_applies_inside_window_wrapping_midnight`, `test_minimum_fare_wins_for_short_rides` |
| `test_pricing_edge_cases.py` | U | przypadki brzegowe wyceny | brak błędów na granicach |
| `test_pricing_quotes_api.py`, `test_pricing_tariffs_admin.py` | I | wycena przez API i zarządzanie cennikiem przez admina | wycena powstaje z aktualnego taryfikatora regionu |
| `test_places_providers.py`, `test_places_api.py` | U / I | wyszukiwanie miejsc, wybór dostawcy tras zależnie od klucza | `test_google_routes_falls_back_on_error` — awaria Google nie psuje wyceny |
| `test_ordering_rides.py` | I | zamówienie „teraz” i rezerwacja, anulowanie, ocena, lista z filtrami | `test_two_parallel_orders_now_create_one_ride`, `test_cannot_cancel_ride_in_progress`, `test_rating_only_once_and_only_after_completion` |
| `test_rides_state_machine.py` | U | tabela przejść stanów kursu | `test_transition_table_matches_the_specification` — niedozwolone przejścia niemożliwe |
| `test_reservations_time_format.py`, `test_schemas_validation.py` | U | formaty czasu i walidacja schematów | złe dane odrzucane przed bazą |
| Flutter: `apps/passenger/test/ordering_test.dart` | U | reguły zamówienia: min. 30 min / maks. 14 dni naprzód, pozycja jako odbiór | `card: up to 4 days is fine, beyond is refused` |
| Flutter: `apps/passenger/test/screens_test.dart` | I | ekran zamawiania z wyceną, zgoda na lokalizację, anulowanie z powodem | `cancelling asks for a reason first` |
| Flutter: `apps/passenger/test/ride_tracking_test.dart` | U | statusy kursu → stan ekranu pasażera | `after a reconnect the state is reloaded from REST (missed events)` |
| Flutter: `apps/passenger/integration_test/ride_flow_test.dart` | E | logowanie, zamówienie gotówką, śledzenie do końca; anulowanie przed kierowcą | cała ścieżka pasażera działa na emulatorze |

### 3.2 Płatności i Stripe

| Plik | Poz. | Co sprawdza | Czego dowodzi |
|---|---|---|---|
| `test_payments_flow.py` (30 testów) | I | karta: autoryzacja → dyspozytornia → przechwycenie → `paid`; BLIK; webhook; zwroty; timeouty | `test_signature_is_required_and_verified`, `test_same_event_twice_is_a_no_op`, `test_blik_driver_cancellation_refunds` |
| `test_payments_rules.py` | U | tabela przejść statusu płatności, granica okna blokady karty | `test_card_horizon_boundary_is_exactly_the_hold_window` |
| `test_payments_stripe_gateway.py` | U | adapter Stripe na fałszywym SDK | `test_stripe_errors_become_gateway_errors` |
| `test_earnings_rules.py` | U | kiedy kierowca „zarabia” (metoda + status płatności) | kartą — dopiero po `paid` |
| `test_ordering_rides.py` | I | konfiguracja płatności online | `test_online_payments_need_stripe_configuration` |
| `e2e/test_ride_lifecycle.py` | E | `test_card_ride_payment_is_decided_by_the_signed_webhook_only` | stan płatności ustala wyłącznie podpisany webhook |
| Flutter: `apps/passenger/test/payment_test.dart` (23) | U | metody płatności z `/config`, błędy Stripe, kiedy kurs czeka na płatność | `an unreadable /config means cash only` |
| Flutter: `apps/passenger/test/payment_screen_test.dart` | I | arkusz płatności, ponowienie, anulowanie | `payment failed on the server: message and retry` |
| Flutter: `apps/passenger/test/ride_state_races_test.dart` | U | PaymentSheet zawsze wychodzi ze stanu `presenting` | `a non-Stripe error leaves `presenting` and the payment can be retried` |

### 3.3 Dyspozytornia i oferty

| Plik | Poz. | Co sprawdza | Czego dowodzi |
|---|---|---|---|
| `test_dispatch_offers.py` | I | oferta do najbliższego wolnego kierowcy, odmowa/wygaśnięcie → następny, anulowanie wycofuje ofertę | `test_only_one_of_two_racing_drivers_wins`, `test_expired_offer_goes_to_next_driver`, `test_sweeper_recovers_lost_expiries_and_stuck_rides` |
| `test_worker_tasks.py`, `test_worker_schedule.py` | I / U | zadania Celery i harmonogram | okresowe zadania faktycznie się uruchamiają |
| Flutter: `apps/driver/test/work_test.dart` (21) | U | etapy pracy kierowcy: oferta, dojazd, kurs, gotówka, ocena | `shows one button per stage, in the backend order` |
| Flutter: `apps/driver/test/work_screen_test.dart` | I | ekran oferty z odliczaniem, akceptacja/odrzucenie | `offer: countdown, route, price, accept / decline` |
| Flutter: `apps/driver/integration_test/ride_flow_test.dart` | E | kierowca online, przyjmuje ofertę, jedzie kurs gotówką; odrzuca ofertę | cała ścieżka kierowcy na emulatorze |

### 3.4 Giełda rezerwacji

| Plik | Poz. | Co sprawdza | Czego dowodzi |
|---|---|---|---|
| `test_reservations_board.py` | I | tablica rezerwacji regionu, przejęcie, oddanie, przypomnienie T-60 i dyspozycja T-30 | `test_only_one_of_two_racing_drivers_gets_the_reservation`, `test_one_driver_cannot_take_two_overlapping_reservations_in_parallel` |
| `e2e/test_ride_lifecycle.py` | E | `test_reservation_is_claimed_from_the_board_and_dispatched_by_the_driver_flow` | cała ścieżka rezerwacji: zamówienie → giełda → kurs |
| Flutter: `apps/driver/test/records_test.dart` | U | giełda i „Twoje rezerwacje” | `reloads when another driver changes the board (board.updated)` |

### 3.5 Kurs w trakcie i zarobki

| Plik | Poz. | Co sprawdza | Czego dowodzi |
|---|---|---|---|
| `test_rides_in_progress.py` | I | pełny kurs gotówką, prowizja wg taryfy kursu, oddanie rezerwacji, oceny obustronne | `test_cash_ride_full_lifecycle_records_driver_earnings`, `test_actions_must_follow_the_state_machine`, `test_other_drivers_cannot_touch_the_ride` |
| `e2e/test_ride_lifecycle.py` | E | `test_cash_ride_from_quote_to_driver_earnings_and_ratings` | wycena → zamówienie → oferta → kurs → zarobek → oceny w jednym teście |
| Flutter: `apps/driver/test/records_test.dart` | U | zakresy dat i liczba mnoga „kurs/kursy/kursów” w zarobkach | polskie formy i dni włącznie |
| Flutter: `apps/driver/test/history_test.dart` | I | historia kursów kierowcy | lista i stany pusty/błąd |

### 3.6 Prywatność (telefon pasażera)

| Plik | Poz. | Co sprawdza | Czego dowodzi |
|---|---|---|---|
| `test_privacy_passenger_phone_rule.py` | U | `test_passenger_phone_visibility_per_ride_status_and_view` — widoczność telefonu per status i widok | reguła jest jedna i zadana tabelą |
| `test_privacy_passenger_phone.py` | I | oferta i giełda ukrywają telefon; ujawnia go dopiero przypisanie | `test_offer_hides_the_phone_until_the_driver_accepts`, `test_other_drivers_never_get_the_phone`, `test_cancelled_ride_hides_the_phone` |

Wniosek: telefon pasażera widzi tylko przypisany kierowca (RODO, PR #92) — także przez giełdę i WebSocket.

### 3.7 Kierowcy: onboarding, dokumenty, zawieszenie

| Plik | Poz. | Co sprawdza | Czego dowodzi |
|---|---|---|---|
| `test_drivers_onboarding.py` | I | wniosek, 4 dokumenty, link SAS, decyzja admina, rola w Keycloaku | `test_full_application_flow`, `test_documents_are_locked_once_the_application_is_sent`, `test_keycloak_failure_keeps_application_pending` |
| `test_integrations_storage_keycloak.py` | U | adaptery magazynu i Keycloaka | błędy zewnętrzne dają kontrolowane odpowiedzi |
| `test_drivers_suspension.py` | I | zawieszenie zwalnia zlecenia kierowcy | `test_claimed_reservation_returns_to_the_board`, `test_ride_in_progress_blocks_the_suspension` |
| Flutter: `apps/driver/test/onboarding_test.dart` | U | wniosek: pojazd, 4 dokumenty, tablice | `submit only with all four documents and an editable application` |
| Flutter: `apps/admin_web/test/drivers_test.dart` | I | admin zatwierdza/odrzuca/zawiesza | `reject requires a reason of at least 3 characters` |

### 3.8 Realtime (WebSocket)

| Plik | Poz. | Co sprawdza | Czego dowodzi |
|---|---|---|---|
| `test_realtime_ws_handshake.py` | I | uwierzytelnienie WS: ping, brak i zły token | `test_ws_rejects_invalid_token` |
| `test_realtime_ws_live.py` | I | pasażer widzi ruch kierowcy; nie można subskrybować cudzego kursu | `test_cannot_subscribe_to_someone_elses_ride`, `test_expired_token_closes_the_connection` |
| `test_events_pubsub.py`, `test_events_publish_failure.py` | I / U | Redis pub/sub; awaria Redisa nie wywraca żądania | zdarzenia niezawodnie lub kontrolowanie nie dochodzą |
| Flutter: `packages/core/test/ws_client_test.dart` (16) | U | klient WS: auth jako pierwsza wiadomość, ponowne subskrypcje, backoff | `reconnects with backoff 1, 2, 5, 10, 30, 30 s while the server is down` |

### 3.9 Auth i tokeny

| Plik | Poz. | Co sprawdza | Czego dowodzi |
|---|---|---|---|
| `test_auth_access_control.py` | I | brak/zły token → 401, role pasażer/kierowca/admin | `test_passenger_cannot_use_admin_endpoints` |
| `test_auth_jwks_cache.py` | U | cache kluczy JWKS | weryfikacja tokenów nie odpytuje Keycloaka za każdym razem |
| Flutter: `packages/core/test/auth_service_test.dart` | U | logowanie, odświeżanie, wylogowanie | `parallel callers share a single refresh request`, `network error during refresh does NOT log the user out` |
| Flutter: `packages/core/test/api_interceptor_test.dart` | U | nagłówek Bearer, jednokrotne ponowienie po 401 | `a second 401 is returned to the caller instead of looping` |
| Flutter: `apps/admin_web/test/auth_test.dart` (26) | U | OIDC z PKCE S256 w panelu admina | `authorization URL uses PKCE S256, state and Polish login page` |

**Rejestracja i logowanie hasłem w aplikacji (#105–#107, testy #109)**

| Plik | Poz. | Co sprawdza | Czego dowodzi |
|---|---|---|---|
| `test_auth_register_rules.py`, `test_auth_register_keycloak_errors.py` | U | walidacja danych, tłumaczenie błędów Keycloaka (sieć, timeout, zła odpowiedź) | awaria Keycloaka to zawsze kontrolowany błąd, bez hasła i adresu hosta w treści |
| `test_auth_register_api.py`, `test_auth_register_hardening.py` | I | duplikat e-maila i telefonu → 409, złe dane → 422, awaria Keycloaka → 503 bez wiersza w bazie, limit prób | `test_register_422_never_echoes_password_or_input` |
| `test_keycloak_realm_default_roles.py` | U | domyślne role realmu | nowe konto jest tylko pasażerem; rolę `driver` nadaje wyłącznie admin po zatwierdzeniu wniosku |
| `test_demo_flow_register_smoke.py` | U | smoke test ze skryptu `demo_flow.py` | nie wypisuje haseł i nigdy nie usuwa cudzego konta |
| Flutter: `packages/core/test/register_screen*_test.dart`, `credentials_login_screen*_test.dart` | W | komunikaty błędów, blokada przycisku podczas wysyłania, ponowienie | podwójne kliknięcie nie wysyła dwóch żądań |
| Flutter: `packages/core/test/auth_navigation_flow_test.dart`, `auth_controller_test.dart` | W / U | prawdziwy router i sesja: przejście po sukcesie, powrót po wylogowaniu | nieudane logowanie nie wpuszcza do aplikacji |
| Flutter: `apps/{passenger,driver}/integration_test/registration_flow_test.dart` | E | rejestracja → ekran główny → wylogowanie → logowanie tym samym hasłem | pasażer trafia na mapę, świeży kierowca na wniosek |

### 3.10 Admin

| Plik | Poz. | Co sprawdza | Czego dowodzi |
|---|---|---|---|
| `test_regions_admin.py`, `test_regions_geojson_shape.py` | I / U | regiony i ich geometria | poprawny GeoJSON, uprawnienia admina |
| `test_admin_rides_listing.py` | I | lista kursów w panelu | filtry i paginacja |
| Flutter: `apps/admin_web/test/rides_regions_test.dart` | I | tabela kursów, regiony, cennik | `rides table: amounts in zł, Polish statuses, filters and paging` |

### 3.11 Push

| Plik | Poz. | Co sprawdza | Czego dowodzi |
|---|---|---|---|
| `test_push_notifications.py` | I | rejestracja tokenów urządzeń, push o zdarzeniach kursu i rezerwacji | `test_delivery_sends_to_all_devices_and_forgets_dead_tokens`, `test_broker_outage_does_not_fail_the_request` |
| `test_push_senders.py` | U | wysyłka FCM na fałszywym SDK | błędy FCM obsłużone |
| Flutter: `packages/core/test/push_service_test.dart` (15) | U | `PushService`: zgoda, rejestracja, odświeżanie tokena | `API errors never break login or logout` |
| Flutter: `apps/passenger` i `apps/driver` — `test/push_navigation_test.dart`, `push_test.dart` | U / I | kliknięcie powiadomienia otwiera właściwy ekran | nawigacja z push |

### 3.12 Wydajność (N+1)

| Plik | Poz. | Co sprawdza | Czego dowodzi |
|---|---|---|---|
| `test_performance_query_counts.py` | I | liczba zapytań SQL nie rośnie z liczbą elementów listy | `test_ride_lists_do_not_query_per_ride`, `test_board_and_admin_drivers_do_not_query_per_row` |

---

## 4. Testy, które coś wykazały

Najlepsze historie na obronę. Schemat: problem → test → wniosek.

1. **Wyścigi (PR #100).**
   - Problem: dwa równoległe żądania mogły zepsuć stan — dwa zamówienia „teraz” naraz, dwóch kierowców na jedną rezerwację, podwójna ocena.
   - Testy: `test_two_parallel_orders_now_create_one_ride` (wynik zawsze `[201, 409]`, „Masz już aktywny kurs”), `test_only_one_of_two_racing_drivers_gets_the_reservation`, `test_one_driver_cannot_take_two_overlapping_reservations_in_parallel`, `test_parallel_ratings_of_one_ride_give_409_not_500`. (Osobno, z Etapu 3 / PR #63: `test_concurrent_distinct_events_are_serialised` — równoległe webhooki Stripe przetwarzane po kolei; nie jest częścią tezy „padał na starym kodzie”.)
   - Wniosek: na starym kodzie te testy padały (podwójny kurs, 500 zamiast 409); po poprawce (blokady) przechodzą. To dowód wiarygodności — test, który padł przed poprawką, naprawdę wykrywa błąd.
2. **N+1 (PR #100).**
   - Problem: listy kursów, giełda i lista kierowców robiły osobne zapytanie dla każdego wiersza.
   - Test: `test_performance_query_counts.py` zlicza zapytania SQL dla 1 i 3 (admin: 2 i 6) elementów i wymaga, by liczba była **taka sama** (`assert many == one`).
   - Wniosek: po poprawce zapytań jest stała liczba (przykład: 8 → 4), niezależnie od rozmiaru listy.
3. **E2E na emulatorze wykryło błąd, którego testy na komputerze nie widziały (PR #102).**
   - Problem: przy otwartej klawiaturze panel zamówienia wychodził o 124 px poza ekran.
   - Test: E2E na emulatorze zobaczył przepełnienie; na komputerze (duży ekran, brak klawiatury) wszystko przechodziło.
   - Poprawka: widget `MapWithSheet` w `packages/core/lib/src/ui/components/form_components.dart` (limit wysokości panelu liczony od dostępnego miejsca, nie od całego ekranu) + 12 testów regresji, m.in. `apps/passenger/test/phone_layout_test.dart` (telefony × klawiatura 0/300 dp).
   - Wniosek: testy na maszynie deweloperskiej nie zastępują urządzenia; po to jest poziom E2E.
4. **Webhook Stripe (rdzeń zasady z AGENTS.md: „stan płatności ustala wyłącznie webhook”).**
   - Testy: `test_signature_is_required_and_verified` (sfałszowany webhook odrzucony), `test_card_ride_payment_is_decided_by_the_signed_webhook_only` (E2E), `test_same_event_twice_is_a_no_op` (idempotencja).
   - Wniosek: aplikacja nie może „ogłosić”, że zapłacono — tylko podpisane zdarzenie Stripe zmienia stan.
5. **Granica 4 dni dla karty.**
   - Problem: blokada karty (Visa online) wygasa po ok. 4 dniach 18 h, więc rezerwacja karty dalej niż 4 dni naprzód nie zdążyłaby się rozliczyć.
   - Testy: backend `test_card_order_rejected_more_than_4_days_ahead`, `test_card_order_accepted_within_the_4_day_hold_window`, `test_card_horizon_boundary_is_exactly_the_hold_window`; Flutter `card: up to 4 days is fine, beyond is refused`.
   - Wniosek: ta sama reguła jest sprawdzana po obu stronach i na samej granicy.
6. **Wyścigi po stronie aplikacji (PR #87).** `ride_state_races_test.dart` i `work_state_races_test.dart`: `an older answer does not overwrite a newer one`, `the next account does not see the previous one` — spóźniona odpowiedź REST nie nadpisuje nowszego stanu, a nowe konto nie widzi stanu poprzedniego.
7. **Hasło w odpowiedzi błędu (PR #109).**
   - Problem: przy błędnych danych rejestracji API odsyłało w odpowiedzi 422 to, co dostało — także hasło (domyślne zachowanie FastAPI).
   - Test: `test_register_422_never_echoes_password_or_input` — na starym kodzie pada.
   - Poprawka: własna obsługa błędów walidacji w `backend/app/main.py` zwraca tylko `loc`, `msg` i `type`.
   - Wniosek: zwykły test „zwraca 422” tego nie widział; trzeba sprawdzać też, **czego** w odpowiedzi nie ma.

---

## 5. Jak uruchomić

Backend (z katalogu `backend/`; potrzebne Postgres i Redis — `docker compose up -d db redis` z katalogu głównego):

```
uv run python -m pytest -m unit            # szybkie, bez bazy
uv run python -m pytest -m integration     # API + prawdziwy Postgres/Redis/WebSocket
uv run python -m pytest -m e2e             # 3 pełne scenariusze
uv run python -m pytest                    # wszystko
uv run python -m pytest --cov --cov-report=term-missing   # z pokryciem
uv run ruff check . ; uv run ruff format --check . ; uv run mypy app
```

Flutter (z katalogu pakietu, np. `mobile/apps/passenger`):

```
flutter test --tags unit
flutter test --tags widget
flutter test --coverage
flutter test integration_test/ride_flow_test.dart -d emulator-5554   # E2E na emulatorze
flutter test integration_test/registration_flow_test.dart -d emulator-5554   # E2E rejestracji
flutter test tool/e2e_host_test.dart       # te same E2E bez emulatora, na komputerze
flutter test tool/e2e_registration_host_test.dart   # E2E rejestracji bez emulatora
cd mobile && flutter analyze && dart format --set-exit-if-changed .
```

Pliki `tool/e2e_*.dart` są poza `test/`, więc zwykłe `flutter test` ich nie uruchamia.

Smoke test rejestracji na stagingu (z katalogu głównego; prawdziwe API i Keycloak):

```
uv run --project backend python scripts/demo_flow.py --register-smoke --api <API_URL> --keycloak <KEYCLOAK_URL>
```

Zakłada losowe konto, loguje się hasłem w obu aplikacjach i sprawdza `/me`. Z ustawionym `DEMO_KEYCLOAK_BACKEND_SECRET` usuwa po sobie konto z Keycloaka (tylko to, które samo założyło); wiersz w tabeli `users` zostaje, bo API nie ma jeszcze usuwania kont.

W CI (`.github/workflows/ci.yml`):

- job `backend`: usługi Postgres (PostGIS 18) i Redis, potem Ruff, Mypy, migracje, `uv run pytest --cov` (czyli unit + integration + e2e razem),
- job `mobile`: Format, Analiza, `flutter test --coverage` dla `core`, pasażera, kierowcy i admina; build panelu Web,
- job `contract`: kontrola OpenAPI ↔ klient Dart,
- job `sonar`: Quality Gate z pokryciem backendu i mobile.
- E2E Flutter na emulatorze **nie** działa w CI (tylko lokalnie); w CI idą unit + widget.

---

## 6. Ściąga na pytania prowadzącego

**Czym różni się test integracyjny od E2E u was?**
Integracyjny testuje współpracę warstw na prawdziwej bazie, ale zwykle jedną funkcję (np. przejęcie rezerwacji). E2E przechodzi cały scenariusz biznesowy przez wiele endpointów i ról (pasażer → kierowca → webhook → zarobek → oceny). We Flutterze: integracyjny = ekran + kontroler + fałszywe repozytorium (`testWidgets`), E2E = cała aplikacja na emulatorze.

**Dlaczego Stripe jest fałszywy w testach?**
Testy mają być powtarzalne, szybkie i bez prawdziwych pieniędzy. Fałszywa jest tylko granica z Stripe (adapter `test_payments_stripe_gateway.py` na atrapie SDK); cała logika wokół — webhook, podpis, idempotencja, stany płatności — jest prawdziwa i testowana. Płatności Stripe sprawdzaliśmy też ręcznie na stagingu (etap 3).

**Skąd wiecie, że test wyścigu jest wiarygodny?**
Padał na starym kodzie (przed PR #100) i przechodzi po poprawce. Test, który nigdy nie padł, niczego nie dowodzi. Dodatkowo sprawdza deterministyczny wynik (`[201, 409]`), a nie „czasem działa”.

**Co daje pokrycie 97% i czego nie mówi?**
Mówi, że prawie każda linia i gałąź została wykonana przez jakiś test. Nie mówi, że asercje są trafne ani że nie ma wyścigów. Dlatego obok pokrycia mamy testy na konkretne ryzyka (wyścigi, N+1, webhook) i nie piszemy testów „pod pokrycie”.

**Dlaczego tyle testów jednostkowych, a tak mało E2E?**
Piramida: jednostkowe są tanie i precyzyjne, E2E wolne i kruche. Główne ścieżki pilnują 3 E2E w backendzie i 8 na emulatorze, a szczegóły — setki szybkich testów.

**Czy testy poza testami to też „testowanie”?**
Tak, ale innego rodzaju: ruff, mypy, `flutter analyze`, Quality Gate to analiza statyczna — wykrywają błędy bez uruchamiania scenariuszy. Razem z testami dynamicznymi dają pełny obraz (część 2).

**Co się stanie, gdy backend zmieni kontrakt, a aplikacja o tym nie wie?**
Job `contract` w CI regeneruje `openapi.json` i klienta Darta i porównuje z commitem; rozjazd = czerwone CI, PR nie przejdzie.

**Czego nie testujecie?**
Prawdziwego Stripe, FCM i Keycloaka w testach automatycznych (są fałszywe); E2E na emulatorze nie biegną w CI; pokrycie aplikacji pasażera i kierowcy to ok. 75–78%. Płatności i push sprawdziliśmy ręcznie na stagingu, a rejestrację z prawdziwym Keycloakiem sprawdza tam smoke test (uruchamiany ręcznie).
