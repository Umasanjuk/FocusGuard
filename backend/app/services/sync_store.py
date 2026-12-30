"""PostgreSQL persistence for a single, authenticated sync transaction."""

from datetime import datetime
from uuid import UUID

from sqlalchemy import and_, case, func, or_, select, union_all, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import (
    AppLimit,
    DailyUsageLog,
    FocusSchedule,
    Question,
    ScheduleApp,
    StudySession,
    SyncIdentity,
    UnlockAttempt,
    UserProfile,
)
from app.schemas.sync import SyncConflict, SyncForbidden, UsagePush

type Table = type[
    AppLimit | FocusSchedule | DailyUsageLog | ScheduleApp | UnlockAttempt | StudySession
]


class SyncStore:
    def __init__(self, db: AsyncSession, owner: UUID):
        self.db = db
        self.owner = owner
        self.remap: dict[UUID, UUID] = {}

    async def lock(self, *, read: bool = False) -> datetime:
        # Pull holds a share lock through all delta queries. Both push and the
        # database stamping trigger serialize on this same per-account row.
        cursor = await self.db.scalar(
            select(UserProfile.sync_cursor)
            .where(UserProfile.id == self.owner)
            .with_for_update(read=read)
        )
        if cursor is None:
            raise SyncForbidden
        return cursor

    def owned(self, table: Table | type[Question]):
        stmt = select(table)
        if table is ScheduleApp:
            return stmt.join(FocusSchedule).where(FocusSchedule.user_id == self.owner)
        return stmt.where(table.user_id == self.owner)

    async def check_ownership(self, ids: set[UUID]) -> None:
        # Check the entire batch before any business-key lookup or conflict
        # response, including foreign aliases buried in schedule links.
        foreign = await self.db.scalar(
            select(SyncIdentity.client_id)
            .where(SyncIdentity.client_id.in_(ids), SyncIdentity.user_id != self.owner)
            .limit(1)
        )
        if foreign is not None:
            raise SyncForbidden

    async def resolve(self, table: Table, client_id: UUID) -> UUID | None:
        item = await self.db.get(SyncIdentity, client_id)
        if not item:
            return None
        if item.user_id != self.owner:
            raise SyncForbidden
        if item.entity != table.__tablename__:
            raise SyncConflict("UUID already bound to another entity")
        return item.canonical_id

    async def reference(self, table: Table, client_id: UUID, *, deleting: bool = False) -> UUID:
        key = await self.resolve(table, client_id)
        if key is None:
            raise SyncConflict("Missing parent rule")
        parent = await self.db.scalar(self.owned(table).where(table.id == key))
        if not parent or (not deleting and parent.deleted_at is not None):
            raise SyncConflict("Parent rule is unavailable")
        return key

    async def identify(self, table: Table, client_id: UUID, **business_key):
        primary = await self.resolve(table, client_id)
        stmt = self.owned(table)
        if primary:
            row = await self.db.scalar(stmt.where(table.id == primary))
            if row is None or any(getattr(row, key) != val for key, val in business_key.items()):
                raise SyncConflict("UUID cannot be reassigned")
        elif business_key:
            row = await self.db.scalar(
                stmt.where(*(getattr(table, k) == v for k, v in business_key.items()))
            )
            if row is not None:
                # Persist aliases even if the device loses the first response.
                await self.db.execute(
                    insert(SyncIdentity).values(
                        client_id=client_id,
                        canonical_id=row.id,
                        user_id=self.owner,
                        entity=table.__tablename__,
                    )
                )
        else:
            row = None
        if row and row.id != client_id:
            self.remap[client_id] = row.id
        return row

    async def save_rule(self, table: Table, key: UUID, values: dict):
        if table is not ScheduleApp:
            values["user_id"] = self.owner
        stmt = insert(table).values(id=key, **values)
        edits = {
            field: stmt.excluded[field]
            for field in values
            if field not in {"user_id", "package_name", "schedule_id", "limit_id"}
        }
        if edits and table is not ScheduleApp:
            stmt = stmt.on_conflict_do_update(
                index_elements=[table.id],
                set_=edits,
                where=and_(table.user_id == self.owner, table.deleted_at.is_(None)),
            )
        # A foreign UUID may race us after our first lookup. Never acknowledge
        # an upsert whose owner predicate rejected the write.
        if await self.db.scalar(stmt.returning(table.id)) is None:
            raise SyncForbidden

    async def restore_limit(self, key: UUID, revision: datetime, values: dict):
        # Arm the trigger from the matching database row, only for this transaction.
        target = (
            AppLimit.id == key,
            AppLimit.user_id == self.owner,
            AppLimit.deleted_at.is_not(None),
            AppLimit.server_updated_at == revision,
            AppLimit.package_name == values["package_name"],
        )
        token = func.concat(AppLimit.id, "/", func.extract("epoch", AppLimit.server_updated_at))
        await self.db.scalar(
            select(func.set_config("focusguard.restore_limit", token, True)).where(*target)
        )
        restored = await self.db.scalar(
            update(AppLimit).where(*target).values(**values, deleted_at=None).returning(AppLimit.id)
        )
        if restored is None:
            raise SyncConflict("Deletion has changed")

    async def delete_rule(self, table: Table, key: UUID):
        # key was resolved against the owner's namespace. The trigger replaces
        # this marker with its own UTC timestamp.
        await self.db.execute(
            update(table)
            .where(table.id == key, table.deleted_at.is_(None))
            .values(deleted_at=func.clock_timestamp())
        )
        if table is not ScheduleApp:
            parent = ScheduleApp.limit_id if table is AppLimit else ScheduleApp.schedule_id
            await self.db.execute(
                update(ScheduleApp)
                .where(parent == key, ScheduleApp.deleted_at.is_(None))
                .values(deleted_at=func.clock_timestamp())
            )

    async def record_time(self, row: UsagePush) -> UUID:
        key = dict(package_name=row.package_name, usage_date=row.usage_date)
        existing = await self.identify(DailyUsageLog, row.id, **key)
        canonical = existing.id if existing else row.id
        d = DailyUsageLog
        if not existing:
            await self.db.execute(
                insert(d).values(
                    id=canonical,
                    user_id=self.owner,
                    **key,
                    used_seconds=row.used_seconds,
                    used_remainder_ms=row.used_remainder_ms,
                    is_partial=row.is_partial,
                )
            )
        else:
            # Compare (seconds, milliseconds) together so that two different
            # samples cannot synthesize a larger duration.
            remainder = case(
                (d.used_seconds < row.used_seconds, row.used_remainder_ms),
                (
                    d.used_seconds == row.used_seconds,
                    func.greatest(d.used_remainder_ms, row.used_remainder_ms),
                ),
                else_=d.used_remainder_ms,
            )
            await self.db.execute(
                update(d)
                .where(
                    d.user_id == self.owner,
                    d.id == canonical,
                    or_(
                        d.used_seconds < row.used_seconds,
                        d.used_remainder_ms != remainder,
                        d.is_partial.is_(False) if row.is_partial else False,
                    ),
                )
                .values(
                    used_seconds=func.greatest(d.used_seconds, row.used_seconds),
                    used_remainder_ms=remainder,
                    is_partial=or_(d.is_partial, row.is_partial),
                )
                .execution_options(synchronize_session=False)
            )
        return canonical

    async def restrict(self, key: UUID, row: UsagePush):
        d = DailyUsageLog
        # A zero or a hard lock independently means exhausted, even with
        # inconsistent flags from two devices. PostgreSQL GREATEST ignores NULL.
        locked = row.is_hard_locked or row.lives_remaining == 0
        lives = 0 if locked else row.lives_remaining
        deadline = func.greatest(d.cooldown_until_utc, row.cooldown_until_utc)
        await self.db.execute(
            update(d)
            .where(
                d.id == key,
                d.user_id == self.owner,
                or_(d.lives_remaining > lives, d.cooldown_until_utc.is_distinct_from(deadline)),
            )
            .values(
                lives_remaining=func.least(d.lives_remaining, lives),
                is_hard_locked=or_(d.is_hard_locked, locked),
                cooldown_until_utc=deadline,
            )
            .execution_options(synchronize_session=False)
        )

    async def page_end(self, since: datetime | None, upper: datetime, size: int):
        # The account lock and strictly increasing trigger stamps give a total
        # order across tables. Only fetch timestamps until we know the cutoff.
        queries = []
        for table in (
            AppLimit,
            FocusSchedule,
            ScheduleApp,
            DailyUsageLog,
            UnlockAttempt,
            Question,
            StudySession,
        ):
            stamp = table.server_updated_at
            q = self.owned(table).with_only_columns(stamp).where(stamp <= upper)
            if since is not None and since <= upper:
                q = q.where(stamp > since)
            queries.append(q.order_by(stamp).limit(size + 1))
        stamps = union_all(*queries).subquery()
        page = (
            await self.db.scalars(
                select(stamps.c.server_updated_at)
                .order_by(stamps.c.server_updated_at)
                .limit(size + 1)
            )
        ).all()
        return (page[size - 1], True) if len(page) > size else (upper, None)

    async def changes(self, table: Table | type[Question], since: datetime | None, upper: datetime):
        stmt = self.owned(table).where(table.server_updated_at <= upper)
        if since is not None and since <= upper:
            stmt = stmt.where(table.server_updated_at > since)
        return (await self.db.scalars(stmt.order_by(table.server_updated_at, table.id))).all()
