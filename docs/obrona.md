# Pytania na obronę

Po 10 pytań, które może zadać komisja lub recenzent, dla trzech obszarów: [Mobile](#mobile), [Backend](#backend) i [DevOps](#devops). Odpowiedzi odwołują się do kodu w repozytorium (ścieżki z numerami linii; numery dotyczą stanu na 3.12.2026). Kontekst: [`README.md`](../README.md), [`docs/zarys-projektu.md`](zarys-projektu.md) (status i odstępstwa), [`docs/ws-protocol.md`](ws-protocol.md), [`docs/ai-log.md`](ai-log.md).

## Mobile

### M1. Jak działa logowanie (OIDC, PKCE) i skąd aplikacja zna rolę użytkownika?

Aplikacje (Android) używają `flutter_appauth`: otwiera się systemowa przeglądarka ze stroną Keycloaka, a aplikacja dostaje kod autoryzacji i wymienia go na tokeny (Authorization Code + PKCE, RFC 8252) — hasło nigdy nie trafia do aplikacji. Klient OIDC jest za interfejsem `OidcClient`, więc w testach podstawiamy fake. Role (`passenger`, `driver`, `admin`) odczytujemy z access tokenu, ale tylko do wyboru ekranów; autorytatywna kontrola uprawnień jest po stronie backendu. Tokeny leżą w `flutter_secure_storage` (Keystore).
Kod: [`auth_service.dart#L28-L52`](../mobile/packages/core/lib/src/auth/auth_service.dart#L28-L52) (login PKCE), [`auth_service_test.dart#L71`](../mobile/packages/core/test/auth_service_test.dart#L71) (role z tokenu), klienci `passenger-app`/`driver-app` w [`infra/keycloak/realm-podwozka.json`](../infra/keycloak/realm-podwozka.json).

### M2. Co się dzieje, gdy access token wygaśnie w trakcie pracy? Czy refresh nie wywoła wyścigu?

`AuthInterceptor` dokłada nagłówek `Authorization` do każdego żądania Dio i przy odpowiedzi 401 odświeża token jeden raz oraz ponawia żądanie. Keycloak rotuje refresh tokeny, więc dwa równoległe odświeżenia unieważniłyby się nawzajem — dlatego `AuthService` trzyma jedno wspólne `_refreshInFlight`, a równoległe wywołania czekają na ten sam wynik. Błąd sieci przy odświeżaniu nie wylogowuje użytkownika; wylogowuje dopiero odrzucenie refresh tokenu (`invalid_grant`). Ma to testy: równoległe wywołania i błąd sieci.
Kod: [`auth_service.dart#L141-L170`](../mobile/packages/core/lib/src/auth/auth_service.dart#L141-L170), [`api_dio.dart#L25-L60`](../mobile/packages/core/lib/src/api/api_dio.dart#L25-L60), testy [`auth_service_test.dart#L97`](../mobile/packages/core/test/auth_service_test.dart#L97) i [`#L123`](../mobile/packages/core/test/auth_service_test.dart#L123).

### M3. Jak działa WebSocket po stronie aplikacji i co się dzieje po utracie połączenia?

Jedno połączenie na aplikację (`podwozkaSocketProvider`): token idzie jako pierwsza wiadomość `auth` (nie w URL, bo trafiłby do logów), potem `ping` co 25 s z limitem 10 s na `pong`. Utrata połączenia uruchamia reconnect z backoffem 1, 2, 5, 10, 30 s (licznik zeruje się po udanym połączeniu), a subskrypcje kursów wracają same. WebSocket tylko *powiadamia* — po każdym ponownym połączeniu kontrolery odczytują stan z REST (REST jest źródłem prawdy), więc ewentualnie przegapione zdarzenia nic nie psują. Wygaśnięcie tokenu (`token_expired`) daje natychmiastowe połączenie z odświeżonym tokenem.
Kod: [`ws_client.dart#L54-L72`](../mobile/packages/core/lib/src/ws/ws_client.dart#L54-L72), [`ws_client.dart#L238-L255`](../mobile/packages/core/lib/src/ws/ws_client.dart#L238-L255), reload po reconnect w [`active_ride_controller.dart#L86-L92`](../mobile/apps/passenger/lib/features/ride_tracking/providers/active_ride_controller.dart#L86-L92), testy [`ws_client_test.dart#L94`](../mobile/packages/core/test/ws_client_test.dart#L94), [`#L133`](../mobile/packages/core/test/ws_client_test.dart#L133), [`#L164`](../mobile/packages/core/test/ws_client_test.dart#L164); protokół: [`docs/ws-protocol.md`](ws-protocol.md).

### M4. Dlaczego Riverpod i jak podzielono stan? Co z restartem aplikacji w trakcie kursu?

Riverpod 3 daje wstrzykiwanie zależności i łatwe podmienianie ich w testach (`ProviderScope(overrides: …)`), a logika siedzi w `Notifier`/`AsyncNotifier`, nie w widgetach — widgety są cienkie. Providery piszemy ręcznie (bez code-gen), nie używamy legacy `StateProvider`. Po restarcie `ActiveRideController` pobiera aktywne kursy z `GET /rides?active=true`, subskrybuje je na WebSocket i dalej śledzi zdarzenia, więc pasażer wraca do trwającego kursu (to samo robi kierowca przez `GET /drivers/me/current`). Wspólne rzeczy (logowanie, Dio, WebSocket, mapa, motyw) są w `packages/core`, aplikacje to ekrany i nawigacja.
Kod: [`providers.dart#L12-L40`](../mobile/packages/core/lib/src/providers.dart#L12-L40), [`active_ride_controller.dart#L80-L121`](../mobile/apps/passenger/lib/features/ride_tracking/providers/active_ride_controller.dart#L80-L121), zasady: [`mobile/AGENTS.md`](../mobile/AGENTS.md).

### M5. Jak działa nawigacja i ochrona ekranów (go_router)?

`createAuthRouter` buduje `GoRouter`, który trzyma niezalogowanego użytkownika na ekranie logowania, a zalogowanego z dala od niego. Stan sesji z Riverpoda jest mostkowany do `Listenable` (`refreshListenable`), więc `redirect` uruchamia się ponownie przy każdej zmianie sesji (logowanie, wygaśnięcie, wylogowanie). Aplikacje dodają tylko swoje trasy pod `homePath`. Ekran główny jest dodatkowo owinięty w `ProfileGate`, który wymusza uzupełnienie imienia i telefonu (E.164). To logika UX; prawdziwe uprawnienia egzekwuje API.
Kod: [`auth_router.dart#L24-L45`](../mobile/packages/core/lib/src/ui/auth_router.dart#L24-L45), test [`auth_router_test.dart`](../mobile/packages/core/test/auth_router_test.dart).

### M6. Jak testujecie aplikacje bez telefonu, serwera i pluginów?

Wszystko, co dotyka świata zewnętrznego, jest za interfejsem w `core` albo w aplikacji: `OidcClient`, `TokenStorage`, `WsTransport`, `LocationService`, repozytoria API, `PaymentSheetService`, `DocumentPicker`. Testy wstawiają fake'i przez `ProviderScope(overrides: …)` i sprawdzają logikę (stany ekranu kursu, kontrolery, reguły wniosku), a testy widgetów używają motywu aplikacji (wykryło to wcześniej błąd układu). Czas (odliczanie oferty, backoff WebSocketu) kontroluje `fake_async`. Pokrycie: ok. 117 testów w etapie 2, panel admina 47 testów z pokryciem 98,6%.
Kod: [`passenger/test/fakes.dart#L88`](../mobile/apps/passenger/test/fakes.dart#L88) (repozytorium), [`#L195`](../mobile/apps/passenger/test/fakes.dart#L195) (transport WS), [`#L230`](../mobile/apps/passenger/test/fakes.dart#L230) (PaymentSheet), [`admin_web/test/fakes.dart#L16`](../mobile/apps/admin_web/test/fakes.dart#L16), [`#L62`](../mobile/apps/admin_web/test/fakes.dart#L62).

### M7. Jak aplikacja obsługuje płatność kartą i BLIK-iem? Czy można „oszukać” aplikację, że zapłacono?

Nie — aplikacja nie ustala wyniku płatności. `PaymentSheet` (`flutter_stripe`) dostaje `client_secret` z `POST /rides`, a po jego zamknięciu aplikacja przechodzi tylko w etap „Potwierdzamy płatność…”. To, że płatność się udała, wynika wyłącznie z `payment_status` w REST / zdarzenia `ride.payment` z WebSocketu, które backend ustawia po webhooku Stripe. Zamknięcie arkusza nie jest błędem (można ponowić z tym samym `client_secret`), a po wysłaniu aplikacja dla pewności odczytuje stan z REST, bo webhook bywa szybszy niż zamknięcie arkusza.
Kod: [`active_ride_controller.dart#L137-L175`](../mobile/apps/passenger/lib/features/ride_tracking/providers/active_ride_controller.dart#L137-L175), testy [`payment_test.dart#L241`](../mobile/apps/passenger/test/payment_test.dart#L241), [`#L279`](../mobile/apps/passenger/test/payment_test.dart#L279), [`#L291`](../mobile/apps/passenger/test/payment_test.dart#L291).

### M8. Skąd bierze się klient API i co chroni przed rozjazdem z backendem?

Klient `mobile/packages/api_client` jest generowany (OpenAPI Generator, `dart-dio`) z `openapi/openapi.json`, który z kolei jest eksportowany z kodu FastAPI — jedno źródło prawdy. Aplikacje wołają API tylko przez wygenerowany `PodwozkaApi` z Dio z `AuthInterceptor`, bez ręcznych nagłówków i bez edycji wygenerowanego kodu. Job `contract` w CI generuje kontrakt i klienta od nowa i pada, jeśli wynik różni się od tego, co jest w repozytorium. Zmiana pola w backendzie bez regeneracji klienta nie przejdzie CI.
Kod: [`scripts/gen-api-client.sh`](../scripts/gen-api-client.sh), [`ci.yml#L64-L90`](../.github/workflows/ci.yml#L64-L90), zasada: [`AGENTS.md`](../AGENTS.md) („Kontrakt API”).

### M9. Jak działa lokalizacja kierowcy w tle i co z baterią oraz uprawnieniami?

Pozycja idzie przez WebSocket jako `driver.location`; `LocationPublisher` ogranicza częstość (maks. jedna pozycja na 3 s w ruchu), powtarza ostatnią co 20 s (heartbeat potrzebny, bo obecność w Redisie ma TTL) i wysyła natychmiast po reconnect. Foreground service (z powiadomieniem „Jesteś online”) startuje wyłącznie po przejściu online, z widocznej aplikacji i bez uprawnienia `ACCESS_BACKGROUND_LOCATION`; offline zatrzymuje usługę. Gdy usługa lokalizacji jest wyłączona, kierowca przechodzi offline z komunikatem (błąd znaleziony w teście akceptacyjnym i poprawiony). Zastrzeżenie: oszczędzanie baterii producentów może ubijać usługi, więc to testujemy na prawdziwym telefonie.
Kod: [`location_publisher.dart#L9-L61`](../mobile/apps/driver/lib/features/work/data/location_publisher.dart#L9-L61), zasady: [`mobile/AGENTS.md`](../mobile/AGENTS.md) („Rzeczy łatwe do zepsucia”).

### M10. Jak zrobiono panel admina i logowanie na webie?

Panel to Flutter Web w tym samym workspace, więc reużywa `packages/core` i wygenerowanego klienta (tag `admin`). Na webie nie ma AppAuth, więc `WebOidcClient` (pakiet `openid_client`, za interfejsami `OidcProtocol` i `BrowserEnvironment`) robi pełne przekierowanie do Keycloaka z PKCE: `state` i `code_verifier` zapisuje w `sessionStorage`, a po powrocie wymienia kod na tokeny. Dostęp mają tylko użytkownicy z rolą `admin` — pozostali widzą „Brak uprawnień”; autoryzację i tak egzekwuje backend. Jeden obraz nginx działa lokalnie i na Azure, bo adresy API/Keycloaka podaje `/config.json` generowany przy starcie kontenera.
Kod: [`web_oidc_client.dart#L20-L40`](../mobile/apps/admin_web/lib/auth/web_oidc_client.dart#L20-L40), [`admin_shell.dart#L85-L101`](../mobile/apps/admin_web/lib/ui/admin_shell.dart#L85-L101), uzasadnienie pakietu: [`mobile/README.md`](../mobile/README.md#panel-admina-appsadmin_web-flutter-web).

## Backend

### B1. Jak backend weryfikuje tokeny i role?

Backend nie loguje użytkowników — widzi tylko tokeny Keycloaka. `TokenVerifier` pobiera klucz po `kid` z JWKS (cache z ograniczeniem częstości odświeżania), akceptuje tylko algorytmy asymetryczne (RS256/ES256/PS256) i wymaga `exp`, `iat`, `iss`, `aud`, `sub`. Dodatkowo sprawdza, że `azp` (klient, dla którego wydano token) jest na liście dozwolonych, a role czyta z `realm_access.roles`. Endpointy używają zależności `PassengerDep` / `DriverDep` / `AdminDep`; brak tokenu lub zły token to 401, brak roli to 403. Weryfikacji tokenów nie wyłączamy nigdzie — testy podpisują tokeny własnym kluczem RSA i podstawiają jego JWKS.
Kod: [`security.py#L103-L143`](../backend/app/core/security.py#L103-L143), [`security.py#L183-L196`](../backend/app/core/security.py#L183-L196), testy [`test_auth.py#L43`](../backend/tests/test_auth.py#L43), [`#L65`](../backend/tests/test_auth.py#L65) (rotacja kluczy), [`conftest.py#L40-L60`](../backend/tests/conftest.py#L40-L60).

### B2. Czy zawieszony kierowca traci dostęp natychmiast, skoro jego token jest jeszcze ważny?

Tak. Sama rola `driver` w tokenie nie wystarcza: każdy endpoint kierowcy przechodzi przez `require_approved_driver`, który czyta `driver_profile.status` z bazy i wymaga `approved` — zawieszenie działa od razu, bez czekania na wygaśnięcie tokenu (5 min). Tak samo dyspozycja pomija kierowców, którzy nie są zatwierdzeni lub online. Zatwierdzenie z kolei nadaje rolę `driver` przez Keycloak Admin API (za interfejsem `IdentityAdmin`, w testach fake), a aplikacja odświeża token. Jest na to test: zawieszony kierowca nie może przyjąć oferty i nie dostaje nowych.
Kod: [`drivers/service.py#L268-L280`](../backend/app/modules/drivers/service.py#L268-L280), test [`test_dispatch.py#L208`](../backend/tests/test_dispatch.py#L208).

### B3. Jak zaprojektowano WebSocket (uwierzytelnienie, kanały, skalowanie)?

Po `accept` serwer czeka 10 s na pierwszą wiadomość `{type: auth, token}` (token nie w URL); inaczej zamyka połączenie kodem 1008. Każde połączenie subskrybuje Redis pub/sub: kanał użytkownika, a dla zatwierdzonego kierowcy także kanał giełdy regionu, kursy dopiero po `subscribe` — z kontrolą, że kurs należy do pasażera, przypisanego kierowcy lub admina (inaczej `forbidden`). Dzięki pub/sub każda replika API może przekazać zdarzenie klientowi podłączonemu do siebie, więc API skaluje się poziomo. Gdy token wygaśnie, serwer wysyła `token_expired` i zamyka połączenie. Pozycje kierowcy publikujemy co najwyżej co 3 s (throttle w Redisie).
Kod: [`ws.py#L238-L249`](../backend/app/modules/realtime/ws.py#L238-L249), [`ws.py#L116-L124`](../backend/app/modules/realtime/ws.py#L116-L124), [`ws.py#L151-L167`](../backend/app/modules/realtime/ws.py#L151-L167), [`ws.py#L195-L227`](../backend/app/modules/realtime/ws.py#L195-L227), testy [`test_ws.py`](../backend/tests/test_ws.py), [`test_ws_live.py`](../backend/tests/test_ws_live.py), protokół: [`docs/ws-protocol.md`](ws-protocol.md).

### B4. Jak działa dyspozycja kursów i gdzie wchodzi PostGIS, a gdzie Redis?

PostGIS odpowiada za geometrię trwałą: punkt odbioru trafia do regionu zapytaniem `ST_Contains(region.area, point)` (przy nakładaniu się wygrywa najmniejszy), granice gmin to MultiPolygon w SRID 4326. Redis (`GEOADD`/`GEOSEARCH` per region) trzyma wyłącznie ulotne pozycje kierowców online; nieświeże wpisy są usuwane przy wyszukiwaniu. `dispatch_next` blokuje kurs (`FOR UPDATE`), bierze najbliższych wolnych kierowców, pomija zatwierdzonych-ale-zajętych, offline i już pytanych, zapisuje ofertę ważną 20 s i planuje jej wygaśnięcie w Celery; po wyczerpaniu kandydatów kurs dostaje `no_driver`. Stan kursu jest zawsze w PostgreSQL, więc utrata Redisa niczego nie gubi.
Kod: [`regions/service.py#L126-L134`](../backend/app/modules/regions/service.py#L126-L134), [`presence.py#L41-L91`](../backend/app/modules/dispatch/presence.py#L41-L91), [`dispatch/service.py#L109-L174`](../backend/app/modules/dispatch/service.py#L109-L174), testy [`test_dispatch.py#L51`](../backend/tests/test_dispatch.py#L51), [`#L235`](../backend/tests/test_dispatch.py#L235), harmonogram: [`worker.py#L33-L37`](../backend/app/worker.py#L33-L37).

### B5. Co jeśli dwóch kierowców przyjmie ten sam kurs w tej samej chwili?

Wygra dokładnie jeden. `accept_offer` najpierw blokuje wiersz kursu (`SELECT … FOR UPDATE`), potem wiersz oferty — kolejność blokad jest wszędzie taka sama (kurs, potem oferta), więc nie ma zakleszczeń. Po zdobyciu blokady sprawdza, czy oferta nadal jest `pending`, czy kurs jest nadal `dispatching` i czy kierowca nie ma już aktywnego kursu; przegrany dostaje 409 z komunikatem. Dodatkowo kierowca nie dostaje dwóch ofert naraz (zamek `SET NX` w Redisie). Test symuluje najgorszy przypadek — dwie żywe oferty na ten sam kurs — i sprawdza, że przyjęcie się powiodło tylko raz.
Kod: [`dispatch/service.py#L186-L231`](../backend/app/modules/dispatch/service.py#L186-L231), zamek [`presence.py#L94-L99`](../backend/app/modules/dispatch/presence.py#L94-L99), test [`test_dispatch.py#L163`](../backend/tests/test_dispatch.py#L163).

### B6. Jak zagwarantowano poprawność statusów kursu?

Dozwolone przejścia są w jednej tabeli `ALLOWED_TRANSITIONS`, a status zmienia wyłącznie funkcja `transition` — każde przejście zapisuje wiersz audytu `ride_events` (kto, kiedy, z jakiego statusu), zapisuje znacznik czasu i kolejkuje powiadomienia. Niedozwolone przejście to `409` (`InvalidTransitionError`). Osobna tabela `PAYMENT_TRANSITIONS` pilnuje stanów płatności, więc spóźniony webhook nie cofnie nowszego stanu. Testy sprawdzają każdą parę statusów (dozwoloną i niedozwoloną) oraz zgodność tabeli ze specyfikacją.
Kod: [`rides/service.py#L47-L64`](../backend/app/modules/rides/service.py#L47-L64), [`rides/service.py#L135-L169`](../backend/app/modules/rides/service.py#L135-L169), testy [`test_ride_state_machine.py#L62`](../backend/tests/test_ride_state_machine.py#L62), [`#L75`](../backend/tests/test_ride_state_machine.py#L75).

### B7. Jak zapewniono idempotencję webhooków Stripe?

Stripe może dostarczyć to samo zdarzenie wielokrotnie i równolegle. Każde zdarzenie najpierw przechodzi weryfikację podpisu na surowym ciele żądania (z tolerancją 5 min przeciw powtórkom). Potem `INSERT … ON CONFLICT DO NOTHING` do tabeli `stripe_events` z kluczem głównym `event.id`: jeśli wiersz już jest, zdarzenie jest ignorowane (200 bez skutków). Równoległa dostawa czeka na transakcję pierwszej, a potem niczego nie wstawia; kurs jest blokowany `FOR UPDATE`, więc różne zdarzenia o tym samym kursie są szeregowane. Testy sprawdzają duplikat sekwencyjny, duplikat równoległy i dwa różne zdarzenia naraz.
Kod: [`payments/service.py#L191-L254`](../backend/app/modules/payments/service.py#L191-L254), tabela [`payments/models.py#L34-L43`](../backend/app/modules/payments/models.py#L34-L43), endpoint [`payments/router.py#L35-L55`](../backend/app/modules/payments/router.py#L35-L55), testy: podpis [`test_payments.py#L320`](../backend/tests/test_payments.py#L320), to samo zdarzenie dwa razy (kolejno i równolegle) [`#L356`](../backend/tests/test_payments.py#L356), dwa różne zdarzenia naraz [`#L377`](../backend/tests/test_payments.py#L377).

### B8. Dlaczego stan płatności ustala tylko webhook i co z capture, zwrotami i błędami Stripe?

Aplikacji nie można ufać w sprawie pieniędzy, więc `payment_status` zmienia wyłącznie webhook (funkcja `change_payment_status`, ścisła tabela przejść); gotówka zmienia się tylko po potwierdzeniu kierowcy. Karta ma `capture_method=manual` (blokada przy zamówieniu, capture po zakończeniu kursu), BLIK jest pobierany od razu, a przy anulowaniu bez winy pasażera następuje zwrot. Akcje do Stripe (capture/cancel/refund) wykonuje `reconcile` po commicie, z kluczem idempotencji `ride-{id}-{akcja}-{próba}`, a niepotwierdzone wywołania ponawia Celery beat (`payments.sweep`, też timeout 15 min dla niepotwierdzonej płatności). Uproszczenie: bez opłat za anulowanie.
Kod: [`rides/service.py#L88-L100`](../backend/app/modules/rides/service.py#L88-L100), [`rides/service.py#L178-L192`](../backend/app/modules/rides/service.py#L178-L192), [`payments/service.py#L137-L180`](../backend/app/modules/payments/service.py#L137-L180), testy [`test_payments.py#L187`](../backend/tests/test_payments.py#L187) (karta), [`#L222`](../backend/tests/test_payments.py#L222) (BLIK), [`#L433`](../backend/tests/test_payments.py#L433) (ponawianie).

### B9. Jak backend łączy transakcje bazy z powiadomieniami i zadaniami w tle (żeby nie wysłać „fałszywych” zdarzeń)?

Wzorzec outbox w pamięci sesji: kod serwisów kolejkuje wiadomości WebSocket, push i działania płatnicze (`queue_message`, `queue_push`, `queue_payment_followup`), a `commit()` wysyła je dopiero po udanym zatwierdzeniu transakcji. Awaria Redisa lub brokera nie psuje żądania (logujemy i idziemy dalej), a to, co mogło się nie wysłać, nadrabiają sweepery Celery beat: dyspozycji co 10 s, rezerwacji i płatności co 60 s. Stan, który ma przetrwać, jest zawsze w PostgreSQL (ofery, kursy, intencje płatnicze), więc restart workera niczego nie gubi.
Kod: [`rides/service.py#L130-L133`](../backend/app/modules/rides/service.py#L130-L133), [`rides/service.py#L224-L241`](../backend/app/modules/rides/service.py#L224-L241), [`worker.py#L33-L37`](../backend/app/worker.py#L33-L37), [`dispatch/service.py#L287-L328`](../backend/app/modules/dispatch/service.py#L287-L328) (sweeper), test [`test_worker.py`](../backend/tests/test_worker.py).

### B10. Jak testujecie integracje (Stripe, Blob, FCM, Keycloak) bez sieci i co z jakością kodu?

Każda integracja jest za `typing.Protocol` w swoim module (`PaymentGateway`, `DocumentStorage`, `PushSender`, `IdentityAdmin`, `TaskQueue`, `RoutingProvider`, `PlacesProvider`), a testy podstawiają fake'i, które zapamiętują wywołania (np. `FakePaymentGateway` zapisuje akcję, intent i klucz idempotencji). Nigdy nie wołamy prawdziwego Stripe czy Google w testach. Testy dotyczą reguł biznesowych i uprawnień (kto może co), nie samego „200 OK”; pieniądze to zawsze `int` w groszach, czas zawsze ze strefą. Lint (ruff), typy (mypy) i pokrycie ≥ 80% nowego kodu pilnuje CI i Quality Gate. Wyłączenia z pokrycia (`pragma: no cover`) są nieliczne i opisane komentarzem.
Kod: [`payments/gateway.py#L30-L45`](../backend/app/modules/payments/gateway.py#L30-L45), [`tests/fakes.py#L59`](../backend/tests/fakes.py#L59), [`tests/fakes.py#L12-L56`](../backend/tests/fakes.py#L12-L56), zasady: [`backend/AGENTS.md`](../backend/AGENTS.md).

## DevOps

### D1. Jak wygląda infrastruktura i dlaczego azd + Bicep?

Całą infrastrukturę opisuje Bicep (`infra/azure`), a `azd` (`azure.yaml`) spina ją z kodem: `azd up` tworzy zasoby i wdraża usługi (api, keycloak, postgres, worker, admin) jedną komendą, bez klikania w portalu. Wszystko ląduje w jednej grupie zasobów `rg-podwozka-<env>`, więc `azd down --purge` sprząta po całości i nic poza nią nie jest ruszane. Środowisko to Azure Container Apps (WorkloadProfiles/Consumption): API, worker+beat, Keycloak, Redis, Postgres i panel jako osobne Container Appy plus Job migracji, Blob Storage, ACR i Log Analytics. Alternatywa (Terraform, ręczny Docker na VM) dawała więcej pracy przy tym samym efekcie.
Kod: [`azure.yaml`](../azure.yaml), [`infra/azure/main.bicep`](../infra/azure/main.bicep), [`infra/azure/resources.bicep#L249-L260`](../infra/azure/resources.bicep#L249-L260) (środowisko ACA), opis zasobów: [`README.md`](../README.md#staging-na-azure).

### D2. Jak GitHub Actions loguje się do Azure bez haseł (OIDC)?

Tożsamość zarządzana `id-podwozka-github` ma *federated credential*, który ufa tokenom GitHuba tylko dla gałęzi `refs/heads/main` tego repozytorium; w workflow `azure/login` i `azd auth login --federated-credential-provider github` wymieniają krótkotrwały token OIDC na dostęp do Azure. W repozytorium nie ma żadnego hasła ani klucza — tylko identyfikatory (zmienne `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, …). Uprawnienia są minimalne: Contributor tylko na grupie zasobów i AcrPush na rejestrze. Pierwszy deploy padł na `AADSTS700213`, bo repo używa niezmiennego formatu `sub` (`repo:Paffk0o@<id>/podwozka@<id>:…`); poprawiliśmy subject i sparametryzowaliśmy go w Bicepie.
Kod: [`resources.bicep#L82-L106`](../infra/azure/resources.bicep#L82-L106), [`deploy.yml#L47-L57`](../.github/workflows/deploy.yml#L47-L57), uprawnienia: [`resources.bicep#L118-L136`](../infra/azure/resources.bicep#L118-L136), parametr: [`main.bicep#L23`](../infra/azure/main.bicep#L23).

### D3. Gdzie są sekrety i jak nimi zarządzacie?

W repozytorium nie ma sekretów (zakaz `.env`, kluczy, `google-services.json`). Hasła do bazy, Redisa, Keycloaka i kont demo **generuje azd** przy pierwszym `azd provision` (`@metadata({azd: {type: 'generate'}})`) i trzyma lokalnie w `.azure/` (git-ignore); na Azure trafiają jako sekrety Container Apps i są wstrzykiwane przez `secretRef`. Klucze Stripe to dane zewnętrzne, więc przekazujemy je zmiennymi środowiska azd, a sekret podpisu webhooka ma osobną wartość dla stagingu. Zmiana wartości sekretu ACA *nie tworzy nowej rewizji* — trzeba zrestartować rewizje API i workera. Sekrety CI (podpis APK, token Sonara) są w GitHub Secrets; realm stagingu zawiera tylko placeholdery `${ENV}`.
Kod: [`main.bicep#L36-L62`](../infra/azure/main.bicep#L36-L62), [`resources.bicep#L313-L324`](../infra/azure/resources.bicep#L313-L324), [`make_staging_realm.py#L1-L15`](../infra/keycloak/make_staging_realm.py#L1-L15), procedura: [`README.md`](../README.md#stripe-na-stagingu).

### D4. Jak działa Quality Gate i co blokuje merge?

Job `sonar` w CI uruchamia analizę SonarQube Cloud dla Pythona i Darta z raportami pokrycia (XML dla backendu, lcov dla pakietów i aplikacji); skaner czeka na wynik (`sonar.qualitygate.wait=true`), więc czerwona bramka kończy job błędem. Status „SonarQube Cloud (Quality Gate)” jest wymagany w rulesecie `main`, więc PR z niespełnioną bramką (m.in. pokrycie nowego kodu poniżej 80%) nie może zostać zmergowany. Z analizy wyłączamy tylko kod generowany (`api_client`, `*.g.dart`) i migracje. Przy włączeniu bramki Sonar zgłosił dwa realne problemy, które poprawiliśmy zamiast wyłączać reguły: domyślne hasło w `DATABASE_URL` i sprzątanie w `lifespan` bez `finally`.
Kod: [`sonar-project.properties#L6-L15`](../sonar-project.properties#L6-L15), [`ci.yml#L142-L175`](../.github/workflows/ci.yml#L142-L175).

### D5. Co się stanie, jeśli backend zmieni kontrakt API, a aplikacje nie zostaną zaktualizowane?

CI to wykryje. Job `contract` eksportuje `openapi.json` z kodu FastAPI, regeneruje klienta Dart i robi `git diff --exit-code` na `openapi/` i `mobile/packages/api_client`; rozjazd jest błędem z opisem, co uruchomić (`./scripts/gen-api-client.sh` albo wypchnąć gałąź `regen/**`, na której workflow `regen.yml` zrobi to za nas). Zasada projektu: zmiana kontraktu to osobny mały PR (schematy backendu, eksport, regeneracja klienta), a istniejących pól nie przemianowujemy — dodajemy nowe, stare oznaczamy `deprecated`.
Kod: [`ci.yml#L64-L90`](../.github/workflows/ci.yml#L64-L90), [`scripts/gen-api-client.sh`](../scripts/gen-api-client.sh), [`.github/workflows/regen.yml`](../.github/workflows/regen.yml), [`AGENTS.md`](../AGENTS.md).

### D6. Ile to kosztuje i jak ograniczono koszty (scale-to-zero)?

Szacunek dla stagingu to ok. 35–50 USD miesięcznie (Container Apps 25–40, ACR Basic 5, storage i logi 1–2). API i panel admina mają `minReplicas: 0`, więc nic nie kosztują, gdy nikt ich nie używa (kosztem zimnego startu rzędu kilkunastu sekund), a API skaluje się do 2 replik wg liczby równoległych żądań. Keycloak, worker, Redis i Postgres muszą działać stale (sesje w pamięci, beat nie może się dublować), więc mają dokładnie 1 replikę; gdy staging nie jest potrzebny, zmniejszamy je do zera albo robimy `azd down --purge`. Logi mają retencję 30 dni i limit 0,2 GB/dzień.
Kod: [`resources.bicep#L498-L507`](../infra/azure/resources.bicep#L498-L507) (API), [`resources.bicep#L554-L580`](../infra/azure/resources.bicep#L554-L580) (panel), [`resources.bicep#L473-L474`](../infra/azure/resources.bicep#L473-L474) (Keycloak), koszty i komendy: [`README.md`](../README.md#usuwanie-i-koszty).

### D7. Dlaczego Postgres działa jako kontener, a nie jako zarządzany Flexible Server? Czy to bezpieczne?

To świadome odstępstwo od zarysu, wymuszone ograniczeniami subskrypcji Azure for Students: `SkuNotAvailable` dla Burstable B1ms w każdym dopuszczonym regionie, a w niemieckim regionie tworzenie PG Flexible jest zablokowane. Dlatego domyślnie baza to `postgis/postgis:18-3.6` w Container Apps z danymi na udziale Azure Files (montowanym z uid/gid 999 i prawami 0700), dostępna tylko wewnątrz środowiska. Konsekwencje mówimy otwarcie: brak zarządzanych kopii i HA, jedna replika, wydajność ograniczona przez SMB, `azd down` kasuje dane — to wystarcza dla stagingu, nie dla produkcji. Przejście jest przygotowane: tryb `POSTGRES_MODE=flexible` w Bicepie oraz instrukcja `pg_dump`/`pg_restore`.
Kod: [`resources.bicep#L385-L428`](../infra/azure/resources.bicep#L385-L428), [`infra/azure/main.bicep#L16`](../infra/azure/main.bicep#L16), opis i plan przejścia: [`README.md`](../README.md#baza-danych-na-stagingu-postgis-jako-kontener-świadome-odstępstwo), status: [`docs/zarys-projektu.md`](zarys-projektu.md#0a-status-realizacji-stan-na-3122026).

### D8. Jak zarządzacie Keycloakiem (realm jako kod) i różnicą między lokalnym a stagingiem?

Realm `podwozka` jest w repozytorium (`infra/keycloak/realm-podwozka.json`: role, klienci publiczni z PKCE, poufny klient backendu, mapper audience) i importowany przy starcie. Lokalnie ma wygodne rzeczy do dewelopmentu (klient `dev-cli` z password grant, użytkownicy `Test1234!`, mailpit). Realm stagingu jest *generowany* skryptem, który wycina to wszystko i podstawia sekrety jako `${ENV}` z sekretów Container Apps; CI i workflow deployu sprawdzają (`--check`), że wygenerowany plik jest aktualny. Import działa tylko przy pierwszym starcie, więc późniejsze zmiany klientów robimy idempotentnym skryptem przez Admin API (`sync_admin_panel_client.py`, z testami). Produkcyjny Keycloak to obraz po `kc.sh build`, start `--optimized`.
Kod: [`make_staging_realm.py#L1-L15`](../infra/keycloak/make_staging_realm.py#L1-L15), [`deploy.yml#L42-L43`](../.github/workflows/deploy.yml#L42-L43), [`sync_admin_panel_client.py`](../infra/keycloak/sync_admin_panel_client.py), [`infra/keycloak/Dockerfile`](../infra/keycloak/Dockerfile).

### D9. Jak uruchamiane są migracje bazy podczas wdrożenia?

Migracje (Alembic) i idempotentny seed działają jako Azure Container Apps Job `job-migrate` z dokładnie tym obrazem, który właśnie wdrożono. Uruchamia go hook `postdeploy` usługi `worker` (skrypt `run_migrations.py` przestawia job na świeży obraz, startuje wykonanie i czeka na wynik), a błąd joba przerywa cały `azd deploy`. Dzięki temu schemat zawsze pasuje do kodu, a nieudana migracja nie zostawia po cichu nowego API na starej bazie. Kolejność w CI jest celowa: api, keycloak, worker (+ migracje), a na końcu panel admina (same pliki statyczne).
Kod: [`azure.yaml`](../azure.yaml) (hook `postdeploy`), [`infra/azure/hooks/run_migrations.py#L1-L12`](../infra/azure/hooks/run_migrations.py#L1-L12), [`deploy.yml#L77-L82`](../.github/workflows/deploy.yml#L77-L82).

### D10. Dlaczego CI nie wdraża usługi `postgres` i jak dostarczacie aplikacje mobilne?

Wdrożenie nowej rewizji kontenera bazy na chwilę nakładałoby ją na starą na tym samym wolumenie Azure Files, co grozi uszkodzeniem danych — dlatego `deploy.yml` wdraża tylko api, keycloak, worker i admin, a obraz bazy zmienia się świadomie ręcznym `azd deploy postgres` (tę lukę wskazał przegląd nadzorcy przy PR #61). Zmiany Bicepa też są stosowane ręcznie (`azd provision`). Aplikacje mobilne dostarcza workflow `release-apk.yml`: po udanym „Deploy staging” buduje podpisane APK obu aplikacji skierowane na staging i publikuje je jako pre-release na GitHub Releases (podpis z sekretów, keystore nigdy w repo). Nie ma Firebase App Distribution ani TestFlight — to odstępstwo od zarysu (brak konta Apple).
Kod: [`deploy.yml#L66-L82`](../.github/workflows/deploy.yml#L66-L82), [`azure.yaml`](../azure.yaml), [`release-apk.yml`](../.github/workflows/release-apk.yml), instrukcja: [`README.md`](../README.md#pobranie-apk-aplikacje-na-staging).
