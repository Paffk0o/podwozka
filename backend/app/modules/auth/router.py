"""Public (unauthenticated) endpoints. The client IP comes from `request.client.host`;
uvicorn rewrites it from X-Forwarded-For only for proxies listed in FORWARDED_ALLOW_IPS."""

from typing import Annotated

from fastapi import APIRouter, Depends, Request, status

from app.core.config import get_settings
from app.core.db import SessionDep
from app.core.errors import Responses
from app.core.keycloak_admin import IdentityAdmin, get_identity_admin_or_503
from app.core.redis import get_redis
from app.modules.auth import service
from app.modules.auth.schemas import RegisterRequest, RegisterResponse

router = APIRouter(prefix="/api/v1/auth", tags=["auth"])

REGISTER_RESPONSES: Responses = {
    409: {"description": "Konto z tym adresem e-mail lub numerem telefonu już istnieje"},
    422: {"description": "Błędne dane lub hasło niespełniające polityki"},
    429: {"description": "Zbyt wiele prób rejestracji z jednego adresu IP"},
    503: {"description": "Rejestracja chwilowo niedostępna"},
}


@router.post(
    "/register",
    status_code=status.HTTP_201_CREATED,
    response_model=RegisterResponse,
    summary="Załóż konto (bez logowania)",
    responses=REGISTER_RESPONSES,
)
async def register(
    request: Request,
    body: RegisterRequest,
    session: SessionDep,
    identity: Annotated[IdentityAdmin, Depends(get_identity_admin_or_503)],
) -> RegisterResponse:
    client_ip = request.client.host if request.client else "unknown"
    await service.check_rate_limit(
        get_redis(), client_ip, get_settings().register_max_per_ip_per_hour
    )
    return await service.register(identity, session, body)
