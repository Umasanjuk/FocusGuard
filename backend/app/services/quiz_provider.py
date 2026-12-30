"""Offline and remote adapters share one untrusted output boundary."""

import re
from dataclasses import dataclass
from typing import Protocol

from app.core.config import Settings


@dataclass(frozen=True)
class ImageNote:
    data: bytes
    mime: str
    width: int
    height: int


type Note = str | ImageNote | bytes


class Provider(Protocol):
    native_pdf: bool

    async def generate(self, note: Note) -> object: ...


def question(prompt: str, choices: list[str], index: int, explanation: str) -> dict:
    # The correct choice starts at position zero.
    choices = choices[-index:] + choices[:-index]
    return dict(
        question_text=prompt,
        **dict(zip(("option_a", "option_b", "option_c", "option_d"), choices, strict=True)),
        correct_option="ABCD"[index],
        difficulty=1,
        explanation=explanation,
        category="STUDY_NOTES",
        source_type="AI_STUDY_NOTE",
    )


class OfflineProvider:
    native_pdf = False

    async def generate(self, note: Note) -> object:
        if isinstance(note, ImageNote):
            w, h = note.width, note.height
            return {
                "questions": [
                    question(
                        "Which dimensions match the uploaded study image (width × height in pixels)?",
                        [f"{w + i} × {h + j}" for i, j in [(0, 0), (10, 0), (0, 10), (10, 10)]],
                        (w + h) % 4,
                        f"The {note.mime.split('/')[1].upper()} image is {w} pixels wide and {h} pixels high.",
                    )
                ]
            }
        sentences = re.split(r"(?<=[.!?])\s+", note)
        terms = list(dict.fromkeys(re.findall(r"\w{3,60}", note.casefold())))
        items = []
        for sentence in sentences[:100]:
            excerpt = sentence[:350].strip()
            words = re.findall(r"\b\w{2,60}\b", excerpt)
            if not words:
                continue
            answer = max(words, key=len)
            distractors = [t for t in terms if t != answer.casefold()][:3]
            for filler in ("equilibrium", "frequency", "structure", "transfer", "energy"):
                if filler != answer.casefold() and filler not in distractors:
                    distractors.append(filler)
            blank = re.sub(r"\b" + re.escape(answer) + r"\b", "____", excerpt, flags=re.I)
            items.append(
                question(
                    f"Complete the passage from your notes. {blank}",
                    [answer, *distractors[:3]],
                    len(answer) % 4,
                    excerpt,
                )
            )
            if len(items) == 5:
                break
        return {"questions": items}


def provider_for(settings: Settings) -> Provider:
    if settings.mock_llm:
        return OfflineProvider()
    from app.services.gemini import GeminiProvider

    return GeminiProvider(settings)
