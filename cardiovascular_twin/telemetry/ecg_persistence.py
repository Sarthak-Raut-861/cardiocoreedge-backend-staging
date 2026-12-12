"""
ecg_persistence.py — Phase E4: Derived ECG Measurement Persistence & Coordinator
================================================================================
Provides additive, idempotent SQLite persistence and patient/doctor shared
session analysis for Phase E ECG processing outputs (filtered waveform, R-peaks,
RR/NN intervals, SQI, Heart Rate, and HRV).

Strict constraints:
- Never modifies or deletes raw `telemetry_batches` samples.
- Enforces `user_id` scoping on all queries and writes.
- Deduplicates historical affected recordings via `apply_deduplicated_projection_to_batch_dict`
  before signal analysis.
- Preserves explicit eligibility, rejection reasons, and algorithm provenance.
"""

from __future__ import annotations

import json
import sqlite3
import time
from typing import Any, Dict, List, Optional, Sequence

from .dedup_remediation import apply_deduplicated_projection_to_batch_dict
from .ecg_filtering import FILTER_VERSION
from .ecg_qrs import (
    EcgAnalysisResult,
    QRS_ALGORITHM_VERSION,
    analyze_ecg_observations,
)
from .ecg_sqi import SQI_ALGORITHM_VERSION
from .models import SignalQuality, TelemetryObservation


PHASE_E_SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS derived_ecg_measurements (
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
    rejection_reason TEXT,
    algorithm_version TEXT NOT NULL,
    filter_version TEXT,
    sqi_version TEXT,
    processed_at REAL NOT NULL,
    provenance_json TEXT,
    metadata_json TEXT,
    UNIQUE(user_id, session_id, window_type, measurement_type, window_start, window_end, algorithm_version)
);
CREATE INDEX IF NOT EXISTS idx_derived_ecg_user_time
    ON derived_ecg_measurements(user_id, window_end DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_derived_ecg_user_session
    ON derived_ecg_measurements(user_id, session_id, window_type);

CREATE TABLE IF NOT EXISTS derived_ecg_peaks (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL,
    session_id TEXT NOT NULL,
    batch_id TEXT NOT NULL,
    window_start REAL NOT NULL,
    window_end REAL NOT NULL,
    peak_sample_indices_json TEXT NOT NULL,
    peak_timestamps_json TEXT NOT NULL,
    rr_intervals_ms_json TEXT NOT NULL,
    nn_intervals_ms_json TEXT NOT NULL,
    signal_quality TEXT NOT NULL,
    eligibility_status TEXT NOT NULL,
    rejection_reason TEXT,
    algorithm_version TEXT NOT NULL,
    processed_at REAL NOT NULL,
    UNIQUE(user_id, batch_id, algorithm_version)
);
CREATE INDEX IF NOT EXISTS idx_derived_peaks_user_session
    ON derived_ecg_peaks(user_id, session_id, window_start ASC);
"""


def ensure_phase_e_schema(conn: Any) -> None:
    """Create Phase E tables and indexes idempotently on SQLite; PostgreSQL relies on Alembic migrations."""
    if not isinstance(conn, sqlite3.Connection):
        return
    conn.executescript(PHASE_E_SCHEMA_SQL)


def _parse_json_list(val: Any) -> List[Any]:
    if isinstance(val, list):
        return val
    if isinstance(val, str) and val.strip():
        try:
            parsed = json.loads(val)
            return parsed if isinstance(parsed, list) else []
        except Exception:
            return []
    return []


def _row_to_observation(row_dict: Dict[str, Any]) -> TelemetryObservation:
    parsed_row = dict(row_dict)
    if isinstance(parsed_row.get("ecg_samples"), str):
        parsed_row["ecg_samples"] = _parse_json_list(parsed_row.get("ecg_samples"))
    if isinstance(parsed_row.get("ecg_sequence_numbers"), str):
        parsed_row["ecg_sequence_numbers"] = _parse_json_list(parsed_row.get("ecg_sequence_numbers"))
    if isinstance(parsed_row.get("ecg_sequence_numbers_json"), str) and not parsed_row.get("ecg_sequence_numbers"):
        parsed_row["ecg_sequence_numbers"] = _parse_json_list(parsed_row.get("ecg_sequence_numbers_json"))

    dedup = apply_deduplicated_projection_to_batch_dict(parsed_row)
    ecg_raw = dedup.get("ecg_samples")
    ecg_list: List[float] = []
    if isinstance(ecg_raw, list):
        ecg_list = [float(x) for x in ecg_raw]
    elif isinstance(ecg_raw, str) and ecg_raw:
        try:
            ecg_list = [float(x) for x in json.loads(ecg_raw)]
        except Exception:
            ecg_list = []

    avail_dict: Dict[str, bool] = {}
    raw_avail = dedup.get("sensor_availability_json")
    if isinstance(raw_avail, str) and raw_avail:
        try:
            avail_dict = {str(k): bool(v) for k, v in json.loads(raw_avail).items()}
        except Exception:
            avail_dict = {}

    return TelemetryObservation(
        batch_id=str(dedup["batch_id"]),
        user_id=int(dedup["user_id"]),
        device_id=str(dedup["device_id"]),
        session_id=str(dedup["session_id"]),
        sequence_number=int(dedup["sequence_number"]),
        start_timestamp=float(dedup["start_timestamp"]),
        end_timestamp=float(dedup["end_timestamp"]),
        device_timestamp=float(dedup["device_timestamp"]) if dedup.get("device_timestamp") is not None else None,
        mobile_received_timestamp=float(dedup["mobile_received_timestamp"]) if dedup.get("mobile_received_timestamp") is not None else None,
        server_received_timestamp=float(dedup["server_received_timestamp"]),
        signal_quality=SignalQuality.from_str(dedup.get("signal_quality")),
        heart_rate=float(dedup["heart_rate"]) if dedup.get("heart_rate") is not None else None,
        hrv=float(dedup["hrv"]) if dedup.get("hrv") is not None else None,
        spo2=float(dedup["spo2"]) if dedup.get("spo2") is not None else None,
        temperature=None,
        battery=float(dedup["battery"]) if dedup.get("battery") is not None else None,
        motion_activity=dedup.get("motion_activity"),
        motion_index=float(dedup["motion_index"]) if dedup.get("motion_index") is not None else None,
        motion_ax_mg=int(dedup["motion_ax_mg"]) if dedup.get("motion_ax_mg") is not None else None,
        motion_ay_mg=int(dedup["motion_ay_mg"]) if dedup.get("motion_ay_mg") is not None else None,
        motion_az_mg=int(dedup["motion_az_mg"]) if dedup.get("motion_az_mg") is not None else None,
        accel_magnitude_mg=int(dedup["accel_magnitude_mg"]) if dedup.get("accel_magnitude_mg") is not None else None,
        sample_count=int(dedup.get("deduplicated_sample_count") or dedup.get("sample_count") or len(ecg_list)),
        packet_count=int(dedup.get("packet_count") or 0),
        is_urgent=bool(dedup.get("is_urgent")),
        ecg_samples=ecg_list,
        ecg_sample_rate=float(dedup.get("ecg_sample_rate") or 250.0),
        ecg_unit=str(dedup.get("ecg_unit") or "adc_counts"),
        is_lead_off=bool(dedup.get("is_lead_off")),
        is_saturated=bool(dedup.get("is_saturated")),
        sensor_availability=avail_dict,
        schema_version=str(dedup.get("schema_version") or "1.1.0"),
        device_uptime_s=int(dedup["device_uptime_s"]) if dedup.get("device_uptime_s") is not None else None,
        device_reboot_detected=bool(dedup.get("device_reboot_detected")),
        ecg_sequence_gaps=int(dedup.get("recomputed_sequence_gaps") if dedup.get("duplicate_packet_count") else (dedup.get("ecg_sequence_gaps") or 0)),
    )


def _insert_measurement_idempotent(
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
    rejection_reason: Optional[str],
    provenance: Dict[str, Any],
    metadata: Dict[str, Any],
    now_ts: float,
) -> None:
    conn.execute(
        """
        INSERT OR IGNORE INTO derived_ecg_measurements(
            user_id, device_id, session_id, window_type,
            window_start, window_end, window_duration_s,
            source_batch_ids_json, source_sample_count,
            measurement_type, value, unit, secondary_value,
            signal_quality, confidence, eligibility_status, rejection_reason,
            algorithm_version, filter_version, sqi_version, processed_at,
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
            rejection_reason,
            QRS_ALGORITHM_VERSION,
            FILTER_VERSION,
            SQI_ALGORITHM_VERSION,
            now_ts,
            json.dumps(provenance),
            json.dumps(metadata),
        ),
    )


def persist_batch_ecg_derivation(
    conn: sqlite3.Connection,
    obs: TelemetryObservation,
    res: EcgAnalysisResult,
) -> None:
    """
    Persist derived 5s batch SQI, provisional/derived HR (gated), and localized R-peaks.
    Never fabricates HRV on a 5-second batch.
    """
    ensure_phase_e_schema(conn)
    now_ts = time.time()
    sq = res.sqi_assessment
    hr = res.heart_rate
    prov = {
        "source_type": "raw_ad8232_telemetry_batch",
        "batch_id": obs.batch_id,
        "session_id": obs.session_id,
        "sample_rate_hz": res.sample_rate_hz,
        "ecg_unit": obs.ecg_unit,
        "motion_index": sq.motion_index,
        "rest_context_met": sq.rest_context_met,
        "human_hardware_safety_validated": False,
    }

    _insert_measurement_idempotent(
        conn,
        user_id=obs.user_id,
        device_id=obs.device_id,
        session_id=obs.session_id,
        window_type="batch_5s",
        window_start=obs.start_timestamp,
        window_end=obs.end_timestamp,
        window_duration_s=sq.duration_seconds,
        source_batch_ids=[obs.batch_id],
        source_sample_count=res.sample_count,
        measurement_type="ecg_sqi",
        value=sq.score,
        unit="score_0_1",
        secondary_value=sq.snr_db,
        signal_quality=sq.sqi.value,
        confidence=sq.score,
        eligibility_status="ELIGIBLE" if sq.eligible_for_hr else "REJECTED",
        rejection_reason=sq.primary_rejection_reason,
        provenance=prov,
        metadata=sq.to_dict(),
        now_ts=now_ts,
    )

    _insert_measurement_idempotent(
        conn,
        user_id=obs.user_id,
        device_id=obs.device_id,
        session_id=obs.session_id,
        window_type="batch_5s",
        window_start=obs.start_timestamp,
        window_end=obs.end_timestamp,
        window_duration_s=sq.duration_seconds,
        source_batch_ids=[obs.batch_id],
        source_sample_count=res.sample_count,
        measurement_type="heart_rate",
        value=hr.bpm,
        unit="bpm",
        secondary_value=float(hr.eligible_interval_count),
        signal_quality=sq.sqi.value,
        confidence=hr.confidence,
        eligibility_status="ELIGIBLE" if hr.eligible else "REJECTED",
        rejection_reason=hr.rejection_reason,
        provenance=prov,
        metadata=hr.to_dict(),
        now_ts=now_ts,
    )

    conn.execute(
        """
        INSERT OR IGNORE INTO derived_ecg_peaks(
            user_id, session_id, batch_id, window_start, window_end,
            peak_sample_indices_json, peak_timestamps_json,
            rr_intervals_ms_json, nn_intervals_ms_json,
            signal_quality, eligibility_status, rejection_reason,
            algorithm_version, processed_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (
            obs.user_id,
            obs.session_id,
            obs.batch_id,
            round(float(obs.start_timestamp), 4),
            round(float(obs.end_timestamp), 4),
            json.dumps([p.sample_index for p in res.r_peaks]),
            json.dumps([p.timestamp_s for p in res.r_peaks]),
            json.dumps([round(x, 2) for x in res.rr_intervals_ms]),
            json.dumps([round(x, 2) for x in res.nn_intervals_ms]),
            sq.sqi.value,
            "ELIGIBLE" if hr.eligible else "REJECTED",
            hr.rejection_reason,
            QRS_ALGORITHM_VERSION,
            now_ts,
        ),
    )


def analyze_and_persist_session(
    conn: sqlite3.Connection,
    user_id: int,
    session_id: str,
    *,
    notch_hz: Optional[float] = 50.0,
    persist: bool = True,
    max_waveform_points: int = 12000,
    start: Optional[float] = None,
    end: Optional[float] = None,
) -> Optional[Dict[str, Any]]:
    """
    Reconstruct contiguous deduplicated session ECG telemetry, run Phase E
    filtering/SQI/QRS/HR/HRV analysis, persist derived session outputs idempotently,
    and return full visualization + provenance payload.
    """
    ensure_phase_e_schema(conn)
    where = ["user_id = ?", "session_id = ?"]
    params: List[Any] = [user_id, session_id]
    if start is not None:
        where.append("end_timestamp >= ?")
        params.append(float(start))
    if end is not None:
        where.append("start_timestamp <= ?")
        params.append(float(end))

    rows = conn.execute(
        f"""
        SELECT * FROM telemetry_batches
        WHERE {' AND '.join(where)}
        ORDER BY start_timestamp ASC, sequence_number ASC, id ASC
        LIMIT 1000
        """,
        params,
    ).fetchall()
    if not rows:
        return None

    obs_list = [_row_to_observation(dict(r)) for r in rows]
    res = analyze_ecg_observations(obs_list, notch_hz=notch_hz)

    # Per-batch SQI timeline aligned with telemetry batches
    sqi_timeline: List[Dict[str, Any]] = []
    for obs in obs_list:
        b_res = analyze_ecg_observations([obs], notch_hz=notch_hz)
        sqi_timeline.append(
            {
                "batch_id": obs.batch_id,
                "start_timestamp": obs.start_timestamp,
                "end_timestamp": obs.end_timestamp,
                "sqi": b_res.sqi_assessment.sqi.value,
                "score": b_res.sqi_assessment.score,
                "snr_db": b_res.sqi_assessment.snr_db,
                "is_lead_off": obs.is_lead_off,
                "is_saturated": obs.is_saturated,
                "motion_index": obs.motion_index,
                "bpm": b_res.heart_rate.bpm,
                "rejection_reason": b_res.sqi_assessment.primary_rejection_reason,
            }
        )

    batch_ids = [o.batch_id for o in obs_list]
    w_start = float(obs_list[0].start_timestamp)
    w_end = float(obs_list[-1].end_timestamp)
    device_id = obs_list[0].device_id

    if persist and start is None and end is None:
        now_ts = time.time()
        sq = res.sqi_assessment
        hr = res.heart_rate
        hrv = res.hrv
        prov = {
            "source_type": "raw_ad8232_telemetry_session",
            "session_id": session_id,
            "batch_count": len(batch_ids),
            "sample_rate_hz": res.sample_rate_hz,
            "nominal_sample_rate_hz": res.timebase.nominal_sample_rate_hz if res.timebase else res.sample_rate_hz,
            "effective_sample_rate_hz": res.timebase.effective_sample_rate_hz if res.timebase else res.sample_rate_hz,
            "active_duration_seconds": res.timebase.active_duration_seconds if res.timebase else round(res.duration_seconds, 3),
            "wall_duration_seconds": res.timebase.wall_duration_seconds if res.timebase else round(res.duration_seconds, 3),
            "device_timestamp_span_seconds": res.timebase.device_timestamp_span_seconds if res.timebase else None,
            "timebase_status": res.timebase.status if res.timebase else "VALID_NOMINAL",
            "ecg_unit": obs_list[0].ecg_unit,
            "rest_context_met": sq.rest_context_met,
            "motion_index_mean": sq.motion_index,
            "human_hardware_safety_validated": False,
        }

        _insert_measurement_idempotent(
            conn,
            user_id=user_id,
            device_id=device_id,
            session_id=session_id,
            window_type="session_summary",
            window_start=w_start,
            window_end=w_end,
            window_duration_s=res.duration_seconds,
            source_batch_ids=batch_ids,
            source_sample_count=res.sample_count,
            measurement_type="ecg_sqi",
            value=sq.score,
            unit="score_0_1",
            secondary_value=sq.snr_db,
            signal_quality=sq.sqi.value,
            confidence=sq.score,
            eligibility_status="ELIGIBLE" if sq.eligible_for_hr else "REJECTED",
            rejection_reason=sq.primary_rejection_reason,
            provenance=prov,
            metadata=sq.to_dict(),
            now_ts=now_ts,
        )

        _insert_measurement_idempotent(
            conn,
            user_id=user_id,
            device_id=device_id,
            session_id=session_id,
            window_type="session_summary",
            window_start=w_start,
            window_end=w_end,
            window_duration_s=res.duration_seconds,
            source_batch_ids=batch_ids,
            source_sample_count=res.sample_count,
            measurement_type="heart_rate",
            value=hr.bpm,
            unit="bpm",
            secondary_value=float(hr.eligible_interval_count),
            signal_quality=sq.sqi.value,
            confidence=hr.confidence,
            eligibility_status="ELIGIBLE" if hr.eligible else "REJECTED",
            rejection_reason=hr.rejection_reason,
            provenance=prov,
            metadata=hr.to_dict(),
            now_ts=now_ts,
        )

        hrv_win_type = "hrv_standard_300s" if hrv.is_standard_hrv else ("hrv_short_60s" if res.duration_seconds >= 60.0 else "session_summary")
        hrv_elig = (
            "ELIGIBLE"
            if (hrv.eligible and hrv.is_standard_hrv)
            else ("EXPERIMENTAL" if (hrv.eligible and hrv.is_experimental_short) else ("INSUFFICIENT_DATA" if res.duration_seconds < 60.0 else "REJECTED"))
        )
        _insert_measurement_idempotent(
            conn,
            user_id=user_id,
            device_id=device_id,
            session_id=session_id,
            window_type=hrv_win_type,
            window_start=w_start,
            window_end=w_end,
            window_duration_s=res.duration_seconds,
            source_batch_ids=batch_ids,
            source_sample_count=res.sample_count,
            measurement_type="hrv_rmssd",
            value=hrv.rmssd_ms,
            unit="ms",
            secondary_value=hrv.sdnn_ms,
            signal_quality=sq.sqi.value,
            confidence=sq.score if hrv.eligible else 0.0,
            eligibility_status=hrv_elig,
            rejection_reason=hrv.rejection_reason,
            provenance=prov,
            metadata=hrv.to_dict(),
            now_ts=now_ts,
        )

    payload = res.to_dict(include_waveforms=True, max_waveform_points=max_waveform_points)
    payload.update(
        {
            "ok": True,
            "user_id": user_id,
            "device_id": device_id,
            "session_id": session_id,
            "window_start": w_start,
            "window_end": w_end,
            "batch_count": len(batch_ids),
            "sqi_timeline": sqi_timeline,
        }
    )
    return payload


def list_derived_measurements(
    conn: sqlite3.Connection,
    user_id: int,
    *,
    session_id: Optional[str] = None,
    measurement_type: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> Dict[str, Any]:
    """Bounded paginated retrieval of patient-scoped derived ECG measurements."""
    ensure_phase_e_schema(conn)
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
            f"SELECT COUNT(*) FROM derived_ecg_measurements WHERE {where_sql}",
            params,
        ).fetchone()[0]
    )
    rows = conn.execute(
        f"""
        SELECT * FROM derived_ecg_measurements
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


def get_latest_derived_ecg_summary(
    conn: sqlite3.Connection,
    user_id: int,
    *,
    reference_dataset_validated: bool = False,
    reference_dataset_label: str = "Pending E6 validation",
) -> Dict[str, Any]:
    """Return latest Phase E derived SQI, HR, and HRV summary with explicit gating."""
    ensure_phase_e_schema(conn)
    latest: Dict[str, Any] = {
        "algorithm_version": QRS_ALGORITHM_VERSION,
        "filter_version": FILTER_VERSION,
        "sqi_version": SQI_ALGORITHM_VERSION,
        "latest_sqi": None,
        "latest_heart_rate": None,
        "latest_hrv": None,
        "validation_gates": {
            "reference_dataset_validated": bool(reference_dataset_validated),
            "reference_dataset": reference_dataset_label,
            "hardware_electrical_safety_validated": False,
            "physiological_baseline_assimilation_permitted": False,
            "gate_reason": (
                "Derived ECG processing operational; AD8232 hardware electrical safety "
                "and human-connected clinical validation remain unverified (USB safety gate active), "
                "so physiological baseline assimilation stays gated."
            ),
        },
    }

    for mtype, key in (("ecg_sqi", "latest_sqi"), ("heart_rate", "latest_heart_rate"), ("hrv_rmssd", "latest_hrv")):
        row = conn.execute(
            """
            SELECT session_id, window_type, window_start, window_end, window_duration_s,
                   value, unit, secondary_value, signal_quality, confidence,
                   eligibility_status, rejection_reason, algorithm_version, processed_at
            FROM derived_ecg_measurements
            WHERE user_id = ? AND measurement_type = ?
            ORDER BY window_end DESC, id DESC
            LIMIT 1
            """,
            (user_id, mtype),
        ).fetchone()
        if row:
            latest[key] = dict(row)

    return latest
