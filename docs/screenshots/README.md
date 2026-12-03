# Test akceptacyjny etapu 2: kurs za gotówkę pasażer ↔ kierowca

**Data:** 19.11.2026 · **Urządzenia:** dwa emulatory Android 16 (API 36, Pixel, Google Play) na jednym komputerze:
`emulator-5554` z aplikacją **Pasażer** (Anna, `pasazer@podwozka.test`) i `emulator-5556` z aplikacją **Kierowca**
(Karol, `kandydat@podwozka.test`, zatwierdzony w gminie Wieliczka). Backend lokalnie (`docker compose up -d`),
kafelki map z OpenStreetMap, trasa bez klucza Google (linia przerywana).

**Wynik: zaliczony.** W bazie kurs ma `status = completed`, `payment_status = cash_collected`, cenę 6693 gr i dwie
oceny (pasażera i kierowcy). W zarobkach kierowcy: brutto 66,93 zł, prowizja 6,69 zł, na rękę 60,24 zł.

## Przebieg

| # | Kto | Krok | Zrzut |
|---|---|---|---|
| 1 | Kierowca | Przełącza na „Jesteś online” (wyjaśnienie, zgoda na lokalizację i powiadomienia). Na mapie jego pozycja | [01](01-kierowca-online.jpg) |
| 2 | Pasażer | Ekran startowy: miejsce odbioru ustawione z GPS (adres z odwrotnego geokodowania) | [02](02-pasazer-start.jpg) |
| 3 | Pasażer | Wyszukiwanie celu „Rynek Główny Kraków” | [03](03-pasazer-wybor-celu.jpg) |
| 4 | Pasażer | Wycena: 66,93 zł, 15,7 km, 24 min, cena stała. Gotówka wybrana, karta i BLIK „wkrótce” | [04](04-pasazer-wycena.jpg) |
| 5 | Pasażer | „Zamów przejazd” → „Szukamy kierowcy…” | [05](05-pasazer-szukamy-kierowcy.jpg) |
| 6 | Kierowca | Oferta z odliczaniem 20 s: odległość do odbioru, cena, trasa → „Przyjmij” | [06](06-kierowca-oferta.jpg) |
| 7 | Pasażer | „Kierowca przyjął kurs”: imię, auto, tablica, telefon | [07](07-pasazer-kierowca-przyjal.jpg) |
| 8 | Kierowca | „Jadę po pasażera” → „Jedziesz po pasażera”, przyciski „Nawiguj” i „Jestem na miejscu” | [08](08-kierowca-jedzie-po-pasazera.jpg) |
| 9 | Pasażer | Pozycja kierowcy na żywo (WebSocket) i „Kierowca będzie za ok. 1 min” | [09](09-pasazer-eta-kierowcy.jpg) |
| 10 | Kierowca | „Jestem na miejscu” → „Czekasz na pasażera” | [10](10-kierowca-na-miejscu.jpg) |
| 11 | Pasażer | „Kierowca czeka na miejscu. Wyjdź do kierowcy” | [11](11-pasazer-kierowca-czeka.jpg) |
| 12 | Kierowca | „Pasażer wsiadł — ruszamy” → „Kurs w trakcie”, nawigacja do celu | [12](12-kierowca-kurs-w-trakcie.jpg) |
| 13 | Pasażer | „Jesteś w drodze”, „Do celu ok. 5 min”, auto na mapie | [13](13-pasazer-w-drodze.jpg) |
| 14 | Kierowca | „Zakończ kurs” → „Pobierz od pasażera gotówką: 66,93 zł” | [14](14-kierowca-pobierz-gotowke.jpg) |
| 15 | Pasażer | „Dojechaliśmy! Do zapłaty: 66,93 zł” i ocena kierowcy | [15](15-pasazer-podsumowanie.jpg) |
| 16 | Pasażer | 5 gwiazdek, opcjonalny komentarz → „Wyślij ocenę” → „Dziękujemy za ocenę!” | [16](16-pasazer-ocena-kierowcy.jpg) |
| 17 | Kierowca | „Potwierdzam odbiór gotówki” → ocena pasażera → powrót do „Jesteś online” | [17](17-kierowca-ocena-pasazera.jpg) |
| 18 | Kierowca | Zarobki „Dziś”: 1 kurs, brutto, prowizja do rozliczenia z gotówki, na rękę | [18](18-kierowca-zarobki.jpg) |

Ruch kierowcy symulowany poleceniami `adb -s emulator-5556 emu geo fix <lng> <lat>` (kilka punktów Wieliczka → Kraków).

## Uwagi z testu

- **Znaleziony i poprawiony błąd (#51):** na świeżym emulatorze bez „Dokładności lokalizacji Google” strumień
  pozycji kończył się błędem, a aplikacja kierowcy dalej pokazywała „Jesteś online” bez wysyłania pozycji. Teraz
  kierowca przechodzi offline z komunikatem „Lokalizacja w telefonie jest wyłączona…”.
- **Przeterminowana rezerwacja:** rezerwacja Anny z rana (10:46), przyjęta z giełdy i niewykonana, wieczorem dalej
  była „przyjęta” i aplikacja pasażera pokazała ją jako aktywny kurs. Anulowana ręcznie przed testem. Do etapu 3:
  backend powinien sam zamykać rezerwacje po czasie (np. `no_show` / anulowanie przez system).
- Kafelki OSM czasem doładowują się z opóźnieniem (szare pola na zrzucie 04). Produkcja potrzebuje własnego dostawcy kafelków.

# Etap 3 — płatności

**Data:** 02.12.2026 · **Urządzenie:** emulator Android 16 (API 36, `Pixel_API_36`) z aplikacją **Pasażer**
(`pasazer@podwozka.test`); kierowca jako skrypt przez API (`kierowca@podwozka.test`, online, przyjmuje ofertę i
prowadzi kurs). Backend lokalnie z profilem `stripe` (klucze testowe Stripe, `stripe-cli` przekazuje webhooki).
Karta testowa `4242 4242 4242 4242`, BLIK `123456`. Arkusz płatności jest po angielsku — Stripe wybiera język wg
języka emulatora.

**Wynik: zaliczony.** Karta: `pending` → arkusz → `authorized` (kurs rusza do dyspozycji, kierowca przyjmuje) →
po zakończeniu `paid` (aplikacja pokazuje „pobrano” na żywo z WebSocket). BLIK: kod → `paid` → brak kierowców →
`refunded` w bazie. Przy wstrzymanym `stripe-cli` (webhooki wstrzymane) aplikacja po zamknięciu arkusza pokazuje
„Potwierdzamy płatność…” i dopiero webhook przesuwa kurs dalej.

| # | Ekran | Opis |
|---|---|---|
| 19 | Pasażer | Wycena i wybór metody: Gotówka / Karta / BLIK aktywne (wg `GET /config`) — [19](19-pasazer-wybor-metody.jpg) |
| 20 | Pasażer | PaymentSheet Stripe (karta), przycisk „Pay PLN66.93” — [20](20-pasazer-paymentsheet-karta.jpg) |
| 21 | Pasażer | Dane karty testowej wypełnione — [21](21-pasazer-karta-wypelniona.jpg) |
| 22 | Pasażer | „Potwierdzamy płatność…” po zamknięciu arkusza (webhook wstrzymany) — [22](22-pasazer-potwierdzamy-platnosc.jpg) |
| 23 | Pasażer | Kierowca przyjął kurs, „karta — zablokowano” — [23](23-pasazer-karta-zablokowano.jpg) |
| 24 | Pasażer | Podsumowanie: „Cena: 66,93 zł”, „karta — pobrano” — [24](24-pasazer-podsumowanie-pobrano.jpg) |
| 25 | Pasażer | PaymentSheet z BLIK: pole na kod — [25](25-pasazer-paymentsheet-blik.jpg) |
| 26 | Pasażer | BLIK: „Approve payment” (zatwierdzenie w aplikacji banku) — [26](26-pasazer-blik-zatwierdz.jpg) |

## Uwagi z testu

- **Błąd znaleziony na emulatorze i poprawiony:** po zakończeniu kursu aplikacja przestawała śledzić kurs na
  WebSocket, więc późniejsze `ride.payment` `paid` (capture karty) nie docierało — podsumowanie zostawało przy
  „zablokowano”. Teraz subskrypcja trwa do ustalenia się płatności (karta: `paid`/`cancelled`, BLIK po
  anulowaniu: `refunded`).
- Aplikacji kierowcy nie sprawdzano na emulatorze w tym teście (kierowca = skrypt); jej zmianę (notka „opłacone w
  aplikacji”, brak kroku gotówki) pokrywają testy widgetowe.


## Etap 3 — panel admina

Test na żywo 2026-12-02: lokalny stack `docker compose up -d`, panel jako obraz Dockera (`podwozka-admin:local`,
ten sam co na Azure) na `http://localhost:5173`, przeglądarka Chrome (headless, sterowana Playwrightem), okno
1440×900. Wnioski `kandydat2@` i `kandydat3@podwozka.test` (lokalni użytkownicy testowi z dokumentami PNG w Azurite).

**Wynik: zaliczony.** Logowanie `admin@podwozka.test` przez formularz Keycloaka (Authorization Code + PKCE, klient
`admin-panel`) → lista oczekujących wniosków → szczegóły z podglądem dokumentów (link SAS `view-url`, obraz w
`<img>` — Azurite nie ma reguły CORS, renderer przechodzi na element HTML) → zatwierdzenie (rola `driver` w
Keycloaku), zawieszenie z powodem, odrzucenie z powodem → filtr „Wszystkie” pokazuje nowe statusy. Kursy: 20
pozycji, kwoty w zł, metody i statusy płatności po polsku, filtr statusu „Brak kierowcy” → 2 kursy. Gminy:
aktywny cennik Wieliczki i jego wersje. Odświeżenie strony zachowuje sesję (sessionStorage); „Wyloguj” kończy
sesję w Keycloaku (kolejne logowanie znów pokazuje formularz). `pasazer@podwozka.test` → „Brak uprawnień”.

| # | Ekran | Opis |
|---|---|---|
| 27 | Panel | Ekran logowania — [27](27-admin-logowanie.jpg) |
| 28 | Panel | Wnioski kierowców, filtr „Oczekujące” — [28](28-admin-wnioski.jpg) |
| 29 | Panel | Podgląd dokumentu (prawo jazdy) z linku SAS tylko do odczytu — [29](29-admin-podglad-dokumentu.jpg) |
| 30 | Panel | Potwierdzenie „Zatwierdzić kierowcę?” — [30](30-admin-zatwierdz.jpg) |
| 31 | Panel | Kierowca zawieszony z powodem, akcja „Przywróć” — [31](31-admin-zawieszony.jpg) |
| 32 | Panel | Odrzucenie wniosku z powodem — [32](32-admin-odrzuc.jpg) |
| 33 | Panel | Wszystkie wnioski po akcjach (zawieszony, odrzucony, zatwierdzeni) — [33](33-admin-wnioski-wszystkie.jpg) |
| 34 | Panel | Kursy: kwoty w zł, metoda i status płatności po polsku — [34](34-admin-kursy.jpg) |
| 35 | Panel | Kursy z filtrem statusu „Brak kierowcy” — [35](35-admin-kursy-filtr.jpg) |
| 36 | Panel | Gminy i cenniki: aktywny cennik i wersje (tylko odczyt) — [36](36-admin-gminy-cennik.jpg) |
| 37 | Panel | Konto bez roli `admin` (`pasazer@`) — „Brak uprawnień” — [37](37-admin-brak-uprawnien.jpg) |

Nie sprawdzono na żywo: filtr dat i gminy w kursach, paginacja powyżej 20 kursów, odświeżanie tokenu po wygaśnięciu
(pokryte testami jednostkowymi), panel na stagingu (wymaga `azd provision` + `azd deploy admin`).

## Etap 3 — powiadomienia push

Test na żywo 2026-12-03: jeden emulator (Pixel, Android 16, cold boot), lokalny backend z gałęzi `regen/fcm-push`
(API i worker Celery z prawdziwym kluczem konta serwisowego Firebase w `FIREBASE_CREDENTIALS_FILE`), debug APK
obu aplikacji z `google-services.json`. Drugą stronę kursu prowadził skrypt przez API (wzorem
`scripts/demo_flow.py`): pasażer zamawia, kierowca jest online przez WebSocket, przyjmuje, dojeżdża.

**Wynik: zaliczony.** Po zalogowaniu aplikacja pyta o zgodę na powiadomienia i rejestruje token
(`PUT /me/device-tokens` → 204). Wszystkie trzy powiadomienia przyszły przez FCM przy aplikacji w tle
(worker: `push.send … succeeded: 1`). Kliknięcie otwiera właściwy ekran: kierowca — ofertę z odliczaniem,
pasażer — aktywny kurs. Na pierwszym planie powiadomienie pokazuje się jako SnackBar z akcją „Pokaż”.
Wylogowanie kierowcy wysyła `DELETE /me/device-tokens/{token}` → 204.

| # | Ekran | Opis |
|---|---|---|
| 38 | Kierowca | Zgoda na powiadomienia zaraz po zalogowaniu — [38](38-kierowca-zgoda-powiadomienia.jpg) |
| 39 | Kierowca | Push „Nowe zlecenie” (aplikacja w tle) — [39](39-kierowca-push-nowe-zlecenie.jpg) |
| 40 | Kierowca | Po kliknięciu: oferta z odliczaniem, „Przyjmij” / „Odrzuć” — [40](40-kierowca-oferta-po-kliknieciu.jpg) |
| 41 | Pasażer | Zgoda na powiadomienia zaraz po zalogowaniu — [41](41-pasazer-zgoda-powiadomienia.jpg) |
| 42 | Pasażer | Push „Kierowca w drodze” — [42](42-pasazer-push-kierowca-w-drodze.jpg) |
| 43 | Pasażer | Push „Kierowca na miejscu” (zgrupowany z poprzednim) — [43](43-pasazer-push-kierowca-na-miejscu.jpg) |
| 44 | Pasażer | Po kliknięciu: ekran aktywnego kursu „Kierowca przyjął kurs” — [44](44-pasazer-kurs-po-kliknieciu.jpg) |
| 45 | Pasażer | Aplikacja na pierwszym planie: SnackBar „Kierowca na miejscu — …” z akcją „Pokaż” — [45](45-pasazer-push-na-pierwszym-planie.jpg) |

Nie sprawdzono na żywo: iOS (brak klucza APNs i konta Apple Developer), push na stagingu (wymaga `azd provision`
z `FIREBASE_CREDENTIALS_JSON_BASE64`), APK z `release-apk.yml` w CI, przypomnienia o rezerwacji (pokryte testami),
usuwanie nieważnego tokenu po odpowiedzi FCM (pokryte testem z fake’owym SDK).

## Etap 4 — wygląd z Figmy: pasażer (po)

Zrzuty z jednego emulatora (Pixel, Android 16, cold boot), debug APK aplikacji Pasażer z gałęzi `feat/ui-passenger`,
lokalny backend (`docker compose`). Drugą stronę kursu prowadził skrypt przez API (wzorem `scripts/demo_flow.py`).
Zrzuty „przed” to pliki z etapów 2 i 3 (wygląd domyślny Material 3), numery 02–26 i 41–45.

| # | Ekran | Opis | Przed |
|---|---|---|---|
| 46a | Logowanie | Logo, tytuł, opis, przycisk w kształcie pigułki — [46](46-pasazer-logowanie.jpg), ciemny: [46](46-pasazer-ciemny-logowanie.jpg) | brak (ekran nie był wcześniej zrzucany) |
| 46b | Wyszukiwanie miejsca | Nagłówek „Dokąd?”, pole z etykietą nad ramką, wyniki jako lista — [46](46-pasazer-wyszukiwanie.jpg) | [03](03-pasazer-wybor-celu.jpg) |
| 46c | Mapa i wycena | Piny, trasa, przełącznik „Teraz / Na później”, karta ceny „Cena stała” — [46](46-pasazer-mapa-wycena.jpg) | [04](04-pasazer-wycena.jpg) |
| 46d | Wybór płatności | Gotówka / Karta / BLIK jako karty z przyciskami radio — [46](46-pasazer-wybor-platnosci.jpg) | [19](19-pasazer-wybor-metody.jpg) |
| 46e | Szukamy kierowcy | Plakietka statusu, pasek postępu, karta przejazdu, „Anuluj przejazd” — [46](46-pasazer-szukanie-kierowcy.jpg) | [05](05-pasazer-szukamy-kierowcy.jpg) |
| 46f | Kierowca przyjął | Karta kierowcy z inicjałami, oceną i tablicą — [46](46-pasazer-kierowca-przyjal.jpg) | [07](07-pasazer-kierowca-przyjal.jpg) |
| 46g | Kierowca w drodze | Pin kierowcy na mapie, ETA — [46](46-pasazer-kierowca-w-drodze.jpg) | [09](09-pasazer-eta-kierowcy.jpg) |
| 46h | Kierowca na miejscu | [46](46-pasazer-kierowca-na-miejscu.jpg) | [11](11-pasazer-kierowca-czeka.jpg) |
| 46i | W drodze | [46](46-pasazer-w-trasie.jpg) | [13](13-pasazer-w-drodze.jpg) |
| 46j | Kurs zakończony | „Do zapłaty”, ocena kierowcy — [46](46-pasazer-kurs-zakonczony.jpg) | [15](15-pasazer-podsumowanie.jpg) |
| 46k | Ocena | Gwiazdki, komentarz, „Wyślij ocenę” — [46](46-pasazer-ocena.jpg) | [16](16-pasazer-ocena-kierowcy.jpg) |
| 46l | Historia | Lista kart z plakietkami statusu — [46](46-pasazer-historia.jpg) | brak |
| 46m | Szczegóły przejazdu | [46](46-pasazer-szczegoly-przejazdu.jpg), ciemny: [46](46-pasazer-ciemny-szczegoly.jpg) | brak |
| 46n | Ciemny motyw | Ekran zamawiania — [46](46-pasazer-ciemny-mapa.jpg) | brak |

Nie sprawdzono na żywo: arkusz płatności Stripe (natywny, bez zmian), pusta historia, stany błędów (pokryte testami
widgetów), profil i formularz logowania w przeglądarce (Keycloak).
