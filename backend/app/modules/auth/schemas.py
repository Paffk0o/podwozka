import re
from typing import Annotated

from pydantic import BaseModel, ConfigDict, EmailStr, Field, StringConstraints, field_validator

Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=100)]
_PHONE = re.compile(r"^\+?[0-9 ]{9,15}$")


class RegisterRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: EmailStr = Field(description="Adres e-mail (login); zapisywany małymi literami")
    password: str = Field(min_length=8, max_length=128, repr=False)
    first_name: Name
    last_name: Name
    phone: str | None = Field(default=None, description="Opcjonalny numer, np. +48 600 100 200")

    @field_validator("email", mode="before")
    @classmethod
    def _normalize_email(cls, value: object) -> object:
        return value.strip().lower() if isinstance(value, str) else value

    @field_validator("password")
    @classmethod
    def _password_has_letter_and_digit(cls, value: str) -> str:
        if not any(c.isalpha() for c in value) or not any(c.isdigit() for c in value):
            raise ValueError("Hasło musi zawierać co najmniej jedną literę i jedną cyfrę")
        return value

    @field_validator("phone")
    @classmethod
    def _valid_phone(cls, value: str | None) -> str | None:
        if value is None:
            return None
        value = value.strip()
        if not value:
            return None
        if not _PHONE.match(value):
            raise ValueError("Nieprawidłowy numer telefonu")
        return value


class RegisterResponse(BaseModel):
    user_id: str
