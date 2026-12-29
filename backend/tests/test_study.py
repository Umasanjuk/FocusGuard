import base64
import json
from io import BytesIO
from uuid import UUID, uuid4

import httpx
import pymupdf as fitz
import pytest
from PIL import Image
from pydantic import SecretStr, ValidationError
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from app.models import Question
from app.schemas.study import Quiz
from app.services.quiz_provider import OfflineProvider, provider_for, question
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


async def test_vision_adapter(settings, monkeypatch):
    config = settings.model_copy(
        update=dict(
            mock_llm=False,
            llm_api_key=SecretStr("test-only"),
            llm_endpoint="https://example.invalid/quiz",
            llm_model="vision",
        )
    )
    data = image("PNG")

    async def respond(self, url, *, headers, json):
        assert url == config.llm_endpoint
        assert headers["Authorization"] == "Bearer test-only"
        content = json["messages"][1]["content"]
        assert (
            content[0]["image_url"]["url"]
            == "data:image/png;base64," + base64.b64encode(data).decode()
        )
        return httpx.Response(
            200,
            request=httpx.Request("POST", url),
            json={"choices": [{"message": {"content": response}}]},
        )

    response = json.dumps({"questions": [valid]})
    monkeypatch.setattr(httpx.AsyncClient, "post", respond)
    result = await provider_for(config).generate(inspect_upload(data, "image/png"))
    assert Quiz.model_validate(result).questions[0].model_dump() == valid
