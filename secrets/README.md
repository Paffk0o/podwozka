# secrets/ — klucze lokalne (montowane do kontenerów / kopiowane do buildów)

Wszystko w tym katalogu poza tym plikiem jest w `.gitignore` i **nigdy** nie trafia do repo.
Katalog jest montowany do workera Celery jako `/run/secrets` (tylko do odczytu).

| Plik | Do czego | Skąd |
|---|---|---|
| `firebase-service-account.json` | Push FCM z workera (opcjonalnie; bez niego pushe są tylko logowane) | Konsola Firebase → Ustawienia projektu → Konta usługi → Wygeneruj nowy klucz prywatny |
| `google-services.json` | Push FCM w aplikacjach Android (opcjonalnie; bez niego aplikacje działają bez push) | Konsola Firebase → Ustawienia projektu → Twoje aplikacje → `pl.podwozka.passenger` / `pl.podwozka.driver` → pobierz `google-services.json` (jeden plik z oboma klientami) |

Worker szuka klucza pod `/run/secrets/firebase-service-account.json` domyślnie (docker-compose.yml) —
po dodaniu pliku wystarczy `docker compose up -d worker`. Żeby wyłączyć FCM mimo pliku, ustaw w `.env`
pustą wartość `FIREBASE_CREDENTIALS_FILE=`.

Aplikacje: skopiuj `google-services.json` do `mobile/apps/passenger/android/app/` i
`mobile/apps/driver/android/app/` (tam też jest ignorowany przez git). Szczegóły: README, „Powiadomienia push (FCM)”.
