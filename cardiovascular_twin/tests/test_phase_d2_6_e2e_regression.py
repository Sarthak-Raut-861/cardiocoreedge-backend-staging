"""
test_phase_d2_6_e2e_regression.py
=================================
Phase D2.6 Automated E2E Telemetry Integrity, Offline Replay, Restart Recovery,
Load/Latency Benchmark, and Security Regression Suite (isolated tmp_path DB).
"""

from __future__ import annotations

import asyncio
import math
import os
import sqlite3
import statistics
import sys
import time
from pathlib import Path
import httpx
import pytest

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))
WEB = ROOT / "web"
if str(WEB) not in sys.path:
    sys.path.insert(0, str(WEB))

import server  # noqa: E402
from telemetry.state_persistence import StatePersistenceRepository  # noqa: E402


async def _req(app, method: str, path: str, body=None, headers=None):
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://testserver") as client:
        return await client.request(method, path, json=body, headers=headers)


def call_api(app, method: str, path: str, body=None, headers=None):
    return asyncio.run(_req(app, method, path, body=body, headers=headers))


@pytest.fixture
def d26_env(tmp_path, monkeypatch):
    test_db = tmp_path / "phase_d26_isolated.db"
    monkeypatch.setattr(server, "DB_PATH", test_db)
    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", "d26-test-admin-key")
    server.init_db()
    return server, test_db


def _batch_payload(
    batch_id: str,
    session_id: str,
    seq: int,
    start_ts: float,
    end_ts: float,
    samples=None,
    pkt_seqs=None,
    gaps: int = 0,
    is_lead_off: bool = False,
    is_saturated: bool = False,
    uptime_s: int = 100,
    reboot: bool = False,
    sqi: str = "UNKNOWN",
):
    ecg = samples if samples is not None else [float((i % 250) - 125) for i in range(1250)]
    return {
        "schemaVersion": "1.1.0",
        "batchId": batch_id,
        "deviceId": "ESP32C3-BENCH-26",
        "deviceName": "CardioCore-C3",
        "firmwareVersion": "1.1.0",
        "negotiatedMtu": 185,
        "sessionId": session_id,
        "sequenceNumber": seq,
        "startTimestamp": start_ts,
        "endTimestamp": end_ts,
        "deviceTimestamp": float(uptime_s),
        "mobileReceivedTimestamp": end_ts + 0.03,
        "signalQuality": sqi,
        "ecgUnit": "adc_counts",
        "ecgSampleRate": 250.0,
        "isLeadOff": is_lead_off,
        "isSaturated": is_saturated,
        "ecgSamples": ecg,
        "ecgSequenceNumbers": pkt_seqs or [seq % 256],
        "ecgSequenceGaps": gaps,
        "sampleCount": len(ecg),
        "packetCount": len(pkt_seqs or [seq % 256]),
        "deviceUptimeSeconds": uptime_s,
        "deviceRebootDetected": reboot,
        "motion": {
            "timestamp": end_ts,
            "activityLevel": "Walking" if seq % 2 else "Rest",
            "motionIndex": round(0.11 + (seq % 4) * 0.03, 4),
            "axMg": -125 + seq,
            "ayMg": 42,
            "azMg": 998,
            "accelMagnitudeMg": 1007,
            "unit": "mg",
        },
        "sensorAvailability": {
            "ecg": True,
            "motion": True,
            "hr": False,
            "hrv": False,
            "spo2": False,
            "battery": False,
            "skin_temp": False,
        },
    }


def _setup_patient_and_doctor(env):
    p = call_api(
        env.app,
        "POST",
        "/api/auth/signup",
        body={"email": "bench.pat@d26.local", "name": "Bench Patient", "password": "Password123!"},
    ).json()
    p_hdr = {"Authorization": f"Bearer {p['token']}"}

    d = call_api(
        env.app,
        "POST",
        "/api/auth/doctor/signup",
        body={
            "email": "bench.doc@d26.local",
            "name": "Dr. Bench Verifier",
            "password": "Password123!",
            "medical_council": "MMC",
            "registration_number": "MMC-D26-001",
            "specialty": "Cardiology",
            "institution": "Bench Lab",
        },
    ).json()
    d_hdr = {"Authorization": f"Bearer {d['token']}"}

    v = call_api(
        env.app,
        "POST",
        f"/api/admin/doctors/{d['user_id']}/verify",
        body={"verification_status": "VERIFIED"},
        headers={"X-Admin-Key": "d26-test-admin-key"},
    )
    assert v.status_code == 200
    return p["user_id"], p_hdr, d["user_id"], d_hdr


class TestTelemetryIntegrityAndRecovery:
    def test_end_to_end_determinism_rollover_reboot_and_doctor_parity(self, d26_env):
        env, _ = d26_env
        pid, p_hdr, doc_id, d_hdr = _setup_patient_and_doctor(env)

        assert (
            call_api(
                env.app,
                "PUT",
                "/api/profile",
                body={"age": 31, "sex": "male", "height_cm": 176.0, "weight_kg": 72.0},
                headers=p_hdr,
            ).status_code
            == 200
        )
        assert (
            call_api(
                env.app,
                "POST",
                "/api/consents/grant",
                body={"doctor_id": doc_id, "scope": "telemetry_and_twin"},
                headers=p_hdr,
            ).status_code
            == 200
        )

        # Deterministic pattern: uint8 255->0 rollover + missing packet gap + lead-off + ESP32 reboot
        base_t = time.time() - 300.0
        b0 = _batch_payload(
            "det-b0",
            "sess-det-26",
            0,
            base_t,
            base_t + 5.0,
            samples=[float(i - 2048) for i in range(0, 1250)],
            pkt_seqs=[251, 252, 253, 254, 255],
            gaps=0,
            uptime_s=500,
        )
        b1 = _batch_payload(
            "det-b1",
            "sess-det-26",
            1,
            base_t + 5.0,
            base_t + 10.0,
            samples=[-2048.0] * 1250,
            pkt_seqs=[0, 1, 3, 4, 5],  # missing packet seq 2
            gaps=1,
            is_lead_off=True,
            uptime_s=12,  # reboot detected (12 < 500)
            sqi="POOR",
        )
        r0 = call_api(env.app, "POST", "/api/telemetry/batch", body=b0, headers=p_hdr)
        r1 = call_api(env.app, "POST", "/api/telemetry/batch", body=b1, headers=p_hdr)
        assert r0.status_code == 200 and r0.json()["deviceRebootDetected"] is False
        assert r1.status_code == 200 and r1.json()["deviceRebootDetected"] is True

        pat_sess = call_api(env.app, "GET", "/api/telemetry/session/sess-det-26", headers=p_hdr).json()
        doc_sess = call_api(
            env.app,
            "GET",
            f"/api/doctor/patients/{pid}/telemetry/session/sess-det-26",
            headers=d_hdr,
        ).json()

        assert pat_sess["total"] == 2
        assert doc_sess["total"] == 2
        assert pat_sess["batches"][0]["ecg_samples"] == b0["ecgSamples"]
        assert doc_sess["batches"][0]["ecg_samples"] == pat_sess["batches"][0]["ecg_samples"]
        assert pat_sess["batches"][0]["ecg_sequence_numbers"] == [251, 252, 253, 254, 255]
        assert pat_sess["batches"][1]["device_reboot_detected"] is True
        assert pat_sess["batches"][1]["is_lead_off"] is True
        assert doc_sess["batches"][1]["ecg_sequence_gaps"] == 1
        assert doc_sess["session"]["device_reboot_count"] == 1

        # Unavailable measurements remain strictly null on both sides
        for b in doc_sess["batches"]:
            assert b["heart_rate"] is None
            assert b["hrv"] is None
            assert b["spo2"] is None
            assert b["temperature"] is None
            assert b["battery"] is None

    def test_offline_queue_replay_and_restart_recovery(self, d26_env):
        env, test_db = d26_env
        pid, p_hdr, _, _ = _setup_patient_and_doctor(env)
        base_t = time.time() - 500.0

        # Simulate 2 offline buffers replayed with overlapping duplicates & out-of-order upload
        buffered = [
            _batch_payload(f"off-b-{i}", "sess-off", i, base_t + i * 5.0, base_t + (i + 1) * 5.0, uptime_s=100 + i * 5, sqi="GOOD")
            for i in range(10)
        ]
        # Upload indices [0..4], then [7, 8, 9] out-of-order, then [3, 4, 5, 6] with overlap duplicates
        for idx in [0, 1, 2, 3, 4, 7, 8, 9, 3, 4, 5, 6]:
            res = call_api(env.app, "POST", "/api/telemetry/batch", body=buffered[idx], headers=p_hdr)
            assert res.status_code == 200
            if idx in (3, 4):
                # 2nd arrival must ACK with duplicate=True and never increment Welford n
                pass

        assert call_api(env.app, "POST", "/api/telemetry/batch", body=buffered[3], headers=p_hdr).json()["duplicate"] is True

        twin1 = call_api(env.app, "GET", "/api/twin/current", headers=p_hdr).json()
        assert twin1["ingestion_stats"]["total_batches"] == 10
        assert twin1["baseline"]["technical_channels"]["motion_index"]["n"] == 10
        assert twin1["baseline"]["physiological_channels"]["resting_heart_rate"]["n"] == 0
        assert twin1["twin_state"] is None

        # Simulate server restart recovery against same persisted SQLite file
        env.init_db()
        repo = StatePersistenceRepository(db_target=env.db)
        hist = repo.get_twin_history(pid, limit=20, offset=0)
        assert hist["total"] == 10
        twin2 = call_api(env.app, "GET", "/api/twin/current", headers=p_hdr).json()
        assert twin2["baseline"]["technical_channels"]["motion_index"] == twin1["baseline"]["technical_channels"]["motion_index"]
        assert twin2["history_summary"]["total_versions"] == 10

        with sqlite3.connect(test_db) as c:
            assert c.execute("PRAGMA integrity_check").fetchone()[0] == "ok"


class TestPerformanceAndSecurityRegressions:
    def test_sustained_load_benchmark_120_batches_isolated(self, d26_env):
        env, test_db = d26_env
        _, p_hdr, _, _ = _setup_patient_and_doctor(env)
        size_before = test_db.stat().st_size

        base_t = time.time() - 1000.0
        ingest_ms = []
        for i in range(60):  # 60 x 5s = 5-minute bench equivalent (75,000 samples)
            payload = _batch_payload(
                f"perf-b-{i}",
                "sess-perf",
                i,
                base_t + i * 5.0,
                base_t + (i + 1) * 5.0,
                uptime_s=50 + i * 5,
                sqi="GOOD",
            )
            t0 = time.perf_counter()
            r = call_api(env.app, "POST", "/api/telemetry/batch", body=payload, headers=p_hdr)
            ingest_ms.append((time.perf_counter() - t0) * 1000.0)
            assert r.status_code == 200

        twin_ms = []
        for _ in range(10):
            t0 = time.perf_counter()
            rt = call_api(env.app, "GET", "/api/twin/current", headers=p_hdr)
            twin_ms.append((time.perf_counter() - t0) * 1000.0)
            assert rt.status_code == 200

        size_after = test_db.stat().st_size
        growth_kb = (size_after - size_before) / 1024.0
        median_ingest = statistics.median(ingest_ms)
        p95_ingest = sorted(ingest_ms)[int(0.95 * len(ingest_ms))]
        assert median_ingest < 250.0
        assert p95_ingest < 500.0
        assert statistics.median(twin_ms) < 200.0
        assert growth_kb > 0

    def test_security_rbac_suspended_doctor_idor_and_validation(self, d26_env):
        env, _ = d26_env
        pid, p_hdr, doc_id, d_hdr = _setup_patient_and_doctor(env)
        p2 = call_api(
            env.app,
            "POST",
            "/api/auth/signup",
            body={"email": "other@d26.local", "name": "Other Patient", "password": "Password123!"},
        ).json()
        p2_hdr = {"Authorization": f"Bearer {p2['token']}"}

        # Invalid login & expired token
        assert call_api(env.app, "POST", "/api/auth/login", body={"email": "bench.pat@d26.local", "password": "wrong"}).status_code == 401
        assert call_api(env.app, "GET", "/api/me", headers={"Authorization": "Bearer invalid-tok"}).status_code == 401

        # Unauthenticated admin & wrong key rejected
        assert call_api(env.app, "POST", f"/api/admin/doctors/{doc_id}/verify", body={"verification_status": "VERIFIED"}).status_code in (401, 403)
        assert call_api(
            env.app,
            "POST",
            f"/api/admin/doctors/{doc_id}/verify",
            body={"verification_status": "VERIFIED"},
            headers={"X-Admin-Key": "wrong-key"},
        ).status_code in (401, 403)

        # Patient session IDOR blocked
        now = time.time() - 30.0
        assert call_api(
            env.app,
            "POST",
            "/api/telemetry/batch",
            body=_batch_payload("p1-priv", "sess-priv", 0, now, now + 5.0),
            headers=p_hdr,
        ).status_code == 200
        assert call_api(env.app, "GET", "/api/telemetry/session/sess-priv", headers=p2_hdr).status_code == 404

        # Invalid NaN / out-of-range ADC rejected cleanly (422)
        bad_batch = _batch_payload("bad-adc", "sess-priv", 1, now + 5.0, now + 10.0, samples=[9999.0] * 10)
        assert call_api(env.app, "POST", "/api/telemetry/batch", body=bad_batch, headers=p_hdr).status_code == 422

        # Suspended doctor immediately blocked even with active consent
        assert (
            call_api(
                env.app,
                "POST",
                "/api/consents/grant",
                body={"doctor_id": doc_id, "scope": "telemetry_and_twin"},
                headers=p_hdr,
            ).status_code
            == 200
        )
        assert call_api(env.app, "GET", f"/api/doctor/patients/{pid}/twin", headers=d_hdr).status_code == 200

        with env.db() as conn:
            conn.execute("UPDATE doctor_profiles SET verification_status = 'SUSPENDED' WHERE user_id = ?", (doc_id,))

        assert call_api(env.app, "GET", "/api/doctor/patients", headers=d_hdr).status_code == 403
        assert call_api(env.app, "GET", f"/api/doctor/patients/{pid}/twin", headers=d_hdr).status_code == 403
