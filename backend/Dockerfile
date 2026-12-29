FROM ghcr.io/astral-sh/uv:0.14.0 AS uv
FROM python:3.12-slim AS foundation
COPY --from=uv /uv /usr/local/bin/uv
WORKDIR /srv
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 UV_LINK_MODE=copy PATH="/srv/.venv/bin:$PATH"
COPY pyproject.toml uv.lock ./
RUN uv sync --frozen --no-dev --no-install-project && useradd --create-home --uid 10001 focusguard
COPY alembic.ini ./
COPY alembic alembic
COPY app app

FROM foundation AS test
RUN uv sync --frozen --no-install-project
COPY tests tests
USER focusguard
ENV RUFF_CACHE_DIR=/tmp/ruff
CMD ["sh","-ec","test \"$POSTGRES_DB\" = focusguard_test && test \"$POSTGRES_USER\" = focusguard_test && alembic upgrade head && alembic downgrade -1 && alembic upgrade head && alembic check && pytest -q -p no:cacheprovider && ruff check ."]

FROM foundation AS api
USER focusguard
EXPOSE 8000
CMD ["sh","-ec","alembic upgrade head && exec uvicorn app.main:create_app --factory --host 0.0.0.0 --port 8000"]
