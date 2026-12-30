import os
import secrets
from uuid import UUID, uuid4

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy import delete, text

from app.core.config import Settings
from app.core.database import build_engine
from app.main import create_app
from app.models import DailyUsageLog, UserProfile


@pytest.fixture
def settings():
    # Never read the development .env in pytest. Require explicit, dedicated credentials.
    required = {"POSTGRES_DB": "focusguard_test", "POSTGRES_USER": "focusguard_test"}
    if any(os.getenv(key) != value for key, value in required.items()):
        pytest.fail("Refusing non-test credentials. Use the Compose tests service.")
    return Settings(
        _env_file=None,
        mock_llm=True,
        contact_encryption_key=secrets.token_hex(32),
        email_lookup_key=secrets.token_hex(32),
        jwt_signing_key=secrets.token_hex(32),
    )


@pytest.fixture
async def connection(settings):
    engine = build_engine(settings)
    try:
        async with engine.connect() as conn:
            async with conn.begin() as transaction:
                identity = await conn.execute(text("SELECT current_database(),current_user"))
                assert tuple(identity.one()) == ("focusguard_test", "focusguard_test")
                try:
                    yield conn
                finally:
                    await transaction.rollback()
    finally:
        await engine.dispose()


@pytest.fixture
def payload():
    return dict(
        full_name="Test User",
        email=f"Test-{uuid4()}@Example.com",
        phone_number="+919900001234",
        password=secrets.token_urlsafe(20),
        age=29,
        timezone="Asia/Kolkata",
    )


@pytest.fixture
async def api(settings):
    # Separate real transactions are essential for the concurrent rotation test.
    app = create_app(settings)
    owners = set()

    async def remember(response):
        if response.status_code == 201:
            await response.aread()
            owners.add(UUID(response.json()["profile_id"]))

    async with app.router.lifespan_context(app):
        try:
            async with AsyncClient(
                transport=ASGITransport(app=app),
                base_url="http://test/api/v1/",
                event_hooks={"response": [remember]},
            ) as client:
                yield client
        finally:
            if owners:
                async with app.state.sessions.begin() as db:
                    await db.execute(delete(DailyUsageLog).where(DailyUsageLog.user_id.in_(owners)))
                    await db.execute(delete(UserProfile).where(UserProfile.id.in_(owners)))


@pytest.fixture(autouse=True)
def offline_only(monkeypatch):
    from httpx import AsyncHTTPTransport

    async def denied(*args, **kwargs):
        pytest.fail("External HTTP is disabled in backend tests")

    monkeypatch.setattr(AsyncHTTPTransport, "handle_async_request", denied)
