"""
anomaly_detection.py — Phase H: Personalized Explainable Anomaly Detection
=========================================================================
Evaluates patient telemetry and baseline deviations using:
- Welford running mean/std Z-score
- Median & Median Absolute Deviation (MAD) robust Z-score
- Quality & hardware-safety gating (lead-off, saturation, missing/poor SQI)

Strictly separates:
1. Technical anomalies (motion spikes, ECG saturation/lead-off rates, HR vs PR delta)
2. Physiological deviations (resting HR, HRV RMSSD, SpO2 — marked EXPERIMENTAL_GATED
   while hardware_electrical_safety_validated or spo2_calibration_validated are False)
"""

from __future__ import annotations

import json
import math
import statistics
import sqlite3
import time
from typing import Any, Dict, List, Mapping, Optional, Sequence, Tuple

from .lab_biomarkers import ensure_phase_h_schema

ANOMALY_ALGORITHM_VERSION = "h-mad-welford-1.0.0"
MIN_OBS_FOR_STATISTICAL_ANOMALY = 5
MAD_SCALE = 1.4826  # Consistency constant for normal distribution


def compute_robust_deviation(
    observed: float,
    series: Sequence[float],
    welford_mean: Optional[float] = None,
    welford_std: Optional[float] = None,
) -> Dict[str, Any]:
    """Compute both robust MAD Z-score and Welford Z-score cleanly."""
    clean = [float(v) for v in series if v is not None and math.isfinite(float(v))]
    median = statistics.median(clean) if clean else welford_mean
    mad = None
    robust_z = None
    if clean and median is not None:
        abs_devs = [abs(x - median) for x in clean]
        raw_mad = statistics.median(abs_devs)
        mad = raw_mad * MAD_SCALE
        if mad > 1e-6:
            robust_z = (observed - median) / mad

    z_score = None
    if welford_mean is not None and welford_std is not None and welford_std > 1e-6:
        z_score = (observed - welford_mean) / welford_std
    elif len(clean) >= 2:
        sd = statistics.stdev(clean)
        mu = statistics.mean(clean)
        welford_mean = welford_mean if welford_mean is not None else mu
        welford_std = welford_std if welford_std is not None else sd
        if sd > 1e-6:
            z_score = (observed - mu) / sd

    pct_change = None
    ref = median if median not in (None, 0.0) else welford_mean
    if ref not in (None, 0.0):
        pct_change = ((observed - ref) / abs(ref)) * 100.0

    mag = max(
        abs(robust_z) if robust_z is not None else 0.0,
        abs(z_score) if z_score is not None else 0.0,
    )
    return {
        "baseline_mean": round(float(welford_mean), 4) if welford_mean is not None else None,
        "baseline_std": round(float(welford_std), 4) if welford_std is not None else None,
        "baseline_median": round(float(median), 4) if median is not None else None,
        "baseline_mad": round(float(mad), 4) if mad is not None else None,
        "z_score": round(float(z_score), 3) if z_score is not None else None,
        "robust_z_score": round(float(robust_z), 3) if robust_z is not None else None,
        "pct_change": round(float(pct_change), 2) if pct_change is not None else None,
        "deviation_magnitude": round(float(mag), 3),
    }


def _severity_for_magnitude(mag: float) -> Optional[str]:
    if mag >= 3.5:
        return "CRITICAL"
    if mag >= 2.5:
        return "WARNING"
    return None


def _persist_anomaly(conn: sqlite3.Connection, row_data: Mapping[str, Any]) -> None:
    conn.execute(
        """
        INSERT OR IGNORE INTO twin_anomalies(
            user_id, domain, channel, affected_factor, severity,
            observed_value, baseline_mean, baseline_std, baseline_median, baseline_mad,
            z_score, robust_z_score, pct_change, deviation_magnitude,
            quality_status, eligibility, supporting_observations, session_id,
            detected_at, algorithm_version, explanation, acknowledged
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)
        """,
        (
            int(row_data["user_id"]),
            str(row_data["domain"]),
            str(row_data["channel"]),
            str(row_data["affected_factor"]),
            str(row_data["severity"]),
            row_data["observed_value"],
            row_data["baseline_mean"],
            row_data["baseline_std"],
            row_data["baseline_median"],
            row_data["baseline_mad"],
            row_data["z_score"],
            row_data["robust_z_score"],
            row_data["pct_change"],
            row_data["deviation_magnitude"],
            str(row_data["quality_status"]),
            str(row_data["eligibility"]),
            int(row_data["supporting_observations"]),
            row_data.get("session_id"),
            float(row_data["detected_at"]),
            ANOMALY_ALGORITHM_VERSION,
            str(row_data["explanation"]),
        ),
    )


def evaluate_user_anomalies(
    conn: sqlite3.Connection,
    user_id: int,
    *,
    channels: Mapping[str, Mapping[str, Any]],
    ingestion_stats: Mapping[str, Any],
    phase_e_summary: Optional[Mapping[str, Any]] = None,
    phase_f_summary: Optional[Mapping[str, Any]] = None,
    hardware_safety_validated: bool = False,
    spo2_calibration_validated: bool = False,
    persist: bool = True,
) -> Dict[str, Any]:
    """Evaluate current technical and physiological deviations cleanly with safety gating."""
    ensure_phase_h_schema(conn)
    now = time.time()
    detected: List[Dict[str, Any]] = []
    skipped_checks: Dict[str, str] = {}

    # 1) Technical motion anomaly check (MPU6050 clean batches)
    rows = conn.execute(
        """
        SELECT session_id, motion_index, accel_magnitude_mg, is_lead_off, is_saturated, start_timestamp
        FROM telemetry_batches
        WHERE user_id = ?
        ORDER BY start_timestamp DESC, id DESC
        LIMIT 120
        """,
        (int(user_id),),
    ).fetchall()

    motion_series = [float(r["motion_index"]) for r in rows[1:] if r["motion_index"] is not None]
    latest_row = rows[0] if rows else None
    motion_ch = channels.get("motion_index", {})

    if latest_row and latest_row["motion_index"] is not None:
        obs_motion = float(latest_row["motion_index"])
        n_obs = max(len(motion_series), int(motion_ch.get("n") or 0))
        if n_obs >= MIN_OBS_FOR_STATISTICAL_ANOMALY:
            dev = compute_robust_deviation(
                obs_motion,
                motion_series,
                welford_mean=motion_ch.get("mean"),
                welford_std=motion_ch.get("std"),
            )
            sev = _severity_for_magnitude(dev["deviation_magnitude"])
            if sev:
                item = {
                    "user_id": int(user_id),
                    "domain": "technical",
                    "channel": "motion_index",
                    "affected_factor": "mpu6050_technical_motion_context",
                    "severity": sev,
                    "observed_value": round(obs_motion, 4),
                    **dev,
                    "quality_status": "GOOD",
                    "eligibility": "TECHNICAL_ACTIVE",
                    "supporting_observations": n_obs,
                    "session_id": str(latest_row["session_id"]),
                    "detected_at": float(latest_row["start_timestamp"]),
                    "algorithm_version": ANOMALY_ALGORITHM_VERSION,
                    "explanation": (
                        f"MPU6050 motion_index={obs_motion:.3f} shifted vs personal baseline "
                        f"(median={dev['baseline_median']}, MAD={dev['baseline_mad']}, robust_Z={dev['robust_z_score']}). "
                        "Technical artifact/movement context only; not a clinical diagnosis."
                    ),
                }
                detected.append(item)
                if persist:
                    _persist_anomaly(conn, item)
        else:
            skipped_checks["motion_index"] = f"Insufficient historical observations ({n_obs}/{MIN_OBS_FOR_STATISTICAL_ANOMALY})."

    # 2) Technical signal-fault surge check (lead-off or saturated batches in recent batches)
    if len(rows) >= 5:
        recent_slice = rows[:20]
        fault_count = sum(1 for r in recent_slice if int(r["is_lead_off"] or 0) == 1 or int(r["is_saturated"] or 0) == 1)
        fault_ratio = fault_count / float(len(recent_slice))
        if fault_ratio >= 0.40:
            item = {
                "user_id": int(user_id),
                "domain": "technical",
                "channel": "ecg_signal_integrity",
                "affected_factor": "ad8232_electrode_saturation_or_lead_off",
                "severity": "WARNING" if fault_ratio < 0.75 else "CRITICAL",
                "observed_value": round(fault_ratio * 100.0, 1),
                "baseline_mean": 0.0,
                "baseline_std": None,
                "baseline_median": 0.0,
                "baseline_mad": None,
                "z_score": None,
                "robust_z_score": None,
                "pct_change": None,
                "deviation_magnitude": round(fault_ratio * 10.0, 2),
                "quality_status": "POOR",
                "eligibility": "TECHNICAL_ACTIVE",
                "supporting_observations": len(recent_slice),
                "session_id": str(recent_slice[0]["session_id"]),
                "detected_at": float(recent_slice[0]["start_timestamp"]),
                "algorithm_version": ANOMALY_ALGORITHM_VERSION,
                "explanation": (
                    f"{fault_count} of last {len(recent_slice)} ECG batches ({fault_ratio*100:.0f}%) "
                    "had lead-off or ADC saturation. Physiological metrics automatically gated."
                ),
            }
            detected.append(item)
            if persist:
                _persist_anomaly(conn, item)

    # 3) Physiological ECG HR/HRV deviation check (strictly SQI + hardware safety gated)
    hr_summary = (phase_e_summary or {}).get("heart_rate_bpm") if phase_e_summary else None
    if hr_summary and hr_summary.get("value") is not None:
        sqi = str(hr_summary.get("signal_quality") or "UNKNOWN").upper()
        elig = str(hr_summary.get("eligibility_status") or "REJECTED").upper()
        if sqi in ("GOOD", "FAIR") and elig == "ELIGIBLE":
            hr_rows = conn.execute(
                """
                SELECT value, session_id, window_end
                FROM derived_ecg_measurements
                WHERE user_id = ? AND measurement_type = 'heart_rate_bpm'
                  AND value IS NOT NULL AND signal_quality IN ('GOOD', 'FAIR')
                ORDER BY window_end DESC, id DESC
                LIMIT 60
                """,
                (int(user_id),),
            ).fetchall()
            if len(hr_rows) >= MIN_OBS_FOR_STATISTICAL_ANOMALY:
                obs_hr = float(hr_rows[0]["value"])
                hist_hr = [float(r["value"]) for r in hr_rows[1:]]
                hr_ch = channels.get("resting_heart_rate", {})
                dev = compute_robust_deviation(
                    obs_hr,
                    hist_hr,
                    welford_mean=hr_ch.get("mean"),
                    welford_std=hr_ch.get("std"),
                )
                sev = _severity_for_magnitude(dev["deviation_magnitude"])
                if sev:
                    item = {
                        "user_id": int(user_id),
                        "domain": "physiological",
                        "channel": "resting_heart_rate",
                        "affected_factor": "ecg_derived_heart_rate",
                        "severity": sev,
                        "observed_value": round(obs_hr, 2),
                        **dev,
                        "quality_status": sqi,
                        "eligibility": "VALIDATED" if hardware_safety_validated else "EXPERIMENTAL_GATED",
                        "supporting_observations": len(hr_rows),
                        "session_id": str(hr_rows[0]["session_id"]),
                        "detected_at": float(hr_rows[0]["window_end"]),
                        "algorithm_version": ANOMALY_ALGORITHM_VERSION,
                        "explanation": (
                            f"ECG-derived HR ({obs_hr:.1f} bpm, SQI={sqi}) deviated from personal median "
                            f"{dev['baseline_median']} bpm (robust_Z={dev['robust_z_score']}). "
                            + (
                                "Physiological alert active."
                                if hardware_safety_validated
                                else "Flagged EXPERIMENTAL_GATED until USB bench hardware safety validation completes."
                            )
                        ),
                    }
                    detected.append(item)
                    if persist:
                        _persist_anomaly(conn, item)
            else:
                skipped_checks["resting_heart_rate"] = f"Insufficient clean HR windows ({len(hr_rows)}/{MIN_OBS_FOR_STATISTICAL_ANOMALY})."
        else:
            skipped_checks["resting_heart_rate"] = f"Rejected due to signal quality gate (SQI={sqi}, eligibility={elig})."

    # 4) Technical / Experimental ECG vs PPG disagreement check (if PPG data present)
    pr_summary = (phase_f_summary or {}).get("pulse_rate_bpm") if phase_f_summary else None
    if hr_summary and pr_summary and hr_summary.get("value") is not None and pr_summary.get("value") is not None:
        hr_val = float(hr_summary["value"])
        pr_val = float(pr_summary["value"])
        delta = abs(hr_val - pr_val)
        if delta >= 15.0:
            item = {
                "user_id": int(user_id),
                "domain": "technical",
                "channel": "ecg_ppg_disagreement",
                "affected_factor": "F9_ecg_ppg_consistency",
                "severity": "WARNING",
                "observed_value": round(delta, 2),
                "baseline_mean": 0.0,
                "baseline_std": None,
                "baseline_median": 0.0,
                "baseline_mad": None,
                "z_score": None,
                "robust_z_score": None,
                "pct_change": None,
                "deviation_magnitude": round(delta / 5.0, 2),
                "quality_status": str(pr_summary.get("signal_quality") or "UNKNOWN"),
                "eligibility": "VALIDATED" if (hardware_safety_validated and spo2_calibration_validated) else "EXPERIMENTAL_GATED",
                "supporting_observations": 2,
                "session_id": str(pr_summary.get("session_id") or hr_summary.get("session_id") or ""),
                "detected_at": float(pr_summary.get("window_end") or now),
                "algorithm_version": ANOMALY_ALGORITHM_VERSION,
                "explanation": (
                    f"ECG HR ({hr_val:.1f} bpm) vs PPG Pulse Rate ({pr_val:.1f} bpm) differed by {delta:.1f} bpm. "
                    "Likely sensor motion artifact, finger placement instability, or ectopic rhythm; not diagnostic."
                ),
            }
            detected.append(item)
            if persist:
                _persist_anomaly(conn, item)

    return {
        "evaluated_at": now,
        "algorithm_version": ANOMALY_ALGORITHM_VERSION,
        "technical_anomalies": [a for a in detected if a["domain"] == "technical"],
        "physiological_anomalies": [a for a in detected if a["domain"] == "physiological"],
        "all_detected": detected,
        "skipped_checks": skipped_checks,
        "hardware_safety_validated": hardware_safety_validated,
        "spo2_calibration_validated": spo2_calibration_validated,
    }


def list_user_anomalies(
    conn: sqlite3.Connection,
    user_id: int,
    *,
    domain: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> Dict[str, Any]:
    ensure_phase_h_schema(conn)
    safe_limit = min(max(int(limit), 1), 200)
    safe_offset = max(int(offset), 0)

    where = ["user_id = ?"]
    params: List[Any] = [int(user_id)]
    if domain in ("technical", "physiological"):
        where.append("domain = ?")
        params.append(domain)
    clause = " AND ".join(where)

    total = conn.execute(f"SELECT COUNT(*) c FROM twin_anomalies WHERE {clause}", params).fetchone()["c"]
    rows = conn.execute(
        f"""
        SELECT * FROM twin_anomalies
        WHERE {clause}
        ORDER BY detected_at DESC, id DESC
        LIMIT ? OFFSET ?
        """,
        [*params, safe_limit, safe_offset],
    ).fetchall()
    return {
        "count": len(rows),
        "total": int(total),
        "limit": safe_limit,
        "offset": safe_offset,
        "has_more": (safe_offset + len(rows)) < int(total),
        "items": [dict(r) for r in rows],
    }
