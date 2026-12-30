import json
from pathlib import Path
from uuid import uuid4

import pytest
from sqlalchemy import select, text, update
from sqlalchemy.exc import IntegrityError

from app.models import AppLimit, Base, Question, ScheduleApp, UserProfile


async def profile(conn, **changes):
    values = dict(
        id=uuid4(),
        full_name=b"name",
        email=b"email",
        phone_number=b"phone",
        age=29,
        protection_mode="COGNITIVE_FRICTION",
        is_onboarding_complete=True,
    )
    values.update(changes)
    row = await conn.execute(
        UserProfile.__table__.insert()
        .values(**values)
        .returning(UserProfile.id, UserProfile.timezone, UserProfile.updated_at)
    )
    return row.one()


async def test_schema_and_seed(connection):
    assert (await connection.scalar(text("SHOW server_version_num"))).startswith("16")
    assert await connection.scalar(text("SELECT version_num FROM alembic_version")) == "0007"
    tables = await connection.scalars(
        text("SELECT tablename FROM pg_tables WHERE schemaname='public'")
    )
    assert set(tables) == set(Base.metadata.tables) | {"alembic_version"}
    path = Path(__file__).parents[1] / "alembic/data/question_bank_v1.json"
    rows = json.loads(path.read_text(encoding="utf8"))
    result = await connection.execute(
        select(Question.id, Question.correct_option, Question.question_text)
    )
    assert len(rows) == 600
    assert {str(r.id): (r.correct_option, r.question_text) for r in result} == {
        r["id"]: (r["correct_option"], r["question_text"]) for r in rows
    }


async def test_default_timezone_and_server_stamp(connection):
    user = await profile(connection)
    assert user.timezone == "UTC"
    result = await connection.execute(
        update(UserProfile)
        .where(UserProfile.id == user.id)
        .values(timezone="Asia/Kolkata", updated_at=user.updated_at)
        .returning(UserProfile.timezone, UserProfile.updated_at)
    )
    changed = result.one()
    assert changed.timezone == "Asia/Kolkata"
    assert changed.updated_at > user.updated_at
    await profile(connection, age=30, protection_mode="GENTLE_WELLNESS")


@pytest.mark.parametrize(
    "changes",
    [
        {"timezone": "Invalid/Zone"},
        {"age": 4},
        {"age": 30},
        {"age": 121, "protection_mode": "GENTLE_WELLNESS"},
        {"id": "00000000-0000-0000-0000-000000000000"},
        {"bedtime_start": 1200},
    ],
)
async def test_invalid_profile(connection, changes):
    with pytest.raises(IntegrityError):
        await profile(connection, **changes)


@pytest.mark.parametrize(
    "changes",
    [
        {"age": 28},
        {"age": 30, "protection_mode": "GENTLE_WELLNESS"},
        {"is_onboarding_complete": False},
        {"id": uuid4()},
        {"timezone": "+02:00"},
    ],
)
async def test_profile_guard(connection, changes):
    user = await profile(connection)
    with pytest.raises(IntegrityError):
        await connection.execute(
            update(UserProfile).where(UserProfile.id == user.id).values(**changes)
        )


async def test_no_cross_account_schedule(connection):
    first, second = await profile(connection), await profile(connection)
    limit, schedule = uuid4(), uuid4()
    await connection.execute(
        AppLimit.__table__.insert().values(
            id=limit,
            user_id=first.id,
            package_name="example.app",
            app_label="Example",
            daily_limit_minutes=30,
        )
    )
    await connection.execute(
        text("""INSERT INTO focus_schedules
        (id,user_id,title,start_time_hhmm,end_time_hhmm,days_of_week)
        VALUES (:id,:uid,'Evening','22:00','06:00','1,3,5')"""),
        {"id": schedule, "uid": second.id},
    )
    with pytest.raises(IntegrityError):
        await connection.execute(
            ScheduleApp.__table__.insert().values(id=uuid4(), schedule_id=schedule, limit_id=limit)
        )
