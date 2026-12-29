from typing import Literal, Self

from pydantic import Field, SecretStr, model_validator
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
    cors_origins: list[str] = Field(default_factory=list)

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
    mock_llm: bool = True
    llm_endpoint: str = "https://api.openai.com/v1/chat/completions"
    llm_model: str = ""
    llm_api_key: SecretStr = SecretStr("")

    @model_validator(mode="after")
    def verify_llm(self) -> Self:
        if not self.mock_llm:
            if not self.llm_api_key.get_secret_value().strip() or not self.llm_model.strip():
                raise ValueError("Live quiz generation requires LLM_API_KEY and LLM_MODEL")
            if not self.llm_endpoint.startswith("https://"):
                raise ValueError("LLM_ENDPOINT must use HTTPS")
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
