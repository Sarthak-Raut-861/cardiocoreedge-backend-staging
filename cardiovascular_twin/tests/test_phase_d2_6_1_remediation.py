"""
test_phase_d2_6_1_remediation.py
================================
Phase D2.6.1 Regression Suite:
- Backend defense-in-depth packet deduplication on ingest & assimilation.
- Legitimate sequential identical-sample packets preserved.
- Provenance-aware deduplicated read views for Patient & Consented Doctor APIs.
- Idempotent, reversible historical technical baseline remediation with
  multi-factor user identity check & physiological baseline preservation.
- Strict patient isolation and doctor consent enforcement.
"""

from __future__ import annotations

import asyncio
import json
import sqlite3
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
from telemetry.dedup_remediation import (  # noqa: E402
    inspect_and_deduplicate_ecg_payload,
    remediate_historical_duplication,
    revert_remediated_baseline,
)


async def _req(app, method: str, path: str, body=None, headers=None):
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://testserver") as client:
        return await client.request(method, path, json=body, headers=headers)


def call_api(app, method: str, path: str, body=None, headers=None):
    return asyncio.run(_req(app, method, path, body=body, headers=headers))


@pytest.fixture
def d261_env(tmp_path, monkeypatch):
    test_db = tmp_path / "phase_d261_isolated.db"
    monkeypatch.setattr(server, "DB_PATH", test_db)
    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", "d261-admin-key")
    server.init_db()
    return server, test_db


def _chunk(seed: float) -> list[float]:
    return [round(seed + (i * 0.5), 1) for i in range(25)]


class TestPhaseD261BackendDedupAndRemediation:
    def test_legitimate_identical_sequential_packets_never_stripped(self):
        # Seq 10 -> 11 with identical 25-sample rails must NOT be deduplicated.
        rail = [-2048.0] * 25
        res = inspect_and_deduplicate_ecg_payload(
            ecg_samples=rail + rail,
            ecg_sequence_numbers=[10, 11],
        )
        assert res.duplicate_packet_count == 0
        assert res.deduplicated_sample_count == 50
        assert res.deduplicated_sequence_numbers == [10, 11]
        assert res.integrity_status == "CLEAN"

    def test_adjacent_duplicate_pairs_stripped_preserving_raw_counts(self):
        c10 = _chunk(100.0)
        c11 = _chunk(200.0)
        res = inspect_and_deduplicate_ecg_payload(
            ecg_samples=c10 + c10 + c11 + c11,
            ecg_sequence_numbers=[10, 10, 11, 11],
            raw_sequence_gaps=2,
            batch_id="b-dup",
            session_id="s-dup",
        )
        assert res.integrity_status == "DUPLICATE_PACKETS_DETECTED"
        assert res.duplicate_packet_count == 2
        assert res.original_sample_count == 100
        assert res.deduplicated_sample_count == 50
        assert res.deduplicated_sequence_numbers == [10, 11]
        assert res.deduplicated_samples == c10 + c11
        assert res.recomputed_sequence_gaps == 0

    def test_ingest_defense_and_patient_doctor_deduplicated_views(self, d261_env):
        srv, db_path = d261_env
        app = srv.app

        # Signup Patient A, Patient B, and Verified Doctor
        r_a = call_api(app, "POST", "/api/auth/signup", {"email": "sarthak123@gmail.com", "name": "sarthak", "password": "Password123!"})
        assert r_a.status_code == 200
        tok_a = r_a.json()["token"]
        uid_a = r_a.json()["user_id"]

        r_b = call_api(app, "POST", "/api/auth/signup", {"email": "other@cardiocore.local", "name": "Other", "password": "Password123!"})
        assert r_b.status_code == 200
        tok_b = r_b.json()["token"]

        r_d = call_api(
            app,
            "POST",
            "/api/auth/doctor/signup",
            {
                "email": "dr.d261@cardiocore.local",
                "name": "Dr. D261",
                "password": "Password123!",
                "specialty": "Cardiology",
                "medical_council": "MMC",
                "registration_number": "MMC-261",
                "institution": "Bench",
            },
        )
        assert r_d.status_code == 200
        tok_d = r_d.json()["token"]
        did = r_d.json()["user_id"]
        assert call_api(
            app,
            "POST",
            f"/api/admin/doctors/{did}/verify",
            {"verification_status": "VERIFIED"},
            headers={"X-Admin-Key": "d261-admin-key"},
        ).status_code == 200

        assert call_api(
            app,
            "POST",
            "/api/consents/grant",
            {"doctor_id": did, "scope": "telemetry_and_twin", "confirmed": True},
            headers={"Authorization": f"Bearer {tok_a}"},
        ).status_code == 200

        c1 = _chunk(10.0)
        c2 = _chunk(50.0)
        t0 = time.time() - 20.0
        ing = call_api(
            app,
            "POST",
            "/api/telemetry/batch",
            {
                "schemaVersion": "1.1.0",
                "batchId": "sess-dup-1_seq_1",
                "deviceId": "10:00:3B:CB:E0:12",
                "sessionId": "sess-dup-1",
                "sequenceNumber": 1,
                "startTimestamp": t0,
                "endTimestamp": t0 + 4.0,
                "deviceTimestamp": 40.0,
                "signalQuality": "POOR",
                "isLeadOff": True,
                "isSaturated": True,
                "motion": {"timestamp": t0 + 4.0, "activityLevel": "Rest", "motionIndex": 0.01, "axMg": 0, "ayMg": 0, "azMg": 1005, "accelMagnitudeMg": 1005, "unit": "mg"},
                "ecgSamples": c1 + c1 + c2 + c2,
                "ecgUnit": "adc_counts",
                "ecgSampleRate": 250.0,
                "sampleCount": 100,
                "packetCount": 4,
                "ecgSequenceNumbers": [254, 254, 255, 255],
                "ecgSequenceGaps": 2,
            },
            headers={"Authorization": f"Bearer {tok_a}"},
        )
        assert ing.status_code == 200
        body = ing.json()
        assert body["duplicatePacketsDetected"] == 2
        assert body["integrityStatus"] == "DUPLICATE_PACKETS_DETECTED"
        assert body["deduplicatedSampleCount"] == 50

        # Raw SQLite row preserves original 100 samples + annotates additive columns
        conn = sqlite3.connect(str(db_path))
        raw_row = conn.execute("SELECT sample_count, integrity_status, duplicate_packet_count, original_sample_count, deduplicated_sample_count FROM telemetry_batches WHERE user_id=?", (uid_a,)).fetchone()
        conn.close()
        assert raw_row == (100, "DUPLICATE_PACKETS_DETECTED", 2, 100, 50)

        # Patient views receive deduplicated projection (50 samples, 0 gaps)
        p_sess = call_api(app, "GET", "/api/telemetry/session/sess-dup-1", headers={"Authorization": f"Bearer {tok_a}"})
        assert p_sess.status_code == 200
        pj = p_sess.json()
        assert pj["batches"][0]["sample_count"] == 50
        assert pj["batches"][0]["raw_sample_count"] == 100
        assert pj["batches"][0]["ecg_sequence_gaps"] == 0
        assert pj["batches"][0]["ecg_samples"] == c1 + c2
        assert pj["session"]["total_samples"] == 50
        assert pj["session"]["raw_total_samples"] == 100

        # Patient isolation: Patient B denied
        assert call_api(app, "GET", "/api/telemetry/session/sess-dup-1", headers={"Authorization": f"Bearer {tok_b}"}).status_code == 404

        # Doctor view matches patient view exactly & respects consent
        d_sess = call_api(app, "GET", f"/api/doctor/patients/{uid_a}/telemetry/session/sess-dup-1", headers={"Authorization": f"Bearer {tok_d}"})
        assert d_sess.status_code == 200
        dj = d_sess.json()
        assert dj["batches"][0]["sample_count"] == 50
        assert dj["batches"][0]["ecg_samples"] == pj["batches"][0]["ecg_samples"]
        assert dj["session"]["total_samples"] == 50

        # Revoke consent -> doctor blocked
        assert call_api(app, "POST", "/api/consents/revoke", {"doctor_id": did}, headers={"Authorization": f"Bearer {tok_a}"}).status_code == 200
        assert call_api(app, "GET", f"/api/doctor/patients/{uid_a}/telemetry/session/sess-dup-1", headers={"Authorization": f"Bearer {tok_d}"}).status_code == 403

    def test_remediation_dry_run_idempotency_physio_preservation_and_revert(self, d261_env):
        srv, db_path = d261_env
        app = srv.app
        # Seed dummy rows so user gets arbitrary id then verify explicit email+id guard
        r_a = call_api(app, "POST", "/api/auth/signup", {"email": "sarthak123@gmail.com", "name": "sarthak", "password": "Password123!"})
        tok = r_a.json()["token"]
        uid = r_a.json()["user_id"]

        t0 = time.time() - 60.0
        for i in range(4):
            ci = _chunk(float(i * 10))
            cj = _chunk(float(i * 10 + 5))
            call_api(
                app,
                "POST",
                "/api/telemetry/batch",
                {
                    "schemaVersion": "1.1.0",
                    "batchId": f"esp32c3-mxhd92k3_seq_{i+1}",
                    "deviceId": "10:00:3B:CB:E0:12",
                    "sessionId": "esp32c3-mxhd92k3",
                    "sequenceNumber": i + 1,
                    "startTimestamp": t0 + i * 5.0,
                    "endTimestamp": t0 + (i + 1) * 5.0,
                    "deviceTimestamp": 50.0 + i * 5.0,
                    "signalQuality": "POOR",
                    "isLeadOff": True,
                    "motion": {"timestamp": t0 + (i + 1) * 5.0, "activityLevel": "Rest", "motionIndex": 0.01, "axMg": 0, "ayMg": 0, "azMg": 1005, "accelMagnitudeMg": 1005, "unit": "mg"},
                    "ecgSamples": ci + ci + cj + cj,
                    "ecgUnit": "adc_counts",
                    "ecgSampleRate": 250.0,
                    "sampleCount": 100,
                    "packetCount": 4,
                    "ecgSequenceNumbers": [10 + i * 2, 10 + i * 2, 11 + i * 2, 11 + i * 2],
                    "ecgSequenceGaps": 2,
                },
                headers={"Authorization": f"Bearer {tok}"},
            )

        # Inject a mock pre-existing physiological baseline entry to verify preservation
        conn = sqlite3.connect(str(db_path))
        pb_row = conn.execute("SELECT state_json FROM personal_baseline_state WHERE user_id=?", (uid,)).fetchone()
        pb = json.loads(pb_row[0])
        pb["tracker"]["stats"]["resting_heart_rate"] = {"n": 20, "mean": 68.0, "m2": 80.0}
        conn.execute("UPDATE personal_baseline_state SET state_json=? WHERE user_id=?", (json.dumps(pb), uid))
        conn.commit()
        conn.close()

        # Wrong ID with real email MUST abort without changing anything
        with pytest.raises(ValueError, match="Account verification mismatch"):
            remediate_historical_duplication(db_path, expected_email="sarthak123@gmail.com", expected_user_id=9999, dry_run=False)

        # Dry run must leave DB untouched
        dry = remediate_historical_duplication(db_path, expected_email="sarthak123@gmail.com", expected_user_id=uid, dry_run=True)
        assert dry["dry_run"] is True
        assert dry["sessions_audited"]["esp32c3-mxhd92k3"]["dedup_samples"] == 200
        assert dry["after_physiological_baseline"]["resting_heart_rate"]["mean"] == 68.0

        # Apply twice -> idempotent
        app1 = remediate_historical_duplication(db_path, expected_email="sarthak123@gmail.com", expected_user_id=uid, dry_run=False)
        conn = sqlite3.connect(str(db_path))
        hist_after_1 = conn.execute("SELECT COUNT(*) FROM digital_twin_state_history WHERE user_id=?", (uid,)).fetchone()[0]
        conn.close()

        app2 = remediate_historical_duplication(db_path, expected_email="sarthak123@gmail.com", expected_user_id=uid, dry_run=False)
        conn = sqlite3.connect(str(db_path))
        hist_after_2 = conn.execute("SELECT COUNT(*) FROM digital_twin_state_history WHERE user_id=?", (uid,)).fetchone()[0]
        conn.close()

        assert hist_after_2 == hist_after_1
        assert app1["after_technical_baseline"] == app2["after_technical_baseline"]
        assert app1["after_physiological_baseline"]["resting_heart_rate"] == {"n": 20, "mean": 68.0, "m2": 80.0}

        # Reversibility check
        rev = revert_remediated_baseline(db_path, user_id=uid)
        assert rev["reverted"] is True
