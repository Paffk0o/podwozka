import re
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, StringConstraints, field_validator

Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=100)]
_E164 = re.compile(r"^\+[1-9]\d{7,14}$")  # same rule as PhoneE164 in users/schemas.py
_PHONE_SEPARATORS = re.compile(r"[\s-]")
# Deliberately simple: EmailStr rejects special-use domains (e.g. *.test used by demo accounts)
# and returns English messages that the apps would show to users.
_EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s.]+$")


class RegisterRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: str = Field(
        max_length=254,
        description="Adres e-mail (login); zapisywany małymi literami",
        json_schema_extra={"format": "email"},
    )
    password: str = Field(min_length=8, max_length=128, repr=False)
    first_name: Name
    last_name: Name
    phone: str = Field(
        description="Numer telefonu (wymagany), np. +48 600 100 200; zapisywany jako E.164",
    )
    signup_app: Literal["passenger", "driver"] | None = Field(
        default=None,
        description=(
            "Aplikacja, z której założono konto (informacja statystyczna). "
            "Nie nadaje żadnych ról ani uprawnień."
        ),
    )

    @field_validator("email", mode="before")
    @classmethod
    def _normalize_email(cls, value: object) -> object:
        return value.strip().lower() if isinstance(value, str) else value

    @field_validator("email")
    @classmethod
    def _valid_email(cls, value: str) -> str:
        if not _EMAIL.match(value):
            raise ValueError("Nieprawidłowy adres e-mail")
        return value

    @field_validator("password")
    @classmethod
    def _password_has_letter_and_digit(cls, value: str) -> str:
        if not any(c.isalpha() for c in value) or not any(c.isdigit() for c in value):
            raise ValueError("Hasło musi zawierać co najmniej jedną literę i jedną cyfrę")
        return value

    @field_validator("phone")
    @classmethod
    def _normalize_phone(cls, value: str) -> str:
        digits = _PHONE_SEPARATORS.sub("", value)
        if re.fullmatch(r"\d{9}", digits):  # national number without prefix -> Poland
            digits = f"+48{digits}"
        if not _E164.match(digits):
            raise ValueError("Nieprawidłowy numer telefonu")
        return digits


class RegisterResponse(BaseModel):
    user_id: str
