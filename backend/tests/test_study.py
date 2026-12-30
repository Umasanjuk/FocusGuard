import asyncio
import base64
import json
from datetime import UTC, datetime, timedelta
from io import BytesIO
from uuid import UUID, uuid4

import httpx
import pymupdf as fitz
import pytest
from PIL import Image
from pydantic import SecretStr, ValidationError
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from app.main import create_app
from app.models import Question, StudyDocument
from app.schemas.study import Quiz
from app.services.gemini import ProviderFailure
from app.services.quiz_provider import OfflineProvider, provider_for, question
from app.services.quotas import sweep
from app.services.study import MAX_BYTES, inspect_upload


def pdf(text="Photosynthesis converts sunlight into chemical energy. Plants release oxygen."):
    with fitz.open() as doc:
        page = doc.new_page()
        if text:
            page.insert_text((30, 40), text)
        return doc.tobytes()


def image(fmt):
    buf = BytesIO()
    Image.new("RGB", (230, 101), "navy").save(buf, fmt)
    return buf.getvalue()


async def account(api, payload):
    result = await api.post("auth/register", json=payload)
    assert result.status_code == 201
    return {"Authorization": "Bearer " + result.json()["access_token"]}, result.json()["profile_id"]


async def post(api, headers, data, mime="application/pdf"):
    return await api.post(
        "study-notes/upload", headers=headers, files={"file": ("Notes", data, mime)}
    )


async def accepted(api, headers, data, mime="application/pdf"):
    r = await post(api, headers, data, mime)
    assert r.status_code == 202, r.text
    assert r.json()["status"] == "PROCESSING"
    key = r.json()["document_id"]
    assert UUID(key).version == 4
    status = await api.get("study-notes/" + key, headers=headers)
    assert status.status_code == 200 and status.headers["cache-control"] == "no-store"
    return status.json()


async def test_private_pdf_and_incremental_pull(api, payload, connection):
    owner, uid = await account(api, payload)
    other, other_id = await account(api, {**payload, "email": f"{uuid4()}@example.com"})
    before = (await api.get("sync/pull", headers=owner)).json()["next_cursor"]
    doc = await accepted(api, owner, pdf())
    assert doc["status"] == "READY" and doc["failure_reason"] is None
    assert doc["generated_question_count"] == 2
    assert "Photosynthesis" in doc["preview"][0]["explanation"]
    assert (await api.get("study-notes", headers=owner)).json() == [doc]
    assert (await api.get("study-notes", headers=other)).json() == []
    assert (await api.get("study-notes/" + doc["id"], headers=other)).status_code == 404
    assert (await api.get("study-notes")).status_code == 401
    assert (await post(api, {}, pdf())).status_code == 401
    assert (await api.get("sync/pull", headers=other)).json()["question_bank"] == []
    delta = (await api.get("sync/pull", headers=owner, params={"since": before})).json()
    assert delta["question_bank"] == doc["preview"]
    assert delta["next_cursor"] != before
    after = await api.get("sync/pull", headers=owner, params={"since": delta["next_cursor"]})
    assert after.json()["question_bank"] == []
    rows = (
        (
            await connection.execute(
                select(Question.__table__).where(Question.document_id == UUID(doc["id"]))
            )
        )
        .mappings()
        .all()
    )
    assert len(rows) == 2 and all(str(row.user_id) == uid for row in rows)
    assert {str(row.id) for row in rows} == {q["id"] for q in doc["preview"]}
    for owner_id, doc_id in [(UUID(other_id), rows[0].document_id), (None, None)]:
        with pytest.raises(IntegrityError):
            async with connection.begin_nested():
                await connection.execute(
                    Question.__table__.insert().values(
                        **{
                            **dict(rows[0]),
                            "id": uuid4(),
                            "user_id": owner_id,
                            "document_id": doc_id,
                        }
                    )
                )


@pytest.mark.parametrize("fmt", ["PNG", "JPEG", "WEBP"])
async def test_image(api, payload, fmt):
    headers, _ = await account(api, payload)
    doc = await accepted(api, headers, image(fmt), "image/" + fmt.lower())
    assert doc["status"] == "READY" and doc["generated_question_count"] == 1
    q = doc["preview"][0]
    assert q["option_" + q["correct_option"].lower()] == "230 × 101"


async def test_invalid_uploads(api, payload):
    headers, _ = await account(api, payload)
    for mime, data, expected in [
        ("application/pdf", b"x" * (MAX_BYTES + 1), 413),
        ("application/pdf", b"x" * (MAX_BYTES + 70000), 413),
        ("text/plain", pdf(), 415),
        ("image/jpeg", image("PNG"), 422),
        ("image/png", image("PNG")[:45], 422),
        ("application/pdf", b"%PDF-1.7\ntruncated", 422),
        ("application/pdf", image("PNG"), 422),
    ]:
        result = await post(api, headers, data, mime)
        assert result.status_code == expected
    assert (await api.get("study-notes", headers=headers)).json() == []


@pytest.mark.parametrize("data", [pdf(""), b"%PDF-1.7\ncorrupt\n%%EOF"])
async def test_failed_pdf(api, payload, data):
    headers, _ = await account(api, payload)
    doc = await accepted(api, headers, data)
    assert doc["status"] == "FAILED" and "PDF" in doc["failure_reason"]
    assert doc["generated_question_count"] == 0 and doc["preview"] == []


valid = question("What is 2 + 2?", ["4", "3", "5", "6"], 0, "Two pairs total four.")


@pytest.mark.parametrize(
    "bad",
    [
        {"option_a": " 3 "},
        {"option_b": ""},
        {"difficulty": True},
        {"difficulty": 4},
        {"difficulty": 0},
        {"correct_option": "E"},
        {"category": "GK"},
        {"source_type": "BUILTIN"},
        {"explanation": " "},
        {"question_text": ""},
        {"option_e": "extra"},
    ],
)
def test_malformed(bad):
    with pytest.raises(ValidationError):
        Quiz.model_validate({"questions": [{**valid, **bad}]})


async def test_bad_output_atomic(api, payload, monkeypatch):
    async def malformed(self, note):
        return {"questions": [valid, {**valid, "difficulty": "2"}]}

    monkeypatch.setattr(OfflineProvider, "generate", malformed)
    headers, _ = await account(api, payload)
    doc = await accepted(api, headers, pdf())
    assert doc["status"] == "FAILED" and "invalid" in doc["failure_reason"]
    assert (await api.get("sync/pull", headers=headers)).json()["question_bank"] == []


def live(settings):
    return settings.model_copy(
        update=dict(
            mock_llm=False,
            gemini_api_key=SecretStr(uuid4().hex),
            ai_daily_cents=100,
            ai_attempt_cents=10,
        )
    )


@pytest.mark.parametrize("mime", ["image/png", "application/pdf"])
async def test_vision_adapter(settings, monkeypatch, mime):
    config = live(settings)
    data = image("PNG") if mime == "image/png" else pdf("")

    async def respond(self, url, *, headers, json):
        assert headers["x-goog-api-key"] == config.gemini_api_key.get_secret_value()
        assert "?" not in url and url.endswith("/interactions")
        assert json["model"] == "gemini-3.5-flash-lite" and not json["store"]
        assert json["generation_config"]["thinking_level"] == "minimal"
        assert json["response_format"]["schema"]["additionalProperties"] is False
        part = json["input"][0]
        assert part["data"] == base64.b64encode(data).decode()
        if mime == "application/pdf":
            assert part["resolution"] == "low" and part["type"] == "document"
        return httpx.Response(
            200,
            json={
                "status": "completed",
                "steps": [{"content": [{"type": "text", "text": response}]}],
            },
        )

    response = json.dumps({"questions": [valid]})
    monkeypatch.setattr(httpx.AsyncClient, "post", respond)
    result = await provider_for(config).generate(inspect_upload(data, mime))
    assert Quiz.model_validate(result).questions[0].model_dump() == valid


@pytest.mark.parametrize("cause", [429, 503, "timeout", "malformed", "long", 401])
async def test_provider_failures(settings, monkeypatch, cause):
    calls = []

    async def respond(*args, **kwargs):
        calls.append(True)
        if cause == "timeout":
            raise httpx.ReadTimeout("private")
        if isinstance(cause, int):
            return httpx.Response(cause, text="private")
        text = (
            "private"
            if cause == "malformed"
            else json.dumps({"questions": [dict(valid, explanation="x" * 401)]})
        )
        return httpx.Response(
            200,
            json={"status": "completed", "steps": [{"content": [{"type": "text", "text": text}]}]},
        )

    monkeypatch.setattr(httpx.AsyncClient, "post", respond)
    with pytest.raises(ProviderFailure) as caught:
        await provider_for(live(settings)).generate(pdf())
    assert "private" not in str(caught.value)
    assert len(calls) == (2 if cause in [429, 503, "timeout"] else 1)


async def test_interrupted_job_retry(api, payload):
    headers, owner = await account(api, payload)
    sessions = api._transport.app.state.sessions
    async with sessions.begin() as db:
        ids = [uuid4(), uuid4()]
        for key, minutes in zip(ids, [11, 1], strict=True):
            db.add(
                StudyDocument(
                    id=key,
                    user_id=UUID(owner),
                    original_filename="A.pdf",
                    mime_type="application/pdf",
                    file_size=1,
                    created_at=datetime.now(UTC) - timedelta(minutes=minutes),
                )
            )
    await sweep(sessions)
    await sweep(sessions)
    rows = (await api.get("study-notes", headers=headers)).json()
    assert rows[0]["status"] == "PROCESSING"
    assert rows[1]["status"] == "FAILED" and "retry" in rows[1]["failure_reason"]


async def test_quota_isolation(api, payload):
    state = api._transport.app.state
    state.config = state.config.model_copy(update={"upload_user_day": 1, "upload_global_day": 2})
    a, _ = await account(api, payload)
    b, _ = await account(api, dict(payload, email="second@example.com"))
    assert (await post(api, a, pdf())).status_code == 202
    denied = await post(api, a, pdf())
    assert denied.status_code == 429 and int(denied.headers["retry-after"]) > 0
    assert (await post(api, b, pdf())).status_code == 202
    c, _ = await account(api, dict(payload, email="third@example.com"))
    assert (await post(api, c, pdf())).status_code == 429


async def test_atomic_budget(api, payload, monkeypatch):
    state = api._transport.app.state
    state.config = live(state.config).model_copy(update={"ai_daily_cents": 20})
    state.quiz_provider = provider_for(state.config)

    async def reject(*args):
        raise ProviderFailure("private")

    monkeypatch.setattr(state.quiz_provider, "generate", reject)
    headers, _ = await account(api, payload)
    results = await asyncio.gather(post(api, headers, pdf()), post(api, headers, pdf()))
    assert sorted(r.status_code for r in results) == [202, 429]
    (doc,) = (await api.get("study-notes", headers=headers)).json()
    assert doc["status"] == "FAILED" and "private" not in doc["failure_reason"]


async def test_auth_ip_and_account_caps(settings, payload):
    app = create_app(settings.model_copy(update={"auth_user_day": 1, "auth_ip_day": 2}))

    def client(ip):
        return httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app, client=(ip, 42)), base_url="http://test/api/v1/"
        )

    data = {k: payload[k] for k in ["email", "password"]}
    async with app.router.lifespan_context(app), client("192.0.2.1") as a, client("192.0.2.2") as b:
        assert (await a.post("auth/login", json=data)).status_code == 401
        assert (
            await b.post("auth/login", json=dict(data, email=data["email"].upper()))
        ).status_code == 429
        assert (
            await a.post("auth/login", json=dict(data, email="two@example.com"))
        ).status_code == 401
        assert (
            await a.post(
                "auth/login",
                headers={"X-Forwarded-For": "192.0.2.9"},
                json=dict(data, email="three@example.com"),
            )
        ).status_code == 429


async def test_live_minor_rejected_before_processing(api, payload):
    state = api._transport.app.state
    state.config = live(state.config)
    headers, _ = await account(api, dict(payload, age=17))
    assert (await post(api, headers, pdf())).status_code == 403
    assert (await api.get("study-notes", headers=headers)).json() == []


async def test_upload_ip_day(api, payload):
    state = api._transport.app.state
    state.config = state.config.model_copy(update={"upload_ip_day": 1})
    a, _ = await account(api, payload)
    b, _ = await account(api, dict(payload, email="next@example.org"))
    assert (await post(api, a, pdf())).status_code == 202
    assert (await post(api, b, pdf())).status_code == 429


def test_live_mode_fails_closed(settings):
    from app.core.config import Settings

    for extra in (
        {"mock_llm": False},
        {"cors_origins": ["*"]},
        {"mock_llm": False, "gemini_api_key": SecretStr(uuid4().hex)},
    ):
        with pytest.raises(ValidationError):
            Settings(_env_file=None, **{**settings.model_dump(), **extra})
