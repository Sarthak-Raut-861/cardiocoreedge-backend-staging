"""Tests for Phase D2.2 transparent legacy raw token migration & safety."""

from __future__ import annotations

import asyncio
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import secrets
import sqlite3
import sys
import time
from pathlib import Path

import pytest

WEB = Path(__file__).resolve().parents[1] / "web"
if str(WEB) not in sys.path:
    sys.path.insert(0, str(WEB))

import clinical_rbac  # noqa: E402
import server  # noqa: E402


async def _call_asgi(
    app, method: str, path: str, body: bytes = b"", headers=None, query: str = ""
):
    raw_headers = [(k.lower().encode(), v.encode()) for k, v in (headers or {}).items()]
    scope = {
        "type": "http",
        "asgi": {"version": "3.0"},
        "http_version": "1.1",
        "method": method,
        "scheme": "http",
        "path": path,
        "raw_path": path.encode(),
        "query_string": query.encode(),
        "headers": raw_headers,
        "client": ("127.0.0.1", 50000),
        "server": ("127.0.0.1", 8001),
    }
    sent = False
    done = asyncio.Event()
    responses = []

    async def receive():
        nonlocal sent
        if not sent:
            sent = True
            return {"type": "http.request", "body": body, "more_body": False}
        await done.wait()
        return {"type": "http.disconnect"}

    async def send(msg):
        responses.append(msg)
        if msg["type"] == "http.response.body" and not msg.get("more_body", False):
            done.set()

    await app(scope, receive, send)
    start = next(r for r in responses if r["type"] == "http.response.start")
    chunks = b"".join(
        r.get("body", b"") for r in responses if r["type"] == "http.response.body"
    )
    return start["status"], json.loads(chunks.decode()) if chunks else {}


def _api(method: str, path: str, *, payload=None, token: str | None = None):
    hdrs = {}
    body = b""
    if payload is not None:
        hdrs["Content-Type"] = "application/json"
        body = json.dumps(payload).encode()
    if token is not None:
        hdrs["Authorization"] = f"Bearer {token}"
    return asyncio.run(_call_asgi(server.app, method, path, body=body, headers=hdrs))


@pytest.fixture()
def mig_env(tmp_path, monkeypatch):
    db_path = tmp_path / "test_token_mig.db"
    monkeypatch.setattr(server, "DB_PATH", db_path)
    server.init_db()
    return db_path


def _seed_legacy_patient(email: str, expires_at: float) -> tuple[int, str, float]:
    salt = secrets.token_hex(16)
    raw_token = secrets.token_urlsafe(32)
    with server.db() as conn:
        cur = conn.execute(
            "INSERT INTO users(email, name, pw_hash, salt, created_at, role) VALUES (?,?,?,?,?,?)",
            (
                email,
                "Legacy Flutter Patient",
                server.hash_password("PassWord123!", salt),
                salt,
                time.time(),
                "patient",
            ),
        )
        uid = int(cur.lastrowid)
        conn.execute(
            "INSERT INTO tokens(token, user_id, expires_at) VALUES (?, ?, ?)",
            (raw_token, uid, expires_at),
        )
    return uid, raw_token, expires_at


def test_legacy_token_upgrades_atomically_and_preserves_flutter_compat(mig_env, caplog):
    uid, raw_token, expires_at = _seed_legacy_patient(
        "flutter-legacy@example.com", time.time() + 3600.0
    )
    expected_digest = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()

    # Seed pre-existing telemetry batch to ensure it is preserved cleanly
    now = time.time()
    status, data = _api("GET", "/api/me", token=raw_token)
    assert status == 200
    assert data["email"] == "flutter-legacy@example.com"

    with sqlite3.connect(mig_env) as conn:
        rows = conn.execute("SELECT token, user_id, expires_at FROM tokens").fetchall()
    assert len(rows) == 1
    assert rows[0][0] == expected_digest
    assert rows[0][1] == uid
    assert rows[0][2] == pytest.approx(expires_at, abs=1e-3)

    # Subsequent Flutter telemetry upload continues seamlessly with exact same raw token
    status, batch_res = _api(
        "POST",
        "/api/telemetry/batch",
        token=raw_token,
        payload={
            "schemaVersion": "1.1.0",
            "batchId": "batch-mig-1",
            "deviceId": "CardioCore-C3",
            "sessionId": "sess-mig-1",
            "sequenceNumber": 1,
            "startTimestamp": now - 1.0,
            "endTimestamp": now,
            "signalQuality": "POOR",
            "ecgUnit": "adc_counts",
            "ecgSamples": [10, 12, -5, 8],
            "ecgSampleRate": 250.0,
            "isLeadOff": False,
            "isSaturated": False,
        },
    )
    assert status == 200
    assert batch_res["status"] == "ACK"
    assert batch_res["batchId"] == "batch-mig-1"
    assert raw_token not in caplog.text


def test_concurrent_requests_with_same_legacy_token_succeed_without_race(mig_env):
    uid, raw_token, expires_at = _seed_legacy_patient(
        "concurrent@example.com", time.time() + 7200.0
    )
    expected_digest = clinical_rbac.hash_session_token(raw_token)

    def hit_me(_: int) -> int:
        st, _ = _api("GET", "/api/me", token=raw_token)
        return st

    with ThreadPoolExecutor(max_workers=8) as pool:
        statuses = list(pool.map(hit_me, range(12)))

    assert statuses == [200] * 12
    with sqlite3.connect(mig_env) as conn:
        rows = conn.execute("SELECT token, user_id, expires_at FROM tokens").fetchall()
    assert len(rows) == 1
    assert rows[0][0] == expected_digest
    assert rows[0][1] == uid
    assert rows[0][2] == pytest.approx(expires_at, abs=1e-3)


def test_expired_tokens_pruned_and_rejected(mig_env):
    _, expired_tok, _ = _seed_legacy_patient(
        "expired@example.com", time.time() - 60.0
    )
    uid2, valid_tok, _ = _seed_legacy_patient(
        "active@example.com", time.time() + 3600.0
    )

    st, _ = _api("GET", "/api/me", token=expired_tok)
    assert st == 401

    with server.db() as conn:
        conn.execute(
            "INSERT INTO tokens(token, user_id, expires_at) VALUES (?, ?, ?)",
            ("stale-expired-tok", uid2, time.time() - 10.0),
        )
    pruned = server.prune_expired_tokens()
    assert pruned == 1

    with sqlite3.connect(mig_env) as conn:
        remaining = [r[0] for r in conn.execute("SELECT token FROM tokens").fetchall()]
    assert remaining == [valid_tok]


def test_logout_deletes_both_unmigrated_legacy_and_migrated_tokens(mig_env):
    _, legacy_tok, _ = _seed_legacy_patient(
        "logout-legacy@example.com", time.time() + 3600.0
    )
    st1, _ = _api("POST", "/api/auth/logout", token=legacy_tok)
    assert st1 == 200
    assert _api("GET", "/api/me", token=legacy_tok)[0] == 401

    _, migrated_tok, _ = _seed_legacy_patient(
        "logout-migrated@example.com", time.time() + 3600.0
    )
    assert _api("GET", "/api/me", token=migrated_tok)[0] == 200
    assert _api("POST", "/api/auth/logout", token=migrated_tok)[0] == 200
    assert _api("GET", "/api/me", token=migrated_tok)[0] == 401
