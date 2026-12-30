import asyncio
from uuid import uuid4

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy import text
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import async_sessionmaker

from app.main import create_app

DAY = "2024-12-28"
PUSH = "/sync/push"
PULL = "/sync/pull"


def uid():
    return str(uuid4())


@pytest.fixture
async def client(connection, settings):
    # Append-only ledger events are removed only by rolling back this outer
    # test transaction. Every HTTP request has its own savepoint.
    app = create_app(settings)
    async with app.router.lifespan_context(app):
        app.state.sessions = async_sessionmaker(
            connection, expire_on_commit=False, join_transaction_mode="create_savepoint"
        )
        async with AsyncClient(
            transport=ASGITransport(app=app), base_url="http://test/api/v1/"
        ) as c:
            yield c


async def account(client, payload):
    r = await client.post("/auth/register", json=payload)
    assert r.status_code == 201, r.text
    return {"Authorization": "Bearer " + r.json()["access_token"]}


@pytest.fixture
async def auth(client, payload):
    return await account(client, payload)


def rule(**overrides):
    return dict(
        {
            "id": uid(),
            "app_label": "Video",
            "package_name": "example.video",
            "daily_limit_minutes": 1,
        },
        **overrides,
    )


def day(**overrides):
    return dict(
        {"id": uid(), "package_name": "example.video", "usage_date": DAY, "used_seconds": 60},
        **overrides,
    )


def schedule():
    return dict(
        id=uid(),
        title="Study",
        start_time_hhmm="22:00",
        end_time_hhmm="06:00",
        days_of_week="1,3,5",
    )


def rules():
    limit = rule()
    window = schedule()
    link = dict(id=uid(), schedule_id=window["id"], limit_id=limit["id"])
    return dict(app_limits=[limit], focus_schedules=[window], schedule_apps=[link])


async def push(client, auth, status=200, **rows):
    response = await client.post(PUSH, json=rows, headers=auth)
    assert response.status_code == status, response.text
    return response.json()


async def pull(client, auth, since=None):
    response = await client.get(PULL, headers=auth, params={"since": since} if since else {})
    assert response.status_code == 200, response.text
    assert response.headers["cache-control"] == "no-store"
    return response.json()


async def test_ids_skew_and_retries(client, auth):
    initial = await pull(client, auth)
    first = rule(updated_at="2099-01-01T00:00:00Z", tracking_since_ms=123)
    log = day(
        cooldown_boot=12,
        cooldown_elapsed_ms=222,
        overrun_ms=100,
        granted_extension_seconds=9999,
        extensions_count=99,
    )
    batch = dict(app_limits=[first], daily_usage_logs=[log])
    receipt = await push(client, auth, **batch)
    assert receipt == {"accepted_ids": [first["id"], log["id"]], "id_remappings": {}}
    state = await pull(client, auth, initial["next_cursor"])
    current = state["daily_usage_logs"][0]
    assert current["granted_extension_seconds"] == current["extensions_count"] == 0
    assert "cooldown_boot" not in current and "overrun_ms" not in current
    assert "tracking_since_ms" not in state["app_limits"][0]
    assert (await push(client, auth, **batch)) == receipt
    cursor = state["next_cursor"]
    assert (await pull(client, auth, cursor))["next_cursor"] == cursor
    limit2 = rule(updated_at="1999-01-01T00:00:00Z", daily_limit_minutes=10)
    log2 = day(used_seconds=200)
    receipt = await push(client, auth, app_limits=[limit2], daily_usage_logs=[log2])
    assert receipt["id_remappings"] == {limit2["id"]: first["id"], log2["id"]: log["id"]}
    delta = await pull(client, auth, cursor)
    assert len(delta["app_limits"]) == len(delta["daily_usage_logs"]) == 1
    assert delta["daily_usage_logs"][0]["used_seconds"] == 200
    assert delta["app_limits"][0]["daily_limit_minutes"] == 10
    assert delta["app_limits"][0]["server_updated_at"] < delta["next_cursor"]
    assert not (await pull(client, auth, delta["next_cursor"]))["app_limits"]
    assert len((await pull(client, auth))["daily_usage_logs"]) == 1
    await push(client, auth, 409, app_limits=[dict(limit2, package_name="other")])


async def test_strict_merge_and_local_midnight(client, auth):
    deadline = "2024-12-28T12:34:56Z"
    await push(
        client,
        auth,
        app_limits=[rule()],
        daily_usage_logs=[
            day(
                used_seconds=120,
                used_remainder_ms=431,
                lives_remaining=1,
                cooldown_until_utc=deadline,
            )
        ],
    )
    for stamp in [None, "2024-12-28T12:32:00Z"]:
        await push(
            client,
            auth,
            daily_usage_logs=[day(used_seconds=1, used_remainder_ms=999, cooldown_until_utc=stamp)],
        )
    row = (await pull(client, auth))["daily_usage_logs"][0]
    assert (row["used_seconds"], row["used_remainder_ms"], row["lives_remaining"]) == (120, 431, 1)
    assert row["cooldown_until_utc"] == deadline
    await push(client, auth, daily_usage_logs=[day(is_hard_locked=True)])
    await push(
        client,
        auth,
        daily_usage_logs=[day(used_seconds=125), day(usage_date="2024-12-29", used_seconds=0)],
    )
    today, tomorrow = (await pull(client, auth))["daily_usage_logs"]
    assert (
        today["is_hard_locked"] and today["lives_remaining"] == 0 and today["used_seconds"] == 125
    )
    assert tomorrow["lives_remaining"] == 3 and not tomorrow["is_hard_locked"]


async def test_ownership_atomic_rollback_and_profile_lock(client, auth, payload):
    assert (await client.get(PULL)).status_code == 401
    assert (await client.post(PUSH, json={"app_limits": [rule()]})).status_code == 401
    other = await account(client, dict(payload, email=uid() + "@example.com"))
    batch = rules()
    log = day()
    await push(client, auth, **batch, daily_usage_logs=[log])
    for group, rows in batch.items():
        await push(client, other, 403, **{group: rows})
    await push(client, other, 403, app_limits=[rule()], daily_usage_logs=[log])
    await push(client, other, 403, app_limits=[rule(user_id=uid())])
    await push(client, other, 403, user_id=uid(), app_limits=[rule()])
    for key, value in [
        ("age", 42),
        ("protection_mode", "GENTLE_WELLNESS"),
        ("is_onboarding_complete", False),
    ]:
        await push(client, other, 403, user_profile={key: value})
    own = schedule()
    await push(
        client,
        other,
        403,
        focus_schedules=[own],
        schedule_apps=[
            dict(id=uid(), schedule_id=own["id"], limit_id=batch["app_limits"][0]["id"])
        ],
    )
    result = await pull(client, other)
    assert not any(rows for key, rows in result.items() if key != "next_cursor")


@pytest.mark.parametrize("parent", ["app_limits", "focus_schedules", "schedule_apps"])
async def test_soft_deletes_and_remapped_links(client, auth, parent):
    batch = rules()
    await push(client, auth, **batch)
    alias = rule()
    await push(client, auth, app_limits=[alias])
    link = dict(batch["schedule_apps"][0], id=uid(), limit_id=alias["id"])
    result = await push(client, auth, schedule_apps=[link])
    assert result["id_remappings"][link["id"]] == batch["schedule_apps"][0]["id"]
    cursor = (await pull(client, auth))["next_cursor"]
    deleted = {"id": batch[parent][0]["id"], "deleted_at": "2099-01-01T00:00:00Z"}
    await push(client, auth, **{parent: [deleted]})
    delta = await pull(client, auth, cursor)
    for table in {parent, "schedule_apps"}:
        row = delta[table][0]
        assert row["deleted_at"] == row["server_updated_at"] != deleted["deleted_at"]
    await push(client, auth, **{parent: [deleted]})
    assert (await pull(client, auth))["next_cursor"] == delta["next_cursor"]
    await push(client, auth, 409, **{parent: batch[parent]})


async def attempt(conn, level=1, correct=True, offset=0):
    key, answer = (
        await conn.execute(
            text("SELECT id,correct_option FROM question_bank WHERE difficulty=:level LIMIT 1"),
            {"level": level},
        )
    ).one()
    return dict(
        id=uid(),
        package_name="example.video",
        usage_date=DAY,
        question_id=str(key),
        selected_option=answer if correct else ("A" if answer != "A" else "B"),
        attempted_ms=1735387200000 + offset,
        boot_count=45,
        elapsed_ms=123,
    )


async def test_ledger_grants_once_and_is_immutable(client, auth, connection):
    event = await attempt(connection)
    log = day(granted_extension_seconds=60000, extensions_count=100)
    batch = dict(
        app_limits=[rule(extension_minutes=10)], daily_usage_logs=[log], unlock_attempts=[event]
    )
    receipt = await push(client, auth, **batch)
    assert await push(client, auth, **batch) == receipt
    state = await pull(client, auth)
    assert len(state["unlock_attempts"]) == 1
    assert "boot_count" not in state["unlock_attempts"][0]
    usage = state["daily_usage_logs"][0]
    assert (usage["extensions_count"], usage["granted_extension_seconds"]) == (1, 600)
    await push(client, auth, 403, unlock_attempts=[dict(event, extension_granted_minutes=5)])
    await push(
        client, auth, 403, unlock_attempts=[dict(id=event["id"], deleted_at="2024-12-28T12:00:00Z")]
    )
    await push(client, auth, 409, unlock_attempts=[dict(event, id=uid())])
    await push(client, auth, 409, unlock_attempts=[await attempt(connection, 2, offset=3000)])
    for query in (
        "UPDATE unlock_attempts SET is_correct=false",
        "DELETE FROM unlock_attempts",
        "UPDATE daily_usage_logs SET granted_extension_seconds=99999",
    ):
        with pytest.raises(IntegrityError):
            async with connection.begin_nested():
                await connection.execute(
                    text(query + " WHERE id=:id"),
                    {"id": log["id"] if "daily_usage" in query else event["id"]},
                )


async def test_wrong_answers_cooldown_and_lock(client, auth, connection):
    wrong = await attempt(connection, correct=False)
    await push(
        client,
        auth,
        403,
        app_limits=[rule()],
        daily_usage_logs=[day()],
        unlock_attempts=[dict(wrong, is_correct=True)],
    )
    assert not (await pull(client, auth))["app_limits"]
    await push(
        client,
        auth,
        app_limits=[rule()],
        daily_usage_logs=[day(lives_remaining=2)],
        unlock_attempts=[wrong],
    )
    await push(client, auth, 409, unlock_attempts=[await attempt(connection, offset=29999)])
    for n in [1, 2]:
        await push(
            client,
            auth,
            unlock_attempts=[await attempt(connection, correct=False, offset=n * 30000)],
        )
    row = (await pull(client, auth))["daily_usage_logs"][0]
    assert row["is_hard_locked"] and row["lives_remaining"] == 0
    assert row["granted_extension_seconds"] == 0
    await push(client, auth, 409, unlock_attempts=[await attempt(connection, offset=90000)])


async def test_concurrent_devices(api, payload):
    auth = await account(api, payload)

    async def send(n):
        return await push(
            api,
            auth,
            app_limits=[rule()],
            daily_usage_logs=[day(used_seconds=100 + n, lives_remaining=n)],
        )

    a, b = await asyncio.gather(send(1), send(2))
    assert sorted([len(a["id_remappings"]), len(b["id_remappings"])]) == [0, 2]
    state = await pull(api, auth)
    assert len(state["daily_usage_logs"]) == len(state["app_limits"]) == 1
    row = state["daily_usage_logs"][0]
    assert row["used_seconds"] == 102 and row["lives_remaining"] == 1


async def test_cross_user_alias_and_ledger_rejected(client, auth, payload, connection):
    other = await account(client, dict(payload, email=uid() + "@example.com"))
    alias = rule()
    event = await attempt(connection)
    await push(client, auth, app_limits=[rule()], daily_usage_logs=[day()], unlock_attempts=[event])
    await push(client, auth, app_limits=[alias])
    await push(client, other, 403, app_limits=[alias])
    await push(client, other, 403, unlock_attempts=[event])
    await push(
        client, other, 403, schedule_apps=[dict(id=uid(), schedule_id=uid(), limit_id=alias["id"])]
    )
    await push(
        client,
        other,
        403,
        app_limits=[rule()],
        daily_usage_logs=[day(pending_attempt_id=event["id"])],
    )
    assert not (await pull(client, other))["app_limits"]


async def test_offline_attempt_order_and_unearned_credits(client, auth, connection):
    events = [await attempt(connection, n, offset=n * 300000) for n in (1, 2, 3)]
    await push(
        client,
        auth,
        403,
        app_limits=[rule()],
        daily_usage_logs=[day()],
        unlock_attempts=[dict(events[0], extension_granted_minutes=10)],
    )
    await push(
        client,
        auth,
        app_limits=[rule(is_active=1)],
        daily_usage_logs=[day(used_seconds=660, extensions_count=80, is_partial=0)],
        unlock_attempts=events[::-1],
    )
    data = await pull(client, auth)
    assert [e["id"] for e in data["unlock_attempts"]] == [e["id"] for e in events]
    row = data["daily_usage_logs"][0]
    assert row["extensions_count"] == 3 and row["granted_extension_seconds"] == 900


async def test_gentle_mode_cannot_claim_quiz(client, payload, connection):
    auth = await account(client, dict(payload, age=30))
    await push(
        client,
        auth,
        403,
        app_limits=[rule()],
        daily_usage_logs=[day()],
        unlock_attempts=[await attempt(connection)],
    )
    assert not (await pull(client, auth))["unlock_attempts"]


async def test_rule_revision_and_future_cursor(client, auth):
    limit = rule()
    await push(client, auth, app_limits=[limit])
    first = await pull(client, auth)
    revision = first["app_limits"][0]
    await push(client, auth, app_limits=[dict(revision, daily_limit_minutes=50)])
    await push(client, auth, 409, app_limits=[dict(revision, daily_limit_minutes=40)])
    await push(client, auth, 409, app_limits=[dict(revision, deleted_at="2030-01-01T00:00:00Z")])
    current = await pull(client, auth, "2099-01-01T00:00:00Z")
    assert current["app_limits"][0]["daily_limit_minutes"] == 50
    assert current["next_cursor"] > first["next_cursor"]
    assert not (await pull(client, auth, current["next_cursor"]))["app_limits"]


async def test_pull_waits_for_inflight_write(api, payload, settings):
    from app.core.database import build_engine

    auth = await account(api, payload)
    item = rule()
    await push(api, auth, app_limits=[item])
    cursor = (await pull(api, auth))["next_cursor"]
    engine = build_engine(settings)
    try:
        async with engine.begin() as conn:
            await conn.execute(
                text("UPDATE app_limits SET daily_limit_minutes=42 WHERE id=:id"),
                {"id": item["id"]},
            )
            waiting = asyncio.create_task(pull(api, auth, cursor))
            await asyncio.sleep(0.1)
            assert not waiting.done()
        result = await asyncio.wait_for(waiting, timeout=5)
        assert result["app_limits"][0]["daily_limit_minutes"] == 42
        assert result["next_cursor"] > cursor
    finally:
        await engine.dispose()


async def test_clock_skew_cannot_bypass_server_cooldown(client, auth, connection):
    await push(
        client,
        auth,
        app_limits=[rule()],
        daily_usage_logs=[day(cooldown_until_utc="2099-01-01T00:00:00Z")],
    )
    future = dict(await attempt(connection), attempted_ms=4102444800000)
    await push(client, auth, 409, unlock_attempts=[future])
    state = await pull(client, auth)
    assert not state["unlock_attempts"]
    assert state["daily_usage_logs"][0]["granted_extension_seconds"] == 0


async def test_companion(client, auth, payload, monkeypatch, connection):
    from datetime import datetime
    from zoneinfo import ZoneInfo

    from app.api.v1 import companion

    now = datetime(2024, 12, 29, 2, tzinfo=ZoneInfo("Asia/Kolkata"))
    monkeypatch.setattr(companion, "local_now", lambda zone: now.astimezone(ZoneInfo(zone)))
    bundle = rules()
    bundle["app_limits"][0]["domains"] = ["example.org"]
    bundle["focus_schedules"][0]["days_of_week"] = "6"
    await push(
        client,
        auth,
        **bundle,
        daily_usage_logs=[
            day(usage_date="2024-12-27", used_seconds=25),
            day(usage_date="2024-12-20", used_seconds=75),
            day(),
        ],
    )
    for minute in (0, 1):
        item = await attempt(connection, correct=False)
        item["attempted_ms"] = int(
            datetime(2024, 12, 28, 23, minute, tzinfo=now.tzinfo).timestamp() * 1000
        )
        await push(client, auth, unlock_attempts=[item])
    result = (await client.get("analytics/insights", headers=auth)).json()
    assert result["weekly_time_saved_seconds"] == 50
    assert result["current_focus_streak"] == 2
    assert result["top_restricted_apps"][0]["used_seconds"] == 85
    assert result["quiz_accuracy"]["1"] == dict(attempts=2, correct=0, accuracy=0)
    assert result["late_night_flags"] == [dict(night=DAY, attempts=2)]
    active = (await client.get("rules/active", headers=auth)).json()
    assert active["app_limits"][0]["domains"] == ["example.org"]
    assert active["focus_schedules"][0]["packages"] == ["example.video"]
    other = await account(client, {**payload, "email": f"{uid()}@example.com"})
    for route, key in [
        ("analytics/insights", "top_restricted_apps"),
        ("rules/active", "app_limits"),
    ]:
        assert (await client.get(route)).status_code == 401
        assert (await client.get(route, headers=other)).json()[key] == []


async def test_private_credit(client, auth, payload, connection):
    import pymupdf

    with pymupdf.open() as doc:
        doc.new_page().insert_text((45, 60), "Solar radiation powers the water cycle.")
        res = await client.post(
            "study-notes/upload",
            headers=auth,
            files={"file": ("study.pdf", doc.tobytes(), "application/pdf")},
        )
    assert res.status_code == 202
    q = (await pull(client, auth))["question_bank"][0]
    item = await attempt(connection)
    item.update(question_id=q["id"], selected_option=q["correct_option"])
    other = await account(client, {**payload, "email": f"{uid()}@example.com"})
    await push(
        client,
        other,
        403,
        app_limits=[rule()],
        daily_usage_logs=[day()],
        unlock_attempts=[{**item, "id": uid()}],
    )
    await push(client, auth, app_limits=[rule()], daily_usage_logs=[day()], unlock_attempts=[item])
    await push(client, auth, unlock_attempts=[item])
    assert (await pull(client, auth))["daily_usage_logs"][0]["granted_extension_seconds"] == 300


async def test_deleted_before_first_sync(client, auth):
    changes = rules()
    for rows in changes.values():
        rows[0]["deleted_at"] = "2026-01-01T00:00:00Z"
    await push(client, auth, **changes)
    delta = await pull(client, auth)
    assert all(delta[t][0]["deleted_at"] for t in changes)


def study_row(start=1735344000000, **edits):
    return dict(
        dict(
            id=uid(),
            status="COMPLETED",
            subject_tag="Math",
            mode_id="Ice Melt",
            preset="Pomodoro",
            timing_integrity="MONOTONIC",
            started_at_utc_ms=start,
            ended_at_utc_ms=start + 1500000,
            focus_minutes=10,
            cycles=2,
            break_minutes=5,
            planned_focus_seconds=1200,
            actual_focus_seconds=1200,
            distraction_strikes=0,
            strike_tracking_available=1,
            recall_total=2,
            recall_correct=1,
        ),
        **edits,
    )


async def test_session_replay_ownership_and_legacy(client, auth, payload):
    row = study_row()
    before = (await client.get(PULL, headers=auth)).json()["next_cursor"]
    body = {"study_sessions": [row]}
    assert (await client.post(PUSH, json=body)).status_code == 401
    for _ in range(2):
        res = await client.post(PUSH, headers=auth, json=body)
        assert res.status_code == 200, res.text
        assert res.json()["accepted_ids"] == [row["id"]]
    data = (await client.get(PULL, headers=auth, params={"since": before})).json()
    (saved,) = data["study_sessions"]
    assert set(saved) == set(row) | {"user_id", "server_updated_at"}
    assert saved["server_updated_at"] == data["next_cursor"]
    other = await account(client, {**payload, "email": f"{uid()}@example.com"})
    assert (await client.get(PULL, headers=other)).json()["study_sessions"] == []
    assert (await client.post(PUSH, headers=other, json=body)).status_code == 403
    assert (
        await client.post(
            PUSH, headers=other, json={"study_sessions": [study_row(user_id=saved["user_id"])]}
        )
    ).status_code == 403
    row["mode_id"] = "Lunar Eclipse"
    assert (await client.post(PUSH, headers=auth, json=body)).status_code == 409
    assert (await client.get(PULL, headers=auth, params={"since": data["next_cursor"]})).json()[
        "study_sessions"
    ] == []
    await push(client, auth, app_limits=[rule()])


@pytest.mark.parametrize(
    "edit",
    [
        {"status": "RUNNING"},
        {"status": "WARNING"},
        {"id": "00000000-0000-1000-8000-000000000000"},
        {"actual_focus_seconds": 1201},
        {"actual_focus_seconds": -1},
        {"recall_total": 4},
        {"recall_correct": 3},
        {"xp": 100},
        {"ended_at_utc_ms": 1},
        {"study_session_apps": ["private"]},
        {"distraction_strikes": 1, "strike_tracking_available": 0},
    ],
)
async def test_bad_history(client, auth, edit):
    res = await client.post(PUSH, headers=auth, json={"study_sessions": [study_row(**edit)]})
    assert res.status_code == 422, res.text


async def test_overlapping_study_insights(client, auth, monkeypatch):
    from datetime import datetime
    from zoneinfo import ZoneInfo

    from app.api.v1 import companion

    now = datetime(2024, 12, 28, 17, tzinfo=ZoneInfo("Asia/Kolkata"))
    monkeypatch.setattr(companion, "local_now", lambda _: now)
    start = int(now.timestamp() * 1000) - 3600000
    await push(
        client,
        auth,
        study_sessions=[study_row(start), study_row(start + 300000, strike_tracking_available=0)],
    )
    data = (await client.get("analytics/insights", headers=auth)).json()["study"]
    assert data == dict(
        weekly_focus_seconds=1800,
        weekly_study_hours=0.5,
        completed_sessions=2,
        abandoned_sessions=0,
        pure_focus_streak=0,
        best_focus_mode="Ice Melt",
        top_subject="Math",
        distraction_strikes=None,
        recall_accuracy_percent=50,
    )


@pytest.mark.parametrize("month,day", [(3, 10), (11, 3)])
def test_study_midnight_dst(month, day):
    from datetime import datetime, timedelta
    from zoneinfo import ZoneInfo

    from app.schemas.sync import StudyHistory
    from app.services.study_insights import summarize

    midnight = datetime(2024, month, day, tzinfo=ZoneInfo("America/New_York"))
    row = StudyHistory(**study_row(int(midnight.timestamp() * 1000) - 300000))
    assert summarize([row], midnight + timedelta(days=6, hours=4))["weekly_focus_seconds"] == 900


async def test_study_history_cannot_be_changed_directly(client, auth, connection):
    row = study_row()
    await push(client, auth, study_sessions=[row])
    for command in ["UPDATE study_sessions SET recall_correct=2", "DELETE FROM study_sessions"]:
        with pytest.raises(IntegrityError):
            async with connection.begin_nested():
                await connection.execute(text(command + " WHERE id=:id"), {"id": row["id"]})
    assert (await pull(client, auth))["study_sessions"][0]["recall_correct"] == 1


def test_pure_streak_and_abandonment_are_independent_of_limit_streak():
    from datetime import UTC, datetime, timedelta

    from app.schemas.sync import StudyHistory
    from app.services.study_insights import summarize

    now = datetime(2024, 11, 10, 12, tzinfo=UTC)

    def session(days, **values):
        return StudyHistory(
            **study_row(int((now - timedelta(days=days, hours=1)).timestamp() * 1000), **values)
        )

    rows = [session(1), session(2), session(3, strike_tracking_available=False)]
    assert summarize(rows, now)["pure_focus_streak"] == 2
    rows.append(
        session(0, status="ABANDONED", actual_focus_seconds=300, recall_total=0, recall_correct=0)
    )
    insights = summarize(rows, now)
    assert insights["abandoned_sessions"] == 1
    assert insights["weekly_focus_seconds"] == 3900
    assert insights["pure_focus_streak"] == 0


async def test_explicit_limit_restore(client, auth, payload, connection):
    batch = rules()
    await push(client, auth, **batch)
    original = (await pull(client, auth))["app_limits"][0]
    await push(client, auth, app_limits=[dict(original, deleted_at="2025-01-01T00:00:00Z")])
    deleted = await pull(client, auth)
    stamp = deleted["app_limits"][0]["server_updated_at"]
    await push(client, auth, 409, app_limits=[original])
    restore = dict(original, server_updated_at=stamp, daily_limit_minutes=12)
    await push(client, auth, 409, app_limits=[restore])
    restore["reactivate"] = True
    await push(client, auth, 422, app_limits=[dict(restore, server_updated_at=None)])
    other = await account(client, dict(payload, email="other@example.org"))
    await push(
        client, other, 403, app_limits=[{k: v for k, v in restore.items() if k != "user_id"}]
    )
    with pytest.raises(IntegrityError):
        async with connection.begin_nested():
            await connection.execute(
                text("UPDATE app_limits SET deleted_at=NULL WHERE id=:id"), {"id": original["id"]}
            )
    await push(client, auth, app_limits=[restore])
    remote = await pull(client, auth, deleted["next_cursor"])
    assert remote["next_cursor"] > deleted["next_cursor"]
    assert remote["schedule_apps"] == []
    (active,) = remote["app_limits"]
    assert active["daily_limit_minutes"] == 12 and "deleted_at" not in active
    await push(client, auth, app_limits=[dict(active, deleted_at=stamp)])
    await push(client, auth, 409, app_limits=[restore])
    assert (await pull(client, auth))["app_limits"][0]["deleted_at"] != stamp


async def test_pull_global_page_boundary(client, auth):
    await push(client, auth, **rules(), daily_usage_logs=[day()])
    seen = []
    params = {"limit": 1}
    for index in range(4):
        res = await client.get(PULL, headers=auth, params=params)
        assert res.status_code == 200
        page = res.json()
        (row,) = [r for rows in page.values() if isinstance(rows, list) for r in rows]
        seen.append(row["id"])
        assert page["next_cursor"] == row["server_updated_at"]
        assert bool(page.get("has_more")) == (index < 3)
        params["since"] = page["next_cursor"]
    assert len(set(seen)) == 4
    for size in [0, 201]:
        assert (await client.get(PULL, headers=auth, params={"limit": size})).status_code == 422


async def test_pull_memory_profile(client, auth):
    import tracemalloc

    for i in range(5):
        await push(
            client, auth, app_limits=[rule(package_name=f"demo.app{i}_{j}") for j in range(200)]
        )
    # Warm SQLAlchemy and FastAPI caches before sampling the entire HTTP path.
    await pull(client, auth)
    cursor = None
    sizes = []
    peaks = []
    tracemalloc.start()
    try:
        for i in range(5):
            tracemalloc.reset_peak()
            page = await pull(client, auth, cursor)
            assert len(page["app_limits"]) == 200
            assert bool(page.get("has_more")) == (i < 4)
            cursor = page["next_cursor"]
            sizes.append(sum(len(str(r)) for r in page["app_limits"]))
            peaks.append(tracemalloc.get_traced_memory()[1])
            del page
    finally:
        tracemalloc.stop()
    print("Five pull pages, row text lengths and peak traced bytes", sizes, peaks)
