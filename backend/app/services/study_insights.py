"""Seven account-local calendar dates. Merge focus intervals on the UTC timeline."""

from collections import Counter
from datetime import UTC, datetime, timedelta

from sqlalchemy import select

from app.models import StudySession


def intervals(row):
    remaining = row.actual_focus_seconds * 1000
    start = row.started_at_utc_ms
    for _ in range(row.cycles):
        if remaining <= 0:
            break
        length = min(remaining, row.focus_minutes * 60000)
        yield start, min(start + length, row.ended_at_utc_ms)
        remaining -= length
        start += length + row.break_minutes * 60000


def summarize(rows, now):
    midnight = now.replace(hour=0, minute=0, second=0, microsecond=0)
    lower = int((midnight - timedelta(days=6)).timestamp() * 1000)
    upper = int(now.timestamp() * 1000)
    spans = []
    pure = {}
    counts = Counter()
    strikes = correct = answers = 0
    unknown = False
    for row in rows:
        if row.ended_at_utc_ms > upper:
            continue
        day = datetime.fromtimestamp(row.ended_at_utc_ms / 1000, UTC).astimezone(now.tzinfo).date()
        clean = (
            row.status == "COMPLETED"
            and row.timing_integrity == "MONOTONIC"
            and row.strike_tracking_available
            and not row.distraction_strikes
        )
        pure[day] = pure.get(day, True) and clean
        if row.ended_at_utc_ms < lower:
            continue
        counts[row.status] += 1
        unknown |= not row.strike_tracking_available
        strikes += row.distraction_strikes
        correct += row.recall_correct
        answers += row.recall_total
        if row.timing_integrity == "MONOTONIC":
            for start, end in intervals(row):
                if end > lower:
                    spans.append(
                        (max(start, lower), start, str(row.id), end, row.mode_id, row.subject_tag)
                    )
    modes = Counter()
    subjects = Counter()
    cursor = lower
    for start, _, _, end, mode, subject in sorted(spans):
        delta = end - max(start, cursor)
        if delta > 0:
            modes[mode] += delta
            subjects[subject] += delta
            cursor = end
    seconds = sum(modes.values()) // 1000
    day = now.date()
    if day not in pure:
        day -= timedelta(days=1)
    streak = 0
    while pure.get(day):
        streak += 1
        day -= timedelta(days=1)
    return dict(
        weekly_focus_seconds=seconds,
        weekly_study_hours=round(seconds / 3600, 2),
        completed_sessions=counts["COMPLETED"],
        abandoned_sessions=counts["ABANDONED"],
        pure_focus_streak=streak,
        best_focus_mode=max(modes, key=modes.get) if modes else None,
        distraction_strikes=None if unknown else strikes,
        recall_accuracy_percent=round(100 * correct / answers, 2) if answers else None,
        top_subject=max(subjects, key=subjects.get) if subjects else None,
    )


async def study_insights(db, owner, now):
    rows = await db.scalars(select(StudySession).where(StudySession.user_id == owner))
    return summarize(rows, now)
