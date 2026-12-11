"""
test_twin_assimilation.py
=========================
Comprehensive tests for Phase 6B.2 Continuous Personal Baseline
and Digital Twin Assimilation Bridge.

Covers:
1. Baseline lifecycle: INSUFFICIENT_DATA -> CALIBRATING -> READY.
2. Quality-aware updates (GOOD, FAIR, POOR, UNKNOWN).
3. Safe deviation & z-score calculation (including zero std guard).
4. Window-level idempotency (no double-counting on replay).
5. Patient isolation (User A vs User B).
6. Wearable vs Clinical Lab separation (TC, HDL, LDL, TG, CRP, DD not overwritten).
7. Medical history separation.
8. Digital Twin continuous assimilation & state persistence.
9. Backward compatibility of /api/twin/simulate.
10. Authentication and behavior of /api/twin/current and /api/twin/assimilate.
"""

import json
import sqlite3
import sys
import time
from pathlib import Path
from typing import Dict, List, Optional
import pytest

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))
WEB = ROOT / "web"
if str(WEB) not in sys.path:
    sys.path.insert(0, str(WEB))

import server  # noqa: E402
from src.adaptive_engine import PersonalBaselineTracker, RunningStats  # noqa: E402
from src.biomarker_twin import BiomarkerTwin, TwinState  # noqa: E402
from telemetry.baseline_adapter import (  # noqa: E402
    BaselineLifecycleState,
    BaselineDeviation,
    TelemetryBaselineAdapter,
)
from telemetry.models import (  # noqa: E402
    ProcessedTelemetryWindow,
    SignalQuality,
    VitalFeatureSummary,
    MotionFeatureSummary,
    ECGFeatureSummary,
)
from telemetry.state_persistence import StatePersistenceRepository  # noqa: E402
from telemetry.assimilation import DigitalTwinAssimilationService, AssimilationResult  # noqa: E402


@pytest.fixture
def temp_db(tmp_path, monkeypatch):
    test_db_path = tmp_path / "test_assim.db"
    monkeypatch.setattr(server, "DB_PATH", test_db_path)
    server.init_db()
    return server


@pytest.fixture
def memory_db():
    conn = sqlite3.connect(":memory:")
    conn.row_factory = sqlite3.Row
    conn.executescript(server.SCHEMA)
    yield conn
    conn.close()


@pytest.fixture
def db_factory(memory_db):
    def _get_db():
        return memory_db
    return _get_db


@pytest.fixture
def sample_profile() -> Dict:
    return {
        "name": "Jane Doe",
        "age": 48,
        "sex": "female",
        "height_cm": 165.0,
        "weight_kg": 64.0,
        "waist_cm": 78.0,
        "hip_cm": 98.0,
        "ethnicity": "other",
        "diabetic": False,
        "high_chol": False,
        "hypertension": False,
        "clot": False,
        "thyroid": False,
        "family_history": False,
        "smoke_status": "never",
        "cigarettes_per_day": 0,
        "years_smoked": 0,
        "sat_fat_freq": "sometimes",
        "sugar_freq": "sometimes",
        "veg_freq": "daily",
        "alcohol_freq": "rarely",
        "omega3_freq": "sometimes",
        "baseline_resting_hr": 68.0,
        "baseline_hrv_rmssd": 45.0,
        "baseline_systolic": 118.0,
        "baseline_diastolic": 76.0,
        "baseline_total_cholesterol": 185.0,
        "baseline_hdl": 54.0,
        "baseline_triglycerides": 115.0,
    }


def make_window(
    user_id: int = 1,
    start: float = 1000.0,
    end: float = 1300.0,
    batch_ids: List[str] = None,
    hr: float = 72.0,
    hrv: Optional[float] = 48.0,
    spo2: Optional[float] = 98.0,
    temp: float = 36.6,
    motion: float = 0.12,
    quality: SignalQuality = SignalQuality.GOOD,
) -> ProcessedTelemetryWindow:
    return ProcessedTelemetryWindow(
        user_id=user_id,
        window_start=start,
        window_end=end,
        window_duration_seconds=end - start,
        overall_signal_quality=quality,
        heart_rate=VitalFeatureSummary(
            mean=hr, min=hr - 3, max=hr + 4, std=1.8, valid_count=10, rejected_count=0
        ),
        hrv=(
            VitalFeatureSummary(mean=hrv, min=hrv - 5, max=hrv + 6, std=3.2, valid_count=10, rejected_count=0)
            if hrv is not None
            else None
        ),
        spo2=(
            VitalFeatureSummary(mean=spo2, min=spo2 - 1, max=spo2, std=0.4, valid_count=10, rejected_count=0)
            if spo2 is not None
            else None
        ),
        temperature=VitalFeatureSummary(
            mean=temp, min=temp - 0.2, max=temp + 0.2, std=0.1, valid_count=10, rejected_count=0
        ),
        motion=MotionFeatureSummary(
            dominant_activity="REST", mean_motion_index=motion, observation_count=10
        ),
        ecg=ECGFeatureSummary(
            sample_count=2500, duration_seconds=10.0, sample_rate_hz=250.0,
            mean_amplitude_mv=0.02, min_amplitude_mv=-0.45, max_amplitude_mv=1.12, std_amplitude_mv=0.25,
            amplitude_range_mv=1.57, signal_quality=quality
        ),
        source_batch_ids=batch_ids or ["batch-1", "batch-2"],
        device_ids=["CC-EDGE-01"],
        session_ids=["sess-100"],
        total_observation_count=10,
        valid_observation_count=10,
        rejected_observation_count=0,
        processed_at=time.time(),
    )


# =========================================================================== #
# 1) Unit Tests: TelemetryBaselineAdapter & Welford Integration
# =========================================================================== #
class TestTelemetryBaselineAdapter:
    def test_new_user_starts_insufficient_or_calibrating(self):
        adapter = TelemetryBaselineAdapter(warmup_samples=5)
        assert adapter.get_overall_status() == BaselineLifecycleState.INSUFFICIENT_DATA
        assert adapter.get_feature_status("resting_heart_rate") == BaselineLifecycleState.INSUFFICIENT_DATA

    def test_valid_observations_update_baseline_and_reach_ready(self):
        adapter = TelemetryBaselineAdapter(warmup_samples=3)
        for i in range(2):
            win = make_window(start=1000.0 + i * 300, end=1300.0 + i * 300, batch_ids=[f"b-{i}"], hr=70.0 + i * 2)
            res = adapter.process_window(win)
            assert "resting_heart_rate" in res.updated_features
            assert adapter.get_feature_status("resting_heart_rate") == BaselineLifecycleState.CALIBRATING

        # 3rd observation reaches READY threshold
        win = make_window(start=1600.0, end=1900.0, batch_ids=["b-2"], hr=74.0)
        adapter.process_window(win)
        assert adapter.get_feature_status("resting_heart_rate") == BaselineLifecycleState.READY
        assert adapter.tracker.stats["resting_heart_rate"].n == 3
        # Welford running mean of [70, 72, 74] is 72.0
        assert adapter.tracker.baseline("resting_heart_rate") == pytest.approx(72.0, abs=1e-3)

    def test_poor_quality_does_not_update_baseline(self):
        adapter = TelemetryBaselineAdapter(warmup_samples=5)
        poor_win = make_window(quality=SignalQuality.POOR)
        res = adapter.process_window(poor_win)
        assert len(res.updated_features) == 0
        assert "resting_heart_rate" in res.skipped_features
        assert adapter.get_feature_status("resting_heart_rate") == BaselineLifecycleState.INSUFFICIENT_DATA

    def test_unknown_quality_does_not_update_baseline(self):
        adapter = TelemetryBaselineAdapter(warmup_samples=5)
        unk_win = make_window(quality=SignalQuality.UNKNOWN)
        res = adapter.process_window(unk_win)
        assert len(res.updated_features) == 0
        assert "resting_heart_rate" in res.skipped_features
        assert adapter.get_feature_status("resting_heart_rate") == BaselineLifecycleState.INSUFFICIENT_DATA

    def test_fair_quality_updates_vitals_but_not_sensitive_hrv(self):
        adapter = TelemetryBaselineAdapter(warmup_samples=5)
        fair_win = make_window(quality=SignalQuality.FAIR)
        res = adapter.process_window(fair_win)
        assert "resting_heart_rate" in res.updated_features
        assert "spo2" in res.updated_features
        assert "skin_temperature" not in res.updated_features
        # HRV requires strictly GOOD quality to avoid motion corrupting baseline
        assert "hrv_rmssd" in res.skipped_features

    def test_legacy_skin_temperature_state_tolerated_and_not_updated(self, db_factory):
        repo = StatePersistenceRepository(db_target=db_factory)
        legacy_tracker = PersonalBaselineTracker(window=90, min_cv=0.01)
        legacy_tracker.update({"resting_heart_rate": 70.0, "skin_temperature": 36.6})
        legacy_adapter = TelemetryBaselineAdapter(tracker=legacy_tracker, warmup_samples=5)
        repo.save_baseline_adapter(user_id=42, adapter=legacy_adapter)

        loaded = repo.load_baseline_adapter(user_id=42)
        res = loaded.process_window(make_window(user_id=42, hr=72.0, spo2=None))
        assert "skin_temperature" not in res.updated_features
        assert "skin_temperature" not in res.deviations
        assert "spo2" in res.skipped_features

    def test_baseline_deviation_and_zscore(self):
        adapter = TelemetryBaselineAdapter(warmup_samples=3)
        # Populate with 4 readings
        for hr in (70.0, 72.0, 74.0, 72.0):
            win = make_window(hr=hr)
            adapter.process_window(win)

        # Check deviation against new reading of 78.0
        test_win = make_window(hr=78.0)
        res = adapter.process_window(test_win)
        dev = res.deviations["resting_heart_rate"]
        assert dev.current_value == 78.0
        assert dev.baseline_mean == pytest.approx(72.0, abs=0.1)
        assert dev.deviation > 0
        assert dev.z_score is not None and dev.z_score > 0

    def test_zero_standard_deviation_handled_safely(self):
        adapter = TelemetryBaselineAdapter(warmup_samples=3)
        # Constant readings -> std == 0.0
        for _ in range(4):
            adapter.process_window(make_window(hr=70.0))
        dev = adapter.calculate_deviation("resting_heart_rate", 70.0, 1000.0, 1300.0)
        assert dev.baseline_std == 0.0 or dev.baseline_std is None or dev.baseline_std < 1e-4
        # Guard prevents division by zero: z_score should be None
        assert dev.z_score is None

    def test_insufficient_data_returns_explicit_unavailable_state(self):
        adapter = TelemetryBaselineAdapter(warmup_samples=5)
        dev = adapter.calculate_deviation("unseen_feature", 10.0, 1000.0, 1300.0)
        assert dev.status == BaselineLifecycleState.INSUFFICIENT_DATA
        assert dev.baseline_mean is None
        assert dev.baseline_std is None
        assert dev.z_score is None


# =========================================================================== #
# 2) Idempotency and Persistence Tests
# =========================================================================== #
class TestAssimilationPersistenceAndIdempotency:
    def test_window_idempotency_prevents_double_counting(self, db_factory, sample_profile):
        repo = StatePersistenceRepository(db_target=db_factory)
        service = DigitalTwinAssimilationService(persistence=repo, warmup_samples=5)

        win = make_window(user_id=1, hr=75.0, batch_ids=["b-1", "b-2"])
        res1 = service.assimilate_window(user_id=1, window=win, profile=sample_profile)
        assert res1.assimilated is True
        assert res1.already_assimilated is False

        adapter1 = repo.load_baseline_adapter(user_id=1)
        assert adapter1.tracker.stats["resting_heart_rate"].n == 1

        # Re-assimilate exact same window
        res2 = service.assimilate_window(user_id=1, window=win, profile=sample_profile)
        assert res2.already_assimilated is True
        assert res2.assimilated is False

        # Welford count MUST NOT increase
        adapter2 = repo.load_baseline_adapter(user_id=1)
        assert adapter2.tracker.stats["resting_heart_rate"].n == 1

    def test_patient_isolation_enforced(self, db_factory, sample_profile):
        repo = StatePersistenceRepository(db_target=db_factory)
        service = DigitalTwinAssimilationService(persistence=repo, warmup_samples=5)

        win_a = make_window(user_id=1, hr=60.0, batch_ids=["batch-a"])
        win_b = make_window(user_id=2, hr=95.0, batch_ids=["batch-b"])

        service.assimilate_window(user_id=1, window=win_a, profile=sample_profile)
        service.assimilate_window(user_id=2, window=win_b, profile=sample_profile)

        adapter_a = repo.load_baseline_adapter(user_id=1)
        adapter_b = repo.load_baseline_adapter(user_id=2)

        assert adapter_a.tracker.baseline("resting_heart_rate") == pytest.approx(60.0, abs=0.1)
        assert adapter_b.tracker.baseline("resting_heart_rate") == pytest.approx(95.0, abs=0.1)


# =========================================================================== #
# 3) Separation of Wearable vs Clinical Lab & Medical History
# =========================================================================== #
class TestWearableVsLabSeparation:
    def test_wearable_does_not_overwrite_lab_biomarkers(self, db_factory, sample_profile):
        repo = StatePersistenceRepository(db_target=db_factory)
        service = DigitalTwinAssimilationService(persistence=repo, warmup_samples=5)

        # Baseline total cholesterol in sample_profile is 185.0
        win = make_window(user_id=1, hr=85.0, hrv=30.0, spo2=95.0)
        res = service.assimilate_window(user_id=1, window=win, profile=sample_profile)
        assert res.assimilated is True
        assert res.twin_state is not None

        # Verify twin state contains computed biomarkers, while profile TC is untouched
        twin_biomarkers = res.twin_state["biomarkers"]
        for b in ("TC", "HDL", "LDL", "TG", "CRP", "DD"):
            assert b in twin_biomarkers
            assert isinstance(twin_biomarkers[b], float)

        # Confirm wearable features never created "TC" in baseline tracker
        adapter = repo.load_baseline_adapter(user_id=1)
        assert "TC" not in adapter.tracker.stats
        assert "LDL" not in adapter.tracker.stats

    def test_medical_history_remains_intact(self, db_factory, sample_profile):
        repo = StatePersistenceRepository(db_target=db_factory)
        service = DigitalTwinAssimilationService(persistence=repo, warmup_samples=5)

        sample_profile["diabetic"] = True
        win = make_window(user_id=1)
        res = service.assimilate_window(user_id=1, window=win, profile=sample_profile)
        assert res.assimilated is True

        # Diabetic status in profile must remain unchanged
        assert sample_profile["diabetic"] is True


# =========================================================================== #
# 4) Web API Endpoints: Direct Function Invocation
# =========================================================================== #
class TestTwinWebAPI:
    def test_simulate_backward_compatibility(self, temp_db):
        # Signup
        user = temp_db.signup(server.SignupIn(email="sim_test@test.com", name="Sim User", password="Password123!"))
        auth = f"Bearer {user['token']}"

        # Save profile
        profile_in = server.ProfileIn(
            age=45, sex="male", height_cm=175.0, weight_kg=75.0,
            waist_cm=85.0, hip_cm=100.0, ethnicity="other",
            diabetic=False, high_chol=False, hypertension=False,
            clot=False, thyroid=False, family_history=False,
        )
        temp_db.save_profile(profile_in, authorization=auth)

        # POST /api/twin/simulate logic
        sim_data = temp_db.simulate({"days": 30, "scenario": "stable"}, authorization=auth)
        assert "biomarkers" in sim_data
        assert "cvd_score" in sim_data
        assert "trajectory" in sim_data
        assert "baselines" in sim_data

    def test_get_current_twin_state_endpoint(self, temp_db):
        user = temp_db.signup(server.SignupIn(email="current_test@test.com", name="Current User", password="Password123!"))
        auth = f"Bearer {user['token']}"

        # Unauthenticated raises 401
        with pytest.raises(Exception) as exc:
            temp_db.get_current_twin_state(authorization=None)
        assert "401" in str(exc.value)

        # Authenticated succeeds
        res = temp_db.get_current_twin_state(authorization=auth)
        assert res["ok"] is True
        assert "baseline" in res
        assert res["baseline"]["overall_status"] in ("INSUFFICIENT_DATA", "CALIBRATING")
        assert "disclaimer" in res

    def test_assimilate_endpoint_with_telemetry(self, temp_db):
        user = temp_db.signup(server.SignupIn(email="assim_api@test.com", name="Assim User", password="Password123!"))
        auth = f"Bearer {user['token']}"

        profile_in = server.ProfileIn(
            age=50, sex="male", height_cm=180.0, weight_kg=80.0,
            waist_cm=90.0, hip_cm=102.0, ethnicity="other",
        )
        temp_db.save_profile(profile_in, authorization=auth)

        # Ingest a telemetry batch
        batch_in = server.TelemetryBatchIn(
            batchId="api-batch-assim-1",
            deviceId="CC-EDGE-01",
            sessionId="sess-assim",
            sequenceNumber=1,
            startTimestamp=time.time() - 100.0,
            endTimestamp=time.time() - 10.0,
            signalQuality="GOOD",
            heartRate=74.0,
            hrv=46.0,
            spo2=98.0,
            temperature=36.5,
            sampleCount=20,
            packetCount=2,
        )
        ingest_res = temp_db.ingest_telemetry_batch(batch_in, authorization=auth)
        assert ingest_res["status"] == "ACK"

        # Trigger assimilation
        assim_res = temp_db.assimilate_telemetry(body={"window": 120}, authorization=auth)
        assert assim_res["ok"] is True
        assert assim_res["processed_windows"] >= 1

        # Check /api/twin/current shows updated baseline and twin state
        cur_res = temp_db.get_current_twin_state(authorization=auth)
        assert cur_res["twin_state"] is not None
        assert cur_res["baseline"]["channels"]["resting_heart_rate"]["n"] >= 1
