"""
twin_catalog.py — Authoritative 72-Factor Provenance, Output Readiness & Model Audit
==================================================================================

Establishes one authoritative computational metadata layer for Phase D2.5:
1. Preserves all 72 factor IDs (F1..F72): 70 active definitions + F34/F35 retired.
2. Attaches full physiological meaning, required input, units, derivation method,
   dependencies, update frequency, classification, and missing-data behavior.
3. Produces per-patient unified factor provenance records distinguishing measured,
   patient-reported, mathematically-derived, unavailable, and retired values.
   Unavailable inputs remain strictly None and are never replaced with healthy defaults.
4. Evaluates output-specific readiness across physiological, technical, biomarker,
   and ML risk domains rather than collapsing to a single permissive flag.
5. Publishes an honest, unembellished audit of existing models/datasets/weights.
"""

from __future__ import annotations

import math
import time
from typing import Any, Dict, List, Mapping, Optional, Tuple

from src.factors72 import ACTIVE_FACTOR_IDS, FACTOR_IDS, FACTORS, RETIRED_FACTOR_IDS

TWIN_ALGORITHM_VERSION = "h-twin-arch-1.1.0"
BASELINE_VERSION = "h-welford-mad-baseline-1.1.0"
BIOMARKER_MODEL_VERSION = "doc-ch6-heuristic-v1 (unvalidated)"
ML_MODEL_VERSION = "xgboost_tuned-uci918-v1 (clinical-dataset-only)"

HARDWARE_SAFETY_GATES: Dict[str, Any] = {
    "hardware_electrical_safety_validated": False,
    "ppg_firmware_enabled": False,
    "spo2_calibration_validated": False,
    "usb_bench_caution": "USB-powered bench prototype only; human electrode attachment requires electrical isolation verification (Phase G).",
}

# Active current-scope factors (40): Profile & derived (F48-F67 = 20), Cuff/Lab BP (F16-F19 = 4),
# AD8232 ECG/HR/HRV (F21, F22, F24, F31 = 4), Heart-rate/PPG/SpO2 sensor (F9-F15, F26-F29, F70 = 12).
# Remaining 32 IDs (NIR F1-F8, GSR/BioZ F36-F38, deferred clinical/activity/sleep/vascular, retired F34-F35)
# remain in FACTOR_IDS for schema/model compatibility and are tagged scope_tier="future_scope".
CURRENT_SCOPE_FACTOR_IDS: Tuple[str, ...] = (
    # Optical PPG / Heart Rate / SpO2 Sensor (Phase F / MAX30102 scope)
    "F9", "F10", "F11", "F12", "F13", "F14", "F15",
    # Cuff / Clinical Blood Pressure
    "F16", "F17", "F18", "F19",
    # AD8232 ECG / HR / HRV (Phase E scope)
    "F21", "F22", "F24", "F31",
    # SpO2 Metrics & Perfusion Index
    "F26", "F27", "F28", "F29", "F70",
    # Demographics, Medical History, Diet & Smoking Profile (F48-F67)
    "F48", "F49", "F50", "F51", "F52", "F53", "F54", "F55", "F56", "F57",
    "F58", "F59", "F60", "F61", "F62", "F63", "F64", "F65", "F66", "F67",
)
CURRENT_SCOPE_FACTOR_SET = frozenset(CURRENT_SCOPE_FACTOR_IDS)
FUTURE_SCOPE_FACTOR_IDS: Tuple[str, ...] = tuple(
    fid for fid in FACTOR_IDS if fid not in CURRENT_SCOPE_FACTOR_SET
)

FREQ_MAP: Dict[str, float] = {
    "never": 0.0,
    "rarely": 0.25,
    "sometimes": 0.5,
    "often": 0.75,
    "very_often": 1.0,
}

ETHNICITY_MAP: Dict[str, float] = {
    "south_asian": 0.85,
    "african": 0.65,
    "hispanic": 0.50,
    "east_asian": 0.30,
    "caucasian": 0.35,
    "other": 0.30,
}

# Static metadata supplementing src.factors72.FACTORS for every factor F1..F72.
# Tuple schema:
#   (physiological_meaning, required_input, units, derivation_method,
#    dependencies, update_frequency, default_class, validation_status, hardware_available)
_FACTOR_META_ROWS: Dict[str, Tuple[str, str, str, str, Tuple[str, ...], str, str, str, bool]] = {
    # NIR spectroscopy (F1-F8)
    "F1": ("Tissue optical absorption proxy for lipid/cholesterol band at 1040 nm", "NIR spectrometer optical channel (1040 nm)", "a.u.", "Direct NIR sensor reading", (), "per_session", "currently_unavailable", "hardware_absent", False),
    "F2": ("Tissue optical absorption proxy for triglyceride band at 1680 nm", "NIR spectrometer optical channel (1680 nm)", "a.u.", "Direct NIR sensor reading", (), "per_session", "currently_unavailable", "hardware_absent", False),
    "F3": ("NIR dual-wavelength spectral ratio (930 nm / 1200 nm)", "Multi-wavelength NIR spectrum (930 & 1200 nm)", "ratio", "Mathematical spectral ratio", ("F1",), "per_session", "currently_unavailable", "hardware_absent", False),
    "F4": ("NIR broadband optical spectral slope across lipid bands", "Multi-wavelength NIR spectrum", "a.u./nm", "Linear spectral slope", ("F1", "F2"), "per_session", "currently_unavailable", "hardware_absent", False),
    "F5": ("NIR 2nd-derivative spectral curvature at 1042 nm", "High-resolution NIR spectrum near 1042 nm", "a.u.", "Second-derivative Savitzky-Golay filter", ("F1",), "per_session", "currently_unavailable", "hardware_absent", False),
    "F6": ("NIR 2nd-derivative spectral curvature at 1726 nm", "High-resolution NIR spectrum near 1726 nm", "a.u.", "Second-derivative Savitzky-Golay filter", ("F2",), "per_session", "currently_unavailable", "hardware_absent", False),
    "F7": ("First principal component score of NIR absorption spectrum", "Full NIR spectrum matrix", "score", "PCA projection on reference spectral basis", ("F1", "F2", "F3", "F4"), "per_session", "currently_unavailable", "hardware_absent", False),
    "F8": ("Second principal component score of NIR absorption spectrum", "Full NIR spectrum matrix", "score", "PCA projection on reference spectral basis", ("F1", "F2", "F3", "F4"), "per_session", "currently_unavailable", "hardware_absent", False),
    # PPG morphology (F9-F15)
    "F9": ("Arterial pulse wave transit velocity", "Synchronized ECG + PPG / multi-site PPG", "m/s", "Pulse transit time / height model", (), "per_session", "currently_unavailable", "phase_f_ppg_implemented_hardware_disabled_uncalibrated", False),
    "F10": ("Arterial reflection augmentation index from pulse contour", "Clean PPG pulse waveform (MAX30102/optical)", "%", "Systolic/reflected peak ratio", (), "per_session", "currently_unavailable", "phase_f_ppg_implemented_hardware_disabled_uncalibrated", False),
    "F11": ("Large-artery stiffness index from PPG crest-to-notch delay", "Clean PPG pulse waveform + height", "m/s", "Height / delta-T derivation", ("F54",), "per_session", "currently_unavailable", "phase_f_ppg_implemented_hardware_disabled_uncalibrated", False),
    "F12": ("Peripheral vascular tone reflection index", "Clean PPG pulse waveform", "%", "Diastolic-to-systolic peak amplitude ratio", (), "per_session", "currently_unavailable", "phase_f_ppg_implemented_hardware_disabled_uncalibrated", False),
    "F13": ("Second-derivative PPG b/a wave ratio (vascular aging)", "High-SNR PPG 2nd derivative", "ratio", "SDPPG inflection ratio", (), "per_session", "currently_unavailable", "phase_f_ppg_implemented_hardware_disabled_uncalibrated", False),
    "F14": ("Composite SDPPG vascular aging index", "High-SNR PPG 2nd derivative", "index", "Weighted SDPPG ratios (b-c-d-e)/a", ("F13",), "per_session", "currently_unavailable", "phase_f_ppg_implemented_hardware_disabled_uncalibrated", False),
    "F15": ("PPG systolic-to-diastolic duration ratio", "Clean PPG pulse contour", "ratio", "Waveform timing division", (), "per_session", "currently_unavailable", "phase_f_ppg_implemented_hardware_disabled_uncalibrated", False),
    # Blood pressure (F16-F20)
    "F16": ("Arterial systolic blood pressure", "Validated oscillometric cuff or structured lab/clinical BP entry", "mmHg", "Cuff BP entry (laboratory_reported)", (), "daily_or_session", "laboratory_reported", "cuff_or_lab_entry_supported", False),
    "F17": ("Arterial diastolic blood pressure", "Validated oscillometric cuff or structured lab/clinical BP entry", "mmHg", "Cuff BP entry (laboratory_reported)", (), "daily_or_session", "laboratory_reported", "cuff_or_lab_entry_supported", False),
    "F18": ("Pulse pressure (SBP minus DBP; arterial stiffness marker)", "SBP (F16) and DBP (F17)", "mmHg", "Mathematical difference F16 - F17", ("F16", "F17"), "daily_or_session", "mathematically_derived", "mathematically_derived_from_cuff_bp", False),
    "F19": ("Mean arterial perfusion pressure", "SBP (F16) and DBP (F17)", "mmHg", "Mathematical approximation DBP + (SBP - DBP)/3", ("F16", "F17"), "daily_or_session", "mathematically_derived", "mathematically_derived_from_cuff_bp", False),
    "F20": ("Rolling systolic blood pressure variability index", "Repeated longitudinal SBP readings", "normalized SD", "Normalized rolling standard deviation", ("F16",), "daily", "currently_unavailable", "requires_repeated_cuff_bp", False),
    # HRV (F21-F25)
    "F21": ("Standard deviation of normal-to-normal R-R intervals (SDNN)", "Validated beat-to-beat NN intervals from AD8232 ECG", "ms", "Time-domain R-R variability (Phase E)", ("ecg_r_peaks",), "per_window", "derived", "phase_e_ecg_implemented_awaiting_hardware_validation", False),
    "F22": ("Root mean square of successive R-R interval differences (RMSSD)", "Validated beat-to-beat NN intervals from AD8232 ECG", "ms", "Time-domain vagal HRV derivation (Phase E)", ("ecg_r_peaks",), "per_window", "derived", "phase_e_ecg_implemented_awaiting_hardware_validation", False),
    "F23": ("Sympathovagal low-frequency to high-frequency HRV power ratio", "Continuous stationary >=5 min NN series (Phase E)", "ratio", "Spectral PSD LF/HF integration", ("F21", "F22"), "per_window", "currently_unavailable", "phase_e_frequency_domain_deferred", False),
    "F24": ("Percentage of successive NN intervals differing by >50 ms", "Validated beat-to-beat NN intervals (Phase E)", "%", "Threshold count ratio of NN differences", ("ecg_r_peaks",), "per_window", "derived", "phase_e_ecg_implemented_awaiting_hardware_validation", False),
    "F25": ("Normalized very-low-frequency HRV spectral power", "Long stationary multi-hour NN interval series", "a.u.", "VLF band spectral integration", ("ecg_r_peaks",), "daily", "currently_unavailable", "requires_multihour_holter_series", False),
    # SpO2 (F26-F29)
    "F26": ("Resting peripheral oxygen saturation", "Red/IR pulse oximeter (Phase F implemented; hardware disabled)", "%", "Dual-wavelength R-ratio estimation (experimental)", (), "per_window", "currently_unavailable", "phase_f_ppg_implemented_hardware_disabled_uncalibrated", False),
    "F27": ("Exercise / active peripheral oxygen saturation", "Active oximetry during physical exertion", "%", "Direct oximetry during motion", ("F26",), "per_window", "currently_unavailable", "phase_f_ppg_implemented_hardware_disabled_uncalibrated", False),
    "F28": ("Post-exercise SpO2 recovery kinetics", "Continuous SpO2 post-activity", "score", "Slope/recovery rate computation", ("F26", "F27"), "per_session", "currently_unavailable", "phase_f_ppg_implemented_hardware_disabled_uncalibrated", False),
    "F29": ("SpO2 variability / desaturation dip dispersion", "Nocturnal continuous SpO2 stream", "a.u.", "Rolling SD / ODI dip count", ("F26",), "daily", "currently_unavailable", "phase_f_ppg_implemented_hardware_disabled_uncalibrated", False),
    # ECG morphology (F30-F33)
    "F30": ("Atrial fibrillation rhythm irregularity probability", "Validated QRS R-R series & P-wave fidelity (Phase E+)", "probability", "Rhythm classification model", ("ecg_r_peaks",), "per_session", "currently_unavailable", "requires_clinical_arrhythmia_validation", False),
    "F31": ("Normalized R-R interval irregularity index", "Validated QRS beat intervals (Phase E)", "index", "Successive beat interval entropy/CV", ("ecg_r_peaks",), "per_window", "derived", "phase_e_ecg_implemented_awaiting_hardware_validation", False),
    "F32": ("ST-segment baseline elevation/depression magnitude", "Diagnostic calibrated mV multi-lead/lead-I ECG", "index", "J-point minus PR/TP isoelectric amplitude", ("calibrated_ecg_mv",), "per_session", "currently_unavailable", "requires_calibrated_mv_and_phase_e", False),
    "F33": ("Heart-rate corrected ventricular repolarization interval (QTc)", "Validated QRS onset, T-wave end, & HR", "ms", "Bazett/Fridericia correction over calibrated beats", ("calibrated_ecg_mv", "ecg_r_peaks"), "per_session", "currently_unavailable", "requires_calibrated_mv_and_phase_e", False),
    # Temperature (F34-F35 retired)
    "F34": ("Permanently retired skin temperature elevation placeholder", "Removed hardware channel", "degC", "Permanently retired; excluded from inference", (), "retired", "retired", "retired_permanently", False),
    "F35": ("Permanently retired skin temperature variability placeholder", "Removed hardware channel", "a.u.", "Permanently retired; excluded from inference", (), "retired", "retired", "retired_permanently", False),
    # GSR / BioZ (F36-F38)
    "F36": ("Electrodermal sympathetic skin conductance level", "Galvanic skin response sensor", "index", "Direct EDA sensor reading", (), "per_window", "currently_unavailable", "hardware_absent", False),
    "F37": ("Tissue hydration / bioimpedance dehydration index", "Bioimpedance spectroscopy electrodes", "index", "Direct BioZ impedance ratio", (), "daily", "currently_unavailable", "hardware_absent", False),
    "F38": ("Bioimpedance body fat fraction", "Bioimpedance body-composition sensor", "fraction", "Direct BioZ regression", (), "daily", "currently_unavailable", "hardware_absent", False),
    # Activity (F39-F42)
    "F39": ("Daily cumulative step count / ambulatory volume", "Validated 3-axis step counter calibration on MPU6050", "steps", "Calibrated cadence/step integration", ("mpu6050_raw",), "daily", "currently_unavailable", "requires_step_calibration_raw_motion_tracked_separately", False),
    "F40": ("Estimated daily sedentary hours", "24-hour continuous MPU6050 posture/wear tracking", "hours/day", "Continuous wear classification", ("mpu6050_raw",), "daily", "currently_unavailable", "requires_continuous_wear_calibration", False),
    "F41": ("Activity metabolic intensity (MET proxy)", "Calibrated IMU intensity + validated heart rate", "a.u.", "Combined motion and HR reserve model", ("mpu6050_raw", "heart_rate"), "per_window", "currently_unavailable", "pending_phase_e_hr_and_calibration", False),
    "F42": ("Post-exercise 1-minute heart rate recovery index", "Validated HR before/after activity bout", "index", "HR decay curve post-exertion", ("heart_rate", "mpu6050_raw"), "per_session", "currently_unavailable", "pending_phase_e_hr", False),
    # Sleep / stress (F43-F47)
    "F43": ("Overnight sleep duration estimate", "Continuous nocturnal IMU + HR", "hours", "Sleep/wake epoch detection", ("heart_rate", "mpu6050_raw"), "daily", "currently_unavailable", "requires_sleep_tracking_and_hr", False),
    "F44": ("Day-to-day sleep onset/wake regularity", "Multi-day sleep history (>=7 nights)", "index", "Circular SD of sleep midpoints", ("F43",), "daily", "currently_unavailable", "missing_dependencies", False),
    "F45": ("Nocturnal SpO2 desaturation pattern", "Continuous nocturnal MAX30100 SpO2", "index", "Combined SpO2 & ODI scoring", ("F26", "F29"), "daily", "currently_unavailable", "hardware_disabled_max30100", False),
    "F46": ("Multimodal physiological stress composite", "Validated HRV, HR, GSR, and IMU context", "index", "Weighted autonomic arousal score", ("F22", "F36", "F39"), "per_window", "currently_unavailable", "missing_dependencies", False),
    "F47": ("Indirect nocturnal autonomic recovery / cortisol proxy", "Nocturnal HRV, sleep duration, stress", "index", "Heuristic autonomic-sleep composite", ("F22", "F43", "F46"), "daily", "currently_unavailable", "missing_dependencies", False),
    # Demographics & History (F48-F60)
    "F48": ("Chronological age (baseline vascular aging covariate)", "Patient profile age", "years", "Patient-reported integer age", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F49": ("Biological sex indicator (male=1, female=0)", "Patient profile sex", "binary", "Patient-reported sex encoding", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F50": ("Body mass index computed from height and weight", "Patient profile height_cm and weight_kg", "kg/m^2", "Mathematical formula weight_kg / (height_m^2)", ("F54", "weight_kg"), "static_profile", "mathematically_derived", "mathematically_derived_from_profile", True),
    "F51": ("Waist circumference (central adiposity measure)", "Optional patient profile waist_cm", "cm", "Patient-reported measurement", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F52": ("Epidemiological ethnicity cardiometabolic risk weight", "Patient profile ethnicity category", "score", "Lookup table mapping from profile ethnicity", (), "static_profile", "patient_reported", "heuristic_weight_unvalidated", True),
    "F53": ("Waist-to-hip circumference ratio", "Optional profile waist_cm and hip_cm", "ratio", "Mathematical formula waist_cm / hip_cm", ("F51", "hip_cm"), "static_profile", "mathematically_derived", "mathematically_derived_from_profile", True),
    "F54": ("Normalized stature / height covariate", "Patient profile height_cm", "ratio (cm/210)", "Normalized patient-reported height", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F55": ("Self-reported diabetes or pre-diabetes history", "Patient medical history diabetic flag", "binary", "Patient-reported medical history", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F56": ("Self-reported diagnosed dyslipidemia / high cholesterol", "Patient medical history high_chol flag", "score", "Patient-reported history encoding", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F57": ("Self-reported hypertension diagnosis history", "Patient medical history hypertension flag", "score", "Patient-reported history encoding", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F58": ("Self-reported prior thromboembolic / blood clot history", "Patient medical history clot flag", "score", "Patient-reported history encoding", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F59": ("Self-reported thyroid disorder history", "Patient medical history thyroid flag", "score", "Patient-reported history encoding", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F60": ("Premature family history of cardiovascular disease", "Patient profile family_history flag", "binary", "Patient-reported family history", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    # Diet & Smoking (F61-F67)
    "F61": ("Self-reported saturated fat intake frequency", "Profile sat_fat_freq questionnaire", "score (0-1)", "Ordinal frequency mapping", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F62": ("Self-reported added sugar / refined carbohydrate intake", "Profile sugar_freq questionnaire", "score (0-1)", "Ordinal frequency mapping", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F63": ("Self-reported low vegetable/fruit risk score (inverted frequency)", "Profile veg_freq questionnaire", "score (0-1)", "Inverted ordinal frequency mapping", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F64": ("Self-reported alcohol consumption frequency", "Profile alcohol_freq questionnaire", "score (0-1)", "Ordinal frequency mapping", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F65": ("Self-reported low omega-3 intake risk score (inverted frequency)", "Profile omega3_freq questionnaire", "score (0-1)", "Inverted ordinal frequency mapping", (), "static_profile", "patient_reported", "patient_reported_unverified", True),
    "F66": ("Current smoking exposure intensity index", "Profile smoke_status & cigarettes_per_day", "score (0-1)", "min(cigarettes_per_day / 20, 1.0) if smoker", ("smoke_status", "cigarettes_per_day"), "static_profile", "mathematically_derived", "mathematically_derived_from_profile", True),
    "F67": ("Cumulative smoking pack-year exposure index", "Profile smoke_status, cigarettes_per_day, years_smoked", "score (0-1)", "(cigs/day / 20 * years_smoked) / 50", ("smoke_status", "cigarettes_per_day", "years_smoked"), "static_profile", "mathematically_derived", "mathematically_derived_from_profile", True),
    # Derived vascular indices (F68-F72)
    "F68": ("Estimated arterial-vs-chronological vascular age gap", "PPG morphology (F9-F15), BP (F16), Age (F48)", "index", "Composite arterial stiffness equation", ("F9", "F16", "F48"), "daily", "currently_unavailable", "missing_dependencies", False),
    "F69": ("Arterial compliance index from pulse wave & pulse pressure", "PPG (F9-F15) and BP (F16-F18)", "index", "Heuristic pulse contour / PP ratio", ("F9", "F16", "F18"), "daily", "currently_unavailable", "missing_dependencies", False),
    "F70": ("Peripheral microvascular perfusion index", "PPG AC/DC perfusion ratio (MAX30100)", "index", "Optical pulsatile amplitude ratio", (), "per_window", "currently_unavailable", "hardware_disabled_max30100", False),
    "F71": ("Estimated composite atherogenic vascular propensity index", "Lipid panel / validated NIR + BP + HDL", "index", "Weighted lipid-hemodynamic composite", ("F1", "F8", "F16"), "daily", "currently_unavailable", "missing_dependencies", False),
    "F72": ("Post-exercise endothelial reactive hyperemia proxy", "Post-exercise PPG waveform & stress state", "index", "Optical recovery amplitude score", ("F9", "F12", "F46"), "per_session", "currently_unavailable", "hardware_disabled_max30100", False),
}


def get_weight_redistribution_audit() -> Dict[str, Any]:
    """Audit F34/F35 retirement and weight normalization honestly."""
    active_weights_sum: Dict[str, float] = {}
    for b in ("TC", "HDL", "TG", "CRP", "DD"):
        active_weights_sum[b] = sum(
            float(FACTORS[fid].weights[b][0])
            for fid in ACTIVE_FACTOR_IDS
            if b in FACTORS[fid].weights
        )
    return {
        "total_defined_ids": len(FACTOR_IDS),
        "active_definitions": len(ACTIVE_FACTOR_IDS),
        "retired_ids": list(RETIRED_FACTOR_IDS),
        "f34_f35_weights": {
            "F34": dict(FACTORS["F34"].weights),
            "F35": dict(FACTORS["F35"].weights),
        },
        "active_biomarker_weight_sums": active_weights_sum,
        "redistribution_mechanism": (
            "F34 and F35 carry empty weight dicts and active=False. BiomarkerEngine._calibrate() "
            "dynamically computes range scaling from active factors only, effectively normalizing over "
            "the 70 active definitions without clinical re-derivation."
        ),
        "clinically_validated": False,
        "note": (
            "Passing unit tests verify mathematical normalization and placeholder exclusion only; "
            "they do NOT clinically validate factor weights or biomarker outputs."
        ),
    }


def get_model_validation_audit() -> Dict[str, Any]:
    """Structured scientific audit of existing ML and heuristic models in the repository."""
    return {
        "audit_version": TWIN_ALGORITHM_VERSION,
        "clinical_device_status": "RESEARCH_PROTOTYPE_NOT_VALIDATED",
        "models": [
            {
                "id": "uci_xgboost_risk_classifier",
                "name": "XGBoost Tuned + Isotonic Calibration (models/risk_model.joblib)",
                "source_module": "src/model_training.py",
                "dataset_source": "fedesoriano 'Heart Failure Prediction Dataset' (combined UCI Cleveland, Hungarian, Switzerland, Statlog)",
                "dataset_population": "Clinical chest-pain / cardiology stress-test EHR patients (~55.3% HeartDisease positive)",
                "prediction_target": "Binary HeartDisease diagnosis label (coronary artery disease / heart disease)",
                "sample_size": {"total": 918, "train": 734, "holdout_test": 184},
                "split_method": "Stratified 80/20 row-level train/test split + 5-fold StratifiedKFold CV (no explicit longitudinal patient-ID grouping metadata in source CSV; risk of site/cohort overlap across combined sub-datasets).",
                "data_leakage_risk": "Imputation/scaling fit inside CV folds and holdout split cleanly; however, final exported bundle refits isotonic calibration on all 918 rows (holdout metrics come from pre-refit holdout model). Permutation importances computed on 184-row holdout.",
                "reported_holdout_metrics": {
                    "uncalibrated_roc_auc": 0.929,
                    "calibrated_roc_auc": 0.9247,
                    "calibrated_pr_auc": 0.9277,
                    "calibrated_accuracy": 0.8967,
                    "calibrated_sensitivity": 0.9314,
                    "calibrated_specificity": 0.8537,
                    "calibrated_brier": 0.0985,
                    "youden_threshold": 0.5237,
                },
                "calibration": "Isotonic CalibratedClassifierCV (Brier 0.0965 -> 0.0985 on holdout).",
                "external_validation": "None performed.",
                "wearable_compatibility": "INCOMPATIBLE",
                "compatibility_reason": (
                    "Top predictors in metrics.json (ST_Slope: 0.0906, ChestPainType: 0.0223, Oldpeak: 0.0154, "
                    "ExerciseAngina: 0.0057) require clinical history and treadmill stress-test ECG not present on ESP32-C3 + AD8232/MPU6050. "
                    "Imputing dataset medians dampens individualization and cannot infer wearable risk."
                ),
            },
            {
                "id": "biomarker_heuristic_linear_engine",
                "name": "72-Factor Heuristic Biomarker Equations (src/biomarker_engine.py)",
                "source_module": "src/biomarker_engine.py & src/factors72.py",
                "dataset_source": "None (hand-authored literature-inspired weights and scaling constants from doc Ch. 5/6)",
                "prediction_target": "Estimated TC, HDL, LDL (Friedewald), TG, CRP, D-Dimer, CTR, CVD",
                "reported_holdout_metrics": None,
                "calibration": "Synthetic worst-case algebraic range scaling (_calibrate at 0.85/0.15 -> 92% span).",
                "external_validation": "None performed.",
                "wearable_compatibility": "BLOCKED_MISSING_SENSORS",
                "compatibility_reason": (
                    "Requires NIR spectroscopy (F1-F8), optical PPG morphology (F9-F15), BP (F16-F20), "
                    "SpO2 (F26-F29), GSR/BioZ (F36-F38), and Phase E HR/HRV (F21-F25). Absent hardware must never be synthesized."
                ),
            },
            {
                "id": "biomarker_kmeans_clusterer",
                "name": "Biomarker K-Means (K=4) & 2D PCA Clusterer (src/biomarker_twin.py)",
                "source_module": "src/biomarker_twin.py",
                "dataset_source": "120 synthetically generated cohort rows via generate_cohort(n=120, seed=7)",
                "prediction_target": "Unsupervised Low/Moderate/High/Very-High cohort cluster assignment",
                "reported_holdout_metrics": None,
                "calibration": "Synthetic uniform linear biomarker mix only.",
                "external_validation": "None (trained strictly on synthetic cohort).",
                "wearable_compatibility": "BLOCKED_EXPERIMENTAL_ONLY",
                "compatibility_reason": "Cannot operate without real/validated 6-biomarker inputs; synthetic clusterer is non-clinical.",
            },
        ],
    }


def _extract_profile_factor_values(profile_data: Optional[Mapping[str, Any]]) -> Dict[str, Tuple[Any, str, str]]:
    """Extract ONLY genuinely patient-reported / mathematically derived profile factor values.

    Returns dict mapping fid -> (raw_value, source_category, provenance_note).
    Missing/omitted fields are NOT defaulted to healthy numbers.
    """
    if not profile_data:
        return {}

    out: Dict[str, Tuple[Any, str, str]] = {}
    age = profile_data.get("age")
    sex = profile_data.get("sex")
    height_cm = profile_data.get("height_cm")
    weight_kg = profile_data.get("weight_kg")
    waist_cm = profile_data.get("waist_cm")
    hip_cm = profile_data.get("hip_cm")

    if age is not None:
        out["F48"] = (float(age), "PATIENT_PROFILE", "Reported patient age")
    if sex in ("male", "female"):
        out["F49"] = (1.0 if sex == "male" else 0.0, "PATIENT_PROFILE", "Reported biological sex")
    if height_cm is not None and weight_kg is not None and float(height_cm) > 0:
        bmi = round(float(weight_kg) / ((float(height_cm) / 100.0) ** 2), 2)
        out["F50"] = (bmi, "DERIVED_FROM_REAL_INPUTS", f"Computed from weight {weight_kg} kg and height {height_cm} cm")
    if waist_cm is not None:
        out["F51"] = (float(waist_cm), "PATIENT_PROFILE", "Reported waist circumference")
    if profile_data.get("ethnicity"):
        eth_key = str(profile_data["ethnicity"])
        out["F52"] = (ETHNICITY_MAP.get(eth_key, 0.30), "PATIENT_PROFILE", f"Profile ethnicity category ({eth_key})")
    if waist_cm is not None and hip_cm is not None and float(hip_cm) > 0:
        out["F53"] = (round(float(waist_cm) / float(hip_cm), 4), "DERIVED_FROM_REAL_INPUTS", "Computed waist_cm / hip_cm")
    if height_cm is not None and float(height_cm) > 0:
        out["F54"] = (round(float(height_cm) / 210.0, 4), "PATIENT_PROFILE", f"Normalized from height {height_cm} cm")

    # History flags (F55-F60)
    if "diabetic" in profile_data and profile_data["diabetic"] is not None:
        out["F55"] = (1.0 if profile_data["diabetic"] else 0.0, "PATIENT_PROFILE", "Reported diabetes status")
    if "high_chol" in profile_data and profile_data["high_chol"] is not None:
        out["F56"] = (0.85 if profile_data["high_chol"] else 0.05, "PATIENT_PROFILE", "Reported cholesterol history flag")
    if "hypertension" in profile_data and profile_data["hypertension"] is not None:
        out["F57"] = (0.85 if profile_data["hypertension"] else 0.05, "PATIENT_PROFILE", "Reported hypertension history flag")
    if "clot" in profile_data and profile_data["clot"] is not None:
        out["F58"] = (0.90 if profile_data["clot"] else 0.0, "PATIENT_PROFILE", "Reported blood clot history flag")
    if "thyroid" in profile_data and profile_data["thyroid"] is not None:
        out["F59"] = (0.80 if profile_data["thyroid"] else 0.03, "PATIENT_PROFILE", "Reported thyroid disorder flag")
    if "family_history" in profile_data and profile_data["family_history"] is not None:
        out["F60"] = (1.0 if profile_data["family_history"] else 0.0, "PATIENT_PROFILE", "Reported family CVD history")

    # Diet questionnaire (F61-F65)
    for fid, key, invert in (
        ("F61", "sat_fat_freq", False),
        ("F62", "sugar_freq", False),
        ("F63", "veg_freq", True),
        ("F64", "alcohol_freq", False),
        ("F65", "omega3_freq", True),
    ):
        word = profile_data.get(key)
        if word in FREQ_MAP:
            score = (1.0 - FREQ_MAP[word]) if invert else FREQ_MAP[word]
            out[fid] = (round(score, 3), "PATIENT_PROFILE", f"Reported {key}={word}")

    # Smoking derivation (F66-F67)
    smoke_status = profile_data.get("smoke_status")
    if smoke_status in ("never", "former", "current"):
        cigs = float(profile_data.get("cigarettes_per_day") or 0.0)
        yrs = float(profile_data.get("years_smoked") or 0.0)
        if smoke_status == "current":
            intensity = min(cigs / 20.0, 1.0)
            pack_years_raw = min((cigs / 20.0) * yrs / 50.0, 1.0)
        elif smoke_status == "former":
            intensity = 0.0
            pack_years_raw = min((cigs / 20.0) * yrs / 50.0, 1.0) * 0.6
        else:
            intensity = 0.0
            pack_years_raw = 0.0
        out["F66"] = (round(intensity, 4), "DERIVED_FROM_REAL_INPUTS", f"Derived from smoke_status={smoke_status}")
        out["F67"] = (round(pack_years_raw, 4), "DERIVED_FROM_REAL_INPUTS", f"Derived from pack-years ({cigs}/d, {yrs}y)")

    return out


def build_patient_factor_provenance_list(
    user_id: int,
    profile_data: Optional[Mapping[str, Any]],
    profile_updated_at: Optional[float],
    channels: Mapping[str, Mapping[str, Any]],
    latest_telemetry_ts: Optional[float],
    processing_ts: Optional[float] = None,
    lab_panel: Optional[Mapping[str, Mapping[str, Any]]] = None,
    phase_e_summary: Optional[Mapping[str, Any]] = None,
    phase_f_summary: Optional[Mapping[str, Any]] = None,
    hardware_safety_validated: bool = False,
) -> Dict[str, Any]:
    """Build complete provenance entries for all 72 factor IDs without fabricating missing inputs."""
    now_ts = processing_ts if processing_ts is not None else time.time()
    profile_vals = _extract_profile_factor_values(profile_data)

    rhr_ch = channels.get("resting_heart_rate", {})
    hrv_ch = channels.get("hrv_rmssd", {})
    spo2_ch = channels.get("spo2", {})
    motion_ch = channels.get("motion_index", {})

    has_hr = (rhr_ch.get("n") or 0) > 0 and rhr_ch.get("mean") is not None
    has_hrv = (hrv_ch.get("n") or 0) > 0 and hrv_ch.get("mean") is not None
    has_spo2 = (spo2_ch.get("n") or 0) > 0 and spo2_ch.get("mean") is not None
    has_motion = (motion_ch.get("n") or 0) > 0

    sbp_entry = (lab_panel or {}).get("systolic_bp") or {}
    dbp_entry = (lab_panel or {}).get("diastolic_bp") or {}
    sbp_val = sbp_entry.get("value")
    dbp_val = dbp_entry.get("value")

    lab_reported_ids: List[str] = []
    factors_out: List[Dict[str, Any]] = []
    class_counts: Dict[str, int] = {}
    available_ids: List[str] = []
    measured_ids: List[str] = []
    reported_ids: List[str] = []
    derived_ids: List[str] = []
    unavailable_ids: List[str] = []
    current_scope_available_count = 0
    current_scope_unavailable_count = 0

    for fid in FACTOR_IDS:
        spec = FACTORS[fid]
        meta = _FACTOR_META_ROWS[fid]
        (
            phys_meaning,
            req_input,
            units,
            deriv_method,
            deps,
            upd_freq,
            default_class,
            default_val_status,
            hw_avail,
        ) = meta

        raw_val: Optional[float] = None
        norm_val: Optional[float] = None
        source_cat = "UNAVAILABLE"
        source_ref: Optional[str] = None
        obs_ts: Optional[float] = None
        qual_status = "UNAVAILABLE"
        avail_status = "MISSING_INPUT" if spec.active else "RETIRED"
        factor_class = default_class if spec.active else "retired"
        val_status = default_val_status
        uncertainty: Optional[Dict[str, Any]] = None

        if not spec.active:
            source_cat = "RETIRED"
            qual_status = "RETIRED"
            avail_status = "RETIRED"
            factor_class = "retired"
        elif fid in profile_vals:
            raw_val, source_cat, note = profile_vals[fid]
            norm_val = round(spec.normalize(float(raw_val)), 4)
            source_ref = f"profiles:user_{user_id}"
            obs_ts = profile_updated_at
            qual_status = "REPORTED"
            avail_status = "AVAILABLE"
            factor_class = "mathematically_derived" if source_cat == "DERIVED_FROM_REAL_INPUTS" else "patient_reported"
            uncertainty = {"note": note}
            available_ids.append(fid)
            if factor_class == "mathematically_derived":
                derived_ids.append(fid)
            else:
                reported_ids.append(fid)
        elif fid == "F16" and sbp_val is not None:
            raw_val = float(sbp_val)
            norm_val = round(spec.normalize(raw_val), 4)
            source_cat = "LABORATORY_REPORTED"
            source_ref = f"patient_lab_results:user_{user_id}:systolic_bp"
            obs_ts = sbp_entry.get("measured_at")
            qual_status = str(sbp_entry.get("freshness_status") or "FRESH")
            avail_status = "AVAILABLE"
            factor_class = "laboratory_reported"
            val_status = str(sbp_entry.get("validation_status") or "PATIENT_REPORTED_LAB")
            uncertainty = {"reference_text": sbp_entry.get("reference_text"), "abnormal_flag": sbp_entry.get("abnormal_flag")}
            available_ids.append(fid)
            lab_reported_ids.append(fid)
        elif fid == "F17" and dbp_val is not None:
            raw_val = float(dbp_val)
            norm_val = round(spec.normalize(raw_val), 4)
            source_cat = "LABORATORY_REPORTED"
            source_ref = f"patient_lab_results:user_{user_id}:diastolic_bp"
            obs_ts = dbp_entry.get("measured_at")
            qual_status = str(dbp_entry.get("freshness_status") or "FRESH")
            avail_status = "AVAILABLE"
            factor_class = "laboratory_reported"
            val_status = str(dbp_entry.get("validation_status") or "PATIENT_REPORTED_LAB")
            uncertainty = {"reference_text": dbp_entry.get("reference_text"), "abnormal_flag": dbp_entry.get("abnormal_flag")}
            available_ids.append(fid)
            lab_reported_ids.append(fid)
        elif fid == "F18" and sbp_val is not None and dbp_val is not None:
            raw_val = round(float(sbp_val) - float(dbp_val), 2)
            norm_val = round(spec.normalize(raw_val), 4)
            source_cat = "DERIVED_FROM_REAL_INPUTS"
            source_ref = f"derived_from:F16,F17:user_{user_id}"
            obs_ts = sbp_entry.get("measured_at") or dbp_entry.get("measured_at")
            qual_status = "DERIVED"
            avail_status = "AVAILABLE"
            factor_class = "mathematically_derived"
            val_status = "mathematically_derived_from_cuff_bp"
            available_ids.append(fid)
            derived_ids.append(fid)
        elif fid == "F19" and sbp_val is not None and dbp_val is not None:
            raw_val = round(float(dbp_val) + (float(sbp_val) - float(dbp_val)) / 3.0, 2)
            norm_val = round(spec.normalize(raw_val), 4)
            source_cat = "DERIVED_FROM_REAL_INPUTS"
            source_ref = f"derived_from:F16,F17:user_{user_id}"
            obs_ts = sbp_entry.get("measured_at") or dbp_entry.get("measured_at")
            qual_status = "DERIVED"
            avail_status = "AVAILABLE"
            factor_class = "mathematically_derived"
            val_status = "mathematically_derived_from_cuff_bp"
            available_ids.append(fid)
            derived_ids.append(fid)
        elif fid == "F22" and has_hrv:
            raw_val = float(hrv_ch["mean"])
            norm_val = round(spec.normalize(raw_val), 4)
            source_cat = "WEARABLE_HARDWARE" if hardware_safety_validated else "EXPERIMENTAL_GATED"
            source_ref = f"personal_baseline_state:user_{user_id}:hrv_rmssd"
            obs_ts = latest_telemetry_ts
            qual_status = "GOOD" if hardware_safety_validated else "EXPERIMENTAL_USB_BENCH_GATED"
            avail_status = "AVAILABLE" if hardware_safety_validated else "GATED_HARDWARE_SAFETY"
            factor_class = "derived"
            val_status = "validated_observation_available" if hardware_safety_validated else "phase_e_ecg_implemented_awaiting_hardware_validation"
            uncertainty = {"std": hrv_ch.get("std"), "n": hrv_ch.get("n")}
            available_ids.append(fid)
            measured_ids.append(fid)
        elif fid == "F26" and has_spo2:
            raw_val = float(spo2_ch["mean"])
            norm_val = round(spec.normalize(raw_val), 4)
            source_cat = "WEARABLE_HARDWARE" if hardware_safety_validated else "EXPERIMENTAL_GATED"
            source_ref = f"personal_baseline_state:user_{user_id}:spo2"
            obs_ts = latest_telemetry_ts
            qual_status = "GOOD" if hardware_safety_validated else "EXPERIMENTAL_UNCALIBRATED_GATED"
            avail_status = "AVAILABLE" if hardware_safety_validated else "GATED_UNCALIBRATED"
            factor_class = "derived"
            val_status = "validated_observation_available" if hardware_safety_validated else "phase_f_ppg_implemented_hardware_disabled_uncalibrated"
            uncertainty = {"std": spo2_ch.get("std"), "n": spo2_ch.get("n")}
            available_ids.append(fid)
            measured_ids.append(fid)
        else:
            factor_class = "currently_unavailable"
            if "phase_f_ppg" in default_val_status:
                avail_status = "HARDWARE_DISABLED_PPG_UNCALIBRATED"
            elif "phase_e_ecg" in default_val_status:
                avail_status = "GATED_AWAITING_HARDWARE_SAFETY"
            elif fid in ("F51", "F53"):
                avail_status = "OPTIONAL_INPUT_NOT_PROVIDED"
            elif fid in ("F39", "F40") and has_motion:
                avail_status = "RAW_IMU_ONLY_REQUIRES_STEP_CALIBRATION"
                source_ref = f"personal_baseline_state:user_{user_id}:motion_index"
                obs_ts = latest_telemetry_ts
            unavailable_ids.append(fid)

        class_counts[factor_class] = class_counts.get(factor_class, 0) + 1
        scope_tier = "current_scope" if fid in CURRENT_SCOPE_FACTOR_SET else "future_scope"
        if scope_tier == "current_scope":
            if avail_status in ("AVAILABLE", "GATED_HARDWARE_SAFETY", "GATED_UNCALIBRATED") and raw_val is not None:
                current_scope_available_count += 1
            elif spec.active:
                current_scope_unavailable_count += 1

        weight_summary = {
            b: {"weight": w, "direction": "risk-increasing" if d > 0 else "protective"}
            for b, (w, d) in spec.weights.items()
        }

        factors_out.append({
            "fid": fid,
            "name": spec.name,
            "category": spec.category,
            "active": spec.active,
            "scope_tier": scope_tier,
            "source_spec": spec.source,
            "physiological_meaning": phys_meaning,
            "required_input": req_input,
            "units": units,
            "valid_range": [spec.raw_min, spec.raw_max],
            "derivation_method": deriv_method,
            "dependencies": list(deps),
            "weights": weight_summary,
            "update_frequency": upd_freq,
            "validation_status": val_status,
            "hardware_available": hw_avail,
            "missing_data_behavior": "retired_zero_weight_placeholder" if not spec.active else "null_withheld_never_defaulted",
            "factor_class": factor_class,
            # Live provenance
            "value": raw_val,
            "normalized_value": norm_val,
            "source_category": source_cat,
            "source_reference": source_ref,
            "observation_timestamp": obs_ts,
            "processing_timestamp": now_ts,
            "quality_status": qual_status,
            "availability_status": avail_status,
            "algorithm_version": TWIN_ALGORITHM_VERSION,
            "uncertainty": uncertainty,
        })

    return {
        "total_factors": len(FACTOR_IDS),
        "active_factors": len(ACTIVE_FACTOR_IDS),
        "retired_factors": len(RETIRED_FACTOR_IDS),
        "retired_ids": list(RETIRED_FACTOR_IDS),
        "current_scope_count": len(CURRENT_SCOPE_FACTOR_IDS),
        "future_scope_count": len(FUTURE_SCOPE_FACTOR_IDS),
        "current_scope_available_count": current_scope_available_count,
        "current_scope_unavailable_count": current_scope_unavailable_count,
        "live_wearable_count": len(measured_ids),
        "live_wearable_ids": measured_ids,
        "lab_reported_count": len(lab_reported_ids),
        "lab_reported_ids": lab_reported_ids,
        "profile_count": len(reported_ids) + len(derived_ids),
        "reported_profile_ids": reported_ids,
        "derived_profile_ids": derived_ids,
        "available_factor_count": len(available_ids),
        "unavailable_count": len(unavailable_ids),
        "classification_counts": class_counts,
        "hardware_safety_gates": dict(HARDWARE_SAFETY_GATES),
        "weight_audit": get_weight_redistribution_audit(),
        "unavailable_note": (
            "70 active definitions define target architecture only; unavailable clinical/wearable factors "
            "remain null and are never populated with healthy defaults."
        ),
        "factors": factors_out,
    }


def evaluate_output_readiness(
    has_profile: bool,
    ingestion_stats: Mapping[str, Any],
    channels: Mapping[str, Mapping[str, Any]],
    twin_state_data: Optional[Mapping[str, Any]],
    latest_telemetry_ts: Optional[float],
    stale_after_seconds: float = 86400.0,
    lab_panel_summary: Optional[Mapping[str, Any]] = None,
    phase_e_summary: Optional[Mapping[str, Any]] = None,
    phase_f_summary: Optional[Mapping[str, Any]] = None,
    hardware_safety_validated: bool = False,
    spo2_calibration_validated: bool = False,
) -> Dict[str, Any]:
    """Evaluate explicit per-output readiness and data sufficiency (Phase D2.5 + Phase H)."""
    now_ts = time.time()
    is_stale = latest_telemetry_ts is None or (now_ts - float(latest_telemetry_ts)) > stale_after_seconds

    total_samples = int(ingestion_stats.get("total_samples") or 0)
    total_batches = int(ingestion_stats.get("total_batches") or 0)
    lead_off = int(ingestion_stats.get("lead_off_batches") or 0)
    saturated = int(ingestion_stats.get("saturated_batches") or 0)
    valid_ecg_batches = max(0, total_batches - lead_off - saturated)

    motion_ch = channels.get("motion_index", {})
    ecg_range_ch = channels.get("ecg_amplitude_range", {})
    hr_ch = channels.get("resting_heart_rate", {})
    hrv_ch = channels.get("hrv_rmssd", {})
    spo2_ch = channels.get("spo2", {})

    has_hr = (hr_ch.get("n") or 0) > 0
    has_hrv = (hrv_ch.get("n") or 0) > 0
    has_spo2 = (spo2_ch.get("n") or 0) > 0
    has_motion = (motion_ch.get("n") or 0) > 0 or total_batches > 0

    measured_channels: List[str] = []
    if total_samples > 0:
        measured_channels.append("ecg_raw_adc")
    if has_motion:
        measured_channels.append("imu_motion")
    if has_hr:
        measured_channels.append("resting_heart_rate")
    if has_hrv:
        measured_channels.append("hrv_rmssd")
    if has_spo2:
        measured_channels.append("spo2")

    unavailable_channels = [
        ch
        for ch in ("resting_heart_rate", "hrv_rmssd", "spo2", "battery", "skin_temperature (removed)")
        if ch not in measured_channels
    ]

    capable_of_biomarkers = twin_state_data is not None and (has_hr or has_hrv)
    global_status = (
        "READY"
        if capable_of_biomarkers
        else ("PARTIAL_HARDWARE_ONLY" if measured_channels else "INSUFFICIENT_DATA")
    )

    outputs: Dict[str, Dict[str, Any]] = {
        "technical_ecg_waveform": {
            "label": "Raw AD8232 ECG Stream (250 Hz ADC)",
            "domain": "technical",
            "status": "READY" if valid_ecg_batches > 0 else ("INVALID_SIGNAL" if total_batches > 0 else "INSUFFICIENT_DATA"),
            "inference_permitted": valid_ecg_batches > 0,
            "required_inputs": ["ad8232_ecg_adc_batches"],
            "available_inputs": ["ecg_raw_adc"] if total_samples > 0 else [],
            "missing_inputs": [] if total_samples > 0 else ["ad8232_ecg_adc_batches"],
            "invalid_inputs": [
                *(["lead_off_batches"] if lead_off > 0 else []),
                *(["saturated_batches"] if saturated > 0 else []),
            ],
            "stale_inputs": ["ecg_raw_adc"] if (total_samples > 0 and is_stale) else [],
            "model_available": True,
            "validation_requirement": "Hardware ADC capture only; not calibrated millivolts and not rhythm diagnosis.",
            "reason": (
                f"{valid_ecg_batches} non-faulted ECG batches stored ({lead_off} lead-off, {saturated} saturated excluded from stats)."
                if total_batches > 0
                else "No AD8232 ECG waveform batches stored yet."
            ),
        },
        "technical_motion_baseline": {
            "label": "MPU6050 Technical Motion Baseline",
            "domain": "technical",
            "status": motion_ch.get("status", "INSUFFICIENT_DATA"),
            "inference_permitted": (motion_ch.get("n") or 0) > 0,
            "required_inputs": ["mpu6050_accel_batches", "min_14_windows"],
            "available_inputs": ["motion_index", "accel_magnitude_mg"] if (motion_ch.get("n") or 0) > 0 else [],
            "missing_inputs": [] if (motion_ch.get("n") or 0) > 0 else ["mpu6050_accel_batches"],
            "invalid_inputs": [],
            "stale_inputs": ["imu_motion"] if ((motion_ch.get("n") or 0) > 0 and is_stale) else [],
            "model_available": True,
            "validation_requirement": "Technical movement/artifact context baseline; does not yield clinical sleep or fitness claims.",
            "reason": (
                f"Technical motion baseline {motion_ch.get('status')} with {motion_ch.get('n', 0)} valid window observations."
                if (motion_ch.get("n") or 0) > 0
                else "No valid MPU6050 motion windows assimilated yet."
            ),
        },
        "physiological_heart_rate": {
            "label": "Resting Heart Rate Baseline",
            "domain": "physiological",
            "status": (
                hr_ch.get("status", "INSUFFICIENT_DATA")
                if (has_hr and hardware_safety_validated)
                else ("GATED_HARDWARE_SAFETY" if (phase_e_summary or total_samples > 0) else "INSUFFICIENT_DATA")
            ),
            "inference_permitted": bool(hardware_safety_validated and hr_ch.get("status") == "READY" and has_hr),
            "required_inputs": ["validated_r_peak_heart_rate", "good_or_fair_signal_quality", "min_14_windows", "hardware_electrical_safety_validation"],
            "available_inputs": (
                (["resting_heart_rate"] if has_hr else [])
                + (["phase_e_provisional_hr"] if phase_e_summary else (["ecg_raw_adc"] if total_samples > 0 else []))
            ),
            "missing_inputs": (
                ([] if hardware_safety_validated else ["phase_g_hardware_electrical_safety_validation"])
                + ([] if has_hr else ["minimum_valid_hr_baseline_windows"])
            ),
            "invalid_inputs": [],
            "stale_inputs": ["resting_heart_rate"] if (has_hr and is_stale) else [],
            "model_available": True,
            "validation_requirement": "Phase E R-peak/HR engine implemented & MIT-BIH benchmarked; physiological baseline gated pending Phase G USB electrical safety validation.",
            "reason": (
                "Resting HR engine implemented (Phase E), awaiting Phase G physical hardware safety & clinical bench validation before populating physiological baselines."
                if not hardware_safety_validated
                else "Resting HR baseline active from validated ECG telemetry."
            ),
        },
        "physiological_hrv": {
            "label": "Autonomic HRV (RMSSD / SDNN) Baseline",
            "domain": "physiological",
            "status": (
                hrv_ch.get("status", "INSUFFICIENT_DATA")
                if (has_hrv and hardware_safety_validated)
                else ("GATED_HARDWARE_SAFETY" if (phase_e_summary or total_samples > 0) else "INSUFFICIENT_DATA")
            ),
            "inference_permitted": bool(hardware_safety_validated and hrv_ch.get("status") == "READY" and has_hrv),
            "required_inputs": ["validated_nn_intervals", "strict_good_signal_quality", "min_14_windows", "hardware_electrical_safety_validation"],
            "available_inputs": ["hrv_rmssd"] if has_hrv else (["phase_e_nn_intervals"] if phase_e_summary else []),
            "missing_inputs": (
                ([] if hardware_safety_validated else ["phase_g_hardware_electrical_safety_validation"])
                + ([] if has_hrv else ["minimum_valid_hrv_baseline_windows"])
            ),
            "invalid_inputs": [],
            "stale_inputs": ["hrv_rmssd"] if (has_hrv and is_stale) else [],
            "model_available": True,
            "validation_requirement": "Phase E RMSSD/SDNN/pNN50 engine implemented; baseline assimilation gated pending Phase G safety & artifact verification.",
            "reason": "HRV RMSSD/SDNN processing implemented (Phase E), gated until hardware electrical safety & clean >=300s recording validation complete.",
        },
        "physiological_spo2": {
            "label": "Peripheral Oxygen Saturation (SpO2)",
            "domain": "physiological",
            "status": "GATED_HARDWARE_DISABLED_AND_UNCALIBRATED",
            "inference_permitted": bool(hardware_safety_validated and spo2_calibration_validated and has_spo2),
            "required_inputs": ["max30102_optical_sensor", "spo2_reference_calibration_phase_g"],
            "available_inputs": ["spo2"] if has_spo2 else (["phase_f_software_pipeline"] if phase_f_summary else []),
            "missing_inputs": ["max30102_hardware_installation", "spo2_reference_calibration"],
            "invalid_inputs": [],
            "stale_inputs": [],
            "model_available": True,
            "validation_requirement": "Phase F R-ratio PPG/SpO2 software implemented; firmware PPG disabled by default after MAX30100 power fault.",
            "reason": "Phase F software ready, but optical PPG hardware is disabled and SpO2 calibration is incomplete.",
        },
        "laboratory_biomarker_panel": {
            "label": "Structured Clinical Laboratory Biomarker Panel",
            "domain": "biomarker",
            "status": (
                "READY"
                if (lab_panel_summary or {}).get("entered_count", 0) > 0
                else "AWAITING_LAB_ENTRY"
            ),
            "inference_permitted": (lab_panel_summary or {}).get("entered_count", 0) > 0,
            "required_inputs": ["patient_or_clinician_entered_lab_results"],
            "available_inputs": [
                k for k, v in ((lab_panel_summary or {}).get("panel") or {}).items() if v.get("value") is not None
            ],
            "missing_inputs": [
                k for k, v in ((lab_panel_summary or {}).get("panel") or {}).items() if v.get("value") is None
            ],
            "invalid_inputs": [],
            "stale_inputs": [
                k for k, v in ((lab_panel_summary or {}).get("panel") or {}).items() if v.get("freshness_status") == "STALE"
            ],
            "model_available": True,
            "validation_requirement": "Deterministic Friedewald/Sampson lipid analytics & provenance-tracked clinical lab records.",
            "reason": (
                f"{(lab_panel_summary or {}).get('entered_count', 0)} laboratory/cuff biomarker(s) recorded."
                if (lab_panel_summary or {}).get("entered_count", 0) > 0
                else "No clinical laboratory biomarker results entered yet; unentered labs remain null."
            ),
        },
        "biomarker_lipid_inflammatory_estimates": {
            "label": "Blood Biomarker Panel Estimates (TC, HDL, LDL, TG, CRP, D-Dimer)",
            "domain": "biomarker",
            "status": "INSUFFICIENT_DATA",
            "inference_permitted": False,
            "required_inputs": [
                "patient_laboratory_lipids_or_validated_nir_ppg",
                "validated_bp_or_profile_history",
                "validated_hr_hrv_spo2",
                "clinical_validation_study",
            ],
            "available_inputs": ["patient_profile"] if has_profile else [],
            "missing_inputs": ["nir_spectroscopy_F1_F8", "ppg_F9_F15", "bp_F16_F20", "hrv_F21_F25", "spo2_F26_F29", "clinical_validation"],
            "invalid_inputs": [],
            "stale_inputs": [],
            "model_available": False,
            "validation_requirement": (
                "Raw AD8232 ECG + MPU6050 cannot measure blood cholesterol, CRP, or D-Dimer; "
                "Chapter 6 heuristic equations lack clinical validation."
            ),
            "reason": (
                "Biomarker inference withheld: hardware cannot measure blood lipids/inflammation directly and "
                "required multimodal sensors plus clinical validation are absent."
            ),
        },
        "cardiovascular_risk_ml_model": {
            "label": "ML Cardiovascular Risk Model (XGBoost UCI Classifier)",
            "domain": "risk_model",
            "status": "INSUFFICIENT_DATA",
            "inference_permitted": False,
            "required_inputs": ["Age", "Sex", "RestingBP", "Cholesterol", "FastingBS", "MaxHR", "Oldpeak", "RestingECG", "ChestPainType", "ExerciseAngina", "ST_Slope"],
            "available_inputs": [
                *(["Age", "Sex"] if has_profile else []),
                *(["RestingBP"] if (((lab_panel_summary or {}).get("panel") or {}).get("systolic_bp") or {}).get("value") is not None else []),
                *(["Cholesterol"] if (((lab_panel_summary or {}).get("panel") or {}).get("total_cholesterol") or {}).get("value") is not None else []),
                *(["FastingBS"] if (((lab_panel_summary or {}).get("panel") or {}).get("fasting_glucose") or {}).get("value") is not None else []),
            ],
            "missing_inputs": [
                *([] if (((lab_panel_summary or {}).get("panel") or {}).get("systolic_bp") or {}).get("value") is not None else ["RestingBP"]),
                *([] if (((lab_panel_summary or {}).get("panel") or {}).get("total_cholesterol") or {}).get("value") is not None else ["Cholesterol"]),
                *([] if (((lab_panel_summary or {}).get("panel") or {}).get("fasting_glucose") or {}).get("value") is not None else ["FastingBS"]),
                "MaxHR",
                "Oldpeak",
                "RestingECG",
                "ChestPainType",
                "ExerciseAngina",
                "ST_Slope",
            ],
            "invalid_inputs": [],
            "stale_inputs": [],
            "model_available": True,
            "validation_requirement": "Trained on 918 clinical UCI EHR/stress-test rows (holdout AUC 0.9247); not externally validated on wearable data.",
            "reason": (
                "Inference blocked: wearable telemetry lacks stress-test & EHR inputs (ST_Slope, ChestPainType, Oldpeak); "
                "UCI holdout AUC does not transfer to raw AD8232 + MPU6050."
            ),
        },
    }

    return {
        "status": global_status,
        "capable_of_biomarker_inference": capable_of_biomarkers,
        "biomarker_clinical_validated": False,
        "hardware_safety_gates": {
            **HARDWARE_SAFETY_GATES,
            "hardware_electrical_safety_validated": hardware_safety_validated,
            "spo2_calibration_validated": spo2_calibration_validated,
        },
        "measured_channels": measured_channels,
        "unavailable_channels": unavailable_channels,
        "stale": is_stale,
        "outputs": outputs,
        "reason": (
            "Experimental twin snapshot present from supplied HR/HRV test channels (non-diagnostic research prototype; clinical validation pending)."
            if capable_of_biomarkers
            else (
                "Raw AD8232 ECG and MPU6050 IMU telemetry stored; validated HR/HRV (Phase E), SpO2 (MAX30100 disabled), "
                "and clinical biomarker validation are required before computing biomarker risk scores."
                if measured_channels
                else "No valid wearable telemetry uploaded yet."
            )
        ),
    }


def get_paginated_factor_provenance(
    db_target: Any,
    user_id: int,
    profile_data: Optional[Mapping[str, Any]],
    profile_updated_at: Optional[float],
    limit: int = 72,
    offset: int = 0,
    category: Optional[str] = None,
    factor_class: Optional[str] = None,
    scope: Optional[str] = None,
) -> Dict[str, Any]:
    """Shared bounded-pagination helper for patient and consented-doctor factor provenance."""
    from .lab_biomarkers import get_latest_lab_panel
    from .repository import TelemetryRepository
    from .state_persistence import StatePersistenceRepository

    safe_limit = min(max(int(limit), 1), 72)
    safe_offset = max(int(offset), 0)

    repo = StatePersistenceRepository(db_target=db_target)
    telemetry_repo = TelemetryRepository(db_target=db_target)
    baseline_adapter = repo.load_baseline_adapter(user_id)
    ingestion_stats = telemetry_repo.get_ingestion_stats(user_id)
    with db_target() as conn:
        lab_summary = get_latest_lab_panel(conn, user_id)
    lab_panel = lab_summary.get("panel")

    channels: Dict[str, Dict[str, Any]] = {}
    for feat in ("resting_heart_rate", "hrv_rmssd", "spo2", "motion_index"):
        st = baseline_adapter.tracker.stats.get(feat)
        n_obs = st.n if st else 0
        channels[feat] = {
            "mean": round(st.mean, 3) if st and n_obs > 0 else None,
            "std": round(st.std, 3) if st and n_obs >= 2 else None,
            "n": n_obs,
        }

    full = build_patient_factor_provenance_list(
        user_id=user_id,
        profile_data=profile_data,
        profile_updated_at=profile_updated_at,
        channels=channels,
        latest_telemetry_ts=ingestion_stats.get("latest_telemetry_ts"),
        lab_panel=lab_panel,
    )
    filtered = full["factors"]
    if category:
        cat_clean = category.strip().lower()
        filtered = [f for f in filtered if str(f["category"]).lower() == cat_clean]
    if factor_class:
        cls_clean = factor_class.strip().lower()
        filtered = [f for f in filtered if str(f["factor_class"]).lower() == cls_clean]
    if scope:
        scope_clean = scope.strip().lower()
        if scope_clean in ("current", "current_scope"):
            filtered = [f for f in filtered if f.get("scope_tier") == "current_scope"]
        elif scope_clean in ("future", "future_scope"):
            filtered = [f for f in filtered if f.get("scope_tier") == "future_scope"]

    page_items = filtered[safe_offset : safe_offset + safe_limit]
    return {
        "total_factors": full["total_factors"],
        "active_factors": full["active_factors"],
        "retired_factors": full["retired_factors"],
        "retired_ids": full["retired_ids"],
        "current_scope_count": full["current_scope_count"],
        "future_scope_count": full["future_scope_count"],
        "current_scope_available_count": full["current_scope_available_count"],
        "current_scope_unavailable_count": full["current_scope_unavailable_count"],
        "classification_counts": full["classification_counts"],
        "weight_audit": full["weight_audit"],
        "count": len(page_items),
        "total": len(filtered),
        "limit": safe_limit,
        "offset": safe_offset,
        "has_more": (safe_offset + len(page_items)) < len(filtered),
        "factors": page_items,
    }
