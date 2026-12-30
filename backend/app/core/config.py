from typing import Literal, Self
from urllib.parse import urlsplit

from pydantic import AliasChoices, Field, SecretStr, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict
from sqlalchemy import URL


class DatabaseSettings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env", extra="ignore", frozen=True, hide_input_in_errors=True
    )
    postgres_user: str = "focusguard"
    postgres_password: SecretStr = Field(min_length=16)
    postgres_host: str = "localhost"
    postgres_port: int = Field(default=5432, ge=1, le=65535)
    postgres_db: Literal["focusguard", "focusguard_test"] = "focusguard"
    cors_origins: list[str] = Field(
        default_factory=list,
        validation_alias=AliasChoices("ALLOWED_ORIGINS", "CORS_ORIGINS", "cors_origins"),
    )

    @model_validator(mode="after")
    def exact_origins(self) -> Self:
        for origin in self.cors_origins:
            url = urlsplit(origin)
            if (
                url.scheme != "https"
                or not url.hostname
                or url.username is not None
                or "*" in origin
                or origin != f"https://{url.netloc}"
                or url.port == 0
            ):
                raise ValueError("Use exact HTTPS origins without paths")
        return self

    @property
    def url(self) -> URL:
        return URL.create(
            "postgresql+asyncpg",
            username=self.postgres_user,
            password=self.postgres_password.get_secret_value(),
            host=self.postgres_host,
            port=self.postgres_port,
            database=self.postgres_db,
        )


class Settings(DatabaseSettings):
    auth_ip_minute: int = Field(default=60, ge=1)
    auth_user_minute: int = Field(default=10, ge=1)
    auth_ip_day: int = Field(default=1500, ge=1)
    auth_user_day: int = Field(default=200, ge=1)
    upload_ip_minute: int = Field(default=15, ge=1)
    upload_user_minute: int = Field(default=8, ge=1)
    upload_ip_day: int = Field(default=100, ge=1)
    upload_user_day: int = Field(default=20, ge=1)
    upload_global_day: int = Field(default=500, ge=1)
    ai_daily_cents: int = Field(default=0, ge=0)
    ai_attempt_cents: int = Field(default=0, ge=0)
    mock_llm: bool = True
    gemini_model: str = Field(default="gemini-3.5-flash-lite", pattern=r"^gemini-[A-Za-z0-9.-]+$")
    gemini_api_key: SecretStr = SecretStr("")
    gemini_pdf_resolution: Literal["low", "medium", "high"] = "low"

    @model_validator(mode="after")
    def verify_llm(self) -> Self:
        if not self.mock_llm:
            if not self.gemini_api_key.get_secret_value().strip():
                raise ValueError("Live mode requires GEMINI_API_KEY")
            if not self.ai_attempt_cents or self.ai_daily_cents < 2 * self.ai_attempt_cents:
                raise ValueError("Configure the daily budget for at least two attempts")
        return self

    contact_encryption_key: SecretStr
    email_lookup_key: SecretStr
    jwt_signing_key: SecretStr

    @model_validator(mode="after")
    def verify_keys(self) -> Self:
        keys = [
            k.get_secret_value()
            for k in (self.contact_encryption_key, self.email_lookup_key, self.jwt_signing_key)
        ]
        if any(len(k) != 64 or len(bytes.fromhex(k)) != 32 for k in keys):
            raise ValueError("Auth keys must each encode 32 random bytes as hex")
        if len({bytes.fromhex(key) for key in keys}) != 3:
            raise ValueError("Auth keys must be independent")
        return self
