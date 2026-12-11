"""Phase D2.1 verification suite: clinician RBAC, explicit verification,
patient consent grant/revoke, IDOR protection, audit logging, and idempotent migrations.
Uses isolated tmp_path SQLite databases exclusively.
"""

from __future__ import annotations

import asyncio
import json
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
def rbac_env(tmp_path, monkeypatch):
    monkeypatch.setattr(server, "DB_PATH", tmp_path / "d2_1_isolated.db")
    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", "test-provision-secret-key")
    server.init_db()
    return server


def _create_verified_doctor(email="dr.neha@meridianheart.in", reg="MMC-2010-44821"):
    st, doc = _api(
        "POST",
        "/api/auth/doctor/signup",
        payload={
            "email": email,
            "name": "Dr. Neha Raghavan",
            "password": "DoctorPassword123!",
            "specialty": "Interventional Cardiology",
            "medical_council": "Maharashtra Medical Council",
            "registration_number": reg,
            "institution": "Meridian Heart Institute",
        },
    )
    assert st == 200
    assert doc["verification_status"] == "PENDING"

    st_v, v_res = _api(
        "POST",
        f"/api/admin/doctors/{doc['user_id']}/verify",
        payload={"verification_status": "VERIFIED"},
        headers={"X-Admin-Key": "test-provision-secret-key"},
    )
    assert st_v == 200
    assert v_res["doctor_profile"]["verification_status"] == "VERIFIED"
    return doc


def _upload_esp32_batch(token: str, *, session_id: str, seq: int, start_ts: float, is_lead_off: bool = False):
    samples = [(-2048.0 if is_lead_off else float((i % 200) - 100)) for i in range(250)]
    st, res = _api(
        "POST",
        "/api/telemetry/batch",
        token=token,
        payload={
            "schemaVersion": "1.1.0",
            "batchId": f"{session_id}-b-{seq}",
            "deviceId": "AA:BB:CC:DD:EE:01",
            "deviceName": "CardioCore-C3",
            "sessionId": session_id,
            "sequenceNumber": seq,
            "startTimestamp": start_ts,
            "endTimestamp": start_ts + 5.0,
            "deviceTimestamp": 100.0 + seq * 5.0,
            "mobileReceivedTimestamp": start_ts + 5.02,
            "signalQuality": "POOR" if is_lead_off else "UNKNOWN",
            "heartRate": None,
            "hrv": None,
            "spo2": None,
            "temperature": None,
            "battery": None,
            "motion": {
                "timestamp": start_ts + 5.0,
                "activityLevel": "Stationary",
                "motionIndex": 0.008,
                "axMg": 5,
                "ayMg": -6,
                "azMg": 1008,
                "accelMagnitudeMg": 1008,
                "unit": "mg",
            },
            "ecgSamples": samples,
            "ecgSampleRate": 250.0,
            "ecgUnit": "adc_counts",
            "sampleCount": len(samples),
            "packetCount": 10,
            "isLeadOff": is_lead_off,
            "isSaturated": False,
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
            "deviceUptimeSeconds": 100 + seq * 5,
            "deviceRebootDetected": False,
            "ecgSequenceNumbers": list(range(10)),
            "ecgSequenceGaps": 1 if is_lead_off else 0,
        },
    )
    assert st == 200
    assert res["status"] == "ACK"
    return res


class TestAuthAndRbacSecurity:
    def test_existing_patient_and_flutter_ingestion_compat_plus_token_hashing(self, rbac_env):
        st, p = _api(
            "POST",
            "/api/auth/signup",
            payload={"email": "flutter_pat@cardiocore.ai", "name": "Aarav Menon", "password": "secretpassword"},
        )
        assert st == 200
        assert p["role"] == "patient"
        raw_token = p["token"]

        # Token must be stored hashed at rest, never plaintext
        with rbac_env.db() as conn:
            stored = conn.execute("SELECT token FROM tokens WHERE user_id = ?", (p["user_id"],)).fetchone()
            assert stored["token"] != raw_token
            assert stored["token"] == clinical_rbac.hash_session_token(raw_token)

        # Flutter telemetry upload & login work identically
        _upload_esp32_batch(raw_token, session_id="esp32c3-s1", seq=0, start_ts=1730000000.0)
        st_me, me_data = _api("GET", "/api/me", token=raw_token)
        assert st_me == 200
        assert me_data["role"] == "patient"
        assert me_data["email"] == "flutter_pat@cardiocore.ai"

        # Patient cannot log in via clinician login or call doctor-only routes
        st_dl, _ = _api(
            "POST",
            "/api/auth/doctor/login",
            payload={"email": "flutter_pat@cardiocore.ai", "password": "secretpassword"},
        )
        assert st_dl == 403

        st_doc, _ = _api("GET", "/api/doctor/patients", token=raw_token)
        assert st_doc == 403

    def test_unverified_doctor_cannot_access_records_or_receive_consent(self, rbac_env):
        # Register unverified doctor
        st, doc = _api(
            "POST",
            "/api/auth/doctor/signup",
            payload={
                "email": "pending.doc@hospital.org",
                "name": "Dr. Pending",
                "password": "DoctorPassword123!",
                "specialty": "Cardiology",
                "medical_council": "MMC",
                "registration_number": "REG-UNVER-01",
                "institution": "City Heart",
            },
        )
        assert st == 200
        assert doc["verification_status"] == "PENDING"

        # Unverified doctor blocked from doctor endpoints
        st_list, _ = _api("GET", "/api/doctor/patients", token=doc["token"])
        assert st_list == 403

        # Wrong provisioning key rejected
        st_bad_key, _ = _api(
            "POST",
            f"/api/admin/doctors/{doc['user_id']}/verify",
            payload={"verification_status": "VERIFIED"},
            headers={"X-Admin-Key": "wrong-key"},
        )
        assert st_bad_key == 403

        # Patient cannot grant consent to unverified doctor
        _, pat = _api(
            "POST",
            "/api/auth/signup",
            payload={"email": "pat1@cardiocore.ai", "name": "Pat One", "password": "password123"},
        )
        st_grant, _ = _api(
            "POST",
            "/api/consents/grant",
            token=pat["token"],
            payload={"doctor_email": "pending.doc@hospital.org"},
        )
        assert st_grant == 403

    def test_expired_and_invalid_tokens_rejected(self, rbac_env):
        _, pat = _api(
            "POST",
            "/api/auth/signup",
            payload={"email": "exp@cardiocore.ai", "name": "Expired User", "password": "password123"},
        )
        raw = pat["token"]
        # Force expiry in DB
        with rbac_env.db() as conn:
            conn.execute(
                "UPDATE tokens SET expires_at = ? WHERE user_id = ?",
                (time.time() - 60.0, pat["user_id"]),
            )

        st_exp, _ = _api("GET", "/api/me", token=raw)
        assert st_exp == 401
        st_bad, _ = _api("GET", "/api/me", token="totally-invalid-token")
        assert st_bad == 401
        st_missing, _ = _api("GET", "/api/doctor/patients")
        assert st_missing == 401


class TestConsentScopingIdorAndMeasurementIntegrity:
    def test_doctor_consent_workflow_idor_protection_revocation_and_audit(self, rbac_env):
        doc = _create_verified_doctor()
        _, pat_a = _api(
            "POST",
            "/api/auth/signup",
            payload={"email": "alice_wearable@cardiocore.ai", "name": "Alice", "password": "password123"},
        )
        _, pat_b = _api(
            "POST",
            "/api/auth/signup",
            payload={"email": "bob_wearable@cardiocore.ai", "name": "Bob", "password": "password123"},
        )

        # Upload telemetry for both Alice (valid + lead-off batch) and Bob (unassigned)
        _upload_esp32_batch(pat_a["token"], session_id="alice-esp32-s1", seq=0, start_ts=1730000100.0, is_lead_off=False)
        _upload_esp32_batch(pat_a["token"], session_id="alice-esp32-s1", seq=1, start_ts=1730000105.0, is_lead_off=True)
        _upload_esp32_batch(pat_b["token"], session_id="bob-secret-s1", seq=0, start_ts=1730000200.0, is_lead_off=False)

        # Before consent: doctor roster is empty & direct access to Alice or Bob returns 403
        st_list0, list0 = _api("GET", "/api/doctor/patients", token=doc["token"])
        assert st_list0 == 200 and list0["count"] == 0
        assert _api("GET", f"/api/doctor/patients/{pat_a['user_id']}/overview", token=doc["token"])[0] == 403
        assert _api("GET", f"/api/doctor/patients/{pat_b['user_id']}/telemetry/recent", token=doc["token"])[0] == 403

        # Alice grants consent to Dr. Neha
        st_g, g_res = _api(
            "POST",
            "/api/consents/grant",
            token=pat_a["token"],
            payload={"doctor_email": "dr.neha@meridianheart.in", "scope": "telemetry_and_twin"},
        )
        assert st_g == 200
        assert g_res["consent"]["status"] == "ACTIVE"

        # Alice inspects active grants via /api/consents
        st_c, c_res = _api("GET", "/api/consents", token=pat_a["token"])
        assert st_c == 200 and len(c_res["consents"]) == 1

        # Doctor login returns verified status & populates roster ONLY with Alice (not Bob)
        st_dl, dl_res = _api(
            "POST",
            "/api/auth/doctor/login",
            payload={"email": "dr.neha@meridianheart.in", "password": "DoctorPassword123!"},
        )
        assert st_dl == 200
        doc_token = dl_res["token"]

        st_list1, list1 = _api("GET", "/api/doctor/patients", token=doc_token)
        assert st_list1 == 200
        assert list1["count"] == 1
        assert list1["patients"][0]["patient_id"] == pat_a["user_id"]

        # Overview respects actual hardware state & honest unavailable vitals
        st_ov, ov = _api("GET", f"/api/doctor/patients/{pat_a['user_id']}/overview", token=doc_token)
        assert st_ov == 200
        assert ov["ingestion_stats"]["total_batches"] == 2
        assert ov["ingestion_stats"]["total_samples"] == 500
        assert ov["ingestion_stats"]["lead_off_batches"] == 1
        assert ov["twin_state"] is None
        assert ov["sufficiency"]["status"] == "PARTIAL_HARDWARE_ONLY"
        assert ov["unavailable_metrics"]["heart_rate"] is None
        assert ov["unavailable_metrics"]["hrv"] is None
        assert ov["unavailable_metrics"]["spo2"] is None
        assert ov["unavailable_metrics"]["battery"] is None
        assert ov["unavailable_metrics"]["skin_temperature"] is None
        assert ov["unavailable_metrics"]["skin_temperature_status"] == "REMOVED"
        assert ov["factor_provenance"]["total_factors"] == 72
        assert ov["factor_provenance"]["active_factors"] == 70
        assert ov["factor_provenance"]["retired_ids"] == ["F34", "F35"]

        # Bounded pagination & time-range filter work on /telemetry/recent
        st_rec, rec = _api(
            "GET",
            f"/api/doctor/patients/{pat_a['user_id']}/telemetry/recent",
            token=doc_token,
            query="limit=1&offset=0&start=1730000104&end=1730000115",
        )
        assert st_rec == 200
        assert rec["count"] == 1
        assert rec["batches"][0]["is_lead_off"] is True
        assert rec["batches"][0]["ecg_unit"] == "adc_counts"
        assert rec["batches"][0]["heart_rate"] is None
        assert rec["batches"][0]["spo2"] is None
        assert rec["batches"][0]["temperature"] is None

        # Consented session retrieval works
        st_sess, sess = _api(
            "GET",
            f"/api/doctor/patients/{pat_a['user_id']}/telemetry/session/alice-esp32-s1",
            token=doc_token,
        )
        assert st_sess == 200 and sess["count"] == 2

        # IDOR protection: doctor CANNOT read Bob's session by swapping session_id under Alice's patient_id
        st_idor, _ = _api(
            "GET",
            f"/api/doctor/patients/{pat_a['user_id']}/telemetry/session/bob-secret-s1",
            token=doc_token,
        )
        assert st_idor == 404

        # Doctor still cannot access Bob directly
        assert _api("GET", f"/api/doctor/patients/{pat_b['user_id']}/overview", token=doc_token)[0] == 403

        # Revoke consent -> immediately blocks further doctor access
        st_rev, _ = _api(
            "POST",
            "/api/consents/revoke",
            token=pat_a["token"],
            payload={"doctor_id": doc["user_id"]},
        )
        assert st_rev == 200
        assert _api("GET", f"/api/doctor/patients/{pat_a['user_id']}/overview", token=doc_token)[0] == 403
        assert _api("GET", f"/api/doctor/patients/{pat_a['user_id']}/telemetry/recent", token=doc_token)[0] == 403
        assert _api("GET", "/api/doctor/patients", token=doc_token)[1]["count"] == 0

        # Audit logs recorded both SUCCESS and DENIED without leaking secrets or raw ECG arrays
        st_aud, aud = _api("GET", "/api/doctor/audit-logs", token=doc_token)
        assert st_aud == 200
        actions = {(row["action"], row["outcome"]) for row in aud["logs"]}
        assert ("DOCTOR_VIEW_PATIENT_OVERVIEW", "SUCCESS") in actions
        assert ("DOCTOR_VIEW_PATIENT_OVERVIEW", "DENIED") in actions
        assert ("DOCTOR_VIEW_SESSION", "DENIED") in actions
        serialized_logs = json.dumps(aud["logs"])
        assert "DoctorPassword123!" not in serialized_logs
        assert doc_token not in serialized_logs
        assert "-2048.0" not in serialized_logs

    def test_telemetry_only_scope_withholds_twin_state_until_telemetry_and_twin_granted(self, rbac_env):
        doc = _create_verified_doctor(email="scope.doc@meridianheart.in", reg="MMC-SCOPE-1")
        _, pat = _api(
            "POST",
            "/api/auth/signup",
            payload={"email": "scope_pat@cardiocore.ai", "name": "Scope Pat", "password": "password123"},
        )
        _upload_esp32_batch(pat["token"], session_id="scope-s1", seq=0, start_ts=1730000100.0)
        _api(
            "PUT",
            "/api/profile",
            token=pat["token"],
            payload={"age": 42, "sex": "male", "height_cm": 175.0, "weight_kg": 74.0},
        )

        # Grant telemetry_only scope
        st_g1, _ = _api(
            "POST",
            "/api/consents/grant",
            token=pat["token"],
            payload={"doctor_email": "scope.doc@meridianheart.in", "scope": "telemetry_only"},
        )
        assert st_g1 == 200

        # Telemetry allowed; digital twin / profile / sufficiency STRICTLY withheld
        assert _api("GET", f"/api/doctor/patients/{pat['user_id']}/telemetry/recent", token=doc["token"])[0] == 200
        assert _api("GET", f"/api/doctor/patients/{pat['user_id']}/twin", token=doc["token"])[0] == 403
        st_list, list_res = _api("GET", "/api/doctor/patients", token=doc["token"])
        assert st_list == 200
        assert list_res["patients"][0]["twin_access_permitted"] is False
        assert list_res["patients"][0]["sufficiency"] is None

        st_ov, ov1 = _api("GET", f"/api/doctor/patients/{pat['user_id']}/overview", token=doc["token"])
        assert st_ov == 200
        assert ov1["twin_access_permitted"] is False
        assert ov1["patient"]["profile"] is None
        assert ov1["baseline"] is None
        assert ov1["twin_state"] is None
        assert ov1["factor_provenance"] is None
        assert ov1["sufficiency"]["status"] == "SCOPE_RESTRICTED"

        # Upgrade scope to telemetry_and_twin -> grants baseline/provenance without fabricating twin_state
        st_g2, _ = _api(
            "POST",
            "/api/consents/grant",
            token=pat["token"],
            payload={"doctor_email": "scope.doc@meridianheart.in", "scope": "telemetry_and_twin"},
        )
        assert st_g2 == 200
        st_tw, tw = _api("GET", f"/api/doctor/patients/{pat['user_id']}/twin", token=doc["token"])
        assert st_tw == 200
        assert tw["twin_state"] is None
        assert tw["factor_provenance"]["active_factors"] == 70
        assert tw["factor_provenance"]["retired_ids"] == ["F34", "F35"]


class TestMigrationsAndLegacyTokenCompat:
    def test_pre_d2_1_migration_preserves_records_and_legacy_tokens_across_repeats(self, tmp_path, monkeypatch):
        db_file = tmp_path / "pre_d2_1.db"
        conn = sqlite3.connect(str(db_file))
        salt = "11" * 16
        pw_hash = server.hash_password("legacy-pass-123", salt)
        legacy_raw_token = "legacy-pre-d21-raw-token"
        future_exp = time.time() + 3600.0
        conn.executescript(
            f"""
            CREATE TABLE users(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                email TEXT UNIQUE NOT NULL,
                name TEXT NOT NULL,
                pw_hash TEXT NOT NULL, salt TEXT NOT NULL,
                created_at REAL NOT NULL);
            CREATE TABLE tokens(
                token TEXT PRIMARY KEY, user_id INTEGER NOT NULL,
                expires_at REAL NOT NULL);
            CREATE TABLE telemetry_batches(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                batch_id TEXT UNIQUE NOT NULL,
                user_id INTEGER NOT NULL,
                device_id TEXT NOT NULL,
                session_id TEXT NOT NULL,
                sequence_number INTEGER NOT NULL,
                start_timestamp REAL NOT NULL,
                end_timestamp REAL NOT NULL,
                device_timestamp REAL,
                mobile_received_timestamp REAL,
                server_received_timestamp REAL NOT NULL,
                signal_quality TEXT NOT NULL,
                heart_rate REAL, hrv REAL, spo2 REAL, temperature REAL, battery REAL,
                motion_activity TEXT, motion_index REAL,
                sample_count INTEGER DEFAULT 0, packet_count INTEGER DEFAULT 0,
                is_urgent INTEGER DEFAULT 0, ecg_samples TEXT,
                created_at REAL NOT NULL,
                UNIQUE(user_id, session_id, sequence_number));
            INSERT INTO users(id, email, name, pw_hash, salt, created_at)
                VALUES (1, 'phone_user@cardiocore.ai', 'Phone User', '{pw_hash}', '{salt}', 1730000000.0);
            INSERT INTO tokens(token, user_id, expires_at)
                VALUES ('{legacy_raw_token}', 1, {future_exp});
            INSERT INTO telemetry_batches(
                batch_id, user_id, device_id, session_id, sequence_number,
                start_timestamp, end_timestamp, server_received_timestamp,
                signal_quality, sample_count, ecg_samples, created_at
            ) VALUES (
                'phone-b1', 1, 'CardioCore-C3', 'phone-s1', 0,
                1730000000.0, 1730000005.0, 1730000005.1,
                'UNKNOWN', 1250, '[1, 2, 3]', 1730000005.1
            );
            """
        )
        conn.commit()
        conn.close()

        monkeypatch.setattr(server, "DB_PATH", db_file)

        # Repeated migrations must be idempotent and never corrupt counts
        for _ in range(3):
            server.init_db()

        with server.db() as chk:
            user_row = chk.execute("SELECT role FROM users WHERE id = 1").fetchone()
            assert user_row["role"] == "patient"
            assert chk.execute("SELECT COUNT(*) FROM telemetry_batches").fetchone()[0] == 1
            assert chk.execute("SELECT SUM(sample_count) FROM telemetry_batches").fetchone()[0] == 1250

        # Legacy unhashed phone session token STILL authenticates seamlessly
        st_me, me_data = _api("GET", "/api/me", token=legacy_raw_token)
        assert st_me == 200
        assert me_data["email"] == "phone_user@cardiocore.ai"
        assert me_data["role"] == "patient"
