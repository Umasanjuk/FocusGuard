from datetime import datetime
from uuid import UUID

from sqlalchemy import CheckConstraint, DateTime, Index, MetaData, String, func
from sqlalchemy.orm import DeclarativeBase, Mapped, declared_attr, mapped_column


class Registry(DeclarativeBase):
    metadata = MetaData(
        naming_convention={
            "pk": "pk_%(table_name)s",
            "uq": "uq_%(table_name)s_%(column_0_N_name)s",
            "fk": "fk_%(table_name)s_%(column_0_N_name)s",
            "ck": "ck_%(table_name)s_%(constraint_name)s",
        }
    )
    type_annotation_map = {datetime: DateTime(timezone=True)}


class Base(Registry):
    __abstract__ = True
    id: Mapped[UUID] = mapped_column(primary_key=True)
    sync_status: Mapped[str] = mapped_column(String, server_default="SYNCED")
    updated_at: Mapped[datetime] = mapped_column(server_default=func.clock_timestamp())

    @declared_attr.directive
    def __table_args__(cls):
        return (
            CheckConstraint(
                "substring(id::text,15,1)='4' AND substring(id::text,20,1) IN ('8','9','a','b')",
                name="uuid4",
            ),
            CheckConstraint("sync_status IN ('PENDING','SYNCED')", name="status"),
            *cls.constraints,
        )


class Created:
    created_at: Mapped[datetime] = mapped_column(server_default=func.now())


class Synced:
    server_updated_at: Mapped[datetime] = mapped_column(server_default=func.now())


class Rule(Synced):
    deleted_at: Mapped[datetime | None]


class QuotaBucket(Registry):
    __tablename__ = "quota_buckets"
    key: Mapped[bytes] = mapped_column(primary_key=True)
    used: Mapped[int]
    expires_at: Mapped[datetime]
    __table_args__ = (Index("ix_quota_buckets_expires_at", "expires_at", unique=False),)
