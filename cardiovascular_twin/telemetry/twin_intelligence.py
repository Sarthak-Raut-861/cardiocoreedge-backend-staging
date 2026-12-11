"""
twin_intelligence.py — Phase H: Risk Model Readiness & Explainable Digital Twin Intelligence
===========================================================================================
Integrates:
- Laboratory Biomarker Panel + LipidCalculator (when core labs are present)
- Physiological & Technical Telemetry status (Phase E ECG, Phase F PPG, MPU6050)
- Explainable Factor Attribution via FactorEngine + RiskExplainer
- Multi-model Readiness & Validation Audit (UCI XGBoost, Ch.6 Heuristic Biomarkers,
  Phase E ECG, Phase F PPG, Composite Factor Engine)
- Personalized Anomaly Summary (Technical vs Physiological)
- Non-diagnostic actionable next-step guidance

Strict safeguards:
- Never imputes or fabricates missing clinical stress-test or lab values.
- Clearly marks research-prototype models vs clinical laboratory inputs.
- Never issues clinical diagnoses or medication prescriptions.
"""

from __future__ import annotations

import json
import time
from pathlib import Path
from typing import Any, Dict, List, Mapping, Optional

from src.explainability import RiskExplainer
from src.factor_engine import FactorEngine
from src.lipid_calculator import LipidCalculator, LipidPanel

from .anomaly_detection import evaluate_user_anomalies, list_user_anomalies
from .lab_biomarkers import build_unified_patient_data, get_latest_lab_panel, list_medications


INTELLIGENCE_VERSION = "h-1.0.0"

UCI_REQUIRED_FEATURES = [
    "Age",
    "Sex",
    "RestingBP",
    "Cholesterol",
    "FastingBS",
    "MaxHR",
    "Oldpeak",
    "RestingECG",
    "ChestPainType",
    "ExerciseAngina",
    "ST_Slope",
]


def _load_training_metrics() -> Dict[str, Any]:
    metrics_path = Path(__file__).resolve().parent.parent / "models" / "metrics.json"
    if not metrics_path.exists():
        return {}
    try:
        return json.loads(metrics_path.read_text(encoding="utf-8"))
    except Exception:
        return {}


def evaluate_model_readiness_matrix(
    *,
    profile_data: Optional[Mapping[str, Any]],
    lab_panel_summary: Mapping[str, Any],
    ingestion_stats: Mapping[str, Any],
    phase_e_summary: Optional[Mapping[str, Any]],
    phase_f_summary: Optional[Mapping[str, Any]],
    twin_state_data: Optional[Mapping[str, Any]],
    hardware_safety_validated: bool = False,
    spo2_calibration_validated: bool = False,
) -> Dict[str, Any]:
    """Evaluate readiness of every predictive & analytical model on real patient data."""
    panel = lab_panel_summary.get("panel") or {}
    has_profile = bool(profile_data)
    metrics_blob = _load_training_metrics()
    cal = metrics_blob.get("holdout_calibrated") or {}

    # 1. UCI XGBoost Classifier check (strictly requires clinical stress-test features)
    uci_available: List[str] = []
    if has_profile and profile_data.get("age") is not None:
        uci_available.append("Age")
    if has_profile and profile_data.get("sex") is not None:
        uci_available.append("Sex")
    if (panel.get("systolic_bp") or {}).get("value") is not None:
        uci_available.append("RestingBP")
    if (panel.get("total_cholesterol") or {}).get("value") is not None:
        uci_available.append("Cholesterol")
    if (panel.get("fasting_glucose") or {}).get("value") is not None:
        uci_available.append("FastingBS")
    uci_missing = [f for f in UCI_REQUIRED_FEATURES if f not in uci_available]

    # 2. Lipid Calculator check
    tc_v = (panel.get("total_cholesterol") or {}).get("value")
    hdl_v = (panel.get("hdl_cholesterol") or {}).get("value")
    tg_v = (panel.get("triglycerides") or {}).get("value")
    ldl_v = (panel.get("ldl_cholesterol") or {}).get("value")
    lipid_ready = tc_v is not None and hdl_v is not None and tg_v is not None

    # 3. Composite Factor Attribution readiness
    # Eligible when profile exists OR lab results exist; wearable HR/HRV only added if safety validated
    has_any_composite_driver = has_profile or (lab_panel_summary.get("entered_count", 0) > 0)

    models: List[Dict[str, Any]] = [
        {
            "model_id": "phase_e_ecg_signal_processor",
            "name": "Phase E ECG Filtering, QRS & HRV Engine",
            "category": "signal_processing",
            "software_implemented": True,
            "inference_permitted": bool(hardware_safety_validated and phase_e_summary),
            "readiness_status": (
                "GATED_HARDWARE_SAFETY"
                if phase_e_summary and not hardware_safety_validated
                else ("READY" if hardware_safety_validated and phase_e_summary else "AWAITING_VALID_ECG_AND_SAFETY_GATE")
            ),
            "available_inputs": ["ad8232_250hz_adc"] if int(ingestion_stats.get("total_samples") or 0) > 0 else [],
            "missing_inputs": (
                [] if hardware_safety_validated else ["hardware_electrical_safety_validation_phase_g"]
            ),
            "validation_summary": "Benchmarked on MIT-BIH (synthetic/bench reference); USB bench hardware electrical safety pending Phase G.",
        },
        {
            "model_id": "phase_f_ppg_oximetry_processor",
            "name": "Phase F PPG Pulse Rate & SpO2 Estimator",
            "category": "signal_processing",
            "software_implemented": True,
            "inference_permitted": bool(hardware_safety_validated and spo2_calibration_validated and phase_f_summary),
            "readiness_status": "GATED_HARDWARE_DISABLED_AND_UNCALIBRATED",
            "available_inputs": ["synthetic_or_stored_ppg_batches"] if phase_f_summary else [],
            "missing_inputs": [
                "max30102_hardware_installation",
                "firmware_CARDIOCORE_ENABLE_PPG_activation",
                "spo2_reference_calibration_phase_g",
            ],
            "validation_summary": "Firmware PPG disabled by default after MAX30100 fault; R-ratio SpO2 remains experimental until calibrated.",
        },
        {
            "model_id": "lipid_calculator_clinical_panel",
            "name": "Lipid Panel & Atherogenic Calculator (Friedewald / Sampson)",
            "category": "biomarker_analytics",
            "software_implemented": True,
            "inference_permitted": lipid_ready,
            "readiness_status": "READY_FROM_LAB_INPUTS" if lipid_ready else "AWAITING_LAB_LIPIDS",
            "available_inputs": [
                k for k, v in (("total_cholesterol", tc_v), ("hdl_cholesterol", hdl_v), ("triglycerides", tg_v), ("ldl_cholesterol", ldl_v)) if v is not None
            ],
            "missing_inputs": [
                k for k, v in (("total_cholesterol", tc_v), ("hdl_cholesterol", hdl_v), ("triglycerides", tg_v)) if v is None
            ],
            "validation_summary": "Deterministic guideline equations computed only when patient-entered clinical lipid labs are present.",
        },
        {
            "model_id": "biomarker_72factor_heuristic_twin",
            "name": "Ch.6/Ch.9 Experimental 72-Factor Biomarker Twin",
            "category": "experimental_twin",
            "software_implemented": True,
            "inference_permitted": False,
            "readiness_status": "RESEARCH_ONLY_UNVALIDATED",
            "available_inputs": ["profile_factors"] if has_profile else [],
            "missing_inputs": [
                "nir_spectroscopy_F1_F8",
                "ppg_morphology_F9_F15",
                "validated_clinical_bp_cuff_history",
                "clinical_biomarker_validation_study",
            ],
            "validation_summary": "Heuristic equations only; raw ECG/IMU cannot measure blood lipids/hs-CRP/D-Dimer without clinical validation.",
        },
        {
            "model_id": "xgboost_uci_cardiovascular_classifier",
            "name": "UCI Cardiovascular Risk Classifier (XGBoost Calibrated)",
            "category": "ml_risk_model",
            "software_implemented": True,
            "inference_permitted": False if uci_missing else True,
            "readiness_status": "BLOCKED_MISSING_CLINICAL_STRESS_FEATURES" if uci_missing else "RESEARCH_READY_NOT_EXTERNALLY_VALIDATED",
            "available_inputs": uci_available,
            "missing_inputs": uci_missing,
            "reported_holdout_metrics": {
                "roc_auc": cal.get("roc_auc"),
                "pr_auc": cal.get("pr_auc"),
                "accuracy": cal.get("accuracy"),
                "brier": cal.get("brier"),
                "n_train": metrics_blob.get("n_train"),
                "n_test": metrics_blob.get("n_test"),
            },
            "validation_summary": (
                "Trained on 918 UCI Heart Failure EHR/stress-test rows; requires complete stress-test inputs "
                "(ST_Slope, ChestPainType, Oldpeak, ExerciseAngina, RestingECG, MaxHR). Never auto-imputed from raw wearable ADC."
            ),
        },
        {
            "model_id": "composite_factor_attribution_explainer",
            "name": "Rule-Based Weighted Factor Attribution (FactorEngine + RiskExplainer)",
            "category": "explainable_risk_attribution",
            "software_implemented": True,
            "inference_permitted": has_any_composite_driver,
            "readiness_status": "PARTIAL_FACTOR_ATTRIBUTION_AVAILABLE" if has_any_composite_driver else "INSUFFICIENT_DATA",
            "available_inputs": [
                *(["profile_demographics_history"] if has_profile else []),
                *(["entered_lab_panel"] if lab_panel_summary.get("entered_count", 0) > 0 else []),
            ],
            "missing_inputs": [] if (has_profile and lipid_ready) else (
                (["patient_profile"] if not has_profile else [])
                + (["complete_lipid_panel"] if not lipid_ready else [])
            ),
            "validation_summary": "Piecewise-linear AHA/ESC-style educational weighting over real entered profile & lab values; excludes gated hardware streams.",
        },
    ]

    return {
        "model_count": len(models),
        "models_permitted_count": sum(1 for m in models if m["inference_permitted"]),
        "models": models,
        "uci_feature_coverage": {
            "required": len(UCI_REQUIRED_FEATURES),
            "available_count": len(uci_available),
            "available": uci_available,
            "missing": uci_missing,
            "shap_explanation_available": len(uci_missing) == 0,
            "shap_unavailable_reason": (
                None
                if not uci_missing
                else "SHAP XGBoost attribution withheld because clinical stress-test EHR inputs are incomplete."
            ),
        },
    }


def build_twin_intelligence_report(
    conn,
    user_id: int,
    *,
    profile_data: Optional[Mapping[str, Any]],
    profile_updated_at: Optional[float],
    ingestion_stats: Mapping[str, Any],
    channels: Mapping[str, Mapping[str, Any]],
    phase_e_summary: Optional[Mapping[str, Any]],
    phase_f_summary: Optional[Mapping[str, Any]],
    twin_state_data: Optional[Mapping[str, Any]],
    hardware_safety_validated: bool = False,
    spo2_calibration_validated: bool = False,
    persist_anomalies: bool = True,
) -> Dict[str, Any]:
    """Assemble complete Phase H Digital Twin Intelligence payload for Patient & Consented Doctor portals."""
    lab_summary = get_latest_lab_panel(conn, user_id)
    meds_summary = list_medications(conn, user_id, active_only=False)
    panel = lab_summary["panel"]

    # Real lipid panel analytics ONLY when entered clinical lipid measurements exist
    lipid_analysis_dict: Optional[Dict[str, Any]] = None
    tc_v = (panel.get("total_cholesterol") or {}).get("value")
    hdl_v = (panel.get("hdl_cholesterol") or {}).get("value")
    tg_v = (panel.get("triglycerides") or {}).get("value")
    ldl_v = (panel.get("ldl_cholesterol") or {}).get("value")
    labs_for_engine: Optional[Dict[str, float]] = None
    if tc_v is not None and hdl_v is not None and tg_v is not None:
        labs_for_engine = {
            "total_cholesterol": float(tc_v),
            "hdl": float(hdl_v),
            "triglycerides": float(tg_v),
        }
        if ldl_v is not None:
            labs_for_engine["ldl_direct"] = float(ldl_v)
        try:
            lipid_res = LipidCalculator.analyze(LipidPanel.from_dict(labs_for_engine))
            lipid_analysis_dict = lipid_res.to_dict()
        except Exception:
            lipid_analysis_dict = None

    # Safe real-data composite factor attribution (no fabricated vitals; cuff BP included if entered in labs)
    obs_for_engine: Dict[str, float] = {}
    sbp_v = (panel.get("systolic_bp") or {}).get("value")
    dbp_v = (panel.get("diastolic_bp") or {}).get("value")
    if sbp_v is not None:
        obs_for_engine["systolic_bp"] = float(sbp_v)
    if dbp_v is not None:
        obs_for_engine["diastolic_bp"] = float(dbp_v)
    # Physiological wearable HR/HRV only enter composite attribution when hardware safety validated
    if hardware_safety_validated:
        hr_mean = (channels.get("resting_heart_rate") or {}).get("mean")
        hrv_mean = (channels.get("hrv_rmssd") or {}).get("mean")
        if hr_mean is not None:
            obs_for_engine["resting_heart_rate"] = float(hr_mean)
        if hrv_mean is not None:
            obs_for_engine["hrv_rmssd"] = float(hrv_mean)

    prof_for_engine = dict(profile_data) if profile_data else None
    if prof_for_engine is not None and "smoker" not in prof_for_engine:
        prof_for_engine["smoker"] = prof_for_engine.get("smoke_status") == "current"

    factor_attribution: Dict[str, Any] = {
        "available": False,
        "composite_score": None,
        "coverage": 0.0,
        "n_factors": 0,
        "top_drivers": [],
        "factor_table": [],
        "narrative": "Insufficient entered profile or laboratory inputs for factor attribution.",
        "causal_warning": "Factor attribution reflects deterministic research risk weights, NOT clinical causation or medical diagnosis.",
    }
    if prof_for_engine or labs_for_engine or obs_for_engine:
        comp = FactorEngine.evaluate_all(obs_for_engine, labs=labs_for_engine, profile=prof_for_engine)
        if comp.n_factors > 0:
            df = RiskExplainer.explain_composite(comp)
            rows = df.to_dict(orient="records")
            factor_attribution = {
                "available": True,
                "composite_score": comp.score,
                "coverage": comp.coverage,
                "n_factors": comp.n_factors,
                "top_drivers": rows[:5],
                "factor_table": rows,
                "narrative": RiskExplainer.narrative(comp),
                "causal_warning": (
                    "Educational factor-weighting summary only; reflects correlation/guideline anchors "
                    "on real entered values (wearable ECG/PPG gated pending hardware safety validation)."
                ),
            }

    anomaly_eval = evaluate_user_anomalies(
        conn,
        user_id,
        channels=channels,
        ingestion_stats=ingestion_stats,
        phase_e_summary=phase_e_summary,
        phase_f_summary=phase_f_summary,
        hardware_safety_validated=hardware_safety_validated,
        spo2_calibration_validated=spo2_calibration_validated,
        persist=persist_anomalies,
    )
    stored_anomalies = list_user_anomalies(conn, user_id, limit=25, offset=0)

    readiness = evaluate_model_readiness_matrix(
        profile_data=profile_data,
        lab_panel_summary=lab_summary,
        ingestion_stats=ingestion_stats,
        phase_e_summary=phase_e_summary,
        phase_f_summary=phase_f_summary,
        twin_state_data=twin_state_data,
        hardware_safety_validated=hardware_safety_validated,
        spo2_calibration_validated=spo2_calibration_validated,
    )

    guidance: List[Dict[str, str]] = []
    if not profile_data:
        guidance.append({
            "priority": "HIGH",
            "category": "patient_profile",
            "message": "Complete patient clinical profile (demographics, lifestyle, medical history) to populate baseline twin covariates.",
        })
    missing_lipids = [k for k in ("total_cholesterol", "hdl_cholesterol", "ldl_cholesterol", "triglycerides") if (panel.get(k) or {}).get("value") is None]
    if missing_lipids:
        guidance.append({
            "priority": "MEDIUM",
            "category": "laboratory_biomarkers",
            "message": f"Enter clinical laboratory lipid results ({', '.join(missing_lipids)}) when available for non-fabricated biomarker analysis.",
        })
    if not hardware_safety_validated:
        guidance.append({
            "priority": "HIGH",
            "category": "hardware_safety_gate",
            "message": "Wearable physiological baselines (HR/HRV) remain gated until Phase G electrical isolation & hardware validation complete; keep ECG electrodes disconnected while USB-powered.",
        })
    if anomaly_eval["technical_anomalies"]:
        guidance.append({
            "priority": "MEDIUM",
            "category": "signal_quality",
            "message": f"{len(anomaly_eval['technical_anomalies'])} technical signal/motion anomaly notice(s) detected; verify electrode contact or reduce motion noise during recordings.",
        })

    unified = build_unified_patient_data(
        conn,
        user_id,
        profile_data=profile_data,
        profile_updated_at=profile_updated_at,
        ingestion_stats=ingestion_stats,
        channels=channels,
        phase_e_summary=phase_e_summary,
        phase_f_summary=phase_f_summary,
    )

    return {
        "schema_version": INTELLIGENCE_VERSION,
        "generated_at": time.time(),
        "hardware_safety_gates": {
            "hardware_electrical_safety_validated": hardware_safety_validated,
            "ppg_firmware_enabled": False,
            "spo2_calibration_validated": spo2_calibration_validated,
        },
        "lab_biomarker_panel": lab_summary,
        "lipid_calculator_analysis": lipid_analysis_dict,
        "medications": meds_summary,
        "explainability": factor_attribution,
        "model_readiness": readiness,
        "anomalies": {
            "latest_evaluation": anomaly_eval,
            "persisted_total": stored_anomalies["total"],
            "recent": stored_anomalies["items"],
        },
        "guidance": guidance,
        "unified_patient_data": unified,
        "disclaimer": (
            "CardioCore Digital Twin Intelligence provides source-separated telemetry, lab tracking, and "
            "research-prototype explainability. It is NOT a clinically validated diagnostic tool and does not prescribe treatment."
        ),
    }
