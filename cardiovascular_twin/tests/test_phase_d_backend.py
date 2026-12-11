"""Phase D verification suite: backend migrations, physical validation, ingestion,
invalid-ECG exclusion, digital twin sufficiency, retention, and FastAPI HTTP routes.
"""

from __future__ import annotations

import asyncio
import json
import math
import sqlite3
import sys
from pathlib import Path

import pytest
from fastapi import HTTPException

WEB = Path(__file__).resolve().parents[1] / "web"
if str(WEB) not in sys.path:
    sys.path.insert(0, str(WEB))

import server  # noqa: E402


async def _call_asgi(app, method: str, path: str, body: bytes = b"", headers=None):
    raw_headers = [(k.lower().encode(), v.encode()) for k, v in (headers or {}).items()]
    scope = {
        "type": "http",
        "asgi": {"version": "3.0"},
        "http_version": "1.1",
        "method": method,
        "scheme": "http",
        "path": path,
        "raw_path": path.encode(),
        "query_string": b"",
        "headers": raw_headers,
        "client": ("127.0.0.1", 50000),
        "server": ("127.0.0.1", 8000),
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
    return start["status"], chunks


@pytest.fixture()
def phase_d_env(tmp_path, monkeypatch):
    db_file = tmp_path / "phase_d_telemetry.db"
    monkeypatch.setattr(server, "DB_PATH", db_file)
    server.init_db()
    return server


def _signup_header(srv, email="wearable_patient@cardiocore.ai", name="Patient One"):
    res = srv.signup(server.SignupIn(email=email, name=name, password="strongpassword123"))
    return f"Bearer {res['token']}", res["token"]


def _esp32_batch(
    *,
    batch_id="esp32-batch-001",
    session_id="esp32c3-sess-1",
    seq=1,
    start_ts=1730000000.0,
    end_ts=1730000005.0,
    device_ts=120.0,
    samples=None,
    is_lead_off=False,
    is_saturated=False,
    sqi="UNKNOWN",
    uptime_s=120,
    reboot=False,
    ecg_seqs=None,
):
    if samples is None:
        samples = [float((i % 200) - 100) for i in range(1250)]
    if ecg_seqs is None:
        ecg_seqs = list(range(1, 51))
    return server.TelemetryBatchIn(
        schemaVersion="1.1.0",
        batchId=batch_id,
        deviceId="AA:BB:CC:DD:EE:01",
        deviceName="CardioCore-C3",
        sessionId=session_id,
        sequenceNumber=seq,
        startTimestamp=start_ts,
        endTimestamp=end_ts,
        deviceTimestamp=device_ts,
        mobileReceivedTimestamp=end_ts + 0.04,
        signalQuality=sqi,
        heartRate=None,
        hrv=None,
        spo2=None,
        temperature=None,
        battery=None,
        motion=server.MotionIn(
            timestamp=end_ts,
            activityLevel="Stationary",
            motionIndex=1.004,
            axMg=12,
            ayMg=-8,
            azMg=1004,
            accelMagnitudeMg=1004,
            unit="mg",
        ),
        ecgSamples=samples,
        ecgSampleRate=250.0,
        ecgUnit="adc_counts",
        sampleCount=len(samples),
        packetCount=len(ecg_seqs),
        isLeadOff=is_lead_off,
        isSaturated=is_saturated,
        sensorAvailability={
            "ecg": True,
            "motion": True,
            "hr": False,
            "hrv": False,
            "spo2": False,
            "battery": False,
            "skin_temp": False,
        },
        firmwareVersion="1.1.0-c3",
        negotiatedMtu=185,
        deviceUptimeSeconds=uptime_s,
        deviceRebootDetected=reboot,
        ecgSequenceNumbers=ecg_seqs,
        ecgSequenceGaps=0,
    )


class TestLegacyDatabaseMigration:
    def test_pre_phase_d_schema_migrates_preserving_legacy_records(self, tmp_path, monkeypatch):
        legacy_db = tmp_path / "legacy_pre_phase_d.db"
        conn = sqlite3.connect(str(legacy_db))
        conn.executescript(
            """
            CREATE TABLE users (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                email TEXT UNIQUE NOT NULL,
                name TEXT NOT NULL,
                pw_hash TEXT NOT NULL,
                salt TEXT NOT NULL,
                created_at REAL NOT NULL
            );
            CREATE TABLE telemetry_batches (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id INTEGER NOT NULL REFERENCES users(id),
                batch_id TEXT NOT NULL,
                device_id TEXT NOT NULL,
                session_id TEXT NOT NULL,
                sequence_number INTEGER NOT NULL,
                start_timestamp REAL NOT NULL,
                end_timestamp REAL NOT NULL,
                device_timestamp REAL,
                mobile_received_timestamp REAL,
                server_received_timestamp REAL NOT NULL,
                signal_quality TEXT DEFAULT 'UNKNOWN',
                heart_rate REAL,
                hrv REAL,
                spo2 REAL,
                temperature REAL,
                battery REAL,
                motion_activity TEXT,
                motion_index REAL,
                sample_count INTEGER DEFAULT 0,
                packet_count INTEGER DEFAULT 0,
                is_urgent INTEGER DEFAULT 0,
                ecg_samples TEXT DEFAULT '[]',
                created_at REAL NOT NULL,
                UNIQUE(user_id, batch_id),
                UNIQUE(user_id, session_id, sequence_number)
            );
            INSERT INTO users (id, email, name, pw_hash, salt, created_at)
                VALUES (1, 'legacy@cardiocore.ai', 'Legacy User', 'hash', '00', 1700000000.0);
            INSERT INTO telemetry_batches (
                user_id, batch_id, device_id, session_id, sequence_number,
                start_timestamp, end_timestamp, server_received_timestamp,
                signal_quality, heart_rate, hrv,
                spo2, temperature, battery, ecg_samples, created_at
            ) VALUES (
                1, 'legacy-b1', 'Old-Wearable', 'legacy-s1', 0,
                1700000000.0, 1700000005.0, 1700000005.2,
                'GOOD', 72.0, 48.0,
                98.0, 36.65, 88.0, '[0.1, 0.2]', 1700000005.0
            );
            """
        )
        conn.commit()
        conn.close()

        monkeypatch.setattr(server, "DB_PATH", legacy_db)
        with server.db() as migrated:
            cols = {
                r["name"]
                for r in migrated.execute("PRAGMA table_info(telemetry_batches)").fetchall()
            }
            assert {
                "schema_version",
                "ecg_unit",
                "is_lead_off",
                "is_saturated",
                "sensor_availability_json",
                "motion_ax_mg",
                "accel_magnitude_mg",
                "device_reboot_detected",
                "ecg_sequence_numbers",
            }.issubset(cols)

            tables = {
                r["name"]
                for r in migrated.execute(
                    "SELECT name FROM sqlite_master WHERE type='table'"
                ).fetchall()
            }
            assert {"wearable_devices", "recording_sessions"}.issubset(tables)

            legacy_row = migrated.execute(
                "SELECT temperature, ecg_unit FROM telemetry_batches WHERE batch_id = 'legacy-b1'"
            ).fetchone()
            assert legacy_row["temperature"] == pytest.approx(36.65)
            assert legacy_row["ecg_unit"] == "normalized"


class TestValidationAndHttpContract:
    def test_rejects_out_of_range_adc_nan_and_reversed_timestamps(self):
        with pytest.raises(ValueError, match="2047"):
            _esp32_batch(samples=[0.0, 2048.0])
        with pytest.raises(ValueError, match="2047"):
            _esp32_batch(samples=[-2049.0])
        with pytest.raises(ValueError, match="non-finite"):
            _esp32_batch(samples=[0.0, math.nan])
        with pytest.raises(ValueError, match="endTimestamp"):
            _esp32_batch(start_ts=100.0, end_ts=99.0)
        with pytest.raises(ValueError, match="uint8"):
            _esp32_batch(ecg_seqs=[0, 256])

        with pytest.raises(ValueError):
            server.MotionIn(axMg=5000, unit="mg")

    def test_http_endpoints_auth_duplicate_reboot_and_payload_limit(self, phase_d_env):
        # Health check over ASGI
        status_h, body_h = asyncio.run(_call_asgi(server.app, "GET", "/api/health"))
        assert status_h == 200
        health_json = json.loads(body_h.decode())
        assert health_json["ok"] is True
        assert health_json["phase"] == "D"

        # SPA root & wearable dashboard JS served cleanly
        status_js, body_js = asyncio.run(_call_asgi(server.app, "GET", "/static/app.js"))
        assert status_js == 200
        assert b"buildWearableSectionHTML" in body_js

        # Unauthenticated upload rejected via HTTP 401
        payload_dict = _esp32_batch().model_dump()
        status_unauth, _ = asyncio.run(
            _call_asgi(
                server.app,
                "POST",
                "/api/telemetry/batch",
                body=json.dumps(payload_dict).encode(),
                headers={"Content-Type": "application/json"},
            )
        )
        assert status_unauth == 401

        auth_hdr, _ = _signup_header(phase_d_env)

        # First valid ESP32-C3 batch over HTTP ASGI route
        st1, b1 = asyncio.run(
            _call_asgi(
                server.app,
                "POST",
                "/api/telemetry/batch",
                body=json.dumps(payload_dict).encode(),
                headers={"Content-Type": "application/json", "Authorization": auth_hdr},
            )
        )
        assert st1 == 200
        d1 = json.loads(b1.decode())
        assert d1["status"] == "ACK"
        assert d1["duplicate"] is False
        assert d1["deviceRebootDetected"] is False

        # Exact duplicate retry by batchId is idempotent
        st_dup, b_dup = asyncio.run(
            _call_asgi(
                server.app,
                "POST",
                "/api/telemetry/batch",
                body=json.dumps(payload_dict).encode(),
                headers={"Content-Type": "application/json", "Authorization": auth_hdr},
            )
        )
        assert st_dup == 200
        assert json.loads(b_dup.decode())["duplicate"] is True

        # Device timestamp drop / reboot detection across consecutive batches + uint8 rollover
        reboot_dict = _esp32_batch(
            batch_id="esp32-batch-002",
            seq=2,
            start_ts=1730000005.0,
            end_ts=1730000010.0,
            device_ts=3.0,  # rolled backwards from 120.0
            uptime_s=3,
            ecg_seqs=list(range(240, 256)) + list(range(0, 34)),
        ).model_dump()
        st2, b2 = asyncio.run(
            _call_asgi(
                server.app,
                "POST",
                "/api/telemetry/batch",
                body=json.dumps(reboot_dict).encode(),
                headers={"Content-Type": "application/json", "Authorization": auth_hdr},
            )
        )
        assert st2 == 200
        assert json.loads(b2.decode())["deviceRebootDetected"] is True

        # Summary & session endpoints reflect hardware + uint8 rollover
        summary = phase_d_env.get_telemetry_summary(authorization=auth_hdr)
        assert summary["stats"]["total_batches"] == 2
        assert summary["stats"]["total_samples"] == 2500
        assert summary["devices"][0]["device_name"] == "CardioCore-C3"
        assert summary["sessions"][0]["device_reboot_count"] == 1

        sess = phase_d_env.get_session_telemetry("esp32c3-sess-1", authorization=auth_hdr)
        assert sess["count"] == 2
        assert sess["batches"][1]["device_reboot_detected"] is True
        assert 255 in sess["batches"][1]["ecg_sequence_numbers"]

        # Malformed ADC count rejected via FastAPI HTTP 422
        bad_dict = _esp32_batch().model_dump()
        bad_dict["batchId"] = "bad-1"
        bad_dict["sequenceNumber"] = 3
        bad_dict["ecgSamples"] = [3000.0]
        st_bad, _ = asyncio.run(
            _call_asgi(
                server.app,
                "POST",
                "/api/telemetry/batch",
                body=json.dumps(bad_dict).encode(),
                headers={"Content-Type": "application/json", "Authorization": auth_hdr},
            )
        )
        assert st_bad == 422

        # Oversized payload rejected via request limit middleware HTTP 413
        huge_body = b"x" * (server.MAX_REQUEST_BODY_BYTES + 64)
        st_huge, _ = asyncio.run(
            _call_asgi(
                server.app,
                "POST",
                "/api/telemetry/batch",
                body=huge_body,
                headers={
                    "Content-Type": "application/json",
                    "Content-Length": str(len(huge_body)),
                    "Authorization": auth_hdr,
                },
            )
        )
        assert st_huge == 413


class TestQualityExclusionTwinAndPrivacy:
    def test_lead_off_and_saturated_ecg_stored_for_debug_but_excluded_from_baseline(self, phase_d_env):
        auth_hdr, _ = _signup_header(phase_d_env, email="leadoff@cardiocore.ai")

        # 3 batches: 2 with disconnected electrodes (lead-off), 1 with ADC saturation, valid MPU6050
        for idx, (lo, sat) in enumerate([(True, False), (True, False), (False, True)], start=1):
            phase_d_env.ingest_telemetry_batch(
                _esp32_batch(
                    batch_id=f"fault-b-{idx}",
                    seq=idx,
                    start_ts=1730000100.0 + idx * 5,
                    end_ts=1730000105.0 + idx * 5,
                    device_ts=10.0 + idx * 5,
                    samples=[-2048.0 if lo else 2047.0] * 1250,
                    is_lead_off=lo,
                    is_saturated=sat,
                    sqi="POOR",
                ),
                authorization=auth_hdr,
            )

        # Samples ARE preserved for engineering inspection
        recent = phase_d_env.get_recent_telemetry(limit=10, authorization=auth_hdr)
        assert recent["count"] == 3
        assert recent["batches"][0]["ecg_unit"] == "adc_counts"
        assert any(b["is_lead_off"] for b in recent["batches"])
        assert any(b["is_saturated"] for b in recent["batches"])

        # Trigger assimilation across uploaded window
        assim = phase_d_env.assimilate_telemetry(
            body={"start": 1730000000.0, "end": 1730000300.0, "window": 300},
            authorization=auth_hdr,
        )
        assert assim["ok"] is True

        twin = phase_d_env.get_current_twin_state(authorization=auth_hdr)
        # Must NOT compute biomarker twin or resting HR/HRV from raw/lead-off ADC counts
        assert twin["twin_state"] is None
        assert twin["sufficiency"]["capable_of_biomarker_inference"] is False
        assert twin["sufficiency"]["status"] == "PARTIAL_HARDWARE_ONLY"
        assert twin["baseline"]["channels"]["ecg_amplitude_range"]["n"] == 0
        assert twin["baseline"]["channels"]["resting_heart_rate"]["n"] == 0
        assert twin["baseline"]["channels"]["hrv_rmssd"]["n"] == 0
        # Valid MPU6050 motion channel updates independently
        assert twin["baseline"]["channels"]["motion_index"]["n"] >= 1
        assert twin["baseline"]["channels"]["accel_magnitude_mg"]["mean"] == pytest.approx(1004.0)

        # Factor provenance preserves 72-factor registry (70 active, F34 & F35 retired)
        prov = twin["factor_provenance"]
        assert prov["total_factors"] == 72
        assert prov["active_factors"] == 70
        assert prov["retired_factors"] == 2
        assert prov["retired_ids"] == ["F34", "F35"]

        # Reset baseline clears motion observations too
        reset_res = phase_d_env.reset_personal_baseline(authorization=auth_hdr)
        assert reset_res["ok"] is True
        twin_after_reset = phase_d_env.get_current_twin_state(authorization=auth_hdr)
        assert twin_after_reset["baseline"]["channels"]["motion_index"]["n"] == 0

    def test_user_data_isolation_retention_and_deletion(self, phase_d_env):
        auth_a, _ = _signup_header(phase_d_env, email="alice@cardiocore.ai", name="Alice")
        auth_b, _ = _signup_header(phase_d_env, email="bob@cardiocore.ai", name="Bob")

        for i in range(1, 5):
            phase_d_env.ingest_telemetry_batch(
                _esp32_batch(
                    batch_id=f"alice-b-{i}",
                    session_id="alice-sess",
                    seq=i,
                    start_ts=1700000000.0 + i * 5,
                    end_ts=1700000005.0 + i * 5,
                ),
                authorization=auth_a,
            )

        # Bob sees zero batches or sessions from Alice
        assert phase_d_env.get_recent_telemetry(authorization=auth_b)["count"] == 0
        assert phase_d_env.get_telemetry_summary(authorization=auth_b)["stats"]["total_batches"] == 0

        # Apply retention keeping maxBatches=2 for Alice
        ret = phase_d_env.apply_telemetry_retention(
            server.RetentionPolicyIn(maxAgeDays=3650.0, maxBatches=2),
            authorization=auth_a,
        )
        assert ret["deleted_batches"] == 2
        assert phase_d_env.get_telemetry_summary(authorization=auth_a)["stats"]["total_batches"] == 2

        # Delete Alice's session
        del_sess = phase_d_env.delete_telemetry_session("alice-sess", authorization=auth_a)
        assert del_sess["deleted_batches"] == 2
        assert phase_d_env.get_telemetry_summary(authorization=auth_a)["stats"]["total_batches"] == 0
