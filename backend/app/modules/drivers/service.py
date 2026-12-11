"""Driver applications, documents, admin review and the "approved driver" check."""

import uuid
from collections.abc import Collection, Sequence
from datetime import UTC, date, datetime, timedelta
from typing import Annotated, Any

from fastapi import Depends, HTTPException, status
from sqlalchemy import Select, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.db import SessionDep
from app.core.keycloak_admin import IdentityAdmin, IdentityAdminError
from app.core.security import DriverDep, Principal, Role
from app.modules.drivers.models import DriverDocument as DocumentRow
from app.modules.drivers.models import DriverProfile as ProfileRow
from app.modules.drivers.models import Vehicle as VehicleRow
from app.modules.drivers.schemas import (
    MAX_DOCUMENT_BYTES,
    DocumentStatus,
    DocumentType,
    DocumentUploadRequest,
    DocumentUploadSlot,
    DriverApplicationUpsert,
    DriverDocument,
    DriverProfile,
    DriverStatus,
)
from app.modules.drivers.storage import DocumentStorage, StoredBlob
from app.modules.regions import service as regions_service
from app.modules.rides.schemas import RideDriverInfo, Vehicle
from app.modules.users import service as users_service

UPLOAD_LINK_TTL = timedelta(minutes=5)
VIEW_LINK_TTL = timedelta(minutes=5)
REQUIRED_DOCUMENTS = frozenset(DocumentType)
EDITABLE = frozenset({DriverStatus.DRAFT, DriverStatus.REJECTED})
# Documents may be sent for these too; an approved driver replaces a document without
# touching the application (the new file waits for the admin, the old one stays valid).
UPLOADABLE = EDITABLE | {DriverStatus.APPROVED}
REVIEWABLE_REPLACEMENT = frozenset({DriverStatus.APPROVED, DriverStatus.SUSPENDED})
REASON_MAX_LENGTH = 500
DOCUMENTS_REASON_PREFIX = "Popraw dokumenty: "
DOCUMENT_LABELS = {
    DocumentType.DRIVING_LICENSE: "Prawo jazdy",
    DocumentType.VEHICLE_REGISTRATION: "Dowód rejestracyjny",
    DocumentType.INSURANCE_OC: "Polisa OC",
    DocumentType.DRIVER_PHOTO: "Zdjęcie kierowcy",
}


def today() -> date:
    """The one place that reads the current date (replaced in tests)."""
    return date.today()


def _conflict(message: str) -> HTTPException:
    return HTTPException(status.HTTP_409_CONFLICT, message)


def _unprocessable(message: str) -> HTTPException:
    return HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, message)


async def get_profile(
    session: AsyncSession, user_id: str, for_update: bool = False
) -> ProfileRow | None:
    query = select(ProfileRow).where(ProfileRow.user_id == user_id)
    if for_update:
        query = query.with_for_update().execution_options(populate_existing=True)
    return (await session.execute(query)).scalar_one_or_none()


async def require_profile(
    session: AsyncSession, user_id: str, for_update: bool = False
) -> ProfileRow:
    profile = await get_profile(session, user_id, for_update)
    if profile is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Driver application not found")
    return profile


async def current_documents(session: AsyncSession, user_id: str) -> list[DocumentRow]:
    result = await session.execute(
        select(DocumentRow)
        .where(DocumentRow.driver_id == user_id, DocumentRow.replaced_at.is_(None))
        .order_by(DocumentRow.type, DocumentRow.created_at)
    )
    return list(result.scalars())


# --- Applicant ---


async def upsert_application(
    session: AsyncSession, principal: Principal, data: DriverApplicationUpsert
) -> ProfileRow:
    region = await regions_service.get_region(session, data.region_id)
    if region is None or not region.active:
        raise _unprocessable("Region nie istnieje albo jest nieaktywny")
    await users_service.ensure_user(session, principal)
    profile = await get_profile(session, principal.sub, for_update=True)
    if profile is None:
        profile = ProfileRow(user_id=principal.sub, status=DriverStatus.DRAFT, online=False)
        session.add(profile)
    elif profile.status not in EDITABLE:
        raise _conflict("Wniosku nie można już zmieniać")
    profile.region_id = data.region_id
    if profile.status == DriverStatus.REJECTED:
        profile.status = DriverStatus.DRAFT  # corrected application starts over
    await session.flush()

    vehicle = await session.get(VehicleRow, principal.sub)
    if vehicle is None:
        vehicle = VehicleRow(driver_id=principal.sub)
        session.add(vehicle)
    vehicle.make = data.vehicle.make
    vehicle.model = data.vehicle.model
    vehicle.color = data.vehicle.color
    vehicle.plate = data.vehicle.plate.upper().replace(" ", "")
    vehicle.seats = data.vehicle.seats
    await session.commit()
    return profile


async def create_upload_slot(
    session: AsyncSession,
    principal: Principal,
    data: DocumentUploadRequest,
    storage: DocumentStorage,
) -> DocumentUploadSlot:
    profile = await require_profile(session, principal.sub, for_update=True)
    if profile.status not in UPLOADABLE:
        raise _conflict("Dokumenty można wysyłać tylko do wniosku w przygotowaniu")
    if data.expires_on is not None and data.expires_on < today():
        raise _unprocessable("Dokument jest już nieważny")

    await storage.ensure_container()
    document_id = uuid.uuid4()
    path = f"drivers/{principal.sub}/{document_id}"
    upload = storage.upload_url(path, data.content_type, UPLOAD_LINK_TTL)
    # A slot that was never used is replaced by the new one.
    stale = await session.execute(
        select(DocumentRow).where(
            DocumentRow.driver_id == principal.sub,
            DocumentRow.type == data.type,
            DocumentRow.status == DocumentStatus.AWAITING_UPLOAD,
        )
    )
    for row in stale.scalars():
        await session.delete(row)
    session.add(
        DocumentRow(
            id=document_id,
            driver_id=principal.sub,
            type=data.type,
            status=DocumentStatus.AWAITING_UPLOAD,
            content_type=data.content_type,
            size_bytes=data.size_bytes,
            blob_path=path,
            expires_on=data.expires_on,
        )
    )
    await session.commit()
    return DocumentUploadSlot(
        document_id=document_id,
        upload_url=upload.url,
        required_headers=upload.headers,
        expires_at=upload.expires_at,
    )


async def complete_upload(
    session: AsyncSession, principal: Principal, document_id: uuid.UUID, storage: DocumentStorage
) -> DocumentRow:
    # Locked like in create_upload_slot/submit: no document changes once the application is sent.
    profile = await require_profile(session, principal.sub, for_update=True)
    document = await session.get(DocumentRow, document_id)
    if document is None or document.driver_id != principal.sub:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Document not found")
    if document.status != DocumentStatus.AWAITING_UPLOAD:
        return document  # idempotent: already confirmed
    if profile.status not in UPLOADABLE:
        raise _conflict("Dokumenty można wysyłać tylko do wniosku w przygotowaniu")
    blob = await storage.stat(document.blob_path)
    if blob is None:
        raise _conflict("Plik nie został jeszcze wysłany")
    problem = _invalid_blob(blob, document.content_type)
    if problem is not None:
        # Removed, so the same link (create-only, still valid) can upload a correct file.
        await storage.delete(document.blob_path)
        raise _unprocessable(problem)
    now = datetime.now(UTC)
    older = await session.execute(
        select(DocumentRow).where(
            DocumentRow.driver_id == principal.sub,
            DocumentRow.type == document.type,
            DocumentRow.id != document.id,
            DocumentRow.replaced_at.is_(None),
        )
    )
    for row in older.scalars():
        if profile.status == DriverStatus.APPROVED and row.status == DocumentStatus.ACCEPTED:
            continue  # stays in force until the admin accepts the replacement
        row.replaced_at = now
    document.status = DocumentStatus.UPLOADED
    document.uploaded_at = now
    document.size_bytes = blob.size_bytes
    await session.commit()
    return document


def _invalid_blob(blob: StoredBlob, declared_content_type: str) -> str | None:
    """The upload link cannot limit what is sent, so the stored file is checked afterwards."""
    if not 0 < blob.size_bytes <= MAX_DOCUMENT_BYTES:
        return "Plik jest pusty albo większy niż 10 MB"
    if blob.content_type != declared_content_type:
        return f"Typ pliku nie zgadza się z zadeklarowanym ({declared_content_type})"
    return None


async def submit_application(session: AsyncSession, principal: Principal) -> ProfileRow:
    profile = await require_profile(session, principal.sub, for_update=True)
    if profile.status not in EDITABLE:
        raise _conflict("Wniosek został już wysłany")
    documents = _usable_documents(await current_documents(session, principal.sub))
    # A rejected document that was not replaced is not usable, so it counts as missing.
    missing = REQUIRED_DOCUMENTS - {DocumentType(d.type) for d in documents}
    if missing:
        names = ", ".join(sorted(missing))
        raise _unprocessable(f"Brakuje dokumentów: {names}")
    expired = _expired_document_message(documents)
    if expired is not None:
        raise _unprocessable(expired)
    if await session.get(VehicleRow, principal.sub) is None:  # pragma: no cover - set on upsert
        raise _unprocessable("Brakuje danych pojazdu")
    profile.status = DriverStatus.PENDING
    profile.submitted_at = datetime.now(UTC)
    profile.status_reason = None
    await session.commit()
    return profile


def _usable_documents(documents: Sequence[DocumentRow]) -> list[DocumentRow]:
    return [d for d in documents if d.status in (DocumentStatus.UPLOADED, DocumentStatus.ACCEPTED)]


def _expired_document_message(documents: Sequence[DocumentRow]) -> str | None:
    """A document is valid through its `expires_on` day (inclusive); no date means no limit."""
    limit = today()
    for document in documents:
        if document.expires_on is not None and document.expires_on < limit:
            label = DOCUMENT_LABELS[DocumentType(document.type)]
            return f"Dokument „{label}” jest przeterminowany (ważny do {document.expires_on})"
    return None


def _documents_reason(profile: ProfileRow, rejected: Sequence[DocumentRow]) -> str:
    """Driver-facing reason built from all currently rejected documents. A reason the admin gave
    when rejecting the whole application stays in front of the document list."""
    own = (profile.status_reason or "").partition(DOCUMENTS_REASON_PREFIX)[0].strip()
    items = ", ".join(
        f"{DOCUMENT_LABELS[DocumentType(d.type)]} ({d.review_comment})" for d in rejected
    )
    reason = (
        f"{own} {DOCUMENTS_REASON_PREFIX}{items}" if own else f"{DOCUMENTS_REASON_PREFIX}{items}"
    )
    return reason[:REASON_MAX_LENGTH]


# --- Admin review ---


async def approve(session: AsyncSession, user_id: str, identity: IdentityAdmin) -> ProfileRow:
    profile = await require_profile(session, user_id, for_update=True)
    if profile.status not in (DriverStatus.PENDING, DriverStatus.SUSPENDED):
        raise _conflict("Zatwierdzić można tylko wniosek oczekujący lub zawieszonego kierowcę")
    if profile.status == DriverStatus.PENDING:
        # Not for a suspended driver: he cannot replace a document, so it would block him for good.
        expired = _expired_document_message(
            _usable_documents(await current_documents(session, user_id))
        )
        if expired is not None:
            raise _conflict(expired)
    try:
        await identity.grant_realm_role(user_id, Role.DRIVER.value)
    except IdentityAdminError as exc:
        raise HTTPException(
            status.HTTP_502_BAD_GATEWAY, "Nie udało się nadać roli w Keycloaku"
        ) from exc
    now = datetime.now(UTC)
    profile.status = DriverStatus.APPROVED
    profile.approved_at = profile.approved_at or now
    profile.suspended_at = None
    profile.status_reason = None
    current = await current_documents(session, user_id)
    in_force = {d.type for d in current if d.status == DocumentStatus.ACCEPTED}
    for document in current:
        # A pending replacement of a document in force needs its own review (`accept_document`).
        if document.status == DocumentStatus.UPLOADED and document.type not in in_force:
            document.status = DocumentStatus.ACCEPTED
    await session.commit()
    return profile


async def reject(session: AsyncSession, user_id: str, reason: str) -> ProfileRow:
    profile = await require_profile(session, user_id, for_update=True)
    if profile.status != DriverStatus.PENDING:
        raise _conflict("Odrzucić można tylko wniosek oczekujący")
    profile.status = DriverStatus.REJECTED
    profile.status_reason = reason
    await session.commit()
    return profile


async def reject_document(
    session: AsyncSession, user_id: str, document_id: uuid.UUID, reason: str
) -> ProfileRow:
    profile = await require_profile(session, user_id, for_update=True)
    document = await session.get(DocumentRow, document_id)
    if document is None or document.driver_id != user_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Document not found")
    replacement = profile.status in REVIEWABLE_REPLACEMENT
    if not replacement and profile.status not in (DriverStatus.PENDING, DriverStatus.REJECTED):
        raise _conflict(
            "Dokument można odrzucić tylko we wniosku oczekującym lub odrzuconym "
            "albo jako oczekującą wymianę dokumentu kierowcy"
        )
    if replacement and document.status != DocumentStatus.UPLOADED:
        raise _conflict("U zatwierdzonego kierowcy można odrzucić tylko oczekującą wymianę")
    if document.replaced_at is not None or document.status not in (
        DocumentStatus.UPLOADED,
        DocumentStatus.ACCEPTED,
    ):
        raise _conflict("Odrzucić można tylko bieżący, wysłany dokument")
    document.status = DocumentStatus.REJECTED
    document.review_comment = reason
    if replacement:
        await session.commit()  # the driver keeps his status; the old document stays in force
        return profile
    rejected = [
        d for d in await current_documents(session, user_id) if d.status == DocumentStatus.REJECTED
    ]
    profile.status_reason = _documents_reason(profile, rejected)
    profile.status = DriverStatus.REJECTED
    await session.commit()
    return profile


async def accept_document(
    session: AsyncSession, user_id: str, document_id: uuid.UUID
) -> ProfileRow:
    """Accepts a pending replacement of a document of an approved (or suspended) driver."""
    profile = await require_profile(session, user_id, for_update=True)
    document = await session.get(DocumentRow, document_id)
    if document is None or document.driver_id != user_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Document not found")
    if profile.status not in REVIEWABLE_REPLACEMENT:
        raise _conflict(
            "Dokument można zaakceptować tylko u zatwierdzonego lub zawieszonego kierowcy"
        )
    if document.replaced_at is not None or document.status != DocumentStatus.UPLOADED:
        raise _conflict("Zaakceptować można tylko bieżący, oczekujący dokument")
    expired = _expired_document_message([document])
    if expired is not None:
        raise _conflict(expired)
    now = datetime.now(UTC)
    for row in await current_documents(session, user_id):
        if row.type == document.type and row.id != document.id:
            row.replaced_at = now
    document.status = DocumentStatus.ACCEPTED
    document.review_comment = None
    await session.commit()
    return profile


async def suspend(session: AsyncSession, user_id: str, reason: str) -> ProfileRow:
    """Takes effect immediately: offline, offers move on, assigned rides are released
    (see `release_rides_of_suspended_driver`; refused while a ride is in progress)."""
    from app.modules.dispatch import service as dispatch  # avoid an import cycle
    from app.modules.rides import driver_service as driver_rides
    from app.modules.rides import service as rides

    profile = await require_profile(session, user_id, for_update=True)
    if profile.status != DriverStatus.APPROVED:
        raise _conflict("Zawiesić można tylko zatwierdzonego kierowcę")
    await driver_rides.release_rides_of_suspended_driver(session, user_id)
    profile.status = DriverStatus.SUSPENDED
    profile.status_reason = reason
    profile.suspended_at = datetime.now(UTC)
    profile.online = False
    profile.online_changed_at = profile.suspended_at
    region_id = profile.region_id
    await rides.commit(session)
    await dispatch.withdraw_driver(session, user_id, region_id)
    await session.refresh(profile)
    return profile


async def document_view_url(
    session: AsyncSession, user_id: str, document_id: uuid.UUID, storage: DocumentStorage
) -> tuple[str, datetime]:
    document = await session.get(DocumentRow, document_id)
    if document is None or document.driver_id != user_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Document not found")
    if document.status == DocumentStatus.AWAITING_UPLOAD:
        raise _conflict("Plik nie został jeszcze wysłany")
    return storage.view_url(document.blob_path, VIEW_LINK_TTL)


# --- Expired documents block new work ---


def _expired_accepted_query(user_ids: Collection[str]) -> Select[Any]:
    return (
        select(DocumentRow)
        .where(
            DocumentRow.driver_id.in_(user_ids),
            DocumentRow.replaced_at.is_(None),
            DocumentRow.status == DocumentStatus.ACCEPTED,
            DocumentRow.expires_on.is_not(None),
            DocumentRow.expires_on < today(),
        )
        .order_by(DocumentRow.type, DocumentRow.created_at)
    )


async def expired_documents(session: AsyncSession, user_id: str) -> list[DocumentRow]:
    """Current accepted documents past their last valid day (a pending one does not count)."""
    return list((await session.execute(_expired_accepted_query([user_id]))).scalars())


async def drivers_with_expired_documents(
    session: AsyncSession, user_ids: Collection[str]
) -> set[str]:
    """One query for many drivers (dispatch checks all candidates at once)."""
    if not user_ids:
        return set()
    rows = await session.execute(_expired_accepted_query(user_ids))
    return {row.driver_id for row in rows.scalars()}


async def require_valid_documents(session: AsyncSession, user_id: str) -> None:
    expired = await expired_documents(session, user_id)
    if expired:
        message = _expired_document_message(expired) or "Dokument jest przeterminowany"
        raise _conflict(f"{message}. Wgraj nowy dokument i poczekaj na akceptację")


# --- Approved driver check (role in token + status in DB) ---


async def require_approved_driver(session: AsyncSession, principal: Principal) -> ProfileRow:
    """Suspension works immediately: the token may still carry the `driver` role."""
    profile = await get_profile(session, principal.sub)
    if profile is None or profile.status != DriverStatus.APPROVED:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Konto kierowcy nie jest aktywne")
    return profile


async def _approved_driver(principal: DriverDep, session: SessionDep) -> ProfileRow:
    return await require_approved_driver(session, principal)


ApprovedDriverDep = Annotated[ProfileRow, Depends(_approved_driver)]


# --- Serialisation ---


def _vehicle(row: VehicleRow | None) -> Vehicle:
    if row is None:  # defensive: profiles are created with a vehicle
        return Vehicle(make="-", model="-", color="-", plate="-", seats=4)
    return Vehicle(
        make=row.make, model=row.model, color=row.color, plate=row.plate, seats=row.seats
    )


async def vehicle_of(session: AsyncSession, user_id: str) -> Vehicle:
    return _vehicle(await session.get(VehicleRow, user_id))


async def _vehicles(session: AsyncSession, user_ids: Collection[str]) -> dict[str, VehicleRow]:
    rows = await session.execute(select(VehicleRow).where(VehicleRow.driver_id.in_(user_ids)))
    return {row.driver_id: row for row in rows.scalars()}


async def driver_ratings(session: AsyncSession, user_ids: Collection[str]) -> dict[str, float]:
    from app.modules.rides.service import ActorRole, average_ratings

    return await average_ratings(session, user_ids, ActorRole.DRIVER)


def document_schema(row: DocumentRow) -> DriverDocument:
    return DriverDocument(
        id=row.id,
        type=DocumentType(row.type),
        status=DocumentStatus(row.status),
        content_type=row.content_type,
        expires_on=row.expires_on,
        uploaded_at=row.uploaded_at,
        review_comment=row.review_comment,
    )


async def to_schema(session: AsyncSession, profile: ProfileRow) -> DriverProfile:
    return (await to_schemas(session, [profile]))[0]


async def to_schemas(session: AsyncSession, profiles: Sequence[ProfileRow]) -> list[DriverProfile]:
    """A page of profiles in a fixed number of queries (no per-driver lookups)."""
    if not profiles:
        return []
    ids = {profile.user_id for profile in profiles}
    vehicles = await _vehicles(session, ids)
    ratings = await driver_ratings(session, ids)
    documents: dict[str, list[DriverDocument]] = {user_id: [] for user_id in ids}
    rows = await session.execute(
        select(DocumentRow)
        .where(DocumentRow.driver_id.in_(ids), DocumentRow.replaced_at.is_(None))
        .order_by(DocumentRow.type, DocumentRow.created_at)
    )
    for row in rows.scalars():
        documents[row.driver_id].append(document_schema(row))
    return [
        DriverProfile(
            user_id=profile.user_id,
            status=DriverStatus(profile.status),
            region_id=profile.region_id,
            vehicle=_vehicle(vehicles.get(profile.user_id)),
            documents=documents[profile.user_id],
            rejection_reason=profile.status_reason,
            rating_avg=ratings.get(profile.user_id),
            online=profile.online,
            approved_at=profile.approved_at,
        )
        for profile in profiles
    ]


async def ride_driver_infos(
    session: AsyncSession, driver_ids: Collection[str]
) -> dict[str, RideDriverInfo]:
    """Driver blocks of many rides at once: users, vehicles and ratings in one query each."""
    ids = set(driver_ids)
    if not ids:
        return {}
    users = await users_service.users_by_id(session, ids)
    vehicles = await _vehicles(session, ids)
    ratings = await driver_ratings(session, ids)
    infos = {}
    for driver_id in ids:
        user = users.get(driver_id)
        infos[driver_id] = RideDriverInfo(
            id=driver_id,
            full_name=(user.full_name if user else None) or "Kierowca",
            phone=user.phone if user else None,
            rating_avg=ratings.get(driver_id),
            vehicle=_vehicle(vehicles.get(driver_id)),
            location=None,
        )
    return infos
