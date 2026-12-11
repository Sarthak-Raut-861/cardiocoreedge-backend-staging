"""Tests for Phase 6A: Backend Telemetry Ingestion API (web/server.py)."""

import sys
from pathlib import Path
import pytest

WEB = Path(__file__).resolve().parents[1] / "web"
if str(WEB) not in sys.path:
    sys.path.insert(0, str(WEB))

import server  # noqa: E402


@pytest.fixture()
def temp_db(tmp_path, monkeypatch):
    monkeypatch.setattr(server, "DB_PATH", tmp_path / "test_telemetry.db")
    server.init_db()
    return server


@pytest.fixture()
def auth_user(temp_db):
    res = temp_db.signup(server.SignupIn(email="patient1@cardiocore.ai", name="Test Patient", password="password123"))
    return {"token": res["token"], "auth_header": f"Bearer {res['token']}", "email": res["email"]}


@pytest.fixture()
def auth_user_2(temp_db):
    res = temp_db.signup(server.SignupIn(email="patient2@cardiocore.ai", name="Other Patient", password="password123"))
    return {"token": res["token"], "auth_header": f"Bearer {res['token']}", "email": res["email"]}


class TestTelemetryIngestion:
    # 1. Valid telemetry batch
    def test_valid_telemetry_batch(self, temp_db, auth_user):
        batch = server.TelemetryBatchIn(
            batchId="cce-batch-001",
            deviceId="CardioCore Edge-S3",
            sessionId="sess-100",
            sequenceNumber=1,
            startTimestamp=1727670000.0,
            endTimestamp=1727670001.0,
            deviceTimestamp=1727670000.0,
            mobileReceivedTimestamp=1727670001.05,
            signalQuality="GOOD",
            heartRate=72.0,
            hrv=52.0,
            spo2=98.0,
            temperature=36.6,
            battery=88.0,
            ecgSamples=[0.05, 0.12, 0.95, -0.32, 0.0],
            sampleCount=5,
            packetCount=1,
        )
        res = temp_db.ingest_telemetry_batch(batch, auth_user["auth_header"])
        assert res["status"] == "ACK"
        assert res["batchId"] == "cce-batch-001"
        assert res["sequenceNumber"] == 1
        assert res["duplicate"] is False
        recent = temp_db.get_recent_telemetry(10, auth_user["auth_header"])
        stored = next(x for x in recent["batches"] if x["batch_id"] == "cce-batch-001")
        assert stored["temperature"] is None  # Skin temperature monitoring permanently removed

    def test_legacy_temperature_records_remain_readable(self, temp_db, auth_user):
        with temp_db.db() as conn:
            uid = conn.execute("SELECT id FROM users WHERE email = ?", (auth_user["email"],)).fetchone()["id"]
            conn.execute(
                """
                INSERT INTO telemetry_batches(
                    batch_id, user_id, device_id, session_id, sequence_number,
                    start_timestamp, end_timestamp, server_received_timestamp,
                    signal_quality, heart_rate, hrv, spo2, temperature, created_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                ("legacy-temp-batch", uid, "CardioCore Edge-S3", "sess-legacy", 99,
                 1727670100.0, 1727670101.0, 1727670101.0, "GOOD", 71.0, 49.0, 98.0, 36.65, 1727670101.0),
            )
        recent = temp_db.get_recent_telemetry(10, auth_user["auth_header"])
        legacy = next(x for x in recent["batches"] if x["batch_id"] == "legacy-temp-batch")
        assert legacy["temperature"] == 36.65

    # 2. Missing authentication
    def test_missing_authentication(self, temp_db):
        batch = server.TelemetryBatchIn(
            batchId="cce-batch-noauth",
            deviceId="CardioCore Edge-S3",
            sessionId="sess-100",
            sequenceNumber=1,
            startTimestamp=1727670000.0,
            endTimestamp=1727670001.0,
            signalQuality="GOOD",
        )
        with pytest.raises(Exception) as exc:
            temp_db.ingest_telemetry_batch(batch, None)
        assert "401" in str(exc.value) or "Not authenticated" in str(exc.value)

    # 3. Invalid authentication
    def test_invalid_authentication(self, temp_db):
        batch = server.TelemetryBatchIn(
            batchId="cce-batch-badauth",
            deviceId="CardioCore Edge-S3",
            sessionId="sess-100",
            sequenceNumber=1,
            startTimestamp=1727670000.0,
            endTimestamp=1727670001.0,
            signalQuality="GOOD",
        )
        with pytest.raises(Exception) as exc:
            temp_db.ingest_telemetry_batch(batch, "Bearer bad-token-12345")
        assert "401" in str(exc.value)

    # 4. Invalid payload (e.g. heart rate out of physical range)
    def test_invalid_payload_ranges(self):
        with pytest.raises(Exception):
            server.TelemetryBatchIn(
                batchId="cce-batch-invalid",
                deviceId="CardioCore Edge-S3",
                sessionId="sess-100",
                sequenceNumber=1,
                startTimestamp=1727670000.0,
                endTimestamp=1727670001.0,
                signalQuality="GOOD",
                heartRate=999.0,  # Exceeds max 250 bpm
            )

    # 5. Missing required field
    def test_missing_required_fields(self):
        with pytest.raises(Exception):
            server.TelemetryBatchIn(
                deviceId="CardioCore Edge-S3",
                # missing batchId, sessionId, sequenceNumber, timestamps
            )

    # 6. Duplicate batch
    def test_duplicate_batch_handling(self, temp_db, auth_user):
        batch = server.TelemetryBatchIn(
            batchId="cce-batch-dup-01",
            deviceId="CardioCore Edge-S3",
            sessionId="sess-dup",
            sequenceNumber=10,
            startTimestamp=1727670010.0,
            endTimestamp=1727670011.0,
            signalQuality="GOOD",
            heartRate=74.0,
        )
        # First send
        res1 = temp_db.ingest_telemetry_batch(batch, auth_user["auth_header"])
        assert res1["status"] == "ACK"
        assert res1["duplicate"] is False

        # Duplicate send (same batchId and user/session/seq)
        res2 = temp_db.ingest_telemetry_batch(batch, auth_user["auth_header"])
        assert res2["status"] == "ACK"
        assert res2["duplicate"] is True

        # Verify only 1 record stored
        recent = temp_db.get_recent_telemetry(10, auth_user["auth_header"])
        matching = [b for b in recent["batches"] if b["batch_id"] == "cce-batch-dup-01"]
        assert len(matching) == 1

    # 7. Multiple sequence numbers
    def test_multiple_sequence_numbers(self, temp_db, auth_user):
        for seq in [1, 2, 3]:
            b = server.TelemetryBatchIn(
                batchId=f"cce-batch-seq-{seq}",
                deviceId="CardioCore Edge-S3",
                sessionId="sess-multi",
                sequenceNumber=seq,
                startTimestamp=1727670020.0 + seq,
                endTimestamp=1727670021.0 + seq,
                signalQuality="GOOD",
                heartRate=70.0 + seq,
            )
            res = temp_db.ingest_telemetry_batch(b, auth_user["auth_header"])
            assert res["status"] == "ACK"

        recent = temp_db.get_recent_telemetry(10, auth_user["auth_header"])
        seq_numbers = [b["sequence_number"] for b in recent["batches"] if b["session_id"] == "sess-multi"]
        assert seq_numbers == [3, 2, 1]  # Ordered DESC by timestamp

    # 8. Multiple patients isolation
    def test_multiple_patients_isolation(self, temp_db, auth_user, auth_user_2):
        b1 = server.TelemetryBatchIn(
            batchId="patient1-b1",
            deviceId="CardioCore Edge-S3",
            sessionId="sess-p1",
            sequenceNumber=1,
            startTimestamp=1727670030.0,
            endTimestamp=1727670031.0,
            signalQuality="GOOD",
            heartRate=68.0,
        )
        b2 = server.TelemetryBatchIn(
            batchId="patient2-b1",
            deviceId="CardioCore Edge-S3",
            sessionId="sess-p2",
            sequenceNumber=1,
            startTimestamp=1727670030.0,
            endTimestamp=1727670031.0,
            signalQuality="GOOD",
            heartRate=88.0,
        )
        temp_db.ingest_telemetry_batch(b1, auth_user["auth_header"])
        temp_db.ingest_telemetry_batch(b2, auth_user_2["auth_header"])

        # Patient 1 only sees their telemetry
        r1 = temp_db.get_recent_telemetry(10, auth_user["auth_header"])
        assert all(b["batch_id"] != "patient2-b1" for b in r1["batches"])

        # Patient 2 only sees their telemetry
        r2 = temp_db.get_recent_telemetry(10, auth_user_2["auth_header"])
        assert all(b["batch_id"] != "patient1-b1" for b in r2["batches"])

    # 9. Poor signal quality
    def test_poor_signal_quality_persisted(self, temp_db, auth_user):
        b = server.TelemetryBatchIn(
            batchId="cce-batch-poor",
            deviceId="CardioCore Edge-S3",
            sessionId="sess-quality",
            sequenceNumber=1,
            startTimestamp=1727670040.0,
            endTimestamp=1727670041.0,
            signalQuality="POOR",
        )
        res = temp_db.ingest_telemetry_batch(b, auth_user["auth_header"])
        assert res["status"] == "ACK"

        recent = temp_db.get_recent_telemetry(10, auth_user["auth_header"])
        stored = next(x for x in recent["batches"] if x["batch_id"] == "cce-batch-poor")
        assert stored["signal_quality"] == "POOR"

    # 10. ECG batch
    def test_ecg_batch_persisted(self, temp_db, auth_user):
        ecg_data = [0.12, 0.45, 0.99, -0.25, 0.05, 0.15]
        b = server.TelemetryBatchIn(
            batchId="cce-batch-ecg",
            deviceId="CardioCore Edge-S3",
            sessionId="sess-ecg",
            sequenceNumber=1,
            startTimestamp=1727670050.0,
            endTimestamp=1727670051.0,
            signalQuality="GOOD",
            ecgSamples=ecg_data,
            sampleCount=len(ecg_data),
        )
        temp_db.ingest_telemetry_batch(b, auth_user["auth_header"])

        recent = temp_db.get_recent_telemetry(10, auth_user["auth_header"])
        stored = next(x for x in recent["batches"] if x["batch_id"] == "cce-batch-ecg")
        assert stored["ecg_samples"] == ecg_data
        assert stored["sample_count"] == len(ecg_data)

    # 11. Empty optional sensor values
    def test_empty_optional_sensor_values(self, temp_db, auth_user):
        b = server.TelemetryBatchIn(
            batchId="cce-batch-empty-opt",
            deviceId="CardioCore Edge-S3",
            sessionId="sess-opt",
            sequenceNumber=1,
            startTimestamp=1727670060.0,
            endTimestamp=1727670061.0,
            signalQuality="UNKNOWN",
        )
        res = temp_db.ingest_telemetry_batch(b, auth_user["auth_header"])
        assert res["status"] == "ACK"

        recent = temp_db.get_recent_telemetry(10, auth_user["auth_header"])
        stored = next(x for x in recent["batches"] if x["batch_id"] == "cce-batch-empty-opt")
        assert stored["heart_rate"] is None
        assert stored["spo2"] is None
        assert stored["temperature"] is None
        assert stored["ecg_samples"] == []

    # 12. Timestamp preservation
    def test_timestamp_preservation(self, temp_db, auth_user):
        dev_ts = 1727670070.123
        mobile_ts = 1727670071.456
        b = server.TelemetryBatchIn(
            batchId="cce-batch-ts",
            deviceId="CardioCore Edge-S3",
            sessionId="sess-ts",
            sequenceNumber=1,
            startTimestamp=1727670070.0,
            endTimestamp=1727670071.0,
            deviceTimestamp=dev_ts,
            mobileReceivedTimestamp=mobile_ts,
            signalQuality="GOOD",
        )
        temp_db.ingest_telemetry_batch(b, auth_user["auth_header"])

        recent = temp_db.get_recent_telemetry(10, auth_user["auth_header"])
        stored = next(x for x in recent["batches"] if x["batch_id"] == "cce-batch-ts")
        assert stored["device_timestamp"] == dev_ts
        assert stored["mobile_received_timestamp"] == mobile_ts
        assert stored["server_received_timestamp"] > 0
        assert stored["server_received_timestamp"] != dev_ts
