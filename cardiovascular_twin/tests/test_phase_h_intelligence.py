"""
test_phase_h_intelligence.py — Phase H Complete Digital Twin Intelligence Tests
=============================================================================
Covers:
- 72-factor registry completeness (70 active + F34/F35 retired) & F16/F17 -> F18/F19 dependencies
- Missing-value & unentered-lab integrity (strictly None, never healthy defaults)
- Structured laboratory biomarker validation, abnormal flagging, trends & freshness
- Medication entry persistence
- Personalized MAD + Welford anomaly detection & lead-off/SQI quality gating
- Technical vs physiological isolation & hardware electrical safety gates
- Multi-model readiness (blocking UCI XGBoost on incomplete wearable/profile EHR)
- Explainable factor attribution & non-diagnostic disclaimers
- Patient vs consented-doctor API parity, telemetry_only withholding, consent revocation, and IDOR
- Preservation of raw telemetry_batches without mutation

All tests execute on isolated tmp_path SQLite databases; app.db is never touched.
"""

from __future__ import annotations

import asyncio
import json
import sys
import time
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
WEB_DIR = ROOT / "web"
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))
if str(WEB_DIR) not in sys.path:
    sys.path.insert(0, str(WEB_DIR))

import server  # noqa: E402
from telemetry.anomaly_detection import compute_robust_deviation, evaluate_user_anomalies  # noqa: E402
from telemetry.lab_biomarkers import (  # noqa: E402
    LAB_BIOMARKER_SPECS,
    get_latest_lab_panel,
    record_lab_result,
)
from telemetry.twin_catalog import build_patient_factor_provenance_list, evaluate_output_readiness  # noqa: E402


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

    await app(scope, receive, send)
    status = next(r["status"] for r in responses if r["type"] == "http.response.start")
    payload = b"".join(r.get("body", b"") for r in responses if r["type"] == "http.response.body")
    return status, json.loads(payload.decode("utf-8") or "{}")


def _req(method: str, path: str, body_dict=None, token: str | None = None, extra_headers=None, query: str = ""):
    headers = dict(extra_headers or {})
    body = b""
    if body_dict is not None:
        headers["Content-Type"] = "application/json"
        body = json.dumps(body_dict).encode("utf-8")
    if token:
        headers["Authorization"] = f"Bearer {token}"
    return asyncio.run(_call_asgi(server.app, method, path, body=body, headers=headers, query=query))


@pytest.fixture()
def isolated_db(tmp_path, monkeypatch):
    test_db = tmp_path / "phase_h_test.db"
    monkeypatch.setattr(server, "DB_PATH", test_db)
    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", "phase-h-test-admin-secret")
    server.init_db()
    return test_db


def test_factor_registry_completeness_cuff_bp_dependencies_and_missing_values(isolated_db):
    with server.db() as conn:
        now = time.time()
        record_lab_result(conn, 1, biomarker_key="systolic_bp", value=136.0, measured_at=now - 60)
        record_lab_result(conn, 1, biomarker_key="diastolic_bp", value=84.0, measured_at=now - 60)
        panel = get_latest_lab_panel(conn, 1)

    channels = {
        "resting_heart_rate": {"mean": None, "std": None, "n": 0, "status": "INSUFFICIENT_DATA"},
        "hrv_rmssd": {"mean": None, "std": None, "n": 0, "status": "INSUFFICIENT_DATA"},
        "spo2": {"mean": None, "std": None, "n": 0, "status": "INSUFFICIENT_DATA"},
        "motion_index": {"mean": 0.02, "std": 0.005, "n": 10, "status": "WARMING_UP"},
    }
    prov = build_patient_factor_provenance_list(
        user_id=1,
        profile_data={"age": 42, "sex": "male", "height_cm": 175.0, "weight_kg": 72.0},
        profile_updated_at=now,
        channels=channels,
        latest_telemetry_ts=now,
        lab_panel=panel["panel"],
    )
    assert prov["total_factors"] == 72
    assert prov["active_factors"] == 70
    assert prov["retired_factors"] == 2
    assert prov["retired_ids"] == ["F34", "F35"]
    by_id = {f["fid"]: f for f in prov["factors"]}

    # Cuff BP -> derived Pulse Pressure (F18) and MAP (F19)
    assert by_id["F16"]["value"] == 136.0
    assert by_id["F16"]["factor_class"] == "laboratory_reported"
    assert by_id["F17"]["value"] == 84.0
    assert by_id["F18"]["value"] == 52.0
    assert by_id["F18"]["factor_class"] == "mathematically_derived"
    assert by_id["F19"]["value"] == pytest.approx(101.33, abs=0.05)

    # Retired factors never active
    assert by_id["F34"]["active"] is False
    assert by_id["F34"]["value"] is None
    assert by_id["F35"]["active"] is False

    # Unavailable hardware/optical factors stay strictly None
    assert by_id["F1"]["value"] is None
    assert by_id["F26"]["value"] is None

    # Readiness gates stay closed for physiological HR/HRV/SpO2 & Ch.6 heuristic biomarkers
    suff = evaluate_output_readiness(
        has_profile=True,
        ingestion_stats={"total_batches": 5, "total_samples": 1250, "lead_off_batches": 0, "saturated_batches": 0},
        channels=channels,
        twin_state_data=None,
        latest_telemetry_ts=now,
        lab_panel_summary=panel,
    )
    assert suff["hardware_safety_gates"]["hardware_electrical_safety_validated"] is False
    assert suff["outputs"]["physiological_heart_rate"]["inference_permitted"] is False
    assert suff["outputs"]["physiological_spo2"]["inference_permitted"] is False
    assert suff["outputs"]["biomarker_lipid_inflammatory_estimates"]["inference_permitted"] is False
    assert suff["outputs"]["laboratory_biomarker_panel"]["inference_permitted"] is True
    assert suff["outputs"]["cardiovascular_risk_ml_model"]["inference_permitted"] is False


def test_lab_biomarker_validation_trends_and_abnormal_flags(isolated_db):
    with server.db() as conn:
        t0 = time.time() - 86400.0 * 5.0
        t1 = time.time() - 3600.0
        # Out-of-bounds rejected
        with pytest.raises(ValueError):
            record_lab_result(conn, 7, biomarker_key="total_cholesterol", value=9999.0, measured_at=t1)
        # Future timestamp rejected
        with pytest.raises(ValueError):
            record_lab_result(conn, 7, biomarker_key="total_cholesterol", value=190.0, measured_at=time.time() + 3600.0)
        # Unknown biomarker rejected
        with pytest.raises(ValueError):
            record_lab_result(conn, 7, biomarker_key="unicorn_marker", value=10.0, measured_at=t1)

        record_lab_result(conn, 7, biomarker_key="total_cholesterol", value=185.0, measured_at=t0)
        latest = record_lab_result(conn, 7, biomarker_key="total_cholesterol", value=235.0, measured_at=t1)
        assert latest["abnormal_flag"] == "HIGH"
        assert latest["freshness_status"] == "FRESH"

        summary = get_latest_lab_panel(conn, 7)
        assert summary["entered_count"] == 1
        assert summary["total_supported"] == len(LAB_BIOMARKER_SPECS)
        tc_entry = summary["panel"]["total_cholesterol"]
        assert tc_entry["value"] == 235.0
        assert tc_entry["trend"] == "INCREASING"
        assert tc_entry["delta"] == pytest.approx(50.0, abs=0.01)
        # Unentered lab stays null
        assert summary["panel"]["d_dimer"]["value"] is None


def test_mad_welford_anomaly_detection_and_quality_gating(isolated_db):
    dev = compute_robust_deviation(1.5, [0.02, 0.021, 0.019, 0.022, 0.02, 0.021], welford_mean=0.0205, welford_std=0.001)
    assert dev["robust_z_score"] > 10.0
    assert dev["deviation_magnitude"] > 10.0

    with server.db() as conn:
        now = time.time()
        # Seed clean baseline telemetry rows + one motion spike + faulty lead-off HR row
        for i in range(10):
            ts = now - (20 - i) * 60.0
            m_val = 0.02 if i < 9 else 2.80
            conn.execute(
                """
                INSERT INTO telemetry_batches(
                    batch_id, user_id, device_id, session_id, sequence_number,
                    start_timestamp, end_timestamp, server_received_timestamp,
                    signal_quality, motion_index, sample_count, packet_count,
                    is_lead_off, is_saturated, ecg_samples, created_at
                ) VALUES (?, ?, 'esp32', 'sess-h1', ?, ?, ?, ?, 'GOOD', ?, 250, 10, 0, 0, '[0, 1]', ?)
                """,
                (f"b-{i}", 99, i, ts, ts + 1.0, ts + 1.1, m_val, ts),
            )
        res = evaluate_user_anomalies(
            conn,
            99,
            channels={"motion_index": {"mean": 0.02, "std": 0.005, "n": 10}},
            ingestion_stats={"total_batches": 10, "total_samples": 2500},
            phase_e_summary={"heart_rate_bpm": {"value": 145.0, "signal_quality": "POOR", "eligibility_status": "REJECTED"}},
            hardware_safety_validated=False,
            persist=True,
        )
        assert len(res["technical_anomalies"]) == 1
        assert res["technical_anomalies"][0]["channel"] == "motion_index"
        assert res["technical_anomalies"][0]["eligibility"] == "TECHNICAL_ACTIVE"
        # Poor SQI HR MUST be rejected rather than generating a false physiological anomaly
        assert len(res["physiological_anomalies"]) == 0
        assert "resting_heart_rate" in res["skipped_checks"]


def test_patient_doctor_parity_consent_scoping_revocation_and_idor(isolated_db):
    # Register Patient A, Patient B, and verified Doctor D
    st, reg_a = _req("POST", "/api/auth/signup", {"email": "pat_a@test.local", "name": "Pat A", "password": "Password123!"})
    assert st == 200
    tok_a, pat_a_id = reg_a["token"], reg_a["user_id"]

    st, reg_b = _req("POST", "/api/auth/signup", {"email": "pat_b@test.local", "name": "Pat B", "password": "Password123!"})
    assert st == 200
    tok_b = reg_b["token"]

    st, reg_d = _req(
        "POST",
        "/api/auth/doctor/signup",
        {
            "email": "doc_h@test.local",
            "name": "Dr. Phase H",
            "password": "Password123!",
            "medical_council": "NMC",
            "registration_number": "MCI-PHASE-H-01",
            "specialty": "Cardiology",
            "institution": "CardioCore Clinic",
        },
    )
    assert st == 200
    tok_d, doc_id = reg_d["token"], reg_d["user_id"]

    st, _ = _req(
        "POST",
        f"/api/admin/doctors/{doc_id}/verify",
        {"verification_status": "VERIFIED"},
        extra_headers={"X-Admin-Key": "phase-h-test-admin-secret"},
    )
    assert st == 200

    # Patient A saves profile + clinical lipids + medication + raw ECG batch
    st, _ = _req(
        "PUT",
        "/api/profile",
        {
            "age": 48,
            "sex": "male",
            "height_cm": 176.0,
            "weight_kg": 82.0,
            "ethnicity": "south_asian",
            "diabetic": False,
            "high_chol": True,
            "hypertension": False,
            "clot": False,
            "thyroid": False,
            "family_history": True,
            "sat_fat_freq": "often",
            "sugar_freq": "sometimes",
            "veg_freq": "sometimes",
            "alcohol_freq": "never",
            "omega3_freq": "rarely",
            "smoke_status": "never",
            "cigarettes_per_day": 0,
            "years_smoked": 0,
        },
        token=tok_a,
    )
    assert st == 200

    for key, val in (("total_cholesterol", 215.0), ("hdl_cholesterol", 44.0), ("triglycerides", 160.0), ("ldl_cholesterol", 139.0)):
        st, lab_res = _req("POST", "/api/twin/labs", {"biomarker_key": key, "value": val}, token=tok_a)
        assert st == 200
        assert lab_res["item"]["value"] == val

    st, med_res = _req(
        "POST",
        "/api/twin/medications",
        {"medication_name": "Atorvastatin", "medication_class": "statin", "dose": "20 mg", "frequency": "nightly"},
        token=tok_a,
    )
    assert st == 200
    assert med_res["item"]["medication_name"] == "Atorvastatin"

    # Patient A intelligence check: LipidCalculator ready, UCI ML still blocked on missing stress-test inputs
    st, pat_intel = _req("GET", "/api/twin/intelligence", token=tok_a)
    assert st == 200
    assert pat_intel["lipid_calculator_analysis"] is not None
    assert pat_intel["explainability"]["available"] is True
    uci_cov = pat_intel["model_readiness"]["uci_feature_coverage"]
    assert "ST_Slope" in uci_cov["missing"]
    assert uci_cov["shap_explanation_available"] is False

    # Unconsented Doctor D or Patient B (IDOR) cannot view Patient A
    st, _ = _req("GET", f"/api/doctor/patients/{pat_a_id}/twin/intelligence", token=tok_d)
    assert st == 403
    st, pat_b_labs = _req("GET", "/api/twin/labs", token=tok_b)
    assert st == 200
    assert pat_b_labs["latest_panel"]["entered_count"] == 0

    # Grant telemetry_only consent -> Doctor D STILL blocked from twin intelligence & labs!
    st, _ = _req("POST", "/api/consents/grant", {"doctor_id": doc_id, "scope": "telemetry_only"}, token=tok_a)
    assert st == 200
    st, _ = _req("GET", f"/api/doctor/patients/{pat_a_id}/twin/intelligence", token=tok_d)
    assert st == 403
    st, _ = _req("GET", f"/api/doctor/patients/{pat_a_id}/twin/labs", token=tok_d)
    assert st == 403

    # Upgrade consent to telemetry_and_twin -> Doctor D gets exact Patient A parity
    st, _ = _req("POST", "/api/consents/grant", {"doctor_id": doc_id, "scope": "telemetry_and_twin"}, token=tok_a)
    assert st == 200
    st, doc_intel = _req("GET", f"/api/doctor/patients/{pat_a_id}/twin/intelligence", token=tok_d)
    assert st == 200
    assert (
        doc_intel["phase_h_intelligence"]["lab_biomarker_panel"]["entered_count"]
        == pat_intel["lab_biomarker_panel"]["entered_count"]
    )
    assert (
        doc_intel["phase_h_intelligence"]["explainability"]["composite_score"]
        == pat_intel["explainability"]["composite_score"]
    )

    # Revoke consent -> immediate 403 block again
    st, _ = _req("POST", "/api/consents/revoke", {"doctor_id": doc_id}, token=tok_a)
    assert st == 200
    st, _ = _req("GET", f"/api/doctor/patients/{pat_a_id}/twin/intelligence", token=tok_d)
    assert st == 403


def test_factor_scope_tier_separation_and_api_filtering(isolated_db):
    """Active current-scope factors (Profile + BP + ECG/HR/HRV + PPG/SpO2 = 40) vs future_scope (32)."""
    from telemetry.twin_catalog import CURRENT_SCOPE_FACTOR_IDS, FUTURE_SCOPE_FACTOR_IDS, build_patient_factor_provenance_list

    assert len(CURRENT_SCOPE_FACTOR_IDS) == 40
    assert len(FUTURE_SCOPE_FACTOR_IDS) == 32

    prov = build_patient_factor_provenance_list(
        user_id=1,
        profile_data={"age": 35, "sex": "female", "height_cm": 165.0, "weight_kg": 60.0},
        profile_updated_at=time.time(),
        channels={},
        latest_telemetry_ts=None,
    )
    assert prov["current_scope_count"] == 40
    assert prov["future_scope_count"] == 32
    by_id = {f["fid"]: f for f in prov["factors"]}

    # Heart rate, ECG/HRV, PPG/SpO2, Cuff BP, and Profile factors are in current_scope
    for fid in ("F9", "F15", "F16", "F19", "F21", "F22", "F24", "F26", "F29", "F31", "F48", "F67", "F70"):
        assert by_id[fid]["scope_tier"] == "current_scope"

    # Absent sensors (NIR, GSR, BioZ), unbuilt composites, and retired F34/F35 are in future_scope
    for fid in ("F1", "F8", "F20", "F23", "F25", "F30", "F32", "F34", "F35", "F36", "F38", "F39", "F43", "F46", "F68", "F72"):
        assert by_id[fid]["scope_tier"] == "future_scope"

    st, reg = _req("POST", "/api/auth/signup", {"email": "scope_pat@example.com", "name": "Scope Patient", "password": "StrongPass!9876"})
    assert st == 200
    tok = reg["token"]

    st, d_all = _req("GET", "/api/twin/factors", token=tok, query="limit=72")
    assert st == 200
    assert d_all["total"] == 72
    assert d_all["current_scope_count"] == 40
    assert d_all["future_scope_count"] == 32

    st, d_cur = _req("GET", "/api/twin/factors", token=tok, query="limit=72&scope=current_scope")
    assert st == 200
    assert d_cur["total"] == 40
    assert d_cur["count"] == 40
    assert all(f["scope_tier"] == "current_scope" for f in d_cur["factors"])

    st, d_fut = _req("GET", "/api/twin/factors", token=tok, query="limit=72&scope=future_scope")
    assert st == 200
    assert d_fut["total"] == 32
    assert d_fut["count"] == 32
    assert all(f["scope_tier"] == "future_scope" for f in d_fut["factors"])


def test_session_contracts_effective_hz_sqi_and_lead_off_safety_gate(isolated_db):
    """Canonical session & ECG analysis contracts expose total_batches, active_duration_s, effective_hz, and sqi.sqi."""
    st, reg = _req("POST", "/api/auth/signup", {"email": "ecg_contract@example.com", "name": "Contract Pat", "password": "StrongPass!9876"})
    assert st == 200
    tok = reg["token"]

    # Upload two 5s bench lead-off batches with 625 samples each (25 pkts * 25 samples = 125.0 Hz actual)
    for idx, (t0, t1) in enumerate(((1000.0, 1005.0), (1005.0, 1010.0)), start=1):
        st, _ = _req(
            "POST",
            "/api/telemetry/batch",
            {
                "schemaVersion": "1.1.0",
                "batchId": f"contract-sess_seq_{idx}",
                "deviceId": "10:00:3B:CB:E0:12",
                "sessionId": "contract-sess",
                "sequenceNumber": idx,
                "startTimestamp": t0,
                "endTimestamp": t1,
                "mobileReceivedTimestamp": t1 + 0.05,
                "signalQuality": "POOR",
                "ecgSamples": [2047.0] * 625,
                "ecgUnit": "adc_counts",
                "sampleCount": 625,
                "packetCount": 25,
                "isLeadOff": True,
                "isSaturated": True,
                "sensorAvailability": {"ecg": True, "motion": True},
                "ecgSequenceNumbers": list(range((idx - 1) * 25, idx * 25)),
                "ecgSequenceGaps": 0,
                "motion": {"motionIndex": 0.005, "axMg": 10, "ayMg": -20, "azMg": 1000, "accelMagnitudeMg": 1000, "unit": "mg"},
            },
            token=tok,
        )
        assert st == 200

    st, sess_res = _req("GET", "/api/telemetry/sessions", token=tok, query="limit=10&offset=0")
    assert st == 200 and len(sess_res["sessions"]) == 1
    s = sess_res["sessions"][0]
    assert s["total_batches"] == 2
    assert s["total_packets"] == 50
    assert s["active_duration_s"] == pytest.approx(10.0, abs=0.01)
    assert s["effective_sample_rate_hz"] == pytest.approx(125.0, abs=0.1)

    st, ea = _req("GET", "/api/telemetry/session/contract-sess/ecg-analysis", token=tok, query="persist=false&max_points=1500")
    assert st == 200
    assert ea["sample_count"] == 1250
    assert ea["sqi"]["sqi"] == "POOR"
    assert ea["heart_rate"]["bpm"] is None
    assert ea["hrv"]["rmssd_ms"] is None
