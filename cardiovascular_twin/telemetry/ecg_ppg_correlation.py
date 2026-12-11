"""
ecg_ppg_correlation.py — Phase F: Synchronized ECG vs PPG Consistency Analysis
==============================================================================
Compares overlapping ECG-derived Heart Rate (Phase E) and PPG-derived Pulse Rate
(Phase F) along with signal quality and MPU6050 motion context.

Scientific & clinical safety rules:
- Explicitly records disagreement magnitude, quality gap, and timestamp overlap.
- Never diagnoses arrhythmias or medical conditions from ECG/PPG disagreement.
- Never estimates arterial blood pressure from Pulse Arrival Time (PAT/PTT) without
  a separately validated calibration protocol (`blood_pressure_pat_status = BLOCKED_UNVALIDATED`).
"""

from __future__ import annotations

from dataclasses import asdict, dataclass
from typing import Any, Dict, Optional


CORRELATION_VERSION = "ecg_ppg_corr_v1.0.0"

AGREED_MAX_DELTA_BPM = 5.0
MILD_DIFF_MAX_DELTA_BPM = 12.0


@dataclass
class EcgPpgCorrelationResult:
    session_id: str
    overlap_start_s: Optional[float]
    overlap_end_s: Optional[float]
    overlap_duration_s: float
    ecg_hr_bpm: Optional[float]
    ppg_pulse_rate_bpm: Optional[float]
    hr_pr_delta_bpm: Optional[float]
    agreement_status: str  # "AGREED" | "MILD_DIFFERENCE" | "DISCORDANT" | "UNAVAILABLE"
    ecg_sqi: str
    ppg_sqi: str
    motion_index: Optional[float]
    motion_degraded: bool
    notes: str
    blood_pressure_pat_status: str = "BLOCKED_UNVALIDATED"
    algorithm_version: str = CORRELATION_VERSION

    def to_dict(self) -> Dict[str, Any]:
        return asdict(self)


def compute_ecg_ppg_correlation(
    *,
    session_id: str,
    ecg_window_start: Optional[float],
    ecg_window_end: Optional[float],
    ecg_hr_bpm: Optional[float],
    ecg_sqi: str,
    ppg_window_start: Optional[float],
    ppg_window_end: Optional[float],
    ppg_pr_bpm: Optional[float],
    ppg_sqi: str,
    motion_index: Optional[float] = None,
) -> EcgPpgCorrelationResult:
    """Compare overlapping ECG heart rate and PPG pulse rate without clinical diagnosis."""
    if (
        ecg_window_start is None
        or ecg_window_end is None
        or ppg_window_start is None
        or ppg_window_end is None
    ):
        return EcgPpgCorrelationResult(
            session_id=session_id,
            overlap_start_s=None,
            overlap_end_s=None,
            overlap_duration_s=0.0,
            ecg_hr_bpm=ecg_hr_bpm,
            ppg_pulse_rate_bpm=ppg_pr_bpm,
            hr_pr_delta_bpm=None,
            agreement_status="UNAVAILABLE",
            ecg_sqi=ecg_sqi,
            ppg_sqi=ppg_sqi,
            motion_index=motion_index,
            motion_degraded=bool(motion_index is not None and motion_index > 0.15),
            notes="Both ECG and PPG telemetry windows are required for correlation.",
        )

    ov_start = max(float(ecg_window_start), float(ppg_window_start))
    ov_end = min(float(ecg_window_end), float(ppg_window_end))
    ov_dur = max(0.0, ov_end - ov_start)
    motion_bad = bool(motion_index is not None and motion_index > 0.15)

    if ov_dur <= 0.0:
        return EcgPpgCorrelationResult(
            session_id=session_id,
            overlap_start_s=round(ov_start, 3),
            overlap_end_s=round(ov_end, 3),
            overlap_duration_s=0.0,
            ecg_hr_bpm=ecg_hr_bpm,
            ppg_pulse_rate_bpm=ppg_pr_bpm,
            hr_pr_delta_bpm=None,
            agreement_status="UNAVAILABLE",
            ecg_sqi=ecg_sqi,
            ppg_sqi=ppg_sqi,
            motion_index=motion_index,
            motion_degraded=motion_bad,
            notes="ECG and PPG windows do not temporally overlap.",
        )

    if ecg_hr_bpm is None or ppg_pr_bpm is None:
        return EcgPpgCorrelationResult(
            session_id=session_id,
            overlap_start_s=round(ov_start, 3),
            overlap_end_s=round(ov_end, 3),
            overlap_duration_s=round(ov_dur, 3),
            ecg_hr_bpm=ecg_hr_bpm,
            ppg_pulse_rate_bpm=ppg_pr_bpm,
            hr_pr_delta_bpm=None,
            agreement_status="UNAVAILABLE",
            ecg_sqi=ecg_sqi,
            ppg_sqi=ppg_sqi,
            motion_index=motion_index,
            motion_degraded=motion_bad,
            notes="One or both modalities failed signal-quality gating in the overlapping window.",
        )

    delta = round(abs(float(ecg_hr_bpm) - float(ppg_pr_bpm)), 2)
    if delta <= AGREED_MAX_DELTA_BPM:
        status = "AGREED"
        note = "ECG heart rate and PPG pulse rate agree within <= 5.0 BPM (technical parity only)."
    elif delta <= MILD_DIFF_MAX_DELTA_BPM:
        status = "MILD_DIFFERENCE"
        note = (
            "Moderate ECG-to-PPG rate difference (5-12 BPM); review signal quality or motion "
            "artifacts without inferring clinical diagnosis."
        )
    else:
        status = "DISCORDANT"
        note = (
            "Large ECG-to-PPG discrepancy (> 12 BPM); typically indicates motion, poor contact, "
            "or sensor SQI mismatch. Not a clinical diagnosis."
        )

    return EcgPpgCorrelationResult(
        session_id=session_id,
        overlap_start_s=round(ov_start, 3),
        overlap_end_s=round(ov_end, 3),
        overlap_duration_s=round(ov_dur, 3),
        ecg_hr_bpm=round(float(ecg_hr_bpm), 1),
        ppg_pulse_rate_bpm=round(float(ppg_pr_bpm), 1),
        hr_pr_delta_bpm=delta,
        agreement_status=status,
        ecg_sqi=ecg_sqi,
        ppg_sqi=ppg_sqi,
        motion_index=motion_index,
        motion_degraded=motion_bad,
        notes=note,
    )
