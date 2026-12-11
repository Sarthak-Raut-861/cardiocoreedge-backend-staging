"""
ppg_persistence.py — Phase F: Additive SQLite Persistence for PPG & Correlation
=============================================================================
Provides additive, idempotent SQLite storage and shared patient/doctor session
analysis for raw PPG batches, derived Pulse Rate, experimental SpO2 (R-ratio),
and synchronized ECG/PPG correlation.

Strict constraints:
- Never modifies or deletes raw `telemetry_batches` rows.
- Enforces `user_id` scoping on all queries and writes.
- Preserves calibration & hardware electrical safety gates on Digital Twin state.
"""

from __future__ import annotations

import json
import sqlite3
import time
from typing import Any, Dict, List, Optional, Sequence

from .ecg_ppg_correlation import compute_ecg_ppg_correlation
from .ppg_processing import (
    PPG_ALGORITHM_VERSION,
    PPG_FILTER_VERSION,
    PpgAnalysisResult,
    PpgConfig,
    analyze_ppg_signal,
)
from .db_compat import DB_OPERATIONAL_ERRORS


PHASE_F_SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS raw_ppg_batches (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL,
    device_id TEXT NOT NULL,
    session_id TEXT NOT NULL,
    batch_id TEXT NOT NULL,
    sequence_number INTEGER NOT NULL DEFAULT 0,
    start_timestamp REAL NOT NULL,
    end_timestamp REAL NOT NULL,
    sample_rate_hz REAL NOT NULL DEFAULT 50.0,
    ppg_unit TEXT NOT NULL DEFAULT 'adc_counts',
    sensor_model TEXT NOT NULL DEFAULT 'UNSPECIFIED_OPTICAL',
    red_samples_json TEXT NOT NULL,
    ir_samples_json TEXT NOT NULL,
    sample_count INTEGER NOT NULL DEFAULT 0,
    finger_detected INTEGER NOT NULL DEFAULT 0,
    is_saturated INTEGER NOT NULL DEFAULT 0,
    fifo_overflow INTEGER NOT NULL DEFAULT 0,
    motion_index REAL,
    ppg_flags INTEGER NOT NULL DEFAULT 0,
    is_synthetic_or_bench INTEGER NOT NULL DEFAULT 0,
    received_at REAL NOT NULL,
    UNIQUE(user_id, batch_id)
);
CREATE INDEX IF NOT EXISTS idx_raw_ppg_user_session
    ON raw_ppg_batches(user_id, session_id, start_timestamp ASC, id ASC);

CREATE TABLE IF NOT EXISTS derived_ppg_measurements (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL,
    device_id TEXT,
    session_id TEXT NOT NULL,
    window_type TEXT NOT NULL,
    window_start REAL NOT NULL,
    window_end REAL NOT NULL,
    window_duration_s REAL NOT NULL,
    source_batch_ids_json TEXT,
    source_sample_count INTEGER NOT NULL DEFAULT 0,
    measurement_type TEXT NOT NULL,
    value REAL,
    unit TEXT NOT NULL,
    secondary_value REAL,
    signal_quality TEXT NOT NULL,
    confidence REAL NOT NULL DEFAULT 0.0,
    eligibility_status TEXT NOT NULL,
    calibration_status TEXT NOT NULL,
    rejection_reason TEXT,
    algorithm_version TEXT NOT NULL,
    filter_version TEXT,
    processed_at REAL NOT NULL,
    provenance_json TEXT,
    metadata_json TEXT,
    UNIQUE(user_id, session_id, window_type, measurement_type, window_start, window_end, algorithm_version)
);
CREATE INDEX IF NOT EXISTS idx_derived_ppg_user_time
    ON derived_ppg_measurements(user_id, window_end DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_derived_ppg_user_session
    ON derived_ppg_measurements(user_id, session_id, window_type);
"""


def ensure_phase_f_schema(conn: Any) -> None:
    """Create Phase F PPG tables and indexes idempotently on SQLite; PostgreSQL relies on Alembic migrations."""
    if not isinstance(conn, sqlite3.Connection):
        return
    conn.executescript(PHASE_F_SCHEMA_SQL)


def _insert_ppg_measurement_idempotent(
    conn: sqlite3.Connection,
    *,
    user_id: int,
    device_id: Optional[str],
    session_id: str,
    window_type: str,
    window_start: float,
    window_end: float,
    window_duration_s: float,
    source_batch_ids: Sequence[str],
    source_sample_count: int,
    measurement_type: str,
    value: Optional[float],
    unit: str,
    secondary_value: Optional[float],
    signal_quality: str,
    confidence: float,
    eligibility_status: str,
    calibration_status: str,
    rejection_reason: Optional[str],
    provenance: Dict[str, Any],
    metadata: Dict[str, Any],
    now_ts: float,
) -> None:
    conn.execute(
        """
        INSERT OR IGNORE INTO derived_ppg_measurements(
            user_id, device_id, session_id, window_type,
            window_start, window_end, window_duration_s,
            source_batch_ids_json, source_sample_count,
            measurement_type, value, unit, secondary_value,
            signal_quality, confidence, eligibility_status, calibration_status,
            rejection_reason, algorithm_version, filter_version, processed_at,
            provenance_json, metadata_json
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (
            user_id,
            device_id,
            session_id,
            window_type,
            round(float(window_start), 4),
            round(float(window_end), 4),
            round(float(window_duration_s), 3),
            json.dumps(list(source_batch_ids)),
            int(source_sample_count),
            measurement_type,
            float(value) if value is not None else None,
            unit,
            float(secondary_value) if secondary_value is not None else None,
            signal_quality,
            float(confidence),
            eligibility_status,
            calibration_status,
            rejection_reason,
            PPG_ALGORITHM_VERSION,
            PPG_FILTER_VERSION,
            now_ts,
            json.dumps(provenance),
            json.dumps(metadata),
        ),
    )


def ingest_ppg_batch_and_derive(
    conn: sqlite3.Connection,
    *,
    user_id: int,
    device_id: str,
    session_id: str,
    batch_id: str,
    sequence_number: int,
    start_timestamp: float,
    end_timestamp: float,
    sample_rate_hz: float,
    ppg_unit: str,
    sensor_model: str,
    red_samples: Sequence[float],
    ir_samples: Sequence[float],
    finger_detected: Optional[bool],
    is_saturated: bool,
    fifo_overflow: bool,
    motion_index: Optional[float],
    ppg_flags: int = 0,
    is_synthetic_or_bench: bool = False,
) -> Dict[str, Any]:
    """
    Persist a raw PPG batch idempotently and store Phase F derived SQI,
    Pulse Rate, Perfusion Index, and Experimental Ratio-of-Ratios SpO2.
    Returns duplicate status + derived summary for ingestion ACK.
    """
    ensure_phase_f_schema(conn)
    now_ts = time.time()
    n = min(len(red_samples), len(ir_samples))

    cur = conn.execute(
        """
        INSERT OR IGNORE INTO raw_ppg_batches(
            user_id, device_id, session_id, batch_id, sequence_number,
            start_timestamp, end_timestamp, sample_rate_hz, ppg_unit,
            sensor_model, red_samples_json, ir_samples_json, sample_count,
            finger_detected, is_saturated, fifo_overflow, motion_index,
            ppg_flags, is_synthetic_or_bench, received_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (
            user_id,
            device_id,
            session_id,
            batch_id,
            int(sequence_number),
            float(start_timestamp),
            float(end_timestamp),
            float(sample_rate_hz),
            ppg_unit,
            sensor_model,
            json.dumps([float(x) for x in red_samples[:n]]),
            json.dumps([float(x) for x in ir_samples[:n]]),
            n,
            1 if finger_detected else 0,
            1 if is_saturated else 0,
            1 if fifo_overflow else 0,
            float(motion_index) if motion_index is not None else None,
            int(ppg_flags),
            1 if is_synthetic_or_bench else 0,
            now_ts,
        ),
    )
    duplicate = cur.rowcount == 0

    res = analyze_ppg_signal(
        red_samples[:n],
        ir_samples[:n],
        config=PpgConfig(sample_rate_hz=sample_rate_hz),
        start_timestamp_s=start_timestamp,
        sensor_connected=True,
        finger_detected_flag=finger_detected,
        is_saturated_flag=is_saturated,
        fifo_overflow=fifo_overflow,
        motion_index=motion_index,
        ppg_unit=ppg_unit,
    )

    if not duplicate:
        _persist_ppg_analysis(
            conn,
            user_id=user_id,
            device_id=device_id,
            session_id=session_id,
            window_type="batch_ppg",
            window_start=start_timestamp,
            window_end=end_timestamp,
            batch_ids=[batch_id],
            sensor_model=sensor_model,
            res=res,
            is_synthetic_or_bench=is_synthetic_or_bench,
            now_ts=now_ts,
        )

    sq = res.sqi_assessment
    pr = res.pulse_rate
    sp = res.spo2
    return {
        "duplicate": duplicate,
        "derivedPpg": {
            "sqi": sq.sqi.value,
            "sqiScore": sq.score,
            "fingerDetected": sq.finger_detected,
            "pulseRateBpm": pr.bpm,
            "perfusionIndexPct": sq.perfusion_index_pct,
            "ratioOfRatiosR": sp.ratio_of_ratios_r,
            "experimentalSpo2Pct": sp.experimental_spo2_pct,
            "calibratedSpo2Pct": sp.calibrated_spo2_pct,
            "calibrationStatus": sp.calibration_status,
            "rejectionReason": sq.primary_rejection_reason or sp.rejection_reason,
            "algorithmVersion": PPG_ALGORITHM_VERSION,
        },
    }


def _persist_ppg_analysis(
    conn: sqlite3.Connection,
    *,
    user_id: int,
    device_id: Optional[str],
    session_id: str,
    window_type: str,
    window_start: float,
    window_end: float,
    batch_ids: Sequence[str],
    sensor_model: str,
    res: PpgAnalysisResult,
    is_synthetic_or_bench: bool,
    now_ts: float,
) -> None:
    sq = res.sqi_assessment
    pr = res.pulse_rate
    sp = res.spo2
    prov = {
        "source_type": "optical_ppg",
        "sensor_model": sensor_model,
        "session_id": session_id,
        "batch_count": len(batch_ids),
        "sample_rate_hz": res.sample_rate_hz,
        "motion_index": sq.motion_index,
        "rest_context_met": sq.rest_context_met,
        "is_synthetic_or_bench": is_synthetic_or_bench,
        "hardware_electrical_safety_validated": False,
    }

    _insert_ppg_measurement_idempotent(
        conn,
        user_id=user_id,
        device_id=device_id,
        session_id=session_id,
        window_type=window_type,
        window_start=window_start,
        window_end=window_end,
        window_duration_s=sq.duration_seconds,
        source_batch_ids=batch_ids,
        source_sample_count=res.sample_count,
        measurement_type="ppg_sqi",
        value=sq.score,
        unit="score_0_1",
        secondary_value=sq.perfusion_index_pct,
        signal_quality=sq.sqi.value,
        confidence=sq.score,
        eligibility_status="ELIGIBLE" if sq.eligible_for_pulse_rate else "REJECTED",
        calibration_status=sp.calibration_status,
        rejection_reason=sq.primary_rejection_reason,
        provenance=prov,
        metadata=sq.to_dict(),
        now_ts=now_ts,
    )

    _insert_ppg_measurement_idempotent(
        conn,
        user_id=user_id,
        device_id=device_id,
        session_id=session_id,
        window_type=window_type,
        window_start=window_start,
        window_end=window_end,
        window_duration_s=sq.duration_seconds,
        source_batch_ids=batch_ids,
        source_sample_count=res.sample_count,
        measurement_type="pulse_rate",
        value=pr.bpm,
        unit="bpm",
        secondary_value=float(pr.eligible_interval_count),
        signal_quality=sq.sqi.value,
        confidence=pr.confidence,
        eligibility_status="ELIGIBLE" if pr.eligible else "REJECTED",
        calibration_status=sp.calibration_status,
        rejection_reason=pr.rejection_reason,
        provenance=prov,
        metadata=pr.to_dict(),
        now_ts=now_ts,
    )

    _insert_ppg_measurement_idempotent(
        conn,
        user_id=user_id,
        device_id=device_id,
        session_id=session_id,
        window_type=window_type,
        window_start=window_start,
        window_end=window_end,
        window_duration_s=sq.duration_seconds,
        source_batch_ids=batch_ids,
        source_sample_count=res.sample_count,
        measurement_type="spo2_experimental",
        value=sp.experimental_spo2_pct,
        unit="percent",
        secondary_value=sp.ratio_of_ratios_r,
        signal_quality=sq.sqi.value,
        confidence=sq.score if sp.experimental_spo2_pct is not None else 0.0,
        eligibility_status="VALIDATED" if sp.eligible else ("EXPERIMENTAL" if sp.experimental_spo2_pct is not None else "REJECTED"),
        calibration_status=sp.calibration_status,
        rejection_reason=sp.rejection_reason,
        provenance=prov,
        metadata=sp.to_dict(),
        now_ts=now_ts,
    )


def _get_session_ecg_correlation(
    conn: sqlite3.Connection,
    user_id: int,
    session_id: str,
    ppg_start: Optional[float],
    ppg_end: Optional[float],
    ppg_pr: Optional[float],
    ppg_sqi: str,
    motion_index: Optional[float],
) -> Dict[str, Any]:
    row = None
    try:
        row = conn.execute(
            """
            SELECT window_start, window_end, value, signal_quality, eligibility_status
            FROM derived_ecg_measurements
            WHERE user_id = ? AND session_id = ? AND measurement_type = 'heart_rate'
            ORDER BY CASE WHEN window_type = 'session_summary' THEN 0 ELSE 1 END,
                     window_end DESC, id DESC
            LIMIT 1
            """,
            (user_id, session_id),
        ).fetchone()
    except DB_OPERATIONAL_ERRORS:
        row = None

    if row:
        corr = compute_ecg_ppg_correlation(
            session_id=session_id,
            ecg_window_start=float(row["window_start"]),
            ecg_window_end=float(row["window_end"]),
            ecg_hr_bpm=float(row["value"]) if row["value"] is not None else None,
            ecg_sqi=str(row["signal_quality"] or "UNKNOWN"),
            ppg_window_start=ppg_start,
            ppg_window_end=ppg_end,
            ppg_pr_bpm=ppg_pr,
            ppg_sqi=ppg_sqi,
            motion_index=motion_index,
        )
    else:
        corr = compute_ecg_ppg_correlation(
            session_id=session_id,
            ecg_window_start=None,
            ecg_window_end=None,
            ecg_hr_bpm=None,
            ecg_sqi="UNKNOWN",
            ppg_window_start=ppg_start,
            ppg_window_end=ppg_end,
            ppg_pr_bpm=ppg_pr,
            ppg_sqi=ppg_sqi,
            motion_index=motion_index,
        )
    return corr.to_dict()


def analyze_and_persist_ppg_session(
    conn: sqlite3.Connection,
    user_id: int,
    session_id: str,
    *,
    persist: bool = True,
    max_points: int = 4000,
) -> Dict[str, Any]:
    """
    Analyze stored optical PPG session if present, otherwise return explicit
    sensor-disconnected unavailable contract with zero fabricated vitals.
    """
    ensure_phase_f_schema(conn)
    rows = conn.execute(
        """
        SELECT * FROM raw_ppg_batches
        WHERE user_id = ? AND session_id = ?
        ORDER BY start_timestamp ASC, sequence_number ASC, id ASC
        LIMIT 1000
        """,
        (user_id, session_id),
    ).fetchall()

    if not rows:
        disconn = analyze_ppg_signal([], [], sensor_connected=False)
        payload = disconn.to_dict(include_waveforms=True, max_points=max_points)
        payload.update(
            {
                "ok": True,
                "user_id": user_id,
                "session_id": session_id,
                "sensor_connected": False,
                "batch_count": 0,
                "correlation": _get_session_ecg_correlation(
                    conn, user_id, session_id, None, None, None, "UNKNOWN", None
                ),
            }
        )
        return payload

    all_red: List[float] = []
    all_ir: List[float] = []
    batch_ids: List[str] = []
    motion_vals: List[float] = []
    any_sat = False
    any_ovf = False
    finger_flags: List[bool] = []
    fs = float(rows[0]["sample_rate_hz"] or 50.0)
    ppg_unit = str(rows[0]["ppg_unit"] or "adc_counts")
    sensor_model = str(rows[0]["sensor_model"] or "UNSPECIFIED_OPTICAL")
    device_id = str(rows[0]["device_id"])
    w_start = float(rows[0]["start_timestamp"])
    w_end = float(rows[-1]["end_timestamp"])
    any_synth = False

    for r in rows:
        batch_ids.append(str(r["batch_id"]))
        red_chunk = json.loads(r["red_samples_json"])
        ir_chunk = json.loads(r["ir_samples_json"])
        all_red.extend(float(x) for x in red_chunk)
        all_ir.extend(float(x) for x in ir_chunk)
        finger_flags.append(bool(r["finger_detected"]))
        if r["is_saturated"]:
            any_sat = True
        if r["fifo_overflow"]:
            any_ovf = True
        if r["motion_index"] is not None:
            motion_vals.append(float(r["motion_index"]))
        if r["is_synthetic_or_bench"]:
            any_synth = True

    mean_motion = (sum(motion_vals) / len(motion_vals)) if motion_vals else None
    finger_flag = any(finger_flags) if finger_flags else None
    res = analyze_ppg_signal(
        all_red,
        all_ir,
        config=PpgConfig(sample_rate_hz=fs),
        start_timestamp_s=w_start,
        sensor_connected=True,
        finger_detected_flag=finger_flag,
        is_saturated_flag=any_sat,
        fifo_overflow=any_ovf,
        motion_index=mean_motion,
        ppg_unit=ppg_unit,
    )

    if persist:
        _persist_ppg_analysis(
            conn,
            user_id=user_id,
            device_id=device_id,
            session_id=session_id,
            window_type="session_summary",
            window_start=w_start,
            window_end=w_end,
            batch_ids=batch_ids,
            sensor_model=sensor_model,
            res=res,
            is_synthetic_or_bench=any_synth,
            now_ts=time.time(),
        )

    payload = res.to_dict(include_waveforms=True, max_points=max_points)
    payload.update(
        {
            "ok": True,
            "user_id": user_id,
            "device_id": device_id,
            "session_id": session_id,
            "sensor_model": sensor_model,
            "sensor_connected": True,
            "window_start": w_start,
            "window_end": w_end,
            "batch_count": len(batch_ids),
            "correlation": _get_session_ecg_correlation(
                conn,
                user_id,
                session_id,
                w_start,
                w_end,
                res.pulse_rate.bpm,
                res.sqi_assessment.sqi.value,
                mean_motion,
            ),
        }
    )
    return payload


def list_derived_ppg_measurements(
    conn: sqlite3.Connection,
    user_id: int,
    *,
    session_id: Optional[str] = None,
    measurement_type: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> Dict[str, Any]:
    """Bounded paginated retrieval of patient-scoped Phase F PPG measurements."""
    ensure_phase_f_schema(conn)
    safe_limit = min(max(int(limit), 1), 200)
    safe_offset = max(int(offset), 0)

    where = ["user_id = ?"]
    params: List[Any] = [user_id]
    if session_id:
        where.append("session_id = ?")
        params.append(session_id)
    if measurement_type:
        where.append("measurement_type = ?")
        params.append(measurement_type)
    where_sql = " AND ".join(where)

    total = int(
        conn.execute(
            f"SELECT COUNT(*) FROM derived_ppg_measurements WHERE {where_sql}",
            params,
        ).fetchone()[0]
    )
    rows = conn.execute(
        f"""
        SELECT * FROM derived_ppg_measurements
        WHERE {where_sql}
        ORDER BY window_end DESC, id DESC
        LIMIT ? OFFSET ?
        """,
        [*params, safe_limit, safe_offset],
    ).fetchall()

    items: List[Dict[str, Any]] = []
    for r in rows:
        d = dict(r)
        for jcol in ("source_batch_ids_json", "provenance_json", "metadata_json"):
            if d.get(jcol):
                try:
                    d[jcol.replace("_json", "")] = json.loads(d[jcol])
                except Exception:
                    d[jcol.replace("_json", "")] = None
        items.append(d)

    return {
        "total": total,
        "count": len(items),
        "limit": safe_limit,
        "offset": safe_offset,
        "has_more": (safe_offset + len(items)) < total,
        "measurements": items,
    }


def get_latest_derived_ppg_summary(conn: sqlite3.Connection, user_id: int) -> Dict[str, Any]:
    """Return latest Phase F PPG/SpO2 summary with explicit hardware/calibration gating."""
    ensure_phase_f_schema(conn)
    latest: Dict[str, Any] = {
        "algorithm_version": PPG_ALGORITHM_VERSION,
        "filter_version": PPG_FILTER_VERSION,
        "hardware_status": "PPG_SENSOR_DISCONNECTED_BY_DEFAULT",
        "latest_sqi": None,
        "latest_pulse_rate": None,
        "latest_spo2_experimental": None,
        "validation_gates": {
            "ppg_hardware_connected": False,
            "spo2_calibration_validated": False,
            "hardware_electrical_safety_validated": False,
            "physiological_baseline_assimilation_permitted": False,
            "affected_factor_ids": ["F26", "F27", "F28", "F29", "F45"],
            "gate_reason": (
                "Faulty MAX30100 remains physically disconnected and PPG hardware acquisition "
                "is disabled in firmware until a verified 3.3V-compatible MAX30102 breakout "
                "passes electrical & empirical SpO2 calibration validation."
            ),
        },
    }

    batch_cnt = int(
        conn.execute(
            "SELECT COUNT(*) FROM raw_ppg_batches WHERE user_id = ?",
            (user_id,),
        ).fetchone()[0]
    )
    if batch_cnt > 0:
        latest["hardware_status"] = "OPTICAL_BATCHES_PRESENT_UNCALIBRATED"

    for mtype, key in (
        ("ppg_sqi", "latest_sqi"),
        ("pulse_rate", "latest_pulse_rate"),
        ("spo2_experimental", "latest_spo2_experimental"),
    ):
        row = conn.execute(
            """
            SELECT session_id, window_type, window_start, window_end, window_duration_s,
                   value, unit, secondary_value, signal_quality, confidence,
                   eligibility_status, calibration_status, rejection_reason,
                   algorithm_version, processed_at
            FROM derived_ppg_measurements
            WHERE user_id = ? AND measurement_type = ?
            ORDER BY window_end DESC, id DESC
            LIMIT 1
            """,
            (user_id, mtype),
        ).fetchone()
        if row:
            latest[key] = dict(row)

    return latest
