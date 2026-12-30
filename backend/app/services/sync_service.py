from datetime import UTC, datetime, timedelta

from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import (
    AppLimit,
    DailyUsageLog,
    FocusSchedule,
    Question,
    ScheduleApp,
    StudySession,
    UnlockAttempt,
    UserProfile,
)
from app.schemas.study import StudyQuestion
from app.schemas.sync import (
    Attempt,
    Delta,
    Limit,
    Link,
    Push,
    Receipt,
    Removal,
    Rule,
    Schedule,
    StudyHistory,
    SyncConflict,
    SyncForbidden,
    Usage,
)

from .sync_store import SyncStore, Table


class SyncService:
    def __init__(self, db: AsyncSession, user: UserProfile):
        self.db = db
        self.user = user
        self.store = SyncStore(db, user.id)

    async def rule(self, table: Table, item: Rule | Removal):
        key = {}
        deleting = item.deleted_at is not None
        if isinstance(item, Limit):
            key["package_name"] = item.package_name
        if isinstance(item, Link):
            key["schedule_id"] = await self.store.reference(
                FocusSchedule, item.schedule_id, deleting=deleting
            )
            key["limit_id"] = await self.store.reference(AppLimit, item.limit_id, deleting=deleting)
        old = await self.store.identify(table, item.id, **key)
        if deleting:
            if old is None:
                # A rule can be created and removed entirely offline. Persist
                # its final tombstone without ever publishing an active rule.
                if isinstance(item, Removal) or item.server_updated_at is not None:
                    raise SyncConflict("Unknown deletion target")
                values = item.model_dump(exclude={"id", "user_id", "server_updated_at"})
                await self.store.save_rule(table, item.id, {**values, **key})
                return
            if old.deleted_at is None:
                if item.server_updated_at and old.server_updated_at != item.server_updated_at:
                    raise SyncConflict("Stale rule revision")
                await self.store.delete_rule(table, old.id)
            return
        values = item.model_dump(exclude={"id", "user_id", "deleted_at", "server_updated_at"})
        values.update(key)
        if isinstance(item, Limit) and item.reactivate:
            if not old or old.id != item.id or old.deleted_at is None:
                raise SyncConflict("Expected a deleted canonical limit")
            await self.store.restore_limit(item.id, item.server_updated_at, values)
            return
        if old:
            if old.deleted_at is not None:
                raise SyncConflict("Rule was deleted")
            if all(getattr(old, k) == v for k, v in values.items()):
                return
            if item.server_updated_at and old.server_updated_at != item.server_updated_at:
                raise SyncConflict("Stale rule revision")
        await self.store.save_rule(table, old.id if old else item.id, values)

    async def limit(self, package: str) -> AppLimit:
        rule = await self.db.scalar(
            self.store.owned(AppLimit).where(AppLimit.package_name == package)
        )
        if rule is None or rule.deleted_at is not None:
            raise SyncConflict("Push an active parent rule first")
        return rule

    async def question(self, key) -> Question:
        q = await self.db.get(Question, key)
        if q is None or (q.source_type != "BUILTIN" and q.user_id != self.user.id):
            raise SyncForbidden
        return q

    async def grade(self, item: Attempt):
        saved = await self.store.identify(UnlockAttempt, item.id)
        if saved:
            if any(
                getattr(saved, k) != v
                for k, v in item.model_dump(
                    exclude_none=True, exclude={"user_id", "server_updated_at", "id"}
                ).items()
            ):
                raise SyncForbidden
            return
        if self.user.protection_mode != "COGNITIVE_FRICTION":
            raise SyncForbidden
        question = await self.question(item.question_id)
        rule = await self.limit(item.package_name)
        day = await self.db.scalar(
            self.store.owned(DailyUsageLog)
            .where(
                DailyUsageLog.package_name == item.package_name,
                DailyUsageLog.usage_date == item.usage_date,
            )
            .execution_options(populate_existing=True)
        )
        if day is None:
            raise SyncConflict("Missing usage day")
        when = datetime(1970, 1, 1, tzinfo=UTC) + timedelta(milliseconds=item.attempted_ms)
        if when > await self.db.scalar(select(func.clock_timestamp())):
            raise SyncConflict("Future attempt time")
        last = await self.db.scalar(
            select(UnlockAttempt.attempted_ms)
            .where(
                UnlockAttempt.user_id == self.user.id,
                UnlockAttempt.package_name == item.package_name,
                UnlockAttempt.usage_date == item.usage_date,
            )
            .order_by(UnlockAttempt.attempted_ms.desc())
            .limit(1)
        )
        if last is not None and item.attempted_ms <= last:
            raise SyncConflict("Duplicate or out-of-order ledger event")
        if (
            not rule.is_active
            or day.is_hard_locked
            or day.used_seconds < rule.daily_limit_minutes * 60 + day.granted_extension_seconds
            or (day.cooldown_until_utc and when < day.cooldown_until_utc)
            or question.difficulty != min(3, day.extensions_count + 1)
        ):
            raise SyncConflict("Ineligible attempt")
        correct = question.correct_option == item.selected_option
        grade = dict(
            is_correct=correct,
            extension_granted_minutes=rule.extension_minutes if correct else 0,
            lives_after_attempt=day.lives_remaining - int(not correct),
        )
        if any(getattr(item, k) not in (None, v) for k, v in grade.items()):
            raise SyncForbidden
        # Shared history stores UTC event time. Android boot-local values have
        # no cross-device meaning. Use neutral values for the v1 NOT NULL columns.
        self.db.add(
            UnlockAttempt(
                id=item.id,
                user_id=self.user.id,
                package_name=item.package_name,
                usage_date=item.usage_date,
                question_id=item.question_id,
                selected_option=item.selected_option,
                attempted_ms=item.attempted_ms,
                attempted_at=when,
                elapsed_ms=0,
                boot_count=-1,
                **grade,
            )
        )
        await self.db.flush()  # database applies exactly one award or penalty

    async def push(self, batch: Push) -> Receipt:
        rows = batch.rows()
        if any(r.user_id not in (None, self.user.id) for r in [batch, *rows]):
            raise SyncForbidden
        try:
            await self.store.lock()
            ids = {row.id for row in rows}
            for link in batch.schedule_apps:
                if isinstance(link, Link):
                    ids.update((link.schedule_id, link.limit_id))
            ids.update(r.pending_attempt_id for r in batch.daily_usage_logs if r.pending_attempt_id)
            await self.store.check_ownership(ids)
            for table, items in (
                (AppLimit, batch.app_limits),
                (FocusSchedule, batch.focus_schedules),
                (ScheduleApp, batch.schedule_apps),
            ):
                for item in items:
                    await self.rule(table, item)
            # The phone submits post-answer snapshots. Merge only the time
            # first, then replay new attempts, then clamp to stricter snapshots.
            snapshots = []
            for log in batch.daily_usage_logs:
                await self.store.resolve(DailyUsageLog, log.id)
                await self.limit(log.package_name)
                if log.pending_attempt_id:
                    await self.store.resolve(UnlockAttempt, log.pending_attempt_id)
                if log.pending_question_id:
                    await self.question(log.pending_question_id)
                snapshots.append((await self.store.record_time(log), log))
            for item in sorted(batch.unlock_attempts, key=lambda x: x.attempted_ms):
                await self.grade(item)
            for key, log in snapshots:
                await self.store.restrict(key, log)
            for session in batch.study_sessions:
                values = session.model_dump(exclude={"user_id", "server_updated_at"})
                previous = await self.store.identify(StudySession, session.id)
                if previous is not None:
                    if any(getattr(previous, k) != v for k, v in values.items()):
                        raise SyncConflict("Study history is immutable")
                    continue
                if session.ended_at_utc_ms > int(
                    (datetime.now(UTC) + timedelta(minutes=5)).timestamp() * 1000
                ):
                    raise SyncConflict("Future study session")
                self.db.add(StudySession(user_id=self.user.id, **values))
            result = Receipt(accepted_ids=[r.id for r in rows], id_remappings=self.store.remap)
            await self.db.commit()
            return result
        except IntegrityError as exc:
            await self.db.rollback()
            if getattr(exc.orig, "sqlstate", None) == "23505":
                raise SyncForbidden from exc
            raise SyncConflict("Database rejected inconsistent records") from exc

    async def pull(self, since: datetime | None, limit: int = 200) -> Delta:
        upper = await self.store.lock(read=True)
        upper, more = await self.store.page_end(since, upper, limit)

        async def changes(table, dto):
            return [
                dto.model_validate(row) for row in await self.store.changes(table, since, upper)
            ]

        result = Delta(
            next_cursor=upper,
            has_more=more,
            study_sessions=await changes(StudySession, StudyHistory),
            question_bank=await changes(Question, StudyQuestion),
            app_limits=await changes(AppLimit, Limit),
            focus_schedules=await changes(FocusSchedule, Schedule),
            schedule_apps=await changes(ScheduleApp, Link),
            daily_usage_logs=await changes(DailyUsageLog, Usage),
            unlock_attempts=await changes(UnlockAttempt, Attempt),
        )
        await self.db.commit()
        return result
