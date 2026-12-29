from httpx import ASGITransport, AsyncClient

from app.main import create_app


async def test_health_and_openapi(settings):
    app = create_app(settings)
    async with (
        app.router.lifespan_context(app),
        AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client,
    ):
        result = await client.get("/api/v1/health")
        assert result.status_code == 200
        assert result.json() == {"status": "ok", "database": "ready"}
        assert result.headers["cache-control"] == "no-store"
        assert (await client.get("/api/v1/docs")).status_code == 200
        spec = (await client.get("/api/v1/openapi.json")).json()
        assert "503" in spec["paths"]["/api/v1/health"]["get"]["responses"]


async def test_unreachable_database_is_sanitized(settings):
    app = create_app(settings.model_copy(update={"postgres_host": "127.0.0.1", "postgres_port": 1}))
    async with (
        app.router.lifespan_context(app),
        AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client,
    ):
        result = await client.get("/api/v1/health")
        assert result.status_code == 503
        assert result.json() == {"status": "unavailable", "database": "unavailable"}
