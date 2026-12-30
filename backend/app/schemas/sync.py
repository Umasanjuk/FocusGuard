from datetime import date, time
from typing import Annotated, Literal, Self
from uuid import UUID

from pydantic import (
    UUID4,
    AwareDatetime,
    BaseModel,
    BeforeValidator,
    ConfigDict,
    Field,
    StrictBool,
    StrictInt,
    field_serializer,
    field_validator,
    model_validator,
)

from app.schemas.auth import ImmutableProfileError
from app.schemas.study import StudyQuestion


class SyncForbidden(Exception):
    """Authenticated user has no write or reference rights."""


class SyncConflict(Exception):
    """Cannot apply the supplied record to the current account state."""


Package = Annotated[
    str, Field(min_length=1, max_length=255, pattern=r"^[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)*$")
]
Minutes = Annotated[StrictInt, Field(ge=1, le=1440)]
Seconds = Annotated[StrictInt, Field(ge=0, le=2147483647)]
Lives = Annotated[StrictInt, Field(ge=0, le=3)]


def sqlite_flag(value: object) -> object:
    if type(value) is int and value in (0, 1):
        return bool(value)
    return value


Flag = Annotated[StrictBool, BeforeValidator(sqlite_flag)]


class Record(BaseModel):
    model_config = ConfigDict(extra="forbid", from_attributes=True)
    id: UUID4
    user_id: UUID4 | None = None
    server_updated_at: AwareDatetime | None = None

    @model_validator(mode="before")
    @classmethod
    def local_metadata(cls, values: object) -> object:
        if isinstance(values, dict):
            if {"age", "protection_mode", "is_onboarding_complete", "user_profile"} & values.keys():
                raise ImmutableProfileError
            if values.get("sync_status", "PENDING") != "PENDING":
                raise ValueError("Only pending rows may be pushed")
            return {
                k: v
                for k, v in values.items()
                if k not in {"updated_at", "created_at", "sync_status"}
            }
        return values


class Rule(Record):
    deleted_at: AwareDatetime | None = None


class Removal(Record):
    deleted_at: AwareDatetime


class Limit(Rule):
    domains: list[
        Annotated[
            str,
            Field(max_length=253, pattern=r"^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$"),
        ]
    ] = Field(default_factory=list, max_length=32)
    package_name: Package
    app_label: str = Field(min_length=1, max_length=255)
    daily_limit_minutes: Minutes
    extension_minutes: Literal[5, 10] = 5
    max_daily_lives: Literal[3] = 3
    cooldown_seconds: Literal[30] = 30
    next_date: date | None = None
    next_minutes: Minutes | None = None
    next_extension: Literal[5, 10] | None = None
    next_active: Flag | None = None
    is_active: Flag = True

    @model_validator(mode="before")
    @classmethod
    def strip_device(cls, v: object) -> object:
        return (
            {k: x for k, x in v.items() if k not in {"tracking_since_ms", "observed_until_ms"}}
            if isinstance(v, dict)
            else v
        )

    @model_validator(mode="after")
    def validate_rule(self) -> Self:
        fields = (self.next_date, self.next_minutes, self.next_extension, self.next_active)
        if not self.app_label.strip() or sum(x is not None for x in fields) not in (0, 4):
            raise ValueError("Invalid label or incomplete next-day rule")
        return self


class Schedule(Rule):
    title: str = Field(min_length=1, max_length=120)
    start_time_hhmm: time
    end_time_hhmm: time
    days_of_week: str = Field(pattern=r"^[1-7](,[1-7]){0,6}$")
    strict_lock: Flag = True
    is_enabled: Flag = True

    @field_validator("start_time_hhmm", "end_time_hhmm")
    @classmethod
    def minute(cls, t: time) -> time:
        if t.tzinfo or t.second or t.microsecond:
            raise ValueError("Expected local HH:mm")
        return t

    @field_serializer("start_time_hhmm", "end_time_hhmm", when_used="json")
    def hhmm(self, t: time) -> str:
        return t.strftime("%H:%M")

    @model_validator(mode="after")
    def interval(self) -> Self:
        if self.start_time_hhmm == self.end_time_hhmm or not self.title.strip():
            raise ValueError("Invalid schedule")
        return self


class Link(Rule):
    schedule_id: UUID4
    limit_id: UUID4


class Day(Record):
    package_name: Package
    usage_date: date


class Usage(Day):
    used_seconds: Seconds
    used_remainder_ms: StrictInt = Field(default=0, ge=0, le=999)
    is_partial: Flag = False
    lives_remaining: Lives = 3
    is_hard_locked: Flag = False
    cooldown_until_utc: AwareDatetime | None = None
    granted_extension_seconds: Seconds = 0
    extensions_count: Seconds = 0


class UsagePush(Usage):
    pending_attempt_id: UUID4 | None = None
    pending_question_id: UUID4 | None = None

    @model_validator(mode="before")
    @classmethod
    def strip_device(cls, v: object) -> object:
        return (
            {
                k: x
                for k, x in v.items()
                if k not in {"overrun_ms", "cooldown_boot", "cooldown_elapsed_ms"}
            }
            if isinstance(v, dict)
            else v
        )


class Attempt(Day):
    question_id: UUID4
    selected_option: Literal["A", "B", "C", "D"]
    attempted_ms: StrictInt = Field(ge=0, le=253402300799999)
    is_correct: Flag | None = None
    extension_granted_minutes: Literal[0, 5, 10] | None = None
    lives_after_attempt: Lives | None = None

    @model_validator(mode="before")
    @classmethod
    def strip_device(cls, v: object) -> object:
        if not isinstance(v, dict):
            return v
        if v.get("deleted_at") is not None:
            raise SyncForbidden
        return {
            k: x
            for k, x in v.items()
            if k not in {"elapsed_ms", "boot_count", "attempted_at", "deleted_at"}
        }


class StudyHistory(Record):
    status: Literal["COMPLETED", "ABANDONED"]
    subject_tag: str = Field(min_length=1, max_length=64, pattern=r"\S")
    mode_id: str = Field(min_length=1, max_length=64, pattern=r"\S")
    preset: str = Field(min_length=1, max_length=64, pattern=r"\S")
    timing_integrity: Literal["MONOTONIC", "UNVERIFIED"]
    started_at_utc_ms: StrictInt = Field(ge=0, le=253370764800000)
    ended_at_utc_ms: StrictInt = Field(ge=0, le=253370764800000)
    focus_minutes: StrictInt = Field(ge=5, le=180)
    cycles: StrictInt = Field(ge=1, le=8)
    break_minutes: StrictInt = Field(ge=0, le=60)
    planned_focus_seconds: Seconds
    actual_focus_seconds: Seconds
    strike_tracking_available: Flag
    distraction_strikes: Seconds
    recall_total: Lives
    recall_correct: Lives

    @model_validator(mode="after")
    def validate_history(self) -> Self:
        focus = self.focus_minutes * 60
        planned = focus * self.cycles
        duration = self.ended_at_utc_ms - self.started_at_utc_ms
        if self.planned_focus_seconds != planned or not 0 <= self.actual_focus_seconds <= planned:
            raise ValueError("Invalid focus duration")
        breaks = max(0, (self.actual_focus_seconds - 1) // focus)
        if (
            duration < 0
            or duration + 5000
            < (self.actual_focus_seconds + breaks * self.break_minutes * 60) * 1000
        ):
            raise ValueError("Invalid time range")
        if self.status == "COMPLETED" and (
            self.actual_focus_seconds != planned or self.timing_integrity != "MONOTONIC"
        ):
            raise ValueError("Completion requires verified focus")
        if self.recall_correct > self.recall_total or (
            self.status == "ABANDONED" and self.recall_total
        ):
            raise ValueError("Invalid recall totals")
        if not self.strike_tracking_available and self.distraction_strikes:
            raise ValueError("Unknown strike count")
        return self


class LimitPush(Limit):
    reactivate: StrictBool = Field(default=False, exclude=True)

    @model_validator(mode="after")
    def explicit_revision(self) -> Self:
        if self.reactivate and (self.deleted_at is not None or self.server_updated_at is None):
            raise ValueError("Restore requires the observed tombstone revision")
        return self


class Push(BaseModel):
    model_config = ConfigDict(extra="forbid")
    user_id: UUID4 | None = None
    device_id: UUID4 | None = None
    app_limits: list[LimitPush | Removal] = Field(default_factory=list, max_length=200)
    focus_schedules: list[Schedule | Removal] = Field(default_factory=list, max_length=200)
    schedule_apps: list[Link | Removal] = Field(default_factory=list, max_length=200)
    daily_usage_logs: list[UsagePush] = Field(default_factory=list, max_length=200)
    study_sessions: list[StudyHistory] = Field(default_factory=list, max_length=200)
    unlock_attempts: list[Attempt] = Field(default_factory=list, max_length=200)

    @model_validator(mode="before")
    @classmethod
    def no_profile(cls, v: object) -> object:
        if isinstance(v, dict) and {
            "profile",
            "user_profile",
            "age",
            "protection_mode",
            "is_onboarding_complete",
        }.intersection(v):
            raise ImmutableProfileError
        return v

    def rows(self) -> list[Record]:
        return [
            *self.app_limits,
            *self.focus_schedules,
            *self.schedule_apps,
            *self.daily_usage_logs,
            *self.unlock_attempts,
            *self.study_sessions,
        ]

    @model_validator(mode="after")
    def batch(self) -> Self:
        rows = self.rows()
        if not 1 <= len(rows) <= 200 or len({r.id for r in rows}) != len(rows):
            raise ValueError("Send 1–200 distinct pending IDs")
        return self


class Receipt(BaseModel):
    accepted_ids: list[UUID]
    id_remappings: dict[UUID, UUID]


class Delta(BaseModel):
    has_more: bool | None = None
    question_bank: list[StudyQuestion]
    next_cursor: AwareDatetime
    app_limits: list[Limit]
    focus_schedules: list[Schedule]
    schedule_apps: list[Link]
    daily_usage_logs: list[Usage]
    unlock_attempts: list[Attempt]
    study_sessions: list[StudyHistory]
