"""Phase D2.3 automated tests: paginated doctor directory, recording sessions history,
chronological rollover/reboot session replay, consent scope, revocation, and suspension."""

from __future__ import annotations

import asyncio
import json
import os
import secrets
import sys
import time
from pathlib import Path

import pytest

WEB = Path(__file__).resolve().parents[1] / "web"
if str(WEB) not in sys.path:
    sys.path.insert(0, str(WEB))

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


def _api(method: str, path: str, *, payload=None, token: str | None = None, headers=None, query: str = ""):
    hdrs = dict(headers or {})
    body = b""
    if payload is not None:
        hdrs["Content-Type"] = "application/json"
        body = json.dumps(payload).encode()
    if token is not None:
        hdrs["Authorization"] = f"Bearer {token}"
    return asyncio.run(_call_asgi(server.app, method, path, body=body, headers=hdrs, query=query))


@pytest.fixture()
def d23_env(tmp_path, monkeypatch):
    db_path = tmp_path / "test_d23.db"
    admin_key = secrets.token_urlsafe(24)
    monkeypatch.setattr(server, "DB_PATH", db_path)
    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", admin_key)
    server.init_db()
    return admin_key


def _signup_patient(email: str, name: str):
    st, data = _api(
        "POST",
        "/api/auth/signup",
        payload={"email": email, "name": name, "password": "PatientPass123!"},
    )
    assert st == 200
    return int(data["user_id"]), data["token"]


def _create_verified_doctor(admin_key: str, email: str, reg: str):
    st, doc = _api(
        "POST",
        "/api/auth/doctor/signup",
        payload={
            "name": "Dr. Phase D23",
            "email": email,
            "password": "DoctorPass123!",
            "specialty": "Cardiology",
            "medical_council": "MMC",
            "registration_number": reg,
            "institution": "CardioCore Clinic",
        },
    )
    assert st == 200
    doc_id = int(doc["user_id"])
    doc_tok = doc["token"]
    st_v, _ = _api(
        "POST",
        f"/api/admin/doctors/{doc_id}/verify",
        headers={"X-Admin-Key": admin_key},
        payload={"verification_status": "VERIFIED"},
    )
    assert st_v == 200
    return doc_id, doc_tok


def test_empty_and_paginated_consented_directory_with_search(d23_env):
    admin_key = d23_env
    doc_id, doc_tok = _create_verified_doctor(admin_key, "dr1@example.com", "REG-D23-1")

    # Empty authorized directory
    st0, empty_dir = _api("GET", "/api/doctor/patients", token=doc_tok)
    assert st0 == 200
    assert empty_dir["patients"] == []
    assert empty_dir["total"] == 0
    assert empty_dir["has_more"] is False

    # Create 3 patients; 2 consented (1 telemetry_only, 1 telemetry_and_twin), 1 unassigned
    p1_id, p1_tok = _signup_patient("alice.pat@example.com", "Alice Verma")
    p2_id, p2_tok = _signup_patient("bharat.pat@example.com", "Bharat Rao")
    p3_id, _ = _signup_patient("unassigned@example.com", "Unassigned User")

    assert _api(
        "POST",
        "/api/consents/grant",
        token=p1_tok,
        payload={"doctor_id": doc_id, "scope": "telemetry_only"},
    )[0] == 200
    assert _api(
        "POST",
        "/api/consents/grant",
        token=p2_tok,
        payload={"doctor_id": doc_id, "scope": "telemetry_and_twin"},
    )[0] == 200

    # Paginated page 1 (limit=1, offset=0)
    st1, page1 = _api("GET", "/api/doctor/patients", token=doc_tok, query="limit=1&offset=0")
    assert st1 == 200
    assert page1["total"] == 2
    assert page1["count"] == 1
    assert page1["has_more"] is True
    assert all(p["patient_id"] != p3_id for p in page1["patients"])

    # Search filter
    st2, searched = _api("GET", "/api/doctor/patients", token=doc_tok, query="search=alice")
    assert st2 == 200
    assert searched["total"] == 1
    assert searched["patients"][0]["patient_id"] == p1_id
    assert searched["patients"][0]["twin_access_permitted"] is False


def test_recording_sessions_pagination_chronological_rollover_and_security(d23_env):
    admin_key = d23_env
    doc_id, doc_tok = _create_verified_doctor(admin_key, "dr2@example.com", "REG-D23-2")
    pat_id, pat_tok = _signup_patient("wearable@example.com", "Rohan Kulkarni")
    other_id, other_tok = _signup_patient("other@example.com", "Other Patient")

    assert _api(
        "POST",
        "/api/consents/grant",
        token=pat_tok,
        payload={"doctor_id": doc_id, "scope": "telemetry_only"},
    )[0] == 200

    base = time.time() - 500.0
    # Upload 2 sessions for consented patient (1 session with a reboot + uint8 rollover)
    for b_idx, (sess_id, start_s, seq_num, pkts, reboot, lead_off, sat) in enumerate([
        ("sess-old", base, 0, [10, 11], False, True, False),
        ("sess-main", base + 100.0, 0, [254, 255], False, False, False),
        ("sess-main", base + 110.0, 1, [0, 1], True, False, True),
    ]):
        st, ack = _api(
            "POST",
            "/api/telemetry/batch",
            token=pat_tok,
            payload={
                "schemaVersion": "1.1.0",
                "batchId": f"{sess_id}-{b_idx}",
                "deviceId": "10:00:3B:CB:E0:12",
                "deviceName": "CardioCore-C3",
                "sessionId": sess_id,
                "sequenceNumber": seq_num,
                "startTimestamp": start_s,
                "endTimestamp": start_s + 2.0,
                "deviceTimestamp": 5.0 if reboot else 20.0,
                "signalQuality": "POOR" if (lead_off or sat) else "UNKNOWN",
                "ecgUnit": "adc_counts",
                "ecgSamples": [-120, 45, 2047 if sat else 300, -10],
                "ecgSampleRate": 250.0,
                "isLeadOff": lead_off,
                "isSaturated": sat,
                "deviceRebootDetected": reboot,
                "ecgSequenceNumbers": pkts,
                "ecgSequenceGaps": 0,
                "motion": {"axMg": -100, "ayMg": 10, "azMg": 995, "accelMagnitudeMg": 1000, "activityLevel": "Rest"},
            },
        )
        assert st == 200
        assert ack["status"] == "ACK"

    # Upload 1 session for unassigned patient
    assert _api(
        "POST",
        "/api/telemetry/batch",
        token=other_tok,
        payload={
            "schemaVersion": "1.1.0",
            "batchId": "other-sess-1",
            "deviceId": "DEV-OTHER",
            "sessionId": "secret-other-sess",
            "sequenceNumber": 0,
            "startTimestamp": base,
            "endTimestamp": base + 1.0,
            "signalQuality": "UNKNOWN",
            "ecgUnit": "adc_counts",
            "ecgSamples": [1, 2, 3],
            "ecgSampleRate": 250.0,
        },
    )[0] == 200

    # Sessions list + pagination + time range filter
    st_s, s_page = _api(
        "GET",
        f"/api/doctor/patients/{pat_id}/sessions",
        token=doc_tok,
        query="limit=1&offset=0",
    )
    assert st_s == 200
    assert s_page["total"] == 2
    assert s_page["has_more"] is True
    assert s_page["sessions"][0]["session_id"] == "sess-main"
    assert s_page["sessions"][0]["duration_s"] >= 0

    # Time range filter capturing only sess-old
    st_f, s_filt = _api(
        "GET",
        f"/api/doctor/patients/{pat_id}/sessions",
        token=doc_tok,
        query=f"start={base - 5}&end={base + 10}",
    )
    assert st_f == 200
    assert s_filt["total"] == 1
    assert s_filt["sessions"][0]["session_id"] == "sess-old"

    # Chronological ordering across reboot inside sess-main
    st_det, sess_det = _api(
        "GET",
        f"/api/doctor/patients/{pat_id}/telemetry/session/sess-main",
        token=doc_tok,
    )
    assert st_det == 200
    assert [b["batch_id"] for b in sess_det["batches"]] == ["sess-main-1", "sess-main-2"]

    # Overview verifies unavailable physiology & withheld twin for telemetry_only
    st_ov, ov = _api("GET", f"/api/doctor/patients/{pat_id}/overview", token=doc_tok)
    assert st_ov == 200
    assert ov["unavailable_metrics"]["heart_rate"] is None
    assert ov["unavailable_metrics"]["skin_temperature_status"] == "REMOVED"
    assert ov["sufficiency"]["status"] == "SCOPE_RESTRICTED"

    # IDOR / cross-patient session check must reject 404/403
    assert _api(
        "GET",
        f"/api/doctor/patients/{pat_id}/telemetry/session/secret-other-sess",
        token=doc_tok,
    )[0] == 404
    assert _api(
        "GET",
        f"/api/doctor/patients/{other_id}/sessions",
        token=doc_tok,
    )[0] == 403

    # Consent revocation immediately blocks sessions & overview
    assert _api(
        "POST",
        "/api/consents/revoke",
        token=pat_tok,
        payload={"doctor_id": doc_id},
    )[0] == 200
    assert _api("GET", f"/api/doctor/patients/{pat_id}/sessions", token=doc_tok)[0] == 403
    assert _api("GET", f"/api/doctor/patients/{pat_id}/overview", token=doc_tok)[0] == 403

    # Doctor suspension blocks even empty listing
    assert _api(
        "POST",
        f"/api/admin/doctors/{doc_id}/verify",
        headers={"X-Admin-Key": admin_key},
        payload={"verification_status": "SUSPENDED"},
    )[0] == 200
    assert _api("GET", "/api/doctor/patients", token=doc_tok)[0] == 403
