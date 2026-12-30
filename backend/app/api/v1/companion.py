"""Account-local reporting and compact read-only companion rules."""

from collections import Counter
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

from fastapi import APIRouter
from sqlalchemy import func, select

from app.models import AppLimit, DailyUsageLog, FocusSchedule, Question, ScheduleApp, UnlockAttempt
from app.services.study_insights import study_insights

from .deps import CurrentUser, Database

router = APIRouter(tags=["Companion"])


def local_now(zone: str):
    return datetime.now(ZoneInfo(zone))


def effective(rule, today):
    if rule.next_date and rule.next_date <= today:
        return rule.next_active, rule.next_minutes
    return rule.is_active, rule.daily_limit_minutes


def in_window(schedule, now):
    start, end = schedule.start_time_hhmm, schedule.end_time_hhmm
    t = now.time()
    overnight = start > end
    day = now - timedelta(days=int(overnight and t < end))
    inside = (t >= start or t < end) if overnight else start <= t < end
    return inside and str(day.isoweekday()) in schedule.days_of_week.split(",")


@router.get("/rules/active")
async def active(user: CurrentUser, db: Database):
    now = local_now(user.timezone)
    limits = {}
    targets = {}
    for rule in await db.scalars(
        select(AppLimit)
        .where(AppLimit.user_id == user.id, AppLimit.deleted_at.is_(None))
        .order_by(AppLimit.package_name)
    ):
        enabled, minutes = effective(rule, now.date())
        targets[rule.id] = rule.package_name
        if enabled:
            limits[rule.package_name] = dict(
                package_name=rule.package_name, domains=rule.domains, daily_limit_minutes=minutes
            )
    windows = {}
    for schedule, limit_id in await db.execute(
        select(FocusSchedule, ScheduleApp.limit_id)
        .join(ScheduleApp)
        .where(
            FocusSchedule.user_id == user.id,
            FocusSchedule.is_enabled,
            FocusSchedule.deleted_at.is_(None),
            ScheduleApp.deleted_at.is_(None),
        )
        .order_by(FocusSchedule.id, ScheduleApp.limit_id)
    ):
        if limit_id in targets and in_window(schedule, now):
            window = windows.setdefault(
                schedule.id,
                dict(
                    id=schedule.id,
                    title=schedule.title,
                    strict_lock=schedule.strict_lock,
                    start=schedule.start_time_hhmm.strftime("%H:%M"),
                    end=schedule.end_time_hhmm.strftime("%H:%M"),
                    packages=[],
                ),
            )
            window["packages"].append(targets[limit_id])
    return dict(
        timezone=user.timezone,
        app_limits=list(limits.values()),
        focus_schedules=list(windows.values()),
    )


@router.get("/analytics/insights")
async def insights(user: CurrentUser, db: Database):
    now = local_now(user.timezone)
    today = now.date()
    start = today - timedelta(days=6)
    d = DailyUsageLog
    a = UnlockAttempt
    watched = Counter()
    complete = {}
    budgets = {}
    for rule in await db.scalars(
        select(AppLimit).where(AppLimit.user_id == user.id, AppLimit.deleted_at.is_(None))
    ):
        active, minutes = effective(rule, today)
        if active:
            budgets[rule.package_name] = minutes * 60
    rows = await db.execute(
        select(d.usage_date, d.package_name, d.used_seconds, d.is_partial).where(
            d.user_id == user.id,
            d.package_name.in_(budgets),
            d.usage_date.between(start - timedelta(days=7), today),
        )
    )
    for day, pkg, seconds, partial in rows:
        if day >= start:
            watched[pkg] += seconds
        if not partial:
            complete[day, pkg] = seconds
    saved = sum(
        complete[day - timedelta(days=7), pkg] - seconds
        for (day, pkg), seconds in complete.items()
        if day >= start and (day - timedelta(days=7), pkg) in complete
    )
    # An unfinished today does not erase a streak through yesterday.
    streak = 0
    expected = today - timedelta(days=1)
    daily = (
        select(
            d.usage_date,
            func.bool_and(
                (~d.is_partial)
                & (d.used_seconds <= AppLimit.daily_limit_minutes * 60)
                & (d.extensions_count == 0)
                & (~d.is_hard_locked)
            ),
        )
        .join(AppLimit, (AppLimit.user_id == d.user_id) & (AppLimit.package_name == d.package_name))
        .where(d.user_id == user.id, d.package_name.in_(budgets), d.usage_date < today)
        .group_by(d.usage_date)
        .order_by(d.usage_date.desc())
    )
    for day, focused in await db.execute(daily):
        if day != expected or not focused:
            break
        streak += 1
        expected -= timedelta(days=1)
    grades = {level: dict(attempts=0, correct=0, accuracy=None) for level in (1, 2, 3)}
    nights = Counter()
    beginning = now.replace(hour=0, minute=0, second=0, microsecond=0) - timedelta(days=6)
    for level, correct, stamp in await db.execute(
        select(Question.difficulty, a.is_correct, a.attempted_at)
        .join(Question)
        .where(a.user_id == user.id, a.attempted_at.between(beginning, now))
    ):
        grade = grades[level]
        grade["attempts"] += 1
        grade["correct"] += int(correct)
        grade["accuracy"] = round(grade["correct"] / grade["attempts"], 4)
        local = stamp.astimezone(now.tzinfo)
        if local.hour >= 23 or local.hour < 4:
            nights[(local - timedelta(hours=4)).date()] += 1
    return dict(
        timezone=user.timezone,
        week_start=start,
        week_end=today,
        weekly_time_saved_seconds=max(0, saved),
        top_restricted_apps=[
            dict(package_name=k, used_seconds=v) for k, v in watched.most_common(5)
        ],
        quiz_accuracy=grades,
        current_focus_streak=streak,
        study=await study_insights(db, user.id, now),
        late_night_flags=[dict(night=k, attempts=v) for k, v in sorted(nights.items()) if v >= 2],
    )
