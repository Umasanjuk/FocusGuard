from typing import Annotated, Literal, Self
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from pydantic import (
    UUID4,
    AfterValidator,
    BaseModel,
    ConfigDict,
    EmailStr,
    Field,
    SecretStr,
    StringConstraints,
    field_validator,
    model_validator,
)


def check_zone(value: str) -> str:
    try:
        ZoneInfo(value)
    except (ZoneInfoNotFoundError, ValueError) as exc:
        raise ValueError("Invalid IANA timezone") from exc
    return value


Name = Annotated[
    str, StringConstraints(strict=True, strip_whitespace=True, min_length=1, max_length=120)
]
Phone = Annotated[
    str, StringConstraints(strict=True, strip_whitespace=True, pattern=r"^\+[1-9][0-9]{6,14}$")
]
Zone = Annotated[str, StringConstraints(strict=True, max_length=100), AfterValidator(check_zone)]


class Input(BaseModel):
    model_config = ConfigDict(extra="forbid", hide_input_in_errors=True)


class Login(Input):
    email: EmailStr
    password: SecretStr = Field(min_length=1, max_length=256, strict=True)

    @field_validator("email", mode="before")
    @classmethod
    def normalize(cls, value: object) -> str:
        if not isinstance(value, str) or len(value) > 320 or "<" in value or ">" in value:
            raise ValueError("Invalid email")
        return value.strip().lower()


class Register(Login):
    profile_id: UUID4 | None = None
    full_name: Name
    phone_number: Phone
    age: int = Field(strict=True, ge=5, le=120)
    timezone: Zone = "UTC"
    password: SecretStr = Field(min_length=12, max_length=256, strict=True)


class Refresh(Input):
    refresh_token: SecretStr = Field(strict=True, min_length=1, max_length=4096)


class TokenPair(BaseModel):
    access_token: str
    refresh_token: str
    token_type: Literal["bearer"] = "bearer"
    expires_in: int
    profile_id: UUID4


class Profile(BaseModel):
    id: UUID4
    full_name: str
    email: str
    phone_number: str
    timezone: str
    age: int
    protection_mode: Literal["COGNITIVE_FRICTION", "GENTLE_WELLNESS"]
    is_onboarding_complete: bool


class ImmutableProfileError(Exception):
    """An immutable field was included, even if its value matched."""


class ProfilePatch(Input):
    full_name: Name | None = None
    phone_number: Phone | None = None
    timezone: Zone | None = None

    @model_validator(mode="before")
    @classmethod
    def protect(cls, values: object) -> object:
        if isinstance(values, dict) and {
            "age",
            "protection_mode",
            "is_onboarding_complete",
        }.intersection(values):
            raise ImmutableProfileError
        return values

    @model_validator(mode="after")
    def require_change(self) -> Self:
        if not self.model_fields_set or any(
            getattr(self, key) is None for key in self.model_fields_set
        ):
            raise ValueError("Supply at least one non-null field")
        return self
