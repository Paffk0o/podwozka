"""Request-schema validation rules (what the API refuses before any business logic runs)."""

from typing import Any

import pytest
from pydantic import ValidationError

from app.common.schemas import Place
from app.modules.drivers.schemas import MAX_DOCUMENT_BYTES, DocumentUploadRequest
from app.modules.pricing.schemas import TariffCreate
from app.modules.regions.schemas import RegionCreate
from app.modules.users.schemas import MeUpsert, PhoneVerificationConfirm

pytestmark = pytest.mark.unit

TARIFF: dict[str, Any] = {"base_fare": 800, "per_km": 300, "per_minute": 50, "minimum_fare": 1500}
SQUARE = {"type": "Polygon", "coordinates": [[[0, 0], [0, 1], [1, 1], [1, 0], [0, 0]]]}


def rejected(model: Any, **data: Any) -> bool:
    try:
        model(**data)
    except ValidationError:
        return True
    return False


@pytest.mark.parametrize("phone", ["+48600100200", "+12025550123", "+4912345678"])
def test_phone_in_e164_format_is_accepted(phone: str) -> None:
    assert MeUpsert(phone=phone).phone == phone


@pytest.mark.parametrize(
    "phone", ["600100200", "+0600100200", "+4812345", "+48 600 100 200", "+4860010020012345"]
)
def test_phone_outside_e164_format_is_rejected(phone: str) -> None:
    assert rejected(MeUpsert, phone=phone)


def test_empty_full_name_is_rejected() -> None:
    assert rejected(MeUpsert, full_name="")


@pytest.mark.parametrize("code", ["12345", "1234567", "abcdef", "12 456"])
def test_sms_code_must_be_exactly_six_digits(code: str) -> None:
    assert rejected(PhoneVerificationConfirm, code=code)
    assert PhoneVerificationConfirm(code="012345").code == "012345"


@pytest.mark.parametrize(
    ("field", "value", "valid"),
    [
        ("night_multiplier_percent", 99, False),
        ("night_multiplier_percent", 100, True),
        ("night_multiplier_percent", 300, True),
        ("night_multiplier_percent", 301, False),
        ("commission_percent", 0, True),
        ("commission_percent", 50, True),
        ("commission_percent", 51, False),
        ("night_start_hour", 24, False),
        ("night_end_hour", -1, False),
        ("base_fare", -1, False),
        ("minimum_fare", 0, True),
    ],
)
def test_tariff_limits(field: str, value: int, valid: bool) -> None:
    assert (not rejected(TariffCreate, **{**TARIFF, field: value})) is valid


def test_tariff_rejects_fractional_money() -> None:
    assert rejected(TariffCreate, **{**TARIFF, "per_km": 3.5})


@pytest.mark.parametrize(
    ("size", "valid"),
    [(0, False), (1, True), (MAX_DOCUMENT_BYTES, True), (MAX_DOCUMENT_BYTES + 1, False)],
)
def test_document_size_must_be_positive_and_at_most_10_mb(size: int, valid: bool) -> None:
    body = {"type": "driver_photo", "content_type": "image/jpeg", "size_bytes": size}
    assert (not rejected(DocumentUploadRequest, **body)) is valid


def test_document_content_type_is_limited_to_images_and_pdf() -> None:
    body = {"type": "driver_photo", "size_bytes": 10}
    assert not rejected(DocumentUploadRequest, content_type="application/pdf", **body)
    assert rejected(DocumentUploadRequest, content_type="text/html", **body)
    assert rejected(DocumentUploadRequest, content_type="image/jpegx", **body)


@pytest.mark.parametrize(
    ("teryt", "valid"),
    [(None, True), ("1234567", True), ("123456", False), ("12345678", False), ("12345ab", False)],
)
def test_region_teryt_is_seven_digits(teryt: str | None, valid: bool) -> None:
    body = {"name": "Wieliczka", "area": SQUARE, "teryt": teryt}
    assert (not rejected(RegionCreate, **body)) is valid


def test_region_name_needs_at_least_two_characters() -> None:
    assert rejected(RegionCreate, name="W", area=SQUARE)


def test_place_address_is_capped_at_300_characters() -> None:
    point = {"lat": 50, "lng": 20}
    assert not rejected(Place, location=point, address="x" * 300)
    assert rejected(Place, location=point, address="x" * 301)
