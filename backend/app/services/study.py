import asyncio
import logging
import re
from io import BytesIO
from threading import Lock
from uuid import UUID, uuid4

import pymupdf as fitz
from anyio import to_thread
from PIL import Image
from sqlalchemy.ext.asyncio import async_sessionmaker

from app.models import Question, StudyDocument
from app.schemas.study import Quiz
from app.services.quiz_provider import ImageNote, Provider

MAX_BYTES = 10 * 1024 * 1024
FORMATS = {"image/png": "PNG", "image/jpeg": "JPEG", "image/webp": "WEBP"}
_pdf_lock = Lock()
logger = logging.getLogger(__name__)


class Unreadable(ValueError):
    pass


def inspect_upload(data: bytes, mime: str) -> bytes | ImageNote:
    if mime == "application/pdf":
        if not re.match(rb"%PDF-[12]\.\d\s", data) or b"%%EOF" not in data[-1024:]:
            raise Unreadable("Invalid PDF header or missing end marker.")
        return data
    try:
        with Image.open(BytesIO(data), formats=[FORMATS[mime]]) as image:
            w, h = image.size
            if w * h > 16_000_000 or getattr(image, "is_animated", False):
                raise Unreadable("Use a single image up to 16 megapixels.")
            image.verify()
        with Image.open(BytesIO(data), formats=[FORMATS[mime]]) as image:
            image.load()
    except Unreadable:
        raise
    except Exception as exc:
        raise Unreadable("Damaged image or mismatched media type.") from exc
    return ImageNote(data, mime, w, h)


def extract_pdf(data: bytes, native: bool = False) -> str | bytes:
    # PyMuPDF calls must never run concurrently in the same process.
    try:
        with _pdf_lock, fitz.open(stream=data, filetype="pdf") as pdf:
            if not pdf.is_pdf or pdf.is_repaired or pdf.needs_pass:
                raise Unreadable("PDF is damaged or password protected.")
            if len(pdf) > 100:
                raise Unreadable("Split the PDF into documents of up to 100 pages.")
            if native:
                return data
            pages = []
            length = 0
            for page in pdf:
                content = " ".join(page.get_text("text").split())
                length += len(content)
                if length > 32000:
                    raise Unreadable("Split the PDF into sections under 32,000 characters.")
                pages.append(content)
            text = " ".join(pages).strip()
            if not text:
                raise Unreadable("No readable text in PDF. Upload a text PDF or an image.")
            return text
    except Unreadable:
        raise
    except Exception as exc:
        raise Unreadable("Cannot read PDF. Check for corruption or encryption.") from exc


async def finish(sessions: async_sessionmaker, key: UUID, quiz: Quiz | None, reason: str | None):
    async with sessions.begin() as db:
        doc = await db.get(StudyDocument, key, with_for_update=True)
        if doc is None or doc.status != "PROCESSING":
            return
        if quiz is None:
            doc.status = "FAILED"
            doc.failure_reason = reason
            return
        db.add_all(
            Question(id=uuid4(), user_id=doc.user_id, document_id=key, **item.model_dump())
            for item in quiz.questions
        )
        doc.generated_question_count = len(quiz.questions)
        doc.status = "READY"


async def process(
    sessions: async_sessionmaker, key: UUID, source: bytes | ImageNote, provider: Provider
):
    reason = "Quiz generation failed. Please try again."
    try:
        note = (
            await to_thread.run_sync(extract_pdf, source, provider.native_pdf)
            if isinstance(source, bytes)
            else source
        )
        async with asyncio.timeout(60):
            raw = await provider.generate(note)
        reason = "The generator returned invalid or incomplete questions."
        quiz = Quiz.model_validate(raw)
        reason = "Could not save the generated questions."
        await finish(sessions, key, quiz, None)
        return
    except Unreadable as exc:
        reason = str(exc)
    except Exception as exc:
        # Neither provider errors nor validation exceptions are safe to expose or log.
        logger.warning("Study document %s failed (%s)", key, type(exc).__name__)
    await finish(sessions, key, None, reason)
