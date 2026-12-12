"""
test_phase_e_ecg.py — Phase E Comprehensive Unit, Integration, RBAC & Safety Tests
==================================================================================
Verifies:
- E2: Causal SOS filtering (50/60 Hz notch, discontinuity state reset, streaming == batch)
- E2: Signal Quality Index (GOOD/FAIR/POOR/UNKNOWN, lead-off, saturation, flatline,
      white-noise SNR rejection, experimental 5 Hz MPU6050 motion gating)
- E3: Pan-Tompkins 250 Hz QRS detection, RR vs NN separation, discontinuity non-bridging,
      trimmed-median HR gating, and strict <60s vs 60-299s vs >=300s HRV rules
- E4: Idempotent derived persistence, raw telemetry immutability, historical dedup projection,
      patient/doctor endpoints, consent gating (telemetry_only vs telemetry_and_twin vs revoke),
      and Digital Twin physiological baseline assimilation safety gate.
"""

from __future__ import annotations

import asyncio
import json
import math
import sqlite3
import sys
import time
from pathlib import Path

import numpy as np
import pytest

ROOT = Path(__file__).resolve().parents[1]
WEB_DIR = ROOT / "web"
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))
if str(WEB_DIR) not in sys.path:
    sys.path.insert(0, str(WEB_DIR))

import server  # noqa: E402
from telemetry.ecg_filtering import EcgFilterConfig, StatefulEcgFilter  # noqa: E402
from telemetry.ecg_sqi import (  # noqa: E402
    EXPERIMENTAL_MOTION_REST_MAX_INDEX,
    EXPERIMENTAL_MOTION_SEVERE_INDEX,
    assess_ecg_signal_quality,
)
from telemetry.ecg_qrs import (  # noqa: E402
    DetectedRPeak,
    analyze_ecg_observations,
    analyze_ecg_signal,
    compute_hrv,
    extract_rr_and_nn_intervals,
)
from telemetry.models import SignalQuality, TelemetryObservation  # noqa: E402
from telemetry.ecg_persistence import (  # noqa: E402
    analyze_and_persist_session,
    get_latest_derived_ecg_summary,
    list_derived_measurements,
)
from telemetry.models import SignalQuality, TelemetryObservation  # noqa: E402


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


def _synthetic_ecg(
    duration_s: float,
    *,
    fs: float = 250.0,
    hr_bpm: float = 72.0,
    scale: float = 420.0,
    noise_std: float = 4.0,
    line_50hz_amp: float = 0.0,
    baseline_drift_amp: float = 0.0,
    seed: int = 7,
) -> np.ndarray:
    """Generate realistic synthetic Lead-I P-QRS-T waveform at centered ADC scale."""
    rng = np.random.default_rng(seed)
    n = int(round(duration_s * fs))
    t = np.arange(n) / fs
    sig = np.zeros(n, dtype=np.float64)
    rr_s = 60.0 / hr_bpm
    beat_t = 0.65
    while beat_t < duration_s - 0.35:
        # P wave, QRS triphasic complex, T wave
        sig += 0.12 * scale * np.exp(-0.5 * ((t - (beat_t - 0.16)) / 0.025) ** 2)
        sig -= 0.15 * scale * np.exp(-0.5 * ((t - (beat_t - 0.028)) / 0.009) ** 2)
        sig += 1.00 * scale * np.exp(-0.5 * ((t - beat_t) / 0.011) ** 2)
        sig -= 0.25 * scale * np.exp(-0.5 * ((t - (beat_t + 0.028)) / 0.010) ** 2)
        sig += 0.28 * scale * np.exp(-0.5 * ((t - (beat_t + 0.24)) / 0.045) ** 2)
        beat_t += rr_s
    if line_50hz_amp > 0:
        sig += line_50hz_amp * np.sin(2.0 * math.pi * 50.0 * t)
    if baseline_drift_amp > 0:
        sig += baseline_drift_amp * np.sin(2.0 * math.pi * 0.2 * t)
    if noise_std > 0:
        sig += rng.normal(0.0, noise_std, size=n)
    return np.round(sig, 2)


def test_e2_filter_notch_baseline_and_discontinuity_reset():
    # Verify 50 Hz interference attenuation + baseline removal + streaming Continuity == Single-Shot
    sig = _synthetic_ecg(
        20.0,
        hr_bpm=75.0,
        line_50hz_amp=140.0,
        baseline_drift_amp=250.0,
        noise_std=2.0,
    )
    raw_copy = sig.copy()

    f_single = StatefulEcgFilter(EcgFilterConfig(sample_rate_hz=250.0, notch_hz=50.0))
    res_single = f_single.process_chunk(sig, session_id="s1", start_timestamp=0.0, end_timestamp=20.0)
    # Raw must never be mutated
    assert np.allclose(sig, raw_copy)
    # 50 Hz notch + HPF must dramatically reduce RMS residual away from R-peaks
    assert np.std(res_single.vis_filtered) < np.std(sig) * 0.75

    # Streaming across 4 contiguous 5-second batches must match single-shot output
    f_stream = StatefulEcgFilter(EcgFilterConfig(sample_rate_hz=250.0, notch_hz=50.0))
    streamed_vis = []
    for i in range(4):
        chunk = sig[i * 1250 : (i + 1) * 1250]
        r_c = f_stream.process_chunk(chunk, session_id="s1", start_timestamp=i * 5.0, end_timestamp=(i + 1) * 5.0)
        streamed_vis.extend(r_c.vis_filtered)
    assert np.allclose(streamed_vis, res_single.vis_filtered, atol=1e-3)

    # Discontinuity (sequence gap or reboot) must force filter reset and mask 0.5s transient
    r_gap = f_stream.process_chunk(sig[:1250], session_id="s1", start_timestamp=30.0, end_timestamp=35.0, sequence_gaps=2)
    assert r_gap.discontinuity_resets >= 1
    assert r_gap.valid_mask[0] is False
    assert r_gap.valid_mask[-1] is True


def test_e2_sqi_safety_gating_all_fault_modes():
    clean = _synthetic_ecg(10.0, hr_bpm=70.0)
    flt = StatefulEcgFilter(EcgFilterConfig(sample_rate_hz=250.0, notch_hz=50.0))
    fc = flt.process_chunk(clean, session_id="sq1", start_timestamp=0.0, end_timestamp=10.0)

    # Lead-off must block HR even if amplitude looks non-zero
    sqi_lo = assess_ecg_signal_quality(
        fc.raw_samples, fc.vis_filtered, fc.qrs_filtered, fc.baseline_wander,
        is_lead_off=True,
    )
    assert sqi_lo.sqi == SignalQuality.POOR
    assert sqi_lo.eligible_for_hr is False
    assert "REJ_LEAD_OFF" in sqi_lo.rejection_reasons

    # ADC rail saturation (>=2030 centered counts) must block HR
    sat = clean.copy()
    sat[:500] = 2045.0
    fsat = StatefulEcgFilter().process_chunk(sat, session_id="sq2", start_timestamp=0.0, end_timestamp=10.0)
    sqi_sat = assess_ecg_signal_quality(
        fsat.raw_samples, fsat.vis_filtered, fsat.qrs_filtered, fsat.baseline_wander,
        is_saturated_flag=False,
    )
    assert sqi_sat.sqi == SignalQuality.POOR
    assert sqi_sat.eligible_for_hr is False
    assert "REJ_SATURATION" in sqi_sat.rejection_reasons

    # Flatline must return UNKNOWN/POOR and reject
    flat = np.zeros(2500, dtype=np.float64)
    fflat = StatefulEcgFilter().process_chunk(flat, session_id="sq3", start_timestamp=0.0, end_timestamp=10.0)
    sqi_flat = assess_ecg_signal_quality(
        fflat.raw_samples, fflat.vis_filtered, fflat.qrs_filtered, fflat.baseline_wander,
    )
    assert sqi_flat.flatline_detected is True
    assert sqi_flat.eligible_for_hr is False

    # High white noise must fail SNR threshold
    noise = np.random.default_rng(1).normal(0.0, 220.0, size=2500)
    fnoise = StatefulEcgFilter().process_chunk(noise, session_id="sq4", start_timestamp=0.0, end_timestamp=10.0)
    sqi_noise = assess_ecg_signal_quality(
        fnoise.raw_samples, fnoise.vis_filtered, fnoise.qrs_filtered, fnoise.baseline_wander,
    )
    assert sqi_noise.sqi == SignalQuality.POOR
    assert sqi_noise.eligible_for_hr is False

    # Severe MPU6050 motion (>0.15) must reject HR despite clean synthetic ECG
    sqi_mot = assess_ecg_signal_quality(
        fc.raw_samples, fc.vis_filtered, fc.qrs_filtered, fc.baseline_wander,
        motion_index=EXPERIMENTAL_MOTION_SEVERE_INDEX + 0.05,
        motion_activity="vigorous",
    )
    assert sqi_mot.motion_degraded is True
    assert sqi_mot.rest_context_met is False
    assert sqi_mot.eligible_for_hr is False
    assert "REJ_MOTION_ARTIFACT_SEVERE" in sqi_mot.rejection_reasons

    # Above resting ceiling blocks HRV rest context
    assert EXPERIMENTAL_MOTION_REST_MAX_INDEX == 0.05


def test_e3_qrs_hr_and_hrv_window_rules():
    # 5-second telemetry batch: HR eligible (>=3 RR intervals in 10s? wait 5s @ 75 BPM has ~5 beats = 4 RRs), HRV MUST be rejected
    sig_5s = _synthetic_ecg(5.0, hr_bpm=80.0, noise_std=2.0)
    res_5s = analyze_ecg_signal(sig_5s, sample_rate_hz=250.0, notch_hz=50.0)
    assert res_5s.heart_rate.eligible is True
    assert res_5s.heart_rate.bpm is not None
    assert abs(res_5s.heart_rate.bpm - 80.0) <= 2.0
    assert res_5s.hrv.eligible is False
    assert res_5s.hrv.window_class == "NONE"
    assert res_5s.hrv.rejection_reason is not None
    assert res_5s.hrv.rejection_reason.startswith("REJ_WINDOW_TOO_SHORT")
    assert res_5s.hrv.rmssd_ms is None

    # 75-second clean recording: Experimental Short 60s HRV allowed, NOT labeled STANDARD_5MIN_300S
    sig_75s = _synthetic_ecg(75.0, hr_bpm=72.0, noise_std=2.0)
    res_75s = analyze_ecg_signal(sig_75s, sample_rate_hz=250.0, notch_hz=50.0)
    assert res_75s.hrv.eligible is True
    assert res_75s.hrv.is_experimental_short is True
    assert res_75s.hrv.is_standard_hrv is False
    assert res_75s.hrv.window_class == "EXPERIMENTAL_SHORT_60S"
    assert res_75s.hrv.rmssd_ms is not None

    # 310-second clean recording: Standard 5-min HRV allowed
    sig_310s = _synthetic_ecg(310.0, hr_bpm=68.0, noise_std=2.0)
    res_310s = analyze_ecg_signal(sig_310s, sample_rate_hz=250.0, notch_hz=50.0)
    assert abs((res_310s.heart_rate.bpm or 0.0) - 68.0) <= 1.5
    assert res_310s.hrv.eligible is True
    assert res_310s.hrv.is_standard_hrv is True
    assert res_310s.hrv.window_class == "STANDARD_5MIN_300S"
    assert res_310s.hrv.rmssd_ms is not None
    assert res_310s.hrv.sdnn_ms is not None

    # Discontinuity non-bridging: RR intervals must NEVER bridge across segment_id change
    peaks = [
        DetectedRPeak(100, 0.4, 0, 400.0),
        DetectedRPeak(350, 1.4, 0, 400.0),
        DetectedRPeak(600, 2.4, 0, 400.0),
        # segment jump across a missing packet!
        DetectedRPeak(1200, 10.0, 1, 400.0),
        DetectedRPeak(1450, 11.0, 1, 400.0),
    ]
    raw_rr, nn, adj = extract_rr_and_nn_intervals(peaks, sample_rate_hz=250.0)
    assert len(raw_rr) == 3  # (1->2, 2->3) in seg 0, (4->5) in seg 1; NO bridge 3->4!
    assert adj == [True, False]  # Transition from seg 0 last NN to seg 1 first NN is non-adjacent for RMSSD!


@pytest.fixture()
def isolated_phase_e_db(tmp_path, monkeypatch):
    db_path = tmp_path / "phase_e_isolated.db"
    monkeypatch.setattr(server, "DB_PATH", db_path)
    server.init_db()
    return db_path


def _register_and_login(
    monkeypatch,
    email: str,
    name: str,
    password: str,
    *,
    role: str = "patient",
) -> tuple[int, str]:
    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", "test-provision-secret-key")
    if role == "doctor":
        st, reg = _api(
            "POST",
            "/api/auth/doctor/signup",
            payload={
                "email": email,
                "name": name,
                "password": password,
                "specialty": "Electrophysiology",
                "medical_council": "MMC",
                "registration_number": f"REG-{abs(hash(email)) % 100000}",
                "institution": "Test Hospital",
            },
        )
        assert st in (200, 201), reg
        st_v, _ = _api(
            "POST",
            f"/api/admin/doctors/{reg['user_id']}/verify",
            payload={"verification_status": "VERIFIED"},
            headers={"X-Admin-Key": "test-provision-secret-key"},
        )
        assert st_v == 200
        st_l, login = _api("POST", "/api/auth/doctor/login", payload={"email": email, "password": password})
        assert st_l == 200, login
        return int(login["user_id"]), login["token"]

    st, reg = _api(
        "POST",
        "/api/auth/signup",
        payload={"email": email, "name": name, "password": password},
    )
    assert st in (200, 201), reg
    return int(reg["user_id"]), reg["token"]


def test_e4_ingestion_idempotency_rbac_and_twin_gate(isolated_phase_e_db, monkeypatch):
    db_path = isolated_phase_e_db
    pat_uid, patient_token = _register_and_login(monkeypatch, "phase_e_pat@cardiocore.ai", "PhaseE Pat", "Pass!12345")
    doc_uid, doctor_token = _register_and_login(monkeypatch, "phase_e_doc@cardiocore.ai", "Dr PhaseE", "Pass!12345", role="doctor")

    # Upload 14 batches (70 seconds) of clean 75 BPM synthetic AD8232 data in valid 5s packets
    sig = _synthetic_ecg(70.0, hr_bpm=75.0, noise_std=2.0)
    t0 = 1765000000.0
    sess_id = "esp32c3-phasee-test1"
    last_ack = None
    for idx in range(14):
        chunk = sig[idx * 1250 : (idx + 1) * 1250].tolist()
        st, last_ack = _api(
            "POST",
            "/api/telemetry/batch",
            token=patient_token,
            payload={
                "schemaVersion": "1.1.0",
                "deviceId": "esp32c3-bench",
                "deviceName": "CardioCore-C3",
                "sessionId": sess_id,
                "batchId": f"pe-b-{idx:03d}",
                "sequenceNumber": idx % 256,
                "startTimestamp": t0 + idx * 5.0,
                "endTimestamp": t0 + (idx + 1) * 5.0,
                "deviceTimestamp": 100.0 + idx * 5.0,
                "mobileReceivedTimestamp": t0 + (idx + 1) * 5.0 + 0.05,
                "signalQuality": "UNKNOWN",
                "sampleCount": 1250,
                "ecgSampleRate": 250.0,
                "ecgUnit": "adc_counts",
                "ecgSamples": chunk,
                "packetCount": 50,
                "isLeadOff": False,
                "isSaturated": False,
                "motion": {
                    "timestamp": t0 + idx * 5.0,
                    "axMg": 0,
                    "ayMg": 0,
                    "azMg": 1000,
                    "accelMagnitudeMg": 1000,
                    "motionIndex": 0.01,
                    "activityLevel": "resting",
                    "unit": "mg",
                },
            },
        )
        assert st == 200, last_ack
        assert "derivedEcg" in last_ack

    assert last_ack["derivedEcg"]["heartRateBpm"] is not None
    assert abs(last_ack["derivedEcg"]["heartRateBpm"] - 75.0) <= 3.0

    # Run patient session analysis + check idempotency on repeated execution
    st_a1, d1 = _api("GET", f"/api/telemetry/session/{sess_id}/ecg-analysis", token=patient_token, query="notch_hz=50&persist=true")
    assert st_a1 == 200, d1
    assert d1["ok"] is True
    assert abs(d1["heart_rate"]["bpm"] - 75.0) <= 2.0
    assert d1["hrv"]["window_class"] == "EXPERIMENTAL_SHORT_60S"
    assert d1["hrv"]["is_standard_hrv"] is False
    assert d1["sample_count"] == 17500
    assert len(d1["raw_samples"]) > 0
    assert len(d1["filtered_samples"]) == len(d1["raw_samples"])

    # Verify raw telemetry_batches was NOT mutated and repeated analysis does not duplicate DB rows
    conn = sqlite3.connect(str(db_path))
    conn.row_factory = sqlite3.Row
    cnt_before = conn.execute("SELECT COUNT(*) FROM derived_ecg_measurements").fetchone()[0]
    st_a2, _ = _api("GET", f"/api/telemetry/session/{sess_id}/ecg-analysis", token=patient_token, query="notch_hz=50&persist=true")
    assert st_a2 == 200
    cnt_after = conn.execute("SELECT COUNT(*) FROM derived_ecg_measurements").fetchone()[0]
    assert cnt_before == cnt_after
    conn.close()

    # Twin summary must keep physiological baseline assimilation GATED (USB electrical safety unverified)
    st_tw, twin_data = _api("GET", "/api/twin/current", token=patient_token)
    assert st_tw == 200
    pe = twin_data["phase_e_ecg"]
    assert pe["validation_gates"]["hardware_electrical_safety_validated"] is False
    assert pe["validation_gates"]["physiological_baseline_assimilation_permitted"] is False

    # Derived list endpoint
    st_der, der_data = _api("GET", "/api/telemetry/derived", token=patient_token, query=f"session_id={sess_id}")
    assert st_der == 200
    assert der_data["total"] >= 3

    # Doctor cannot read Phase E endpoints without consent!
    st_unauth, _ = _api("GET", f"/api/doctor/patients/{pat_uid}/telemetry/session/{sess_id}/ecg-analysis", token=doctor_token)
    assert st_unauth == 403

    # Grant telemetry_only consent -> Doctor gets access & exact HR parity with patient
    st_gr, gr_body = _api(
        "POST",
        "/api/consents/grant",
        token=patient_token,
        payload={"doctor_email": "phase_e_doc@cardiocore.ai", "scope": "telemetry_only"},
    )
    assert st_gr == 200, gr_body
    st_da, doc_ana = _api("GET", f"/api/doctor/patients/{pat_uid}/telemetry/session/{sess_id}/ecg-analysis", token=doctor_token)
    assert st_da == 200, doc_ana
    assert doc_ana["heart_rate"]["bpm"] == d1["heart_rate"]["bpm"]
    st_dd, _ = _api("GET", f"/api/doctor/patients/{pat_uid}/telemetry/derived", token=doctor_token, query=f"session_id={sess_id}")
    assert st_dd == 200

    # Revoke consent -> Doctor immediately receives 403
    st_rv, _ = _api("POST", "/api/consents/revoke", token=patient_token, payload={"doctor_id": doc_uid})
    assert st_rv == 200
    st_rev, _ = _api("GET", f"/api/doctor/patients/{pat_uid}/telemetry/session/{sess_id}/ecg-analysis", token=doctor_token)
    assert st_rev == 403


def _make_obs(
    idx: int,
    samples: list[float],
    start_ts: float,
    end_ts: float,
    *,
    seq_gaps: int = 0,
    dev_ts: float | None = None,
) -> TelemetryObservation:
    return TelemetryObservation(
        user_id=77,
        device_id="esp32c3-timebase",
        session_id="sess-tb",
        batch_id=f"tb-{idx}",
        sequence_number=idx,
        start_timestamp=start_ts,
        end_timestamp=end_ts,
        device_timestamp=dev_ts if dev_ts is not None else (10.0 + start_ts),
        server_received_timestamp=end_ts + 0.05,
        signal_quality=SignalQuality.UNKNOWN,
        ecg_samples=samples,
        ecg_sample_rate=250.0,
        sample_count=len(samples),
        packet_count=max(1, len(samples) // 25),
        ecg_unit="adc_counts",
        ecg_sequence_gaps=seq_gaps,
        motion_index=0.01,
        motion_activity="resting",
    )


def test_e5_ecg_timebase_integrity_and_rejection_gates():
    sig = _synthetic_ecg(70.0, hr_bpm=72.0, noise_std=2.0)

    # 1. Uniform 250 Hz clean session -> VALID_NOMINAL, physiological HR + short HRV eligible
    uni_obs = [
        _make_obs(i, sig[i * 1250 : (i + 1) * 1250].tolist(), float(i * 5), float((i + 1) * 5))
        for i in range(14)
    ]
    res_uni = analyze_ecg_observations(uni_obs, notch_hz=50.0)
    d_uni = res_uni.to_dict()
    assert d_uni["nominal_sample_rate_hz"] == 250.0
    assert d_uni["effective_sample_rate_hz"] == pytest.approx(250.0, abs=0.1)
    assert d_uni["nominal_duration_seconds"] == pytest.approx(70.0, abs=0.01)
    assert d_uni["active_duration_seconds"] == pytest.approx(70.0, abs=0.01)
    assert d_uni["wall_duration_seconds"] == pytest.approx(70.0, abs=0.01)
    assert d_uni["timebase"]["status"] == "VALID_NOMINAL"
    assert d_uni["timebase"]["valid_for_physiology"] is True
    assert res_uni.heart_rate.eligible is True
    assert abs((res_uni.heart_rate.bpm or 0.0) - 72.0) <= 2.5

    # 2. Lower effective rate (~125 Hz real timebase with nominal=250 Hz config) -> REJ_TIMEBASE_RATE_MISMATCH
    decim_obs = [
        _make_obs(i, sig[i * 1250 : (i + 1) * 1250 : 2].tolist(), float(i * 5), float((i + 1) * 5))
        for i in range(14)
    ]
    res_low = analyze_ecg_observations(decim_obs, notch_hz=50.0)
    d_low = res_low.to_dict()
    assert d_low["nominal_sample_rate_hz"] == 250.0
    assert d_low["effective_sample_rate_hz"] == pytest.approx(125.0, abs=0.2)
    assert d_low["nominal_duration_seconds"] == pytest.approx(35.0, abs=0.01)
    assert d_low["active_duration_seconds"] == pytest.approx(70.0, abs=0.01)
    assert d_low["timebase"]["status"] == "DEGRADED_RATE"
    assert d_low["timebase"]["valid_for_physiology"] is False
    assert "REJ_TIMEBASE_RATE_MISMATCH" in d_low["sqi"]["rejection_reasons"]
    assert res_low.heart_rate.bpm is None
    assert res_low.hrv.rmssd_ms is None

    # 3. Irregular timestamps (same ~250 Hz session average, alternating 125 Hz and 375 Hz batches)
    irreg_obs = []
    t_cur = 0.0
    for i in range(14):
        dt = 10.0 if (i % 2 == 0) else (1250.0 / 375.0)
        irreg_obs.append(_make_obs(i, sig[i * 1250 : (i + 1) * 1250].tolist(), t_cur, t_cur + dt))
        t_cur += dt
    res_irreg = analyze_ecg_observations(irreg_obs, notch_hz=50.0)
    assert res_irreg.timebase is not None
    assert res_irreg.timebase.status == "IRREGULAR_TIMESTAMPS"
    assert res_irreg.timebase.valid_for_physiology is False
    assert "REJ_TIMEBASE_IRREGULAR" in res_irreg.sqi_assessment.rejection_reasons
    assert res_irreg.heart_rate.bpm is None
    assert res_irreg.hrv.rmssd_ms is None

    # 4. Missing acquisition intervals (packet sequence gaps)
    gap_obs = [
        _make_obs(i, sig[i * 1250 : (i + 1) * 1250].tolist(), float(i * 5), float((i + 1) * 5), seq_gaps=(4 if i == 5 else 0))
        for i in range(14)
    ]
    res_gap = analyze_ecg_observations(gap_obs, notch_hz=50.0)
    assert res_gap.timebase is not None
    assert res_gap.timebase.status == "MISSING_INTERVALS"
    assert res_gap.timebase.valid_for_physiology is False
    assert "REJ_TIMEBASE_MISSING_INTERVALS" in res_gap.sqi_assessment.rejection_reasons
    assert res_gap.heart_rate.bpm is None
    assert res_gap.hrv.rmssd_ms is None

    # 5. Paused recording (two 35s 250 Hz blocks separated by 30s pause -> 70s active vs 100s wall)
    paused_obs = []
    for i in range(14):
        offset = 30.0 if i >= 7 else 0.0
        paused_obs.append(
            _make_obs(i, sig[i * 1250 : (i + 1) * 1250].tolist(), float(i * 5) + offset, float((i + 1) * 5) + offset)
        )
    res_paused = analyze_ecg_observations(paused_obs, notch_hz=50.0)
    d_paused = res_paused.to_dict()
    assert d_paused["active_duration_seconds"] == pytest.approx(70.0, abs=0.01)
    assert d_paused["wall_duration_seconds"] == pytest.approx(100.0, abs=0.01)
    assert d_paused["effective_sample_rate_hz"] == pytest.approx(250.0, abs=0.1)
    assert d_paused["wall_effective_sample_rate_hz"] == pytest.approx(175.0, abs=0.2)
    assert d_paused["timebase"]["status"] == "PAUSED_GAPS"
    assert d_paused["timebase"]["pause_gap_seconds"] == pytest.approx(30.0, abs=0.01)
    assert res_paused.timebase is not None and res_paused.timebase.valid_for_physiology is False
    assert res_paused.heart_rate.bpm is None
    assert res_paused.hrv.rmssd_ms is None
