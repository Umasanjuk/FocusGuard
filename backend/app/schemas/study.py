from datetime import datetime
from typing import Annotated, Literal, Self
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, StringConstraints, model_validator

type Option = Annotated[str, StringConstraints(min_length=1, max_length=240)]


class MCQ(BaseModel):
    model_config = ConfigDict(
        extra="forbid", strict=True, str_strip_whitespace=True, from_attributes=True
    )
    question_text: str = Field(min_length=1, max_length=600)
    option_a: Option
    option_b: Option
    option_c: Option
    option_d: Option
    correct_option: Literal["A", "B", "C", "D"]
    difficulty: int = Field(ge=1, le=3)
    explanation: str = Field(min_length=1, max_length=400)
    category: Literal["STUDY_NOTES"]
    source_type: Literal["AI_STUDY_NOTE"]

    @model_validator(mode="after")
    def validate_content(self) -> Self:
        values = (self.option_a, self.option_b, self.option_c, self.option_d)
        if len({" ".join(v.casefold().split()) for v in values}) != 4:
            raise ValueError("Expected four distinct options")
        if any("\x00" in v for v in (*values, self.question_text, self.explanation)):
            raise ValueError("Invalid character")
        return self


class Quiz(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    questions: list[MCQ] = Field(min_length=1, max_length=10)


class StudyQuestion(MCQ):
    id: UUID
    document_id: UUID
    user_id: UUID
    server_updated_at: datetime


class Accepted(BaseModel):
    document_id: UUID
    status: Literal["PROCESSING"] = "PROCESSING"


class Document(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    original_filename: str
    mime_type: str
    file_size: int
    status: Literal["PROCESSING", "READY", "FAILED"]
    failure_reason: str | None
    generated_question_count: int
    created_at: datetime
    updated_at: datetime
    preview: list[StudyQuestion] = Field(default_factory=list)
