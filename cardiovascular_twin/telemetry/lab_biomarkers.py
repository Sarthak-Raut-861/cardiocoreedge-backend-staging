"""
lab_biomarkers.py — Phase H: Laboratory Biomarkers, Medications & Unified Patient Data
======================================================================================
Provides additive, idempotent SQLite persistence and strict provenance aggregation for:
- Structured longitudinal laboratory biomarkers (TC, LDL, HDL, TG, Glucose, HbA1c,
  hs-CRP, D-Dimer, Creatinine, eGFR, clinical SBP/DBP cuff readings).
- Structured patient medication records.
- Unified patient data aggregation separating RAW_HARDWARE_TELEMETRY,
  DERIVED_SIGNAL_PROCESSING, PATIENT_REPORTED, LABORATORY_REPORTED, and
  EXPERIMENTAL_GATED sources without ever fabricating missing measurements.
"""

from __future__ import annotations

import json
import math
import sqlite3
import time
from typing import Any, Dict, List, Mapping, Optional, Tuple


LAB_MODULE_VERSION = "h-1.0.0"

PHASE_H_SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS patient_lab_results (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL,
    biomarker_key TEXT NOT NULL,
    value REAL NOT NULL,
    unit TEXT NOT NULL,
    measured_at REAL NOT NULL,
    reference_low REAL,
    reference_high REAL,
    reference_text TEXT,
    abnormal_flag TEXT NOT NULL DEFAULT 'UNSPECIFIED',
    source_name TEXT NOT NULL DEFAULT 'patient_entry',
    validation_status TEXT NOT NULL DEFAULT 'PATIENT_REPORTED_LAB',
    notes TEXT,
    created_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_lab_results_user_key_time
    ON patient_lab_results(user_id, biomarker_key, measured_at DESC, id DESC);

CREATE TABLE IF NOT EXISTS patient_medications (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL,
    medication_name TEXT NOT NULL,
    medication_class TEXT NOT NULL DEFAULT 'other',
    dose TEXT,
    frequency TEXT,
    is_active INTEGER NOT NULL DEFAULT 1,
    started_at REAL,
    stopped_at REAL,
    source_name TEXT NOT NULL DEFAULT 'patient_entry',
    notes TEXT,
    created_at REAL NOT NULL,
    updated_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_meds_user_active
    ON patient_medications(user_id, is_active, created_at DESC);

CREATE TABLE IF NOT EXISTS twin_anomalies (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL,
    domain TEXT NOT NULL,
    channel TEXT NOT NULL,
    affected_factor TEXT NOT NULL,
    severity TEXT NOT NULL,
    observed_value REAL,
    baseline_mean REAL,
    baseline_std REAL,
    baseline_median REAL,
    baseline_mad REAL,
    z_score REAL,
    robust_z_score REAL,
    pct_change REAL,
    deviation_magnitude REAL,
    quality_status TEXT NOT NULL,
    eligibility TEXT NOT NULL,
    supporting_observations INTEGER NOT NULL DEFAULT 0,
    session_id TEXT,
    detected_at REAL NOT NULL,
    algorithm_version TEXT NOT NULL,
    explanation TEXT NOT NULL,
    acknowledged INTEGER NOT NULL DEFAULT 0,
    UNIQUE(user_id, domain, channel, session_id, detected_at)
);
CREATE INDEX IF NOT EXISTS idx_twin_anomalies_user_time
    ON twin_anomalies(user_id, detected_at DESC, id DESC);
"""


def ensure_phase_h_schema(conn: Any) -> None:
    """Idempotently create Phase H additive tables on SQLite; PostgreSQL relies on Alembic migrations."""
    if not isinstance(conn, sqlite3.Connection):
        return
    conn.executescript(PHASE_H_SCHEMA_SQL)


LAB_BIOMARKER_SPECS: Dict[str, Dict[str, Any]] = {
    "total_cholesterol": {
        "label": "Total Cholesterol (TC)",
        "category": "lipid_profile",
        "unit": "mg/dL",
        "min": 50.0,
        "max": 600.0,
        "default_ref_low": 125.0,
        "default_ref_high": 200.0,
        "default_ref_text": "Desirable < 200 mg/dL",
        "stale_after_days": 180.0,
        "factor_relation": "biomarker_target:TC",
    },
    "ldl_cholesterol": {
        "label": "LDL Cholesterol",
        "category": "lipid_profile",
        "unit": "mg/dL",
        "min": 20.0,
        "max": 500.0,
        "default_ref_low": 0.0,
        "default_ref_high": 100.0,
        "default_ref_text": "Optimal < 100 mg/dL",
        "stale_after_days": 180.0,
        "factor_relation": "biomarker_target:LDL",
    },
    "hdl_cholesterol": {
        "label": "HDL Cholesterol",
        "category": "lipid_profile",
        "unit": "mg/dL",
        "min": 10.0,
        "max": 150.0,
        "default_ref_low": 40.0,
        "default_ref_high": 100.0,
        "default_ref_text": "Protective >= 40 mg/dL (M) / >= 50 mg/dL (F)",
        "stale_after_days": 180.0,
        "factor_relation": "biomarker_target:HDL",
    },
    "triglycerides": {
        "label": "Triglycerides (TG)",
        "category": "lipid_profile",
        "unit": "mg/dL",
        "min": 20.0,
        "max": 2000.0,
        "default_ref_low": 0.0,
        "default_ref_high": 150.0,
        "default_ref_text": "Normal < 150 mg/dL",
        "stale_after_days": 180.0,
        "factor_relation": "biomarker_target:TG",
    },
    "fasting_glucose": {
        "label": "Fasting Blood Glucose",
        "category": "glucose_metabolism",
        "unit": "mg/dL",
        "min": 30.0,
        "max": 700.0,
        "default_ref_low": 70.0,
        "default_ref_high": 99.0,
        "default_ref_text": "Normal 70-99 mg/dL",
        "stale_after_days": 180.0,
        "factor_relation": "uci_feature:FastingBS",
    },
    "hba1c": {
        "label": "Glycated Hemoglobin (HbA1c)",
        "category": "glucose_metabolism",
        "unit": "%",
        "min": 3.0,
        "max": 20.0,
        "default_ref_low": 4.0,
        "default_ref_high": 5.6,
        "default_ref_text": "Normal 4.0-5.6 %",
        "stale_after_days": 180.0,
        "factor_relation": "metabolic_context:HbA1c",
    },
    "hs_crp": {
        "label": "High-Sensitivity C-Reactive Protein (hs-CRP)",
        "category": "inflammation",
        "unit": "mg/L",
        "min": 0.05,
        "max": 100.0,
        "default_ref_low": 0.0,
        "default_ref_high": 3.0,
        "default_ref_text": "Low/Moderate < 3.0 mg/L",
        "stale_after_days": 90.0,
        "factor_relation": "biomarker_target:CRP",
    },
    "d_dimer": {
        "label": "D-Dimer",
        "category": "coagulation",
        "unit": "mg/L",
        "min": 0.01,
        "max": 20.0,
        "default_ref_low": 0.0,
        "default_ref_high": 0.5,
        "default_ref_text": "Reference < 0.5 mg/L FEU",
        "stale_after_days": 30.0,
        "factor_relation": "biomarker_target:DD",
    },
    "creatinine": {
        "label": "Serum Creatinine",
        "category": "kidney_function",
        "unit": "mg/dL",
        "min": 0.2,
        "max": 15.0,
        "default_ref_low": 0.6,
        "default_ref_high": 1.3,
        "default_ref_text": "Reference 0.6-1.3 mg/dL",
        "stale_after_days": 180.0,
        "factor_relation": "renal_context:creatinine",
    },
    "egfr": {
        "label": "Estimated Glomerular Filtration Rate (eGFR)",
        "category": "kidney_function",
        "unit": "mL/min/1.73m2",
        "min": 5.0,
        "max": 160.0,
        "default_ref_low": 60.0,
        "default_ref_high": 140.0,
        "default_ref_text": "Normal >= 60 mL/min/1.73m2",
        "stale_after_days": 180.0,
        "factor_relation": "renal_context:egfr",
    },
    "systolic_bp": {
        "label": "Clinical / Cuff Systolic Blood Pressure",
        "category": "hemodynamics_cuff",
        "unit": "mmHg",
        "min": 60.0,
        "max": 260.0,
        "default_ref_low": 90.0,
        "default_ref_high": 120.0,
        "default_ref_text": "Normal < 120 mmHg (cuff-measured)",
        "stale_after_days": 30.0,
        "factor_relation": "F16",
    },
    "diastolic_bp": {
        "label": "Clinical / Cuff Diastolic Blood Pressure",
        "category": "hemodynamics_cuff",
        "unit": "mmHg",
        "min": 35.0,
        "max": 160.0,
        "default_ref_low": 60.0,
        "default_ref_high": 80.0,
        "default_ref_text": "Normal < 80 mmHg (cuff-measured)",
        "stale_after_days": 30.0,
        "factor_relation": "F17",
    },
}

VALID_LAB_VALIDATION_STATUSES = {
    "PATIENT_REPORTED_LAB",
    "CLINICIAN_VERIFIED_LAB",
}

VALID_MED_CLASSES = {
    "statin",
    "antihypertensive",
    "beta_blocker",
    "antiplatelet",
    "anticoagulant",
    "antidiabetic",
    "lipid_lowering",
    "thyroid",
    "other",
}


def _compute_abnormal_flag(
    value: float,
    ref_low: Optional[float],
    ref_high: Optional[float],
) -> str:
    if ref_low is not None and value < ref_low:
        return "LOW"
    if ref_high is not None and value > ref_high:
        return "HIGH"
    if ref_low is not None or ref_high is not None:
        return "NORMAL"
    return "UNSPECIFIED"


def record_lab_result(
    conn: sqlite3.Connection,
    user_id: int,
    *,
    biomarker_key: str,
    value: float,
    measured_at: Optional[float] = None,
    unit: Optional[str] = None,
    reference_low: Optional[float] = None,
    reference_high: Optional[float] = None,
    reference_text: Optional[str] = None,
    source_name: str = "patient_entry",
    validation_status: str = "PATIENT_REPORTED_LAB",
    notes: Optional[str] = None,
) -> Dict[str, Any]:
    """Validate and persist a structured laboratory or cuff measurement."""
    ensure_phase_h_schema(conn)
    key = str(biomarker_key or "").strip().lower()
    if key not in LAB_BIOMARKER_SPECS:
        raise ValueError(f"Unsupported biomarker_key '{biomarker_key}'.")

    spec = LAB_BIOMARKER_SPECS[key]
    try:
        num_val = float(value)
    except (TypeError, ValueError) as exc:
        raise ValueError("Biomarker value must be numeric.") from exc

    if not math.isfinite(num_val):
        raise ValueError("Biomarker value must be finite.")
    if num_val < spec["min"] or num_val > spec["max"]:
        raise ValueError(
            f"{spec['label']} value {num_val} outside valid clinical bounds "
            f"[{spec['min']}, {spec['max']}] {spec['unit']}."
        )

    expected_unit = str(spec["unit"])
    chosen_unit = str(unit or expected_unit).strip()
    if chosen_unit.lower() != expected_unit.lower():
        raise ValueError(f"Expected unit '{expected_unit}' for {key}, got '{chosen_unit}'.")

    now = time.time()
    meas_ts = float(measured_at) if measured_at is not None else now
    if not math.isfinite(meas_ts) or meas_ts <= 0:
        raise ValueError("measured_at must be a positive Unix timestamp.")
    if meas_ts > now + 300.0:
        raise ValueError("measured_at cannot be in the future.")

    val_status = str(validation_status or "PATIENT_REPORTED_LAB").strip().upper()
    if val_status not in VALID_LAB_VALIDATION_STATUSES:
        raise ValueError(f"Invalid validation_status '{validation_status}'.")

    ref_lo = float(reference_low) if reference_low is not None else None
    ref_hi = float(reference_high) if reference_high is not None else None
    if ref_lo is not None and ref_hi is not None and ref_lo > ref_hi:
        raise ValueError("reference_low cannot exceed reference_high.")

    eff_ref_lo = ref_lo if ref_lo is not None else spec.get("default_ref_low")
    eff_ref_hi = ref_hi if ref_hi is not None else spec.get("default_ref_high")
    eff_ref_text = (reference_text or "").strip() or spec.get("default_ref_text")

    abnormal = _compute_abnormal_flag(num_val, eff_ref_lo, eff_ref_hi)
    src = (source_name or "patient_entry").strip()[:120]
    clean_notes = (notes or "").strip()[:500] or None

    cur = conn.execute(
        """
        INSERT INTO patient_lab_results(
            user_id, biomarker_key, value, unit, measured_at,
            reference_low, reference_high, reference_text, abnormal_flag,
            source_name, validation_status, notes, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (
            int(user_id),
            key,
            round(num_val, 4),
            expected_unit,
            meas_ts,
            ref_lo,
            ref_hi,
            eff_ref_text,
            abnormal,
            src,
            val_status,
            clean_notes,
            now,
        ),
    )
    row = conn.execute("SELECT * FROM patient_lab_results WHERE id = ?", (cur.lastrowid,)).fetchone()
    return _format_lab_row(row, now_ts=now)


def _format_lab_row(row: sqlite3.Row, *, now_ts: Optional[float] = None) -> Dict[str, Any]:
    now = now_ts if now_ts is not None else time.time()
    key = str(row["biomarker_key"])
    spec = LAB_BIOMARKER_SPECS.get(key, {})
    measured_at = float(row["measured_at"])
    age_days = max(0.0, (now - measured_at) / 86400.0)
    stale_days = float(spec.get("stale_after_days", 180.0))
    return {
        "id": int(row["id"]),
        "user_id": int(row["user_id"]),
        "biomarker_key": key,
        "label": spec.get("label", key),
        "category": spec.get("category", "laboratory"),
        "value": float(row["value"]),
        "unit": str(row["unit"]),
        "measured_at": measured_at,
        "age_days": round(age_days, 2),
        "freshness_status": "STALE" if age_days > stale_days else "FRESH",
        "reference_low": float(row["reference_low"]) if row["reference_low"] is not None else spec.get("default_ref_low"),
        "reference_high": float(row["reference_high"]) if row["reference_high"] is not None else spec.get("default_ref_high"),
        "reference_text": row["reference_text"] or spec.get("default_ref_text"),
        "abnormal_flag": str(row["abnormal_flag"]),
        "source_name": str(row["source_name"]),
        "source_category": "LABORATORY_REPORTED",
        "validation_status": str(row["validation_status"]),
        "notes": row["notes"],
        "created_at": float(row["created_at"]),
    }


def list_lab_results(
    conn: sqlite3.Connection,
    user_id: int,
    *,
    biomarker_key: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> Dict[str, Any]:
    ensure_phase_h_schema(conn)
    safe_limit = min(max(int(limit), 1), 200)
    safe_offset = max(int(offset), 0)

    where = ["user_id = ?"]
    params: List[Any] = [int(user_id)]
    if biomarker_key:
        where.append("biomarker_key = ?")
        params.append(biomarker_key.strip().lower())
    clause = " AND ".join(where)

    total = conn.execute(f"SELECT COUNT(*) c FROM patient_lab_results WHERE {clause}", params).fetchone()["c"]
    rows = conn.execute(
        f"""
        SELECT * FROM patient_lab_results
        WHERE {clause}
        ORDER BY measured_at DESC, id DESC
        LIMIT ? OFFSET ?
        """,
        [*params, safe_limit, safe_offset],
    ).fetchall()
    now = time.time()
    items = [_format_lab_row(r, now_ts=now) for r in rows]
    return {
        "count": len(items),
        "total": int(total),
        "limit": safe_limit,
        "offset": safe_offset,
        "has_more": (safe_offset + len(items)) < int(total),
        "items": items,
    }


def get_latest_lab_panel(conn: sqlite3.Connection, user_id: int) -> Dict[str, Any]:
    """Return latest reading, previous delta/trend, and freshness for every supported biomarker."""
    ensure_phase_h_schema(conn)
    now = time.time()
    rows = conn.execute(
        """
        SELECT * FROM patient_lab_results
        WHERE user_id = ?
        ORDER BY measured_at DESC, id DESC
        """,
        (int(user_id),),
    ).fetchall()

    grouped: Dict[str, List[sqlite3.Row]] = {}
    for r in rows:
        grouped.setdefault(str(r["biomarker_key"]), []).append(r)

    panel: Dict[str, Dict[str, Any]] = {}
    entered_count = 0
    fresh_count = 0
    for key, spec in LAB_BIOMARKER_SPECS.items():
        history = grouped.get(key, [])
        if not history:
            panel[key] = {
                "biomarker_key": key,
                "label": spec["label"],
                "category": spec["category"],
                "value": None,
                "unit": spec["unit"],
                "measured_at": None,
                "freshness_status": "UNAVAILABLE",
                "abnormal_flag": "UNAVAILABLE",
                "validation_status": None,
                "source_category": "UNAVAILABLE",
                "trend": None,
                "delta": None,
                "history_count": 0,
                "reference_text": spec["default_ref_text"],
                "missing_reason": "No laboratory or clinical cuff measurement recorded yet.",
            }
            continue

        latest = _format_lab_row(history[0], now_ts=now)
        entered_count += 1
        if latest["freshness_status"] == "FRESH":
            fresh_count += 1

        trend = None
        delta = None
        if len(history) >= 2:
            prev_val = float(history[1]["value"])
            delta = round(latest["value"] - prev_val, 3)
            if abs(delta) < 1e-6:
                trend = "STABLE"
            elif delta > 0:
                trend = "INCREASING"
            else:
                trend = "DECREASING"

        panel[key] = {
            **latest,
            "trend": trend,
            "delta": delta,
            "history_count": len(history),
            "missing_reason": None,
        }

    return {
        "supported_biomarkers": list(LAB_BIOMARKER_SPECS.keys()),
        "entered_count": entered_count,
        "fresh_count": fresh_count,
        "total_supported": len(LAB_BIOMARKER_SPECS),
        "panel": panel,
    }


def record_medication(
    conn: sqlite3.Connection,
    user_id: int,
    *,
    medication_name: str,
    medication_class: str = "other",
    dose: Optional[str] = None,
    frequency: Optional[str] = None,
    is_active: bool = True,
    started_at: Optional[float] = None,
    source_name: str = "patient_entry",
    notes: Optional[str] = None,
) -> Dict[str, Any]:
    ensure_phase_h_schema(conn)
    clean_name = (medication_name or "").strip()
    if len(clean_name) < 2 or len(clean_name) > 120:
        raise ValueError("medication_name must be 2 to 120 characters.")
    cls = str(medication_class or "other").strip().lower()
    if cls not in VALID_MED_CLASSES:
        cls = "other"
    now = time.time()
    cur = conn.execute(
        """
        INSERT INTO patient_medications(
            user_id, medication_name, medication_class, dose, frequency,
            is_active, started_at, stopped_at, source_name, notes, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (
            int(user_id),
            clean_name,
            cls,
            (dose or "").strip()[:80] or None,
            (frequency or "").strip()[:80] or None,
            1 if is_active else 0,
            float(started_at) if started_at is not None else now,
            None if is_active else now,
            (source_name or "patient_entry").strip()[:80],
            (notes or "").strip()[:300] or None,
            now,
            now,
        ),
    )
    row = conn.execute("SELECT * FROM patient_medications WHERE id = ?", (cur.lastrowid,)).fetchone()
    return _format_medication_row(row)


def _format_medication_row(row: sqlite3.Row) -> Dict[str, Any]:
    return {
        "id": int(row["id"]),
        "user_id": int(row["user_id"]),
        "medication_name": str(row["medication_name"]),
        "medication_class": str(row["medication_class"]),
        "dose": row["dose"],
        "frequency": row["frequency"],
        "is_active": bool(row["is_active"]),
        "started_at": row["started_at"],
        "stopped_at": row["stopped_at"],
        "source_name": str(row["source_name"]),
        "source_category": "PATIENT_REPORTED",
        "notes": row["notes"],
        "created_at": float(row["created_at"]),
        "updated_at": float(row["updated_at"]),
    }


def list_medications(conn: sqlite3.Connection, user_id: int, *, active_only: bool = False) -> Dict[str, Any]:
    ensure_phase_h_schema(conn)
    sql = "SELECT * FROM patient_medications WHERE user_id = ?"
    params: List[Any] = [int(user_id)]
    if active_only:
        sql += " AND is_active = 1"
    sql += " ORDER BY is_active DESC, created_at DESC, id DESC LIMIT 100"
    rows = conn.execute(sql, params).fetchall()
    items = [_format_medication_row(r) for r in rows]
    return {
        "count": len(items),
        "active_count": sum(1 for item in items if item["is_active"]),
        "items": items,
    }


def build_unified_patient_data(
    conn: sqlite3.Connection,
    user_id: int,
    *,
    profile_data: Optional[Mapping[str, Any]],
    profile_updated_at: Optional[float],
    ingestion_stats: Mapping[str, Any],
    channels: Mapping[str, Mapping[str, Any]],
    phase_e_summary: Optional[Mapping[str, Any]],
    phase_f_summary: Optional[Mapping[str, Any]],
) -> Dict[str, Any]:
    """Assemble explicit source-separated patient dataset across all modalities."""
    labs = get_latest_lab_panel(conn, user_id)
    meds = list_medications(conn, user_id, active_only=False)

    demographics: Dict[str, Any] = {}
    medical_history: Dict[str, Any] = {}
    lifestyle: Dict[str, Any] = {}
    if profile_data:
        demographics = {
            "age": profile_data.get("age"),
            "sex": profile_data.get("sex"),
            "height_cm": profile_data.get("height_cm"),
            "weight_kg": profile_data.get("weight_kg"),
            "waist_cm": profile_data.get("waist_cm"),
            "hip_cm": profile_data.get("hip_cm"),
            "ethnicity": profile_data.get("ethnicity"),
        }
        medical_history = {
            "diabetic": profile_data.get("diabetic"),
            "high_chol": profile_data.get("high_chol"),
            "hypertension": profile_data.get("hypertension"),
            "clot": profile_data.get("clot"),
            "thyroid": profile_data.get("thyroid"),
            "family_history": profile_data.get("family_history"),
        }
        lifestyle = {
            "smoke_status": profile_data.get("smoke_status"),
            "cigarettes_per_day": profile_data.get("cigarettes_per_day"),
            "years_smoked": profile_data.get("years_smoked"),
            "sat_fat_freq": profile_data.get("sat_fat_freq"),
            "sugar_freq": profile_data.get("sugar_freq"),
            "veg_freq": profile_data.get("veg_freq"),
            "alcohol_freq": profile_data.get("alcohol_freq"),
            "omega3_freq": profile_data.get("omega3_freq"),
        }

    return {
        "schema_version": LAB_MODULE_VERSION,
        "user_id": int(user_id),
        "domains": {
            "demographics": {
                "source_category": "PATIENT_REPORTED" if profile_data else "UNAVAILABLE",
                "updated_at": profile_updated_at,
                "data": demographics,
            },
            "medical_and_family_history": {
                "source_category": "PATIENT_REPORTED" if profile_data else "UNAVAILABLE",
                "updated_at": profile_updated_at,
                "data": medical_history,
            },
            "lifestyle": {
                "source_category": "PATIENT_REPORTED" if profile_data else "UNAVAILABLE",
                "updated_at": profile_updated_at,
                "data": lifestyle,
            },
            "medications": {
                "source_category": "PATIENT_REPORTED" if meds["count"] > 0 else "UNAVAILABLE",
                **meds,
            },
            "ecg_telemetry_and_derived": {
                "source_category": "RAW_HARDWARE_TELEMETRY" if int(ingestion_stats.get("total_samples") or 0) > 0 else "UNAVAILABLE",
                "hardware_electrical_safety_validated": False,
                "total_batches": int(ingestion_stats.get("total_batches") or 0),
                "total_samples": int(ingestion_stats.get("total_samples") or 0),
                "latest_telemetry_ts": ingestion_stats.get("latest_telemetry_ts"),
                "phase_e_summary": dict(phase_e_summary) if phase_e_summary else None,
            },
            "ppg_telemetry_and_derived": {
                "source_category": "DERIVED_SIGNAL_PROCESSING" if phase_f_summary else "UNAVAILABLE",
                "ppg_firmware_enabled": False,
                "spo2_calibration_validated": False,
                "phase_f_summary": dict(phase_f_summary) if phase_f_summary else None,
            },
            "motion_telemetry": {
                "source_category": "RAW_HARDWARE_TELEMETRY" if (channels.get("motion_index", {}).get("n") or 0) > 0 else "UNAVAILABLE",
                "motion_index": channels.get("motion_index"),
                "accel_magnitude_mg": channels.get("accel_magnitude_mg"),
            },
            "laboratory_biomarkers": {
                "source_category": "LABORATORY_REPORTED" if labs["entered_count"] > 0 else "UNAVAILABLE",
                **labs,
            },
        },
        "source_separation_guarantee": (
            "Raw hardware telemetry (AD8232/MPU6050), Phase E/F derived signal metrics, "
            "patient-reported demographics/medications, and entered clinical laboratory results "
            "are strictly isolated and never cross-fabricated."
        ),
    }
