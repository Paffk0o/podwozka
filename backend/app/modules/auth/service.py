"""Self-registration: rate limiting + account creation in Keycloak (no local DB profile;
the apps create it with PUT /api/v1/me after the first login)."""

from fastapi import HTTPException, status
from redis.asyncio import Redis

from app.core.keycloak_admin import (
    IdentityAdmin,
    IdentityAdminError,
    PasswordRejectedError,
    UserAlreadyExistsError,
)
from app.modules.auth.schemas import RegisterRequest, RegisterResponse

WINDOW_SECONDS = 3600


async def check_rate_limit(redis: Redis, client_ip: str, limit: int) -> None:
    """Fixed window per IP: INCR + EXPIRE on the first hit. Fails closed only on limit,
    not on Redis outages (registration stays available, Keycloak has its own protection)."""
    key = f"ratelimit:register:{client_ip}"
    try:
        count = await redis.incr(key)
        if count == 1:
            await redis.expire(key, WINDOW_SECONDS)
    except Exception:  # rate limiter must not take registration down
        return
    if count > limit:
        raise HTTPException(
            status.HTTP_429_TOO_MANY_REQUESTS, "Zbyt wiele prób rejestracji. Spróbuj później."
        )


async def register(identity: IdentityAdmin, body: RegisterRequest) -> RegisterResponse:
    try:
        user_id = await identity.create_user(
            body.email, body.password, body.first_name, body.last_name, body.phone
        )
    except UserAlreadyExistsError as exc:
        raise HTTPException(
            status.HTTP_409_CONFLICT, "Konto z tym adresem e-mail już istnieje"
        ) from exc
    except PasswordRejectedError as exc:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            "Hasło nie spełnia wymagań bezpieczeństwa. Wybierz dłuższe, mniej oczywiste hasło.",
        ) from exc
    except IdentityAdminError as exc:
        raise HTTPException(
            status.HTTP_503_SERVICE_UNAVAILABLE,
            "Rejestracja jest chwilowo niedostępna. Spróbuj później.",
        ) from exc
    return RegisterResponse(user_id=user_id)
