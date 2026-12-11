"""
Tests for Phase 6B.1: Telemetry Processing, Quality Filtering & Windowed Feature Extraction.
=============================================================================================
Comprehensive unit and integration test suite covering:
1. Repository querying, boundaries, and patient isolation.
2. Signal quality filtering and classification.
3. Descriptive scalar vital feature extraction (HR, HRV, SpO2, Temperature).
4. Motion and activity feature extraction.
5. Technical ECG descriptive statistics and sample rate preservation.
6. Time-slice window partitioning (5m, 15m, 1h).
7. Full pipeline integration, provenance tracking, and data immutability.
"""

import sys
from pathlib import Path
import pytest

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

WEB = ROOT / "web"
if str(WEB) not in sys.path:
    sys.path.insert(0, str(WEB))

import server  # noqa: E402
from telemetry.models import (
    SignalQuality,
    TelemetryObservation,
    TelemetryWindow,
)
from telemetry.quality import SignalQualityFilter
from telemetry.features import VitalFeatureExtractor, ECGFeatureExtractor
from telemetry.windowing import TelemetryWindowBuilder
from telemetry.repository import TelemetryRepository
from telemetry.processor import TelemetryProcessor


@pytest.fixture()
def temp_db(tmp_path, monkeypatch):
    test_db_path = tmp_path / "test_telemetry_proc.db"
    monkeypatch.setattr(server, "DB_PATH", test_db_path)
    server.init_db()
    return server


@pytest.fixture()
def populated_repository(temp_db):
    """Populates repository with multi-patient test telemetry across various quality states."""
    p1 = temp_db.signup(server.SignupIn(email="patient_a@cce.ai", name="Patient A", password="pw123456"))
    p2 = temp_db.signup(server.SignupIn(email="patient_b@cce.ai", name="Patient B", password="pw123456"))

    p1_token = p1["token"]
    p2_token = p2["token"]

    base_time = 1727700000.0

    # Patient 1 batches: 6 batches spaced by 60 seconds (spanning 6 minutes)
    for i in range(6):
        sq = "GOOD" if i < 4 else ("FAIR" if i == 4 else "POOR")
        b = server.TelemetryBatchIn(
            batchId=f"p1-batch-{i:03d}",
            deviceId="CardioCore-Edge-S3-01",
            sessionId="sess-p1-001",
            sequenceNumber=i + 1,
            startTimestamp=base_time + (i * 60.0),
            endTimestamp=base_time + (i * 60.0) + 1.0,
            deviceTimestamp=base_time + (i * 60.0),
            mobileReceivedTimestamp=base_time + (i * 60.0) + 0.05,
            signalQuality=sq,
            heartRate=70.0 + (i * 2.0),  # 70, 72, 74, 76, 78, 80
            hrv=50.0 - i,                # 50, 49, 48, 47, 46, 45
            spo2=98.0,
            temperature=36.6 + (i * 0.05),
            battery=90.0 - i,
            motion=server.MotionIn(activityLevel="Rest" if i < 3 else "Light", motionIndex=0.05 * i),
            ecgSamples=[0.05, 0.12, 0.95, -0.35, 0.0] if sq != "POOR" else [],
            sampleCount=5 if sq != "POOR" else 0,
        )
        temp_db.ingest_telemetry_batch(b, f"Bearer {p1_token}")

    # Patient 2 batch: 1 isolated batch
    b_p2 = server.TelemetryBatchIn(
        batchId="p2-batch-999",
        deviceId="CardioCore-Edge-S3-02",
        sessionId="sess-p2-001",
        sequenceNumber=1,
        startTimestamp=base_time,
        endTimestamp=base_time + 1.0,
        signalQuality="GOOD",
        heartRate=92.0,
    )
    temp_db.ingest_telemetry_batch(b_p2, f"Bearer {p2_token}")

    return {
        "server": temp_db,
        "repo": TelemetryRepository(db_target=temp_db.db),
        "p1_token": p1_token,
        "p2_token": p2_token,
        "base_time": base_time,
    }


# =========================================================================== #
# 1. Repository Tests (Items 1, 2, 3, 4, 20)
# =========================================================================== #
class TestRepository:
    def test_repository_patient_isolation(self, populated_repository):
        repo = populated_repository["repo"]
        # Patient 1 has user_id=1, Patient 2 has user_id=2
        p1_batches = repo.get_recent_batches(user_id=1, limit=50)
        p2_batches = repo.get_recent_batches(user_id=2, limit=50)

        assert len(p1_batches) == 6
        assert all(b.user_id == 1 for b in p1_batches)
        assert all("p1-batch" in b.batch_id for b in p1_batches)

        assert len(p2_batches) == 1
        assert p2_batches[0].user_id == 2
        assert p2_batches[0].batch_id == "p2-batch-999"

    def test_repository_chronological_ordering(self, populated_repository):
        repo = populated_repository["repo"]
        batches = repo.get_recent_batches(user_id=1, limit=50, chronological=True)
        timestamps = [b.start_timestamp for b in batches]
        assert timestamps == sorted(timestamps)
        assert len(timestamps) == 6

    def test_repository_get_batches_between(self, populated_repository):
        repo = populated_repository["repo"]
        base = populated_repository["base_time"]
        # Query window covering batches 1, 2, 3 (indices 1 to 3 -> timestamps base+60 to base+180)
        subset = repo.get_batches_between(
            user_id=1,
            start_timestamp=base + 60.0,
            end_timestamp=base + 180.0,
        )
        assert len(subset) == 3
        assert [b.sequence_number for b in subset] == [2, 3, 4]

    def test_repository_empty_range(self, populated_repository):
        repo = populated_repository["repo"]
        empty = repo.get_batches_between(
            user_id=1,
            start_timestamp=0.0,
            end_timestamp=100.0,
        )
        assert empty == []

    def test_repository_session_query(self, populated_repository):
        repo = populated_repository["repo"]
        sess = repo.get_session_batches(user_id=1, session_id="sess-p1-001")
        assert len(sess) == 6
        assert all(b.session_id == "sess-p1-001" for b in sess)


# =========================================================================== #
# 2. Signal Quality Filter Tests (Items 5, 6, 7, 8)
# =========================================================================== #
class TestSignalQualityFilter:
    def test_good_signal_accepted(self):
        assert SignalQualityFilter.is_eligible_for_vitals(SignalQuality.GOOD) is True
        assert SignalQualityFilter.is_eligible_for_ecg(SignalQuality.GOOD) is True

    def test_fair_signal_handled_correctly(self):
        # Fair signal allowed for robust vitals when allow_fair=True
        assert SignalQualityFilter.is_eligible_for_vitals(SignalQuality.FAIR, allow_fair=True) is True
        assert SignalQualityFilter.is_eligible_for_vitals(SignalQuality.FAIR, allow_fair=False) is False
        assert SignalQualityFilter.is_eligible_for_ecg(SignalQuality.FAIR) is True

    def test_poor_signal_excluded(self):
        assert SignalQualityFilter.is_eligible_for_vitals(SignalQuality.POOR) is False
        assert SignalQualityFilter.is_eligible_for_ecg(SignalQuality.POOR) is False

    def test_unknown_signal_excluded(self):
        assert SignalQualityFilter.is_eligible_for_vitals(SignalQuality.UNKNOWN) is False
        assert SignalQualityFilter.is_eligible_for_ecg(SignalQuality.UNKNOWN) is False

    def test_partition_observations(self):
        obs_good = TelemetryObservation(
            batch_id="b1", user_id=1, device_id="d", session_id="s", sequence_number=1,
            start_timestamp=100, end_timestamp=101, server_received_timestamp=101,
            signal_quality=SignalQuality.GOOD, heart_rate=72,
        )
        obs_poor = TelemetryObservation(
            batch_id="b2", user_id=1, device_id="d", session_id="s", sequence_number=2,
            start_timestamp=102, end_timestamp=103, server_received_timestamp=103,
            signal_quality=SignalQuality.POOR, heart_rate=80,
        )
        valid, rejected = SignalQualityFilter.partition_observations([obs_good, obs_poor])
        assert len(valid) == 1 and valid[0].batch_id == "b1"
        assert len(rejected) == 1 and rejected[0].batch_id == "b2"

    def test_determine_overall_quality(self):
        assert SignalQualityFilter.determine_overall_quality([SignalQuality.GOOD, SignalQuality.GOOD]) == SignalQuality.GOOD
        assert SignalQualityFilter.determine_overall_quality([SignalQuality.GOOD, SignalQuality.FAIR]) == SignalQuality.FAIR
        assert SignalQualityFilter.determine_overall_quality([SignalQuality.POOR, SignalQuality.POOR]) == SignalQuality.POOR
        assert SignalQualityFilter.determine_overall_quality([]) == SignalQuality.UNKNOWN


# =========================================================================== #
# 3. Vital & Motion Feature Extraction Tests (Items 9, 10, 11, 12, 13, 19)
# =========================================================================== #
class TestFeatureExtraction:
    def test_vital_moments_calculation(self):
        # 3 values: 70, 75, 80 -> mean=75.0, min=70.0, max=80.0, std=5.0
        observations = [
            TelemetryObservation(
                batch_id=f"b{i}", user_id=1, device_id="d", session_id="s", sequence_number=i,
                start_timestamp=100 + i, end_timestamp=101 + i, server_received_timestamp=101 + i,
                signal_quality=SignalQuality.GOOD, heart_rate=hr, hrv=hrv, spo2=spo2, temperature=temp,
            )
            for i, (hr, hrv, spo2, temp) in enumerate([
                (70.0, 50.0, 98.0, 36.5),
                (75.0, 52.0, 99.0, 36.6),
                (80.0, 54.0, 97.0, 36.7),
            ])
        ]
        hr_stat = VitalFeatureExtractor.extract_heart_rate(observations)
        assert hr_stat.mean == 75.0
        assert hr_stat.min == 70.0
        assert hr_stat.max == 80.0
        assert hr_stat.std == 5.0
        assert hr_stat.valid_count == 3
        assert hr_stat.rejected_count == 0

        hrv_stat = VitalFeatureExtractor.extract_hrv(observations)
        assert hrv_stat.mean == 52.0
        assert hrv_stat.min == 50.0
        assert hrv_stat.max == 54.0

        spo2_stat = VitalFeatureExtractor.extract_spo2(observations)
        assert spo2_stat.mean == 98.0
        assert spo2_stat.min == 97.0
        assert spo2_stat.max == 99.0

        temp_stat = VitalFeatureExtractor.extract_temperature(observations)
        assert temp_stat.mean == 36.6
        assert temp_stat.min == 36.5
        assert temp_stat.max == 36.7

    def test_insufficient_data_returns_none(self):
        # Empty observations list
        empty_stat = VitalFeatureExtractor.extract_heart_rate([])
        assert empty_stat.mean is None
        assert empty_stat.min is None
        assert empty_stat.max is None
        assert empty_stat.std is None
        assert empty_stat.valid_count == 0

    def test_single_value_produces_zero_std(self):
        obs = [
            TelemetryObservation(
                batch_id="b1", user_id=1, device_id="d", session_id="s", sequence_number=1,
                start_timestamp=100, end_timestamp=101, server_received_timestamp=101,
                signal_quality=SignalQuality.GOOD, heart_rate=72.0,
            )
        ]
        stat = VitalFeatureExtractor.extract_heart_rate(obs)
        assert stat.mean == 72.0
        assert stat.std == 0.0
        assert stat.valid_count == 1

    def test_poor_quality_excluded_from_stats(self):
        obs = [
            TelemetryObservation(
                batch_id="b1", user_id=1, device_id="d", session_id="s", sequence_number=1,
                start_timestamp=100, end_timestamp=101, server_received_timestamp=101,
                signal_quality=SignalQuality.GOOD, heart_rate=70.0,
            ),
            TelemetryObservation(
                batch_id="b2", user_id=1, device_id="d", session_id="s", sequence_number=2,
                start_timestamp=102, end_timestamp=103, server_received_timestamp=103,
                signal_quality=SignalQuality.POOR, heart_rate=190.0,  # Corrupt artifact
            ),
        ]
        stat = VitalFeatureExtractor.extract_heart_rate(obs)
        assert stat.mean == 70.0
        assert stat.valid_count == 1
        assert stat.rejected_count == 1

    def test_motion_feature_extraction(self):
        obs = [
            TelemetryObservation(
                batch_id="b1", user_id=1, device_id="d", session_id="s", sequence_number=1,
                start_timestamp=100, end_timestamp=101, server_received_timestamp=101,
                signal_quality=SignalQuality.GOOD, motion_activity="Rest", motion_index=0.02,
            ),
            TelemetryObservation(
                batch_id="b2", user_id=1, device_id="d", session_id="s", sequence_number=2,
                start_timestamp=102, end_timestamp=103, server_received_timestamp=103,
                signal_quality=SignalQuality.GOOD, motion_activity="Rest", motion_index=0.04,
            ),
            TelemetryObservation(
                batch_id="b3", user_id=1, device_id="d", session_id="s", sequence_number=3,
                start_timestamp=104, end_timestamp=105, server_received_timestamp=105,
                signal_quality=SignalQuality.GOOD, motion_activity="Light", motion_index=0.12,
            ),
        ]
        mot = VitalFeatureExtractor.extract_motion(obs)
        assert mot.dominant_activity == "Rest"
        assert mot.mean_motion_index == 0.06  # (0.02+0.04+0.12)/3
        assert mot.observation_count == 3


# =========================================================================== #
# 4. ECG Descriptive Statistics Tests (Items 14, 15)
# =========================================================================== #
class TestECGFeatureExtraction:
    def test_ecg_basic_statistics_and_rate_preservation(self):
        samples = [0.0, 0.1, 0.9, -0.3, 0.05, 0.25]
        summary = ECGFeatureExtractor.extract(
            samples=samples,
            sample_rate_hz=250.0,
            signal_quality=SignalQuality.GOOD,
        )
        assert summary.sample_count == 6
        assert summary.sample_rate_hz == 250.0
        assert summary.duration_seconds == round(6 / 250.0, 3)
        assert summary.min_amplitude_mv == -0.3
        assert summary.max_amplitude_mv == 0.9
        assert summary.amplitude_range_mv == 1.2
        assert summary.mean_amplitude_mv is not None
        assert summary.std_amplitude_mv is not None
        assert summary.signal_quality == SignalQuality.GOOD

    def test_poor_quality_ecg_returns_empty_stats(self):
        samples = [0.0, 0.1, 0.9]
        summary = ECGFeatureExtractor.extract(
            samples=samples,
            sample_rate_hz=250.0,
            signal_quality=SignalQuality.POOR,
        )
        assert summary.sample_count == 3
        assert summary.mean_amplitude_mv is None
        assert summary.max_amplitude_mv is None


# =========================================================================== #
# 5. Windowing & Aggregation Tests (Items 16, 17, 18)
# =========================================================================== #
class TestWindowing:
    def test_window_boundaries_5min(self):
        base = 1000.0
        # Create 10 observations across 600 seconds (10 minutes -> exactly two 5-minute windows)
        observations = [
            TelemetryObservation(
                batch_id=f"b_{i}", user_id=1, device_id="d", session_id="s", sequence_number=i,
                start_timestamp=base + (i * 60.0),  # 0m, 1m, 2m, ..., 9m
                end_timestamp=base + (i * 60.0) + 1.0,
                server_received_timestamp=base + (i * 60.0),
                signal_quality=SignalQuality.GOOD,
            )
            for i in range(10)
        ]

        windows = TelemetryWindowBuilder.build_windows(observations, window_size_seconds=300.0)
        assert len(windows) == 2

        # First window: 0m to 5m (indices 0, 1, 2, 3, 4)
        w1 = windows[0]
        assert w1.window_start == base
        assert w1.window_end == base + 300.0
        assert len(w1.observations) == 5
        assert w1.source_batch_ids == [f"b_{i}" for i in range(5)]

        # Second window: 5m to 10m (indices 5, 6, 7, 8, 9)
        w2 = windows[1]
        assert w2.window_start == base + 300.0
        assert w2.window_end == base + 600.0
        assert len(w2.observations) == 5
        assert w2.source_batch_ids == [f"b_{i}" for i in range(5, 10)]

    def test_multiple_batches_combine_and_retain_provenance(self):
        observations = [
            TelemetryObservation(
                batch_id="batch-alpha", user_id=1, device_id="dev-01", session_id="sess-A", sequence_number=1,
                start_timestamp=100.0, end_timestamp=101.0, server_received_timestamp=101.0,
                signal_quality=SignalQuality.GOOD, heart_rate=72.0,
            ),
            TelemetryObservation(
                batch_id="batch-beta", user_id=1, device_id="dev-01", session_id="sess-A", sequence_number=2,
                start_timestamp=150.0, end_timestamp=151.0, server_received_timestamp=151.0,
                signal_quality=SignalQuality.GOOD, heart_rate=76.0,
            ),
        ]
        windows = TelemetryWindowBuilder.build_windows(observations, window_size_seconds=300.0)
        assert len(windows) == 1
        assert windows[0].source_batch_ids == ["batch-alpha", "batch-beta"]


# =========================================================================== #
# 6. Processor Pipeline & Lineage Tests (Items 18, 20, 21)
# =========================================================================== #
class TestTelemetryProcessor:
    def test_end_to_end_processor_pipeline(self, populated_repository):
        repo = populated_repository["repo"]
        processor = TelemetryProcessor(repository=repo)
        base = populated_repository["base_time"]

        # Process the 6 minutes of data for patient 1 using 5-minute windows
        processed_windows = processor.process_range(
            user_id=1,
            start_timestamp=base,
            end_timestamp=base + 600.0,
            window_size_seconds=300.0,
        )

        assert len(processed_windows) == 2

        pw1 = processed_windows[0]
        assert pw1.user_id == 1
        assert pw1.window_duration_seconds == 300.0
        assert pw1.total_observation_count == 5
        assert pw1.overall_signal_quality in (SignalQuality.GOOD, SignalQuality.FAIR)

        # Provenance verification
        assert len(pw1.source_batch_ids) == 5
        assert pw1.device_ids == ["CardioCore-Edge-S3-01"]
        assert pw1.session_ids == ["sess-p1-001"]

        # Vitals verified (skin temperature permanently removed)
        assert pw1.heart_rate is not None
        assert pw1.heart_rate.valid_count == 5
        assert pw1.heart_rate.mean == 74.0  # mean of 70, 72, 74, 76, 78
        assert pw1.temperature is None

        # ECG descriptive verified (5 batches * 5 samples = 25 samples)
        assert pw1.ecg is not None
        assert pw1.ecg.sample_count == 25
        assert pw1.ecg.sample_rate_hz == 250.0
        assert pw1.ecg.max_amplitude_mv == 0.95

    def test_raw_data_immutability(self, populated_repository):
        repo = populated_repository["repo"]
        processor = TelemetryProcessor(repository=repo)

        # Query count and state before processing
        initial_batches = repo.get_recent_batches(user_id=1, limit=50)

        # Execute processing
        processor.process_range(user_id=1, start_timestamp=0, end_timestamp=2e9, window_size_seconds=300.0)

        # Verify raw batches in database remain strictly identical
        after_batches = repo.get_recent_batches(user_id=1, limit=50)
        assert len(initial_batches) == len(after_batches)
        for b_before, b_after in zip(initial_batches, after_batches):
            assert b_before.batch_id == b_after.batch_id
            assert b_before.heart_rate == b_after.heart_rate
            assert b_before.signal_quality == b_after.signal_quality


# =========================================================================== #
# 7. Internal Processed Endpoint Test (Item 15)
# =========================================================================== #
class TestInternalDebugEndpoint:
    def test_get_processed_telemetry_endpoint(self, populated_repository):
        temp_db = populated_repository["server"]
        p1_token = populated_repository["p1_token"]
        base = populated_repository["base_time"]

        res = temp_db.get_processed_telemetry(
            start=base,
            end=base + 600.0,
            window=300.0,
            authorization=f"Bearer {p1_token}",
        )
        assert res["ok"] is True
        assert res["count"] == 2
        assert len(res["windows"]) == 2
        first_win = res["windows"][0]
        assert first_win["user_id"] == 1
        assert "heart_rate" in first_win
        assert "source_batch_ids" in first_win
