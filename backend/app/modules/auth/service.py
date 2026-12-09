"""Self-registration: rate limiting + account creation in Keycloak + local profile
(phone is required, so the profile is complete and the apps never show the profile form)."""

import logging

from fastapi import HTTPException, status
from redis.asyncio import Redis
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.keycloak_admin import (
    IdentityAdmin,
    IdentityAdminError,
    PasswordRejectedError,
    UserAlreadyExistsError,
)
from app.modules.auth.schemas import RegisterRequest, RegisterResponse
from app.modules.users import service as users_service

logger = logging.getLogger(__name__)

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


async def register(
    identity: IdentityAdmin, session: AsyncSession, body: RegisterRequest
) -> RegisterResponse:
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
    try:
        await users_service.create_registered_user(
            session, user_id, body.email, f"{body.first_name} {body.last_name}", body.phone
        )
    except Exception:  # account exists in Keycloak; the app's profile form is the fallback
        await session.rollback()
        logger.warning("Local profile was not created after registration (user_id=%s)", user_id)
    return RegisterResponse(user_id=user_id)
