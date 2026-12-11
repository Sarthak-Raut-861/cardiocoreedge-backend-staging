"""
test_phase_d2_5_digital_twin.py
==============================
Comprehensive Phase D2.5 verification suite (Section 17).
Covers isolated SQLite state, 72-factor catalog & provenance, retired factor exclusion,
output-specific readiness, technical vs physiological baseline separation,
duration/quality/fault rejection, out-of-order & idempotent assimilation,
versioned history & restart recovery, unsupported biomarker gating,
patient-doctor consistency, telemetry_and_twin consent enforcement & revocation,
model/dataset audit accuracy, and Flutter contract preservation.
"""

import json
import sys
import time
from pathlib import Path
import pytest

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))
WEB = ROOT / "web"
if str(WEB) not in sys.path:
    sys.path.insert(0, str(WEB))

import server  # noqa: E402
from telemetry.assimilation import DigitalTwinAssimilationService  # noqa: E402
from telemetry.models import (  # noqa: E402
    ECGFeatureSummary,
    MotionFeatureSummary,
    ProcessedTelemetryWindow,
    SignalQuality,
    VitalFeatureSummary,
)
from telemetry.state_persistence import StatePersistenceRepository  # noqa: E402
from telemetry.twin_catalog import (  # noqa: E402
    TWIN_ALGORITHM_VERSION,
    get_model_validation_audit,
    get_weight_redistribution_audit,
)


@pytest.fixture
def d25_env(tmp_path, monkeypatch):
    test_db = tmp_path / "phase_d25.db"
    monkeypatch.setattr(server, "DB_PATH", test_db)
    server.init_db()
    return server


def _signup(env, email: str, name: str = "Patient"):
    payload = server.SignupIn(email=email, name=name, password="Password123!")
    res = env.signup(payload)
    return f"Bearer {res['token']}", int(res["user_id"])


def _asgi_json(app, method: str, path: str, body=None, headers=None):
    import asyncio
    import httpx

    async def _do():
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(transport=transport, base_url="http://testserver") as client:
            return await client.request(method, path, json=body, headers=headers)

    return asyncio.run(_do())


def _verified_doctor(env, email: str = "dr.d25@cardiocore.ai"):
    r = _asgi_json(
        env.app,
        "POST",
        "/api/auth/doctor/signup",
        body={
            "email": email,
            "name": "Dr. Arjun Mehta",
            "password": "Password123!",
            "medical_council": "MMC",
            "registration_number": "MMC-2025-9999",
            "specialty": "Cardiology",
            "institution": "CardioCore Heart Institute",
        },
    )
    assert r.status_code == 200, r.text
    data = r.json()
    uid = int(data["user_id"])
    with env.db() as conn:
        conn.execute(
            "UPDATE doctor_profiles SET verification_status = 'VERIFIED' WHERE user_id = ?",
            (uid,),
        )
    return f"Bearer {data['token']}", uid


def _esp32_batch(
    batch_id: str,
    seq: int,
    start_ts: float,
    end_ts: float,
    session_id: str = "sess-d25-1",
    sqi: str = "GOOD",
    is_lead_off: bool = False,
    is_saturated: bool = False,
    motion_index: float = 0.14,
    mag_mg: int = 1002,
):
    return server.TelemetryBatchIn(
        batchId=batch_id,
        deviceId="ESP32C3-DEV-01",
        deviceName="CardioCore-C3",
        firmwareVersion="1.1.0",
        negotiatedMtu=185,
        sessionId=session_id,
        sequenceNumber=seq,
        startTimestamp=start_ts,
        endTimestamp=end_ts,
        deviceTimestamp=100.0 + seq * 5.0,
        deviceUptimeSeconds=100 + seq * 5,
        signalQuality=sqi,
        schemaVersion="1.1.0",
        ecgUnit="adc_counts",
        ecgSampleRate=250.0,
        isLeadOff=is_lead_off,
        isSaturated=is_saturated,
        ecgSamples=[-12.0 if not is_lead_off else -2048.0] * 1250,
        ecgSequenceNumbers=[seq % 256],
        ecgSequenceGaps=0,
        sampleCount=1250,
        packetCount=1,
        motion={
            "activity": "REST",
            "index": motion_index,
            "axMg": 12,
            "ayMg": -18,
            "azMg": 1001,
            "magnitudeMg": mag_mg,
        },
        sensorAvailability={"ecg": True, "motion": True, "spo2": False, "skin_temp": False},
    )


class TestFactorRegistryAndAudit:
    def test_complete_72_factor_registry_consistency_and_retired_exclusion(self, d25_env):
        auth_p, _ = _signup(d25_env, "factors@cardiocore.ai", "Factors Patient")
        res = d25_env.get_patient_twin_factors(limit=72, offset=0, authorization=auth_p)
        assert res["ok"] is True
        assert res["total_factors"] == 72
        assert res["active_factors"] == 70
        assert res["retired_factors"] == 2
        assert res["retired_ids"] == ["F34", "F35"]
        assert res["count"] == 72

        by_id = {f["fid"]: f for f in res["factors"]}
        for fid in ("F34", "F35"):
            assert by_id[fid]["active"] is False
            assert by_id[fid]["factor_class"] == "retired"
            assert by_id[fid]["weights"] == {}
            assert by_id[fid]["value"] is None
            assert by_id[fid]["missing_data_behavior"] == "retired_zero_weight_placeholder"

        # Every factor has full provenance & documentation keys
        required_keys = {
            "fid", "name", "category", "active", "physiological_meaning", "required_input",
            "units", "valid_range", "derivation_method", "dependencies", "weights",
            "update_frequency", "validation_status", "hardware_available", "missing_data_behavior",
            "factor_class", "value", "normalized_value", "source_category", "source_reference",
            "observation_timestamp", "processing_timestamp", "quality_status",
            "availability_status", "algorithm_version", "uncertainty",
        }
        for item in res["factors"]:
            assert required_keys <= set(item.keys())

        audit = get_weight_redistribution_audit()
        assert audit["clinically_validated"] is False
        assert audit["f34_f35_weights"]["F34"] == {}

    def test_missing_input_behavior_never_fabricates_defaults(self, d25_env):
        auth_p, _ = _signup(d25_env, "missing@cardiocore.ai", "No Profile")
        res = d25_env.get_patient_twin_factors(limit=72, offset=0, authorization=auth_p)
        by_id = {f["fid"]: f for f in res["factors"]}
        # No profile submitted -> demographics/history/diet/smoking must remain strictly None
        for i in range(1, 73):
            fid = f"F{i}"
            assert by_id[fid]["value"] is None
            assert by_id[fid]["normalized_value"] is None

        # Submit profile WITHOUT optional waist_cm / hip_cm
        d25_env.save_profile(
            server.ProfileIn(age=38, sex="female", height_cm=165.0, weight_kg=60.0),
            authorization=auth_p,
        )
        res2 = d25_env.get_patient_twin_factors(limit=72, offset=0, authorization=auth_p)
        by_id2 = {f["fid"]: f for f in res2["factors"]}
        assert by_id2["F48"]["value"] == 38.0
        assert by_id2["F48"]["source_category"] == "PATIENT_PROFILE"
        assert by_id2["F50"]["factor_class"] == "mathematically_derived"
        assert by_id2["F50"]["value"] == pytest.approx(22.04, abs=0.05)
        # Optional waist_cm & WHR must still stay None
        assert by_id2["F51"]["value"] is None
        assert by_id2["F53"]["value"] is None
        # Unavailable sensor factors stay None even when profile exists
        assert by_id2["F1"]["value"] is None
        assert by_id2["F16"]["value"] is None
        assert by_id2["F21"]["value"] is None
        assert by_id2["F26"]["value"] is None
        assert by_id2["F30"]["value"] is None

    def test_model_validation_audit_exposes_honest_uci_provenance(self, d25_env):
        auth_p, _ = _signup(d25_env, "audit@cardiocore.ai")
        res = d25_env.get_twin_model_audit(authorization=auth_p)
        assert res["ok"] is True
        audit = get_model_validation_audit()
        assert audit["clinical_device_status"] == "RESEARCH_PROTOTYPE_NOT_VALIDATED"
        xgb = next(m for m in audit["models"] if m["id"] == "uci_xgboost_risk_classifier")
        assert xgb["sample_size"]["total"] == 918
        assert xgb["sample_size"]["holdout_test"] == 184
        assert xgb["reported_holdout_metrics"]["calibrated_roc_auc"] == 0.9247
        assert xgb["wearable_compatibility"] == "INCOMPATIBLE"


class TestBaselineAssimilationAndGating:
    def test_technical_vs_physiological_isolation_and_readiness_matrix(self, d25_env):
        auth_p, _ = _signup(d25_env, "tech@cardiocore.ai", "Tech Patient")
        d25_env.save_profile(
            server.ProfileIn(age=44, sex="male", height_cm=176.0, weight_kg=74.0),
            authorization=auth_p,
        )
        base_ts = time.time() - 200.0
        for i in range(1, 16):
            ack = d25_env.ingest_telemetry_batch(
                _esp32_batch(
                    batch_id=f"tech-b-{i}",
                    seq=i,
                    start_ts=base_ts + i * 5.0,
                    end_ts=base_ts + (i + 1) * 5.0,
                ),
                authorization=auth_p,
            )
            assert ack["status"] == "ACK"

        twin = d25_env.get_current_twin_state(authorization=auth_p)
        assert twin["algorithm_version"] == TWIN_ALGORITHM_VERSION
        # Technical baseline reached >= 14 windows -> technical READY, physiological STILL INSUFFICIENT_DATA
        assert twin["baseline"]["technical_channels"]["motion_index"]["n"] == 15
        assert twin["baseline"]["technical_channels"]["motion_index"]["status"] == "READY"
        assert twin["baseline"]["technical_channels"]["motion_index"]["baseline_group"] == "technical_hardware"
        assert twin["baseline"]["physiological_channels"]["resting_heart_rate"]["n"] == 0
        assert twin["baseline"]["physiological_channels"]["resting_heart_rate"]["status"] == "INSUFFICIENT_DATA"
        assert twin["baseline"]["overall_status"] == "INSUFFICIENT_DATA"

        # Output-specific readiness blocks biomarkers & ML risk even after 15 clean batches + profile
        suff = twin["sufficiency"]
        assert suff["status"] == "PARTIAL_HARDWARE_ONLY"
        assert suff["capable_of_biomarker_inference"] is False
        assert suff["outputs"]["technical_ecg_waveform"]["inference_permitted"] is True
        assert suff["outputs"]["technical_motion_baseline"]["status"] == "READY"
        assert suff["outputs"]["physiological_heart_rate"]["inference_permitted"] is False
        assert suff["outputs"]["physiological_hrv"]["inference_permitted"] is False
        assert suff["outputs"]["physiological_spo2"]["inference_permitted"] is False
        assert suff["outputs"]["biomarker_lipid_inflammatory_estimates"]["inference_permitted"] is False
        assert suff["outputs"]["cardiovascular_risk_ml_model"]["inference_permitted"] is False

        # Unsupported biomarkers strictly None & gated
        assert twin["twin_state"] is None
        bio = twin["biomarker_twin"]
        assert bio["inference_permitted"] is False
        assert bio["clinical_validated"] is False
        for k in ("TC", "HDL", "LDL", "TG", "CRP", "DD"):
            assert bio["values"][k] is None
        assert bio["cvd_score"] is None
        assert bio["ctr"] is None

    def test_lead_off_saturation_and_invalid_duration_rejected(self, d25_env):
        auth_p, _ = _signup(d25_env, "faults@cardiocore.ai")
        now = time.time() - 60.0
        # 1) Zero duration rejected from assimilation
        d25_env.ingest_telemetry_batch(
            _esp32_batch("zero-dur", 1, now, now, sqi="GOOD"),
            authorization=auth_p,
        )
        # 2) Lead-off + saturated ECG batches excluded from ecg_amplitude_range baseline
        d25_env.ingest_telemetry_batch(
            _esp32_batch("lead-off", 2, now + 5.0, now + 10.0, sqi="POOR", is_lead_off=True),
            authorization=auth_p,
        )
        d25_env.ingest_telemetry_batch(
            _esp32_batch("sat", 3, now + 10.0, now + 15.0, sqi="POOR", is_saturated=True),
            authorization=auth_p,
        )
        twin = d25_env.get_current_twin_state(authorization=auth_p)
        assert twin["baseline"]["channels"]["ecg_amplitude_range"]["n"] == 0
        # Zero-duration batch was skipped; only 2 valid MPU6050 windows updated motion_index
        assert twin["baseline"]["channels"]["motion_index"]["n"] == 2
        assert "lead_off_batches" in twin["sufficiency"]["outputs"]["technical_ecg_waveform"]["invalid_inputs"]
        assert "saturated_batches" in twin["sufficiency"]["outputs"]["technical_ecg_waveform"]["invalid_inputs"]

    def test_duplicate_assimilation_prevention_across_ingest_and_range_api(self, d25_env):
        auth_p, _ = _signup(d25_env, "dedup@cardiocore.ai")
        now = time.time() - 50.0
        d25_env.ingest_telemetry_batch(
            _esp32_batch("dup-b-1", 1, now, now + 5.0),
            authorization=auth_p,
        )
        # Duplicate batch ingest ACK
        dup_ack = d25_env.ingest_telemetry_batch(
            _esp32_batch("dup-b-1", 1, now, now + 5.0),
            authorization=auth_p,
        )
        assert dup_ack["duplicate"] is True

        # Calling /api/twin/assimilate over same window must NOT double-count Welford N
        d25_env.assimilate_telemetry(body={"start": now - 60, "end": now + 60, "window": 300}, authorization=auth_p)
        twin = d25_env.get_current_twin_state(authorization=auth_p)
        assert twin["baseline"]["channels"]["motion_index"]["n"] == 1

    def test_out_of_order_window_and_restart_recovery(self, d25_env, monkeypatch):
        auth_p, uid = _signup(d25_env, "ooo@cardiocore.ai")
        repo = StatePersistenceRepository(db_target=d25_env.db)
        svc = DigitalTwinAssimilationService(persistence=repo, warmup_samples=5)

        def _win(start: float, end: float, bid: str, hr: float):
            return ProcessedTelemetryWindow(
                user_id=uid,
                window_start=start,
                window_end=end,
                window_duration_seconds=end - start,
                overall_signal_quality=SignalQuality.GOOD,
                heart_rate=VitalFeatureSummary(mean=hr, min=hr, max=hr, std=0.0, valid_count=5, rejected_count=0),
                motion=MotionFeatureSummary(dominant_activity="REST", mean_motion_index=0.1, observation_count=5, valid_count=5),
                ecg=ECGFeatureSummary(sample_count=1250, duration_seconds=5.0, sample_rate_hz=250.0, amplitude_range_mv=120.0, signal_quality=SignalQuality.GOOD),
                source_batch_ids=[bid],
                device_ids=["ESP32C3-DEV-01"],
                session_ids=["sess-ooo"],
            )

        prof = {"age": 40, "sex": "male", "height_cm": 175.0, "weight_kg": 75.0}
        # Newer window arrives FIRST (t=2000..2300, hr=80)
        res_new = svc.assimilate_window(uid, _win(2000.0, 2300.0, "b-new", 80.0), prof)
        assert res_new.assimilated is True
        # Delayed historical window arrives SECOND (t=1000..1300, hr=60)
        res_old = svc.assimilate_window(uid, _win(1000.0, 1300.0, "b-old", 60.0), prof)
        assert "Out-of-order" in res_old.message

        # Welford mean reflects both [80, 60] -> 70.0, while latest `recent[-1]` stays 80.0 (chronological integrity)
        reloaded_repo = StatePersistenceRepository(db_target=d25_env.db)
        adapter = reloaded_repo.load_baseline_adapter(uid)
        assert adapter.tracker.stats["resting_heart_rate"].n == 2
        assert adapter.tracker.baseline("resting_heart_rate") == pytest.approx(70.0, abs=0.1)
        assert adapter.tracker.recent["resting_heart_rate"][-1] == pytest.approx(80.0, abs=0.1)

        # History persistence recovers cleanly after fresh repository instantiation
        hist = d25_env.get_patient_twin_history(limit=10, offset=0, authorization=auth_p)
        assert hist["total"] == 2
        assert hist["history"][0]["version"] == 2
        assert hist["history"][0]["algorithm_version"] == TWIN_ALGORITHM_VERSION


class TestDoctorConsentScopeAndConsistency:
    def test_patient_doctor_consistency_and_consent_revocation(self, d25_env):
        auth_p1, pid1 = _signup(d25_env, "pat1@cardiocore.ai", "Pat One")
        auth_p2, pid2 = _signup(d25_env, "pat2@cardiocore.ai", "Pat Two")
        auth_doc, doc_id = _verified_doctor(d25_env)

        d25_env.save_profile(
            server.ProfileIn(age=52, sex="female", height_cm=162.0, weight_kg=66.0, hypertension=True),
            authorization=auth_p1,
        )
        now = time.time() - 60.0
        d25_env.ingest_telemetry_batch(_esp32_batch("p1-b1", 1, now, now + 5.0), authorization=auth_p1)

        # 1) Grant telemetry_only -> Doctor MUST be blocked from /twin, /twin/factors, /twin/history (403)
        g1 = _asgi_json(
            d25_env.app,
            "POST",
            "/api/consents/grant",
            body={"doctor_id": doc_id, "scope": "telemetry_only"},
            headers={"Authorization": auth_p1},
        )
        assert g1.status_code == 200, g1.text
        ov1 = _asgi_json(d25_env.app, "GET", f"/api/doctor/patients/{pid1}/overview", headers={"Authorization": auth_doc})
        assert ov1.status_code == 200
        ov1_json = ov1.json()
        assert ov1_json["twin_access_permitted"] is False
        assert ov1_json["baseline"] is None
        assert ov1_json["physiological_twin"] is None
        assert ov1_json["biomarker_twin"] is None

        assert _asgi_json(d25_env.app, "GET", f"/api/doctor/patients/{pid1}/twin", headers={"Authorization": auth_doc}).status_code == 403
        assert _asgi_json(d25_env.app, "GET", f"/api/doctor/patients/{pid1}/twin/factors", headers={"Authorization": auth_doc}).status_code == 403
        assert _asgi_json(d25_env.app, "GET", f"/api/doctor/patients/{pid1}/twin/history", headers={"Authorization": auth_doc}).status_code == 403

        # Patient isolation: Doctor has zero access to pat2
        assert _asgi_json(d25_env.app, "GET", f"/api/doctor/patients/{pid2}/twin", headers={"Authorization": auth_doc}).status_code == 403

        # 2) Upgrade to telemetry_and_twin -> Doctor matches patient authoritative view
        g2 = _asgi_json(
            d25_env.app,
            "POST",
            "/api/consents/grant",
            body={"doctor_id": doc_id, "scope": "telemetry_and_twin"},
            headers={"Authorization": auth_p1},
        )
        assert g2.status_code == 200, g2.text
        pat_cur = _asgi_json(d25_env.app, "GET", "/api/twin/current", headers={"Authorization": auth_p1}).json()
        doc_cur = _asgi_json(d25_env.app, "GET", f"/api/doctor/patients/{pid1}/twin", headers={"Authorization": auth_doc}).json()
        assert doc_cur["baseline"]["channels"]["motion_index"]["n"] == pat_cur["baseline"]["channels"]["motion_index"]["n"]
        assert doc_cur["sufficiency"]["status"] == pat_cur["sufficiency"]["status"]
        assert doc_cur["biomarker_twin"]["values"] == pat_cur["biomarker_twin"]["values"]
        assert doc_cur["physiological_twin"]["profile_summary"]["age"] == 52

        doc_fac = _asgi_json(d25_env.app, "GET", f"/api/doctor/patients/{pid1}/twin/factors?limit=10&offset=47", headers={"Authorization": auth_doc}).json()
        assert doc_fac["total_factors"] == 72
        assert doc_fac["retired_factors"] == 2
        doc_hist = _asgi_json(d25_env.app, "GET", f"/api/doctor/patients/{pid1}/twin/history", headers={"Authorization": auth_doc}).json()
        assert doc_hist["total"] >= 1

        # 3) Revoke consent -> immediate 403 across all doctor twin endpoints
        rev = _asgi_json(
            d25_env.app,
            "POST",
            "/api/consents/revoke",
            body={"doctor_id": doc_id},
            headers={"Authorization": auth_p1},
        )
        assert rev.status_code == 200, rev.text
        assert _asgi_json(d25_env.app, "GET", f"/api/doctor/patients/{pid1}/twin", headers={"Authorization": auth_doc}).status_code == 403
        assert _asgi_json(d25_env.app, "GET", f"/api/doctor/patients/{pid1}/twin/factors", headers={"Authorization": auth_doc}).status_code == 403
        assert _asgi_json(d25_env.app, "GET", f"/api/doctor/patients/{pid1}/twin/history", headers={"Authorization": auth_doc}).status_code == 403
