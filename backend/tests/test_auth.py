import asyncio
import hashlib
import hmac
from datetime import UTC, datetime, timedelta
from uuid import UUID, uuid4

import pytest
from pydantic import ValidationError
from sqlalchemy import text

from app.core.config import Settings
from app.core.security import Security

REGISTER = "/auth/register"
LOGIN = "/auth/login"
REFRESH = "/auth/refresh"
ME = "/profile/me"


def headers(pair):
    return {"Authorization": f"Bearer {pair['access_token']}"}


async def register(api, payload):
    response = await api.post(REGISTER, json=payload)
    assert response.status_code == 201, response.text
    assert response.headers["cache-control"] == "no-store"
    return response.json()


async def refresh(api, pair):
    return await api.post(REFRESH, json={"refresh_token": pair["refresh_token"]})


@pytest.mark.parametrize(
    ("age", "mode", "offline"), [(29, "COGNITIVE_FRICTION", True), (30, "GENTLE_WELLNESS", False)]
)
async def test_registration_and_profile(api, payload, age, mode, offline):
    payload["age"] = age
    if offline:
        payload["profile_id"] = str(uuid4())
    pair = await register(api, payload)
    owner = pair["profile_id"]
    assert UUID(owner).version == 4
    if offline:
        assert owner == payload["profile_id"]
    me = await api.get(ME, headers=headers(pair))
    assert me.status_code == 200
    assert me.json() == dict(
        id=owner,
        email=payload["email"].lower(),
        age=age,
        full_name=payload["full_name"],
        phone_number=payload["phone_number"],
        timezone=payload["timezone"],
        protection_mode=mode,
        is_onboarding_complete=True,
    )
    assert me.headers["cache-control"] == "no-store"


async def test_at_rest(api, payload, connection, settings):
    payload["email"] = "  " + payload["email"] + "  "
    pair = await register(api, payload)
    owner = UUID(pair["profile_id"])
    row = (
        (
            await connection.execute(
                text("""SELECT full_name,email,phone_number,email_digest,password_hash
        FROM user_profile WHERE id=:owner"""),
                {"owner": owner},
            )
        )
        .mappings()
        .one()
    )
    for field in ("full_name", "email", "phone_number"):
        assert isinstance(row[field], bytes)
        assert payload[field].strip().encode() not in row[field]
        assert payload[field].strip().lower().encode() not in row[field]
    assert row["password_hash"].startswith("$argon2id$")
    assert payload["password"] not in row["password_hash"]
    expected = hmac.digest(
        bytes.fromhex(settings.email_lookup_key.get_secret_value()),
        payload["email"].strip().lower().encode(),
        "sha256",
    )
    assert row["email_digest"] == expected
    token = (
        (
            await connection.execute(
                text("SELECT * FROM refresh_tokens WHERE user_id=:owner"), {"owner": owner}
            )
        )
        .mappings()
        .one()
    )
    assert token["token_hash"] == hashlib.sha256(pair["refresh_token"].encode()).digest()
    assert pair["refresh_token"] not in str(token)
    assert token["family_id"].version == 4


async def test_normalization_conflicts_and_generic_failures(api, payload):
    pair = await register(api, payload)
    email = " " + payload["email"].swapcase() + " "
    assert (await api.post(REGISTER, json={**payload, "email": email})).status_code == 409
    collision = {**payload, "email": f"{uuid4()}@example.com", "profile_id": pair["profile_id"]}
    assert (await api.post(REGISTER, json=collision)).status_code == 409
    success = await api.post(LOGIN, json={"email": email, "password": payload["password"]})
    assert success.status_code == 200
    assert success.json()["profile_id"] == pair["profile_id"]
    wrong = await api.post(LOGIN, json={"email": email, "password": "incorrect"})
    unknown = await api.post(
        LOGIN, json={"email": collision["email"], "password": payload["password"]}
    )
    assert wrong.status_code == unknown.status_code == 401
    assert wrong.json() == unknown.json() == {"detail": "Invalid credentials"}


async def test_family_replay_does_not_affect_other_sessions(api, payload, connection):
    first = await register(api, payload)
    other = (
        await api.post(LOGIN, json={"email": payload["email"], "password": payload["password"]})
    ).json()
    second = await refresh(api, first)
    assert second.status_code == 200
    assert second.json()["refresh_token"] != first["refresh_token"]
    third = (await refresh(api, second.json())).json()
    assert (await api.get(ME, headers=headers(third))).status_code == 200
    assert (await refresh(api, first)).status_code == 401
    assert (await api.get(ME, headers=headers(third))).status_code == 401
    assert (await refresh(api, third)).status_code == 401
    active = await connection.scalar(
        text("""SELECT count(*) FROM refresh_tokens
        WHERE user_id=:uid AND revoked_at IS NULL"""),
        {"uid": UUID(first["profile_id"])},
    )
    assert active == 1
    assert (await refresh(api, other)).status_code == 200


async def test_concurrent_reuse_revokes_successor(api, payload):
    initial = await register(api, payload)
    results = await asyncio.gather(refresh(api, initial), refresh(api, initial))
    assert sorted(r.status_code for r in results) == [200, 401]
    successor = next(r.json() for r in results if r.status_code == 200)
    assert (await refresh(api, successor)).status_code == 401


async def test_profile_patch_and_tamper(api, payload):
    pair = await register(api, payload)
    auth = headers(pair)
    values = {
        "full_name": "Updated Name",
        "phone_number": "+12025550123",
        "timezone": "Europe/London",
    }
    changed = await api.patch(ME, json=values, headers=auth)
    assert changed.status_code == 200
    assert values.items() <= changed.json().items()
    for key, value in [
        ("age", 30),
        ("protection_mode", "GENTLE_WELLNESS"),
        ("is_onboarding_complete", False),
        ("age", None),
        ("age", 29),
    ]:
        response = await api.patch(
            ME, json={key: value, "full_name": "Should not persist"}, headers=auth
        )
        assert response.status_code == 403
    for invalid in [
        {},
        {"email": "other@example.com"},
        {"full_name": None},
        {"timezone": "Invalid/Zone"},
    ]:
        assert (await api.patch(ME, json=invalid, headers=auth)).status_code == 422
    assert (await api.get(ME, headers=auth)).json() == changed.json()


async def test_invalid_uuid_and_validation_redaction(api, payload):
    for changes in [
        {"profile_id": str(UUID(int=0))},
        {"age": "29"},
        {"timezone": "No/Such_Zone"},
        {"age": 4},
        {"password": "too-short"},
        {"protection_mode": "GENTLE_WELLNESS"},
    ]:
        data = {**payload, **changes}
        response = await api.post(REGISTER, json=data)
        assert response.status_code == 422
        assert data["password"] not in response.text


async def test_bearer_enforcement(api, payload):
    pair = await register(api, payload)
    assert (await api.get(ME)).status_code == 401
    for raw in ["invalid", pair["refresh_token"], pair["access_token"] + "x"]:
        assert (await api.get(ME, headers={"Authorization": "Bearer " + raw})).status_code == 401
    assert (
        await api.post(REFRESH, json={"refresh_token": pair["access_token"]})
    ).status_code == 401


def test_settings_require_distinct_keys(settings):
    with pytest.raises(ValidationError):
        Settings(
            _env_file=None,
            **{**settings.model_dump(), "email_lookup_key": settings.contact_encryption_key},
        )


async def test_concurrent_duplicate_registration(api, payload):
    results = await asyncio.gather(
        api.post(REGISTER, json=payload),
        api.post(REGISTER, json={**payload, "email": " " + payload["email"].upper() + " "}),
    )
    assert sorted(r.status_code for r in results) == [201, 409]


async def test_expired_access_rejected_while_family_active(api, payload, connection, settings):
    pair = await register(api, payload)
    owner = UUID(pair["profile_id"])
    family = await connection.scalar(
        text("SELECT family_id FROM refresh_tokens WHERE user_id=:uid"), {"uid": owner}
    )
    expired = Security(settings).sign(
        owner, family, "access", datetime.now(UTC) - timedelta(seconds=60)
    )
    assert (await api.get(ME, headers={"Authorization": "Bearer " + expired})).status_code == 401
    assert (await api.get(ME, headers=headers(pair))).status_code == 200
