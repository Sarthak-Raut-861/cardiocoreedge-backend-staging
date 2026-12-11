"""
test_phase_f_ppg.py — Phase F PPG, SpO2 R-Ratio, Correlation & Persistence Tests
==============================================================================
Uses isolated tmp_path SQLite databases exclusively; never mutates app.db.
"""

from __future__ import annotations

import asyncio
import json
import math
import sqlite3
import sys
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
from telemetry.ecg_ppg_correlation import compute_ecg_ppg_correlation  # noqa: E402
from telemetry.models import SignalQuality  # noqa: E402
from telemetry.ppg_processing import PPG_18BIT_MAX, PpgConfig, analyze_ppg_signal  # noqa: E402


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


def _synthetic_ppg(
    duration_s: float = 12.0,
    *,
    fs: float = 50.0,
    bpm: float = 70.0,
    dc_red: float = 80000.0,
    dc_ir: float = 100000.0,
    pi_ir: float = 0.020,
    target_r: float = 0.56,
    noise_std: float = 25.0,
    seed: int = 11,
) -> tuple[list[float], list[float]]:
    """
    Generate realistic 50 Hz systolic-plus-dicrotic dual-wavelength Red+IR PPG waveforms
    with exact modulation ratio R = (AC_red / DC_red) / (AC_ir / DC_ir).
    """
    rng = np.random.default_rng(seed)
    n = int(round(duration_s * fs))
    t = np.arange(n, dtype=np.float64) / fs
    f_hz = bpm / 60.0
    # Dual harmonic pulse wave (fundamental + dicrotic shoulder)
    pulse = np.sin(2.0 * math.pi * f_hz * t) + 0.35 * np.sin(4.0 * math.pi * f_hz * t - 0.6)
    pulse = pulse / float(np.std(pulse))  # unit RMS

    ac_ir_rms = pi_ir * dc_ir
    ac_red_rms = target_r * pi_ir * dc_red

    ir = dc_ir + ac_ir_rms * pulse + rng.normal(0.0, noise_std, size=n)
    red = dc_red + ac_red_rms * pulse + rng.normal(0.0, noise_std, size=n)
    return np.round(red, 2).tolist(), np.round(ir, 2).tolist()


def test_ppg_pulse_rate_perfusion_and_ratio_of_ratios():
    red, ir = _synthetic_ppg(duration_s=15.0, bpm=72.0, target_r=0.56)
    res = analyze_ppg_signal(red, ir, config=PpgConfig(sample_rate_hz=50.0), motion_index=0.01)

    assert res.sqi_assessment.finger_detected is True
    assert res.sqi_assessment.sqi in (SignalQuality.GOOD, SignalQuality.FAIR)
    assert res.pulse_rate.eligible is True
    assert res.pulse_rate.bpm is not None
    assert abs(res.pulse_rate.bpm - 72.0) <= 2.5
    assert res.sqi_assessment.perfusion_index_pct is not None
    assert res.sqi_assessment.perfusion_index_pct > 1.0

    # R should closely match target 0.56 -> experimental SpO2 ~ 96.0%, while clinical calibrated remains None!
    assert res.spo2.ratio_of_ratios_r is not None
    assert abs(res.spo2.ratio_of_ratios_r - 0.56) <= 0.08
    assert res.spo2.experimental_spo2_pct is not None
    assert 92.0 <= res.spo2.experimental_spo2_pct <= 99.0
    assert res.spo2.calibrated_spo2_pct is None
    assert res.spo2.eligible is False
    assert res.spo2.calibration_status == "UNCALIBRATED_EXPERIMENTAL"


def test_ppg_quality_gating_rejects_fault_conditions():
    red, ir = _synthetic_ppg(duration_s=12.0, bpm=75.0)

    # 1. Sensor disconnected
    d0 = analyze_ppg_signal([], [], sensor_connected=False)
    assert d0.pulse_rate.bpm is None
    assert d0.spo2.experimental_spo2_pct is None
    assert d0.sqi_assessment.primary_rejection_reason == "REJ_SENSOR_DISCONNECTED"

    # 2. Absent finger (low IR DC < 15000)
    r_nf, i_nf = _synthetic_ppg(duration_s=12.0, dc_red=400.0, dc_ir=500.0, noise_std=2.0)
    d_nf = analyze_ppg_signal(r_nf, i_nf)
    assert d_nf.sqi_assessment.finger_detected is False
    assert d_nf.pulse_rate.bpm is None
    assert "REJ_NO_FINGER" in d_nf.sqi_assessment.rejection_reasons

    # 3. Rail saturation
    i_sat = list(ir)
    i_sat[:80] = [PPG_18BIT_MAX] * 80
    d_sat = analyze_ppg_signal(red, i_sat)
    assert d_sat.pulse_rate.bpm is None
    assert "REJ_SATURATION" in d_sat.sqi_assessment.rejection_reasons

    # 4. Low perfusion
    r_lp, i_lp = _synthetic_ppg(duration_s=12.0, pi_ir=0.0002, noise_std=2.0)
    d_lp = analyze_ppg_signal(r_lp, i_lp)
    assert d_lp.pulse_rate.bpm is None
    assert "REJ_LOW_PERFUSION" in d_lp.sqi_assessment.rejection_reasons

    # 5. Severe motion artifact
    d_mot = analyze_ppg_signal(red, ir, motion_index=0.28)
    assert d_mot.pulse_rate.bpm is None
    assert "REJ_MOTION_ARTIFACT_SEVERE" in d_mot.sqi_assessment.rejection_reasons

    # 6. Excessive missing sentinel samples (>5%)
    r_mis = list(red)
    for k in range(0, len(r_mis), 5):
        r_mis[k] = -1.0
    d_mis = analyze_ppg_signal(r_mis, ir)
    assert d_mis.pulse_rate.bpm is None
    assert "REJ_MISSING_SAMPLES" in d_mis.sqi_assessment.rejection_reasons


def test_ecg_ppg_correlation_and_no_bp_claim():
    ok = compute_ecg_ppg_correlation(
        session_id="s1",
        ecg_window_start=100.0,
        ecg_window_end=160.0,
        ecg_hr_bpm=74.0,
        ecg_sqi="GOOD",
        ppg_window_start=105.0,
        ppg_window_end=160.0,
        ppg_pr_bpm=75.2,
        ppg_sqi="GOOD",
        motion_index=0.01,
    )
    assert ok.agreement_status == "AGREED"
    assert ok.hr_pr_delta_bpm == pytest.approx(1.2)
    assert ok.blood_pressure_pat_status == "BLOCKED_UNVALIDATED"

    disc = compute_ecg_ppg_correlation(
        session_id="s2",
        ecg_window_start=100.0,
        ecg_window_end=160.0,
        ecg_hr_bpm=72.0,
        ecg_sqi="GOOD",
        ppg_window_start=100.0,
        ppg_window_end=160.0,
        ppg_pr_bpm=92.0,
        ppg_sqi="POOR",
        motion_index=0.22,
    )
    assert disc.agreement_status == "DISCORDANT"
    assert disc.motion_degraded is True
    assert disc.blood_pressure_pat_status == "BLOCKED_UNVALIDATED"


@pytest.fixture()
def isolated_phase_f_db(tmp_path, monkeypatch):
    db_path = tmp_path / "phase_f_isolated.db"
    monkeypatch.setattr(server, "DB_PATH", db_path)
    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", "test-provision-secret-key")
    server.init_db()
    return db_path


def test_ppg_endpoints_persistence_rbac_and_twin_gate(isolated_phase_f_db):
    _, pat = _api(
        "POST",
        "/api/auth/signup",
        payload={"email": "pat_f@cardiocore.ai", "name": "PhaseF Pat", "password": "Password123!"},
    )
    _, doc = _api(
        "POST",
        "/api/auth/doctor/signup",
        payload={
            "email": "doc_f@cardiocore.ai",
            "name": "Dr PhaseF",
            "password": "DoctorPassword123!",
            "specialty": "Cardiology",
            "medical_council": "MMC",
            "registration_number": "REG-F-101",
            "institution": "General Hospital",
        },
    )
    _api(
        "POST",
        f"/api/admin/doctors/{doc['user_id']}/verify",
        payload={"verification_status": "VERIFIED"},
        headers={"X-Admin-Key": "test-provision-secret-key"},
    )
    _, doc_login = _api(
        "POST",
        "/api/auth/doctor/login",
        payload={"email": "doc_f@cardiocore.ai", "password": "DoctorPassword123!"},
    )
    doc_tok = doc_login["token"]

    # Initially sensor disconnected -> honest unavailable response without fabricated values
    st0, empty_ppg = _api("GET", "/api/telemetry/ppg/session/no-ppg-yet/analysis", token=pat["token"])
    assert st0 == 200
    assert empty_ppg["sensor_connected"] is False
    assert empty_ppg["pulse_rate"]["bpm"] is None
    assert empty_ppg["spo2"]["calibrated_spo2_pct"] is None

    # Upload 2 optical PPG batches (12s total) + check idempotent duplicate protection
    red, ir = _synthetic_ppg(duration_s=12.0, bpm=74.0, target_r=0.58)
    t0 = 1765100000.0
    sess = "esp32c3-ppg-test"
    for b_idx in range(2):
        s_i = b_idx * 300
        st_up, ack = _api(
            "POST",
            "/api/telemetry/ppg/batch",
            token=pat["token"],
            payload={
                "schemaVersion": "1.1.0",
                "batchId": f"ppg-b-{b_idx}",
                "deviceId": "esp32c3-bench",
                "sessionId": sess,
                "sequenceNumber": b_idx,
                "startTimestamp": t0 + b_idx * 6.0,
                "endTimestamp": t0 + (b_idx + 1) * 6.0,
                "sampleRateHz": 50.0,
                "ppgUnit": "adc_counts",
                "sensorModel": "MAX30102_SIMULATED",
                "redSamples": red[s_i : s_i + 300],
                "irSamples": ir[s_i : s_i + 300],
                "fingerDetected": True,
                "motionIndex": 0.01,
                "isSyntheticOrBench": True,
            },
        )
        assert st_up == 200, ack
        assert ack["duplicate"] is False
        assert abs(ack["derivedPpg"]["pulseRateBpm"] - 74.0) <= 3.0
        assert ack["derivedPpg"]["calibratedSpo2Pct"] is None

    # Resending identical batchId triggers idempotent duplicate flag without duplicating DB rows
    st_dup, dup_ack = _api(
        "POST",
        "/api/telemetry/ppg/batch",
        token=pat["token"],
        payload={
            "batchId": "ppg-b-0",
            "deviceId": "esp32c3-bench",
            "sessionId": sess,
            "startTimestamp": t0,
            "endTimestamp": t0 + 6.0,
            "redSamples": red[:300],
            "irSamples": ir[:300],
        },
    )
    assert st_dup == 200 and dup_ack["duplicate"] is True

    # Session analysis & Twin gating
    st_pa, pat_ppg = _api("GET", f"/api/telemetry/ppg/session/{sess}/analysis", token=pat["token"])
    assert st_pa == 200
    assert pat_ppg["sensor_connected"] is True
    assert abs(pat_ppg["pulse_rate"]["bpm"] - 74.0) <= 2.5
    assert pat_ppg["spo2"]["calibrated_spo2_pct"] is None

    st_tw, tw = _api("GET", "/api/twin/current", token=pat["token"])
    assert st_tw == 200
    pf = tw["phase_f_ppg"]
    assert pf["validation_gates"]["spo2_calibration_validated"] is False
    assert pf["validation_gates"]["physiological_baseline_assimilation_permitted"] is False

    # Doctor denied without consent -> granted -> identical parity -> revoked -> denied
    assert _api("GET", f"/api/doctor/patients/{pat['user_id']}/telemetry/ppg/session/{sess}/analysis", token=doc_tok)[0] == 403
    _api("POST", "/api/consents/grant", token=pat["token"], payload={"doctor_email": "doc_f@cardiocore.ai", "scope": "telemetry_only"})
    st_da, doc_ppg = _api("GET", f"/api/doctor/patients/{pat['user_id']}/telemetry/ppg/session/{sess}/analysis", token=doc_tok)
    assert st_da == 200
    assert doc_ppg["pulse_rate"]["bpm"] == pat_ppg["pulse_rate"]["bpm"]
    assert _api("GET", f"/api/doctor/patients/{pat['user_id']}/telemetry/ppg/derived", token=doc_tok)[0] == 200
    assert _api("GET", f"/api/doctor/patients/{pat['user_id']}/telemetry/ecg-ppg-correlation/{sess}", token=doc_tok)[0] == 200

    _api("POST", "/api/consents/revoke", token=pat["token"], payload={"doctor_id": doc["user_id"]})
    assert _api("GET", f"/api/doctor/patients/{pat['user_id']}/telemetry/ppg/session/{sess}/analysis", token=doc_tok)[0] == 403
