from typing import Annotated
from uuid import UUID, uuid4

from anyio import to_thread
from fastapi import APIRouter, BackgroundTasks, HTTPException, Query, Request
from sqlalchemy import select
from starlette.datastructures import UploadFile
from starlette.formparsers import MultiPartException, MultiPartParser

from app.models import Question, StudyDocument
from app.schemas.study import Accepted, Document, StudyQuestion
from app.services.quotas import reserve_upload, throttle
from app.services.study import FORMATS, MAX_BYTES, Unreadable, inspect_upload, process

from .deps import CurrentUser, Database

router = APIRouter(prefix="/study-notes", tags=["Study notes"])


class TooLarge(MultiPartException):
    pass


async def bounded_stream(request: Request):
    # Include multipart framing in the transport cap, even for chunked uploads.
    remaining = MAX_BYTES + 64 * 1024
    async for chunk in request.stream():
        remaining -= len(chunk)
        if remaining < 0:
            raise TooLarge("Upload too large")
        yield chunk


async def read_upload(request: Request) -> tuple[str, str, bytes]:
    if (
        request.headers.get("content-type", "").partition(";")[0].strip().lower()
        != "multipart/form-data"
    ):
        raise HTTPException(415, "Expected multipart/form-data")
    parser = MultiPartParser(request.headers, bounded_stream(request), max_files=1, max_fields=0)
    try:
        form = await parser.parse()
    except TooLarge as exc:
        raise HTTPException(413, "Upload too large") from exc
    except (MultiPartException, ValueError) as exc:
        raise HTTPException(422, "Expected one file part") from exc
    try:
        file = form.get("file")
        if not isinstance(file, UploadFile):
            raise HTTPException(422, "Expected one file part named file")
        return await read_file(file)
    finally:
        await form.close()


async def read_file(file: UploadFile) -> tuple[str, str, bytes]:
    mime = file.content_type
    filename = (file.filename or "").replace("\\", "/").split("/")[-1].strip()
    if not filename or len(filename) > 255 or not filename.isprintable():
        raise HTTPException(422, "Invalid filename")
    if mime not in FORMATS and mime != "application/pdf":
        raise HTTPException(415, "Expected PDF, PNG, JPEG or WebP")
    if file.size is not None and file.size > MAX_BYTES:
        raise HTTPException(413, "File exceeds 10 MiB")
    data = await file.read(MAX_BYTES + 1)
    if len(data) > MAX_BYTES:
        raise HTTPException(413, "File exceeds 10 MiB")
    return filename, mime, data


@router.post(
    "/upload",
    status_code=202,
    openapi_extra={
        "requestBody": {
            "required": True,
            "content": {
                "multipart/form-data": {
                    "schema": {
                        "type": "object",
                        "required": ["file"],
                        "properties": {"file": {"type": "string", "format": "binary"}},
                    }
                }
            },
        }
    },
)
async def upload(
    request: Request, background: BackgroundTasks, user: CurrentUser, db: Database
) -> Accepted:
    if not request.app.state.config.mock_llm and user.age < 18:
        raise HTTPException(403, "Live study uploads are unavailable for this profile")
    owner = user.id
    await db.rollback()  # release the auth connection before streaming the body
    await throttle(request, "upload", str(owner))
    filename, mime, data = await read_upload(request)
    try:
        source = await to_thread.run_sync(inspect_upload, data, mime)
    except Unreadable as exc:
        raise HTTPException(422, str(exc)) from exc
    await reserve_upload(db, request.app.state)
    key = uuid4()
    db.add(
        StudyDocument(
            id=key, user_id=owner, original_filename=filename, mime_type=mime, file_size=len(data)
        )
    )
    await db.commit()
    state = request.app.state
    background.add_task(process, state.sessions, key, source, state.quiz_provider)
    return Accepted(document_id=key)


async def documents(db: Database, owner: UUID, query) -> list[Document]:
    rows = await db.scalars(query.where(StudyDocument.user_id == owner))
    docs = {row.id: Document.model_validate(row) for row in rows}
    if docs:
        questions = await db.scalars(
            select(Question)
            .where(Question.user_id == owner, Question.document_id.in_(docs.keys()))
            .order_by(Question.server_updated_at)
        )
        for q in questions:
            doc = docs[q.document_id]
            if doc.status == "READY" and len(doc.preview) < 3:
                doc.preview.append(StudyQuestion.model_validate(q))
    return list(docs.values())


@router.get("")
async def list_notes(
    user: CurrentUser,
    db: Database,
    limit: Annotated[int, Query(ge=1, le=100)] = 25,
    offset: Annotated[int, Query(ge=0)] = 0,
) -> list[Document]:
    return await documents(
        db,
        user.id,
        select(StudyDocument)
        .order_by(StudyDocument.created_at.desc(), StudyDocument.id)
        .limit(limit)
        .offset(offset),
    )


@router.get("/{document_id}")
async def detail(document_id: UUID, user: CurrentUser, db: Database) -> Document:
    result = await documents(
        db, user.id, select(StudyDocument).where(StudyDocument.id == document_id)
    )
    if not result:
        raise HTTPException(404, "Document not found")
    return result[0]
