from collections.abc import Collection

from fastapi import HTTPException, status
from sqlalchemy import delete, func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.security import Principal
from app.modules.users.models import DeviceToken, User
from app.modules.users.schemas import DeviceTokenIn, Me, MeUpsert

PHONE_TAKEN_MESSAGE = "Konto z tym numerem telefonu już istnieje"
PHONE_INDEX = "uq_users_phone_active"


class PhoneTakenError(Exception):
    """Another active account already uses this phone number."""


def is_phone_conflict(exc: IntegrityError) -> bool:
    return PHONE_INDEX in str(exc.orig)


async def phone_taken(
    session: AsyncSession, phone: str, *, except_user_id: str | None = None
) -> bool:
    """True if another active account (not `except_user_id`) uses this phone."""
    query = select(User.id).where(User.phone == phone, User.deleted_at.is_(None)).limit(1)
    if except_user_id is not None:
        query = query.where(User.id != except_user_id)
    return (await session.execute(query)).first() is not None


async def get_user(session: AsyncSession, user_id: str) -> User | None:
    user = await session.get(User, user_id)
    if user is None or user.deleted_at is not None:
        return None
    return user


async def users_by_id(session: AsyncSession, user_ids: Collection[str]) -> dict[str, User]:
    """Many profiles in one query (list serialisation); missing ids are left out."""
    if not user_ids:
        return {}
    rows = await session.execute(select(User).where(User.id.in_(set(user_ids))))
    return {user.id: user for user in rows.scalars()}


async def upsert_me(session: AsyncSession, principal: Principal, data: MeUpsert) -> User:
    """Create the local profile on first login, or update it. Email always comes from the token."""
    user = await session.get(User, principal.sub)
    if data.phone is not None and await phone_taken(
        session, data.phone, except_user_id=principal.sub
    ):
        raise HTTPException(status.HTTP_409_CONFLICT, PHONE_TAKEN_MESSAGE)
    if user is None:
        user = User(id=principal.sub, phone_verified=False)
        session.add(user)
    user.email = principal.email
    if data.full_name is not None:
        user.full_name = data.full_name
    elif user.full_name is None:
        user.full_name = principal.name
    if data.phone is not None and data.phone != user.phone:
        user.phone = data.phone
        user.phone_verified = False
    user.deleted_at = None
    try:
        await session.commit()
    except IntegrityError as exc:
        await session.rollback()
        if is_phone_conflict(exc):
            raise HTTPException(status.HTTP_409_CONFLICT, PHONE_TAKEN_MESSAGE) from exc
        raise
    await session.refresh(user)
    return user


async def ensure_user(session: AsyncSession, principal: Principal) -> User:
    """The local profile, created from the token if the app never called PUT /me.
    Safe for parallel first requests of the same user (ON CONFLICT DO NOTHING)."""
    user = await session.get(User, principal.sub)
    if user is None:
        await session.execute(
            insert(User)
            .values(
                id=principal.sub,
                email=principal.email,
                full_name=principal.name,
                phone_verified=False,
            )
            .on_conflict_do_nothing(index_elements=[User.id])
        )
        user = (await session.execute(select(User).where(User.id == principal.sub))).scalar_one()
    return user


async def create_registered_user(
    session: AsyncSession,
    user_id: str,
    email: str,
    full_name: str,
    phone: str,
    signup_app: str | None = None,
) -> None:
    """Complete local profile right after self-registration (id = Keycloak user id).
    ON CONFLICT (id) DO NOTHING keeps it safe if the profile already exists; a phone
    conflict is not swallowed and raises PhoneTakenError (rolled back)."""
    try:
        await session.execute(
            insert(User)
            .values(
                id=user_id,
                email=email,
                full_name=full_name,
                phone=phone,
                phone_verified=False,
                signup_app=signup_app,
            )
            .on_conflict_do_nothing(index_elements=[User.id])
        )
        await session.commit()
    except IntegrityError as exc:
        await session.rollback()
        if is_phone_conflict(exc):
            raise PhoneTakenError(phone) from exc
        raise


def to_me(user: User, principal: Principal) -> Me:
    return Me(
        id=user.id,
        email=user.email,
        full_name=user.full_name,
        phone=user.phone,
        phone_verified=user.phone_verified,
        roles=sorted(principal.roles & {"passenger", "driver", "admin"}),
    )


async def register_device_token(
    session: AsyncSession, principal: Principal, data: DeviceTokenIn
) -> None:
    """Upsert by token: a phone that logs into another account moves its token there."""
    await ensure_user(session, principal)
    statement = insert(DeviceToken).values(
        token=data.token, user_id=principal.sub, platform=data.platform, app=data.app
    )
    await session.execute(
        statement.on_conflict_do_update(
            index_elements=[DeviceToken.token],
            set_={
                "user_id": statement.excluded.user_id,
                "platform": statement.excluded.platform,
                "app": statement.excluded.app,
                "updated_at": func.now(),
            },
        )
    )
    await session.commit()


async def unregister_device_token(session: AsyncSession, principal: Principal, token: str) -> None:
    """Removes only the caller's own token; someone else's token stays untouched."""
    await session.execute(
        delete(DeviceToken).where(DeviceToken.token == token, DeviceToken.user_id == principal.sub)
    )
    await session.commit()


async def device_tokens(session: AsyncSession, user_id: str) -> list[str]:
    result = await session.execute(select(DeviceToken.token).where(DeviceToken.user_id == user_id))
    return list(result.scalars())


async def forget_device_tokens(session: AsyncSession, tokens: list[str]) -> None:
    if tokens:
        await session.execute(delete(DeviceToken).where(DeviceToken.token.in_(tokens)))
        await session.commit()
