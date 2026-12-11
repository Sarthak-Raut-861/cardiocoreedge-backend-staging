"""Phase D2.4 verification suite: patient-scoped session history, profile sync,
verified clinician lookup for consent granting, consent lifecycle, and Flutter
ingestion/legacy token backward compatibility.
Uses isolated tmp_path SQLite databases exclusively.
"""

from __future__ import annotations

import asyncio
import json
import sys
from pathlib import Path

import pytest

WEB = Path(__file__).resolve().parents[1] / "web"
if str(WEB) not in sys.path:
    sys.path.insert(0, str(WEB))

import server  # noqa: E402


async def _call_asgi(app, method: str, path: str, body: bytes = b"", headers=None, query: str = ""):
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
    chunks = b"".join(r.get("body", b"") for r in responses if r["type"] == "http.response.body")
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
def d24_env(tmp_path, monkeypatch):
    monkeypatch.setattr(server, "DB_PATH", tmp_path / "d2_4_isolated.db")
    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", "test-provision-secret-key")
    server.init_db()
    return server


def _upload_batch(
    token: str,
    *,
    session_id: str,
    seq: int,
    start_ts: float,
    is_lead_off: bool = False,
    is_saturated: bool = False,
    reboot: bool = False,
    gaps: int = 0,
):
    samples = [(-2048.0 if is_lead_off else 2047.0 if is_saturated else float((i % 100) - 50)) for i in range(250)]
    st, res = _api(
        "POST",
        "/api/telemetry/batch",
        token=token,
        payload={
            "schemaVersion": "1.1.0",
            "batchId": f"{session_id}-b-{seq}",
            "deviceId": "AA:BB:CC:DD:EE:02",
            "deviceName": "CardioCore-C3",
            "sessionId": session_id,
            "sequenceNumber": seq,
            "startTimestamp": start_ts,
            "endTimestamp": start_ts + 5.0,
            "deviceTimestamp": 200.0 + seq * 5.0,
            "mobileReceivedTimestamp": start_ts + 5.05,
            "signalQuality": "POOR" if is_lead_off else "UNKNOWN",
            "motion": {
                "timestamp": start_ts + 5.0,
                "activityLevel": "Walking" if seq % 2 == 1 else "Rest",
                "motionIndex": 0.14 if seq % 2 == 1 else 0.01,
                "axMg": 120,
                "ayMg": -45,
                "azMg": 985,
                "accelMagnitudeMg": 993,
                "unit": "mg",
            },
            "ecgSamples": samples,
            "ecgSampleRate": 250.0,
            "ecgUnit": "adc_counts",
            "sampleCount": len(samples),
            "packetCount": 10,
            "isLeadOff": is_lead_off,
            "isSaturated": is_saturated,
            "sensorAvailability": {
                "ecg": True,
                "motion": True,
                "hr": False,
                "hrv": False,
                "spo2": False,
                "battery": False,
                "skin_temp": False,
            },
            "firmwareVersion": "1.1.0-c3",
            "negotiatedMtu": 185,
            "deviceUptimeSeconds": 10 if reboot else 200 + seq * 5,
            "deviceRebootDetected": reboot,
            "ecgSequenceNumbers": [(seq * 10 + i) % 256 for i in range(10)],
            "ecgSequenceGaps": gaps,
        },
    )
    assert st == 200
    assert res["status"] == "ACK"
    return res


class TestPatientSessionsAndIsolation:
    def test_patient_sessions_pagination_quality_summary_and_idor_block(self, d24_env):
        _, pat1 = _api(
            "POST",
            "/api/auth/signup",
            payload={"email": "pat_sess1@cardiocore.ai", "name": "Pat One", "password": "password123"},
        )
        _, pat2 = _api(
            "POST",
            "/api/auth/signup",
            payload={"email": "pat_sess2@cardiocore.ai", "name": "Pat Two", "password": "password123"},
        )

        # Create 3 sessions for pat1 and 1 session for pat2
        _upload_batch(pat1["token"], session_id="p1-s1", seq=0, start_ts=1730001000.0, is_lead_off=False)
        _upload_batch(pat1["token"], session_id="p1-s1", seq=1, start_ts=1730001005.0, is_lead_off=True, gaps=2)
        _upload_batch(pat1["token"], session_id="p1-s2", seq=0, start_ts=1730002000.0, is_saturated=True, reboot=True)
        _upload_batch(pat1["token"], session_id="p1-s3", seq=0, start_ts=1730003000.0)
        _upload_batch(pat2["token"], session_id="p2-secret", seq=0, start_ts=1730004000.0)

        # Paginate pat1 sessions (limit=2, offset=0 -> newest first: p1-s3, p1-s2)
        st1, page1 = _api("GET", "/api/telemetry/sessions", token=pat1["token"], query="limit=2&offset=0")
        assert st1 == 200
        assert page1["total"] == 3
        assert page1["count"] == 2
        assert page1["has_more"] is True
        assert [s["session_id"] for s in page1["sessions"]] == ["p1-s3", "p1-s2"]
        assert page1["sessions"][1]["saturated_batches"] == 1
        assert page1["sessions"][1]["device_reboot_count"] >= 1
        assert "AD8232 ECG (250 Hz)" in page1["sessions"][1]["available_sensors"]
        assert "MPU6050 IMU (50 Hz)" in page1["sessions"][1]["available_sensors"]

        # Second page -> p1-s1 with lead_off_batches == 1 and duration_s == 10.0
        st2, page2 = _api("GET", "/api/telemetry/sessions", token=pat1["token"], query="limit=2&offset=2")
        assert st2 == 200
        assert page2["count"] == 1
        assert page2["has_more"] is False
        s1 = page2["sessions"][0]
        assert s1["session_id"] == "p1-s1"
        assert s1["lead_off_batches"] == 1
        assert s1["duration_s"] == pytest.approx(10.0)

        # Session detail returns chronological batches and rejects cross-patient session_id
        st_det, det = _api(
            "GET",
            "/api/telemetry/session/p1-s1",
            token=pat1["token"],
            query="limit=1&offset=0",
        )
        assert st_det == 200
        assert det["total"] == 2
        assert det["has_more"] is True
        assert det["batches"][0]["sequence_number"] == 0
        assert det["session"]["session_id"] == "p1-s1"

        st_idor, _ = _api("GET", "/api/telemetry/session/p2-secret", token=pat1["token"])
        assert st_idor == 404


class TestVerifiedDoctorsDirectoryAndConsent:
    def test_verified_doctors_lookup_omits_sensitive_fields_and_blocks_doctors(self, d24_env):
        # Create verified + pending doctors
        _, d_ver = _api(
            "POST",
            "/api/auth/doctor/signup",
            payload={
                "email": "dr.verified@meridian.org",
                "name": "Dr. Verified",
                "password": "DoctorPassword123!",
                "specialty": "Electrophysiology",
                "medical_council": "MMC",
                "registration_number": "REG-SENSITIVE-991",
                "institution": "Meridian Heart",
            },
        )
        _api(
            "POST",
            f"/api/admin/doctors/{d_ver['user_id']}/verify",
            payload={"verification_status": "VERIFIED"},
            headers={"X-Admin-Key": "test-provision-secret-key"},
        )
        _api(
            "POST",
            "/api/auth/doctor/signup",
            payload={
                "email": "dr.pending@meridian.org",
                "name": "Dr. Pending",
                "password": "DoctorPassword123!",
                "specialty": "Cardiology",
                "medical_council": "MMC",
                "registration_number": "REG-SENSITIVE-992",
                "institution": "Meridian Heart",
            },
        )

        _, pat = _api(
            "POST",
            "/api/auth/signup",
            payload={"email": "consent_pat@cardiocore.ai", "name": "Consent Pat", "password": "password123"},
        )

        st_dir, dir_res = _api(
            "GET",
            "/api/doctors/verified",
            token=pat["token"],
            query="search=electrophysiology",
        )
        assert st_dir == 200
        assert len(dir_res["doctors"]) == 1
        entry = dir_res["doctors"][0]
        assert entry["doctor_user_id"] == d_ver["user_id"]
        assert entry["full_name"] == "Dr. Verified"
        assert "email" not in entry
        assert "registration_number" not in entry

        # Doctors cannot query patient directory endpoint
        st_doc_forbid, _ = _api("GET", "/api/doctors/verified", token=d_ver["token"])
        assert st_doc_forbid == 403

    def test_patient_profile_sync_and_twin_sufficiency(self, d24_env):
        _, pat = _api(
            "POST",
            "/api/auth/signup",
            payload={"email": "prof_sync@cardiocore.ai", "name": "Profile Pat", "password": "password123"},
        )
        st_me0, me0 = _api("GET", "/api/me", token=pat["token"])
        assert st_me0 == 200
        assert me0["has_profile"] is False
        assert me0["profile"] is None

        # Reject bad frequency word (e.g. numeric mismatch)
        st_bad, _ = _api(
            "PUT",
            "/api/profile",
            token=pat["token"],
            payload={"age": 34, "sex": "male", "height_cm": 176, "weight_kg": 74, "sat_fat_freq": "invalid"},
        )
        assert st_bad == 422

        st_put, put_res = _api(
            "PUT",
            "/api/profile",
            token=pat["token"],
            payload={
                "age": 34,
                "sex": "male",
                "height_cm": 176,
                "weight_kg": 74,
                "waist_cm": 84,
                "hip_cm": 96,
                "ethnicity": "south_asian",
                "sat_fat_freq": "rarely",
                "sugar_freq": "sometimes",
                "veg_freq": "often",
                "alcohol_freq": "never",
                "omega3_freq": "sometimes",
                "smoke_status": "never",
            },
        )
        assert st_put == 200 and put_res["has_profile"] is True

        _upload_batch(pat["token"], session_id="prof-s1", seq=0, start_ts=1730005000.0)
        st_tw, tw = _api("GET", "/api/twin/current", token=pat["token"])
        assert st_tw == 200
        assert tw["has_profile"] is True
        assert tw["twin_state"] is None
        assert tw["sufficiency"]["status"] == "PARTIAL_HARDWARE_ONLY"
        assert tw["factor_provenance"]["total_factors"] == 72
        assert tw["factor_provenance"]["active_factors"] == 70
        assert tw["factor_provenance"]["retired_ids"] == ["F34", "F35"]
