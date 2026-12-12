"""
ecg_sqi.py — Phase E2: Signal Quality Index & Motion-Aware Quality Gating
=========================================================================
Evaluates ECG telemetry suitability (`UNKNOWN`, `POOR`, `FAIR`, `GOOD`) using
all available hardware, continuity, spectral-noise, and MPU6050 motion signals.

Strict clinical & scientific safety rules:
- Lead-off OFF (`is_lead_off == False`) does NOT imply GOOD ECG by itself.
- ADC saturation, flatline, high noise, large packet gaps, or high physical
  motion prevent physiological HR/HRV acceptance with explicit rejection reasons.
- MPU6050 motion thresholds are explicitly labeled as experimental thresholds
  and reflect the 5 Hz BLE motion checkpoint constraint (do not claim full
  motion artifact cancellation).
"""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
import math
from typing import Any, Dict, List, Optional, Sequence

import numpy as np

from .models import SignalQuality, TelemetryObservation


SQI_ALGORITHM_VERSION = "ecg_sqi_v1.1.0"
TIMEBASE_RATE_TOLERANCE = 0.15  # +/-15% around nominal sample rate
TIMEBASE_BATCH_CV_MAX = 0.18

# Experimental MPU6050 motion thresholds at 5 Hz transmitted checkpoints
EXPERIMENTAL_MOTION_REST_MAX_INDEX = 0.05
EXPERIMENTAL_MOTION_SEVERE_INDEX = 0.15


@dataclass
class EcgTimebaseAssessment:
    """Validation of measured ECG sample rate & timestamps vs nominal firmware rate."""

    nominal_sample_rate_hz: float
    effective_sample_rate_hz: Optional[float]
    wall_effective_sample_rate_hz: Optional[float]
    device_effective_sample_rate_hz: Optional[float]
    nominal_duration_seconds: float
    active_duration_seconds: float
    wall_duration_seconds: float
    device_timestamp_span_seconds: Optional[float]
    pause_gap_seconds: float
    pause_interval_count: int
    missing_gap_count: int
    rate_ratio: Optional[float]
    batch_rate_cv: Optional[float]
    status: str
    valid_for_physiology: bool
    hrv_continuous_valid: bool
    rejection_reasons: List[str] = field(default_factory=list)

    def to_dict(self) -> Dict[str, Any]:
        return asdict(self)


def assess_ecg_timebase(
    observations: Sequence[TelemetryObservation],
    *,
    nominal_sample_rate_hz: float = 250.0,
    max_contiguous_gap_s: float = 0.35,
) -> EcgTimebaseAssessment:
    """
    Distinguish nominal firmware sample rate from measured active, wall, and
    device-clock rates across chronological ECG batches without interpolating samples.
    """
    ordered = sorted(
        [o for o in observations if len(o.ecg_samples or []) > 0],
        key=lambda o: (o.start_timestamp, o.sequence_number),
    )
    total_samples = sum(len(o.ecg_samples or []) for o in ordered)
    nominal_dur = (total_samples / nominal_sample_rate_hz) if nominal_sample_rate_hz > 0 else 0.0

    if not ordered or total_samples == 0:
        return EcgTimebaseAssessment(
            nominal_sample_rate_hz=round(float(nominal_sample_rate_hz), 3),
            effective_sample_rate_hz=None,
            wall_effective_sample_rate_hz=None,
            device_effective_sample_rate_hz=None,
            nominal_duration_seconds=round(nominal_dur, 3),
            active_duration_seconds=0.0,
            wall_duration_seconds=0.0,
            device_timestamp_span_seconds=None,
            pause_gap_seconds=0.0,
            pause_interval_count=0,
            missing_gap_count=0,
            rate_ratio=None,
            batch_rate_cv=None,
            status="INSUFFICIENT_TIMESTAMPS",
            valid_for_physiology=False,
            hrv_continuous_valid=False,
            rejection_reasons=["REJ_TIMEBASE_INSUFFICIENT_TIMESTAMPS"],
        )

    wall_dur = max(0.0, float(ordered[-1].end_timestamp) - float(ordered[0].start_timestamp))
    active_dur = 0.0
    batch_rates: List[float] = []
    pause_interval_count = 0
    inter_batch_gap_s = 0.0
    non_monotonic = False
    total_seq_gaps = 0

    prev_obs: Optional[TelemetryObservation] = None
    first_dev_ts: Optional[float] = None
    last_dev_ts: Optional[float] = None
    dev_monotonic = True

    for obs in ordered:
        n_b = len(obs.ecg_samples or [])
        dt_b = max(0.0, float(obs.end_timestamp) - float(obs.start_timestamp))
        active_dur += dt_b
        total_seq_gaps += max(0, int(getattr(obs, "ecg_sequence_gaps", 0) or 0))
        if dt_b >= 0.4 and n_b >= 25:
            batch_rates.append(float(n_b) / dt_b)

        if obs.device_timestamp is not None and math.isfinite(float(obs.device_timestamp)):
            dts = float(obs.device_timestamp)
            if first_dev_ts is None:
                first_dev_ts = dts
                last_dev_ts = dts
            elif obs.session_id == (prev_obs.session_id if prev_obs else obs.session_id) and not obs.device_reboot_detected:
                if last_dev_ts is not None and dts + 1.0 < last_dev_ts:
                    dev_monotonic = False
                last_dev_ts = dts

        if prev_obs is not None and obs.session_id == prev_obs.session_id and not obs.device_reboot_detected:
            gap = float(obs.start_timestamp) - float(prev_obs.end_timestamp)
            if gap < -0.25:
                non_monotonic = True
            elif gap > max_contiguous_gap_s:
                pause_interval_count += 1
                inter_batch_gap_s += gap

        prev_obs = obs

    pause_gap_seconds = max(inter_batch_gap_s, max(0.0, wall_dur - active_dur))
    dev_span = (
        round(last_dev_ts - first_dev_ts, 3)
        if (dev_monotonic and first_dev_ts is not None and last_dev_ts is not None and last_dev_ts > first_dev_ts)
        else None
    )

    eff_hz = round(total_samples / active_dur, 2) if active_dur > 0 else None
    wall_hz = round(total_samples / wall_dur, 2) if wall_dur > 0 else None
    dev_hz = round(total_samples / dev_span, 2) if (dev_span is not None and dev_span > 0) else None
    rate_ratio = (
        round(eff_hz / nominal_sample_rate_hz, 4)
        if (eff_hz is not None and nominal_sample_rate_hz > 0)
        else None
    )

    batch_rate_cv: Optional[float] = None
    max_batch_dev = 0.0
    if len(batch_rates) >= 2:
        br_arr = np.asarray(batch_rates, dtype=np.float64)
        br_mean = float(np.mean(br_arr))
        if br_mean > 0:
            batch_rate_cv = round(float(np.std(br_arr)) / br_mean, 4)
        if nominal_sample_rate_hz > 0:
            max_batch_dev = float(np.max(np.abs(br_arr / nominal_sample_rate_hz - 1.0)))

    reasons: List[str] = []
    if active_dur <= 0.0:
        reasons.append("REJ_TIMEBASE_INSUFFICIENT_TIMESTAMPS")
    else:
        if non_monotonic or (
            batch_rate_cv is not None
            and (batch_rate_cv > TIMEBASE_BATCH_CV_MAX or (batch_rate_cv > 0.12 and max_batch_dev > 0.25))
        ):
            reasons.append("REJ_TIMEBASE_IRREGULAR")
        if rate_ratio is None or abs(rate_ratio - 1.0) > TIMEBASE_RATE_TOLERANCE:
            reasons.append("REJ_TIMEBASE_RATE_MISMATCH")
        if total_seq_gaps > 0:
            reasons.append("REJ_TIMEBASE_MISSING_INTERVALS")
        if pause_interval_count > 0 or pause_gap_seconds > max(1.5, 0.10 * wall_dur):
            reasons.append("REJ_TIMEBASE_PAUSED_OR_GAPS")

    if "REJ_TIMEBASE_INSUFFICIENT_TIMESTAMPS" in reasons:
        status = "INSUFFICIENT_TIMESTAMPS"
    elif "REJ_TIMEBASE_IRREGULAR" in reasons:
        status = "IRREGULAR_TIMESTAMPS"
    elif "REJ_TIMEBASE_RATE_MISMATCH" in reasons:
        status = "DEGRADED_RATE"
    elif "REJ_TIMEBASE_MISSING_INTERVALS" in reasons:
        status = "MISSING_INTERVALS"
    elif "REJ_TIMEBASE_PAUSED_OR_GAPS" in reasons:
        status = "PAUSED_GAPS"
    else:
        status = "VALID_NOMINAL"

    valid_phys = len(reasons) == 0
    hrv_ok = valid_phys and pause_interval_count == 0 and total_seq_gaps == 0

    return EcgTimebaseAssessment(
        nominal_sample_rate_hz=round(float(nominal_sample_rate_hz), 3),
        effective_sample_rate_hz=eff_hz,
        wall_effective_sample_rate_hz=wall_hz,
        device_effective_sample_rate_hz=dev_hz,
        nominal_duration_seconds=round(nominal_dur, 3),
        active_duration_seconds=round(active_dur, 3),
        wall_duration_seconds=round(wall_dur, 3),
        device_timestamp_span_seconds=dev_span,
        pause_gap_seconds=round(pause_gap_seconds, 3),
        pause_interval_count=pause_interval_count,
        missing_gap_count=total_seq_gaps,
        rate_ratio=rate_ratio,
        batch_rate_cv=batch_rate_cv,
        status=status,
        valid_for_physiology=valid_phys,
        hrv_continuous_valid=hrv_ok,
        rejection_reasons=reasons,
    )


@dataclass
class EcgSqiAssessment:
    """Structured signal quality and physiological measurement eligibility report."""

    sqi: SignalQuality
    score: float
    sample_count: int
    duration_seconds: float
    # Fault & hardware checks
    is_lead_off: bool
    saturated_fraction: float
    flatline_detected: bool
    missing_gap_count: int
    # Signal characteristics
    amplitude_span: float
    qrs_band_rms: float
    hf_noise_rms: float
    baseline_drift_rms: float
    snr_db: Optional[float]
    # Motion context (MPU6050 5 Hz BLE checkpoints)
    motion_index: Optional[float]
    motion_activity: Optional[str]
    motion_degraded: bool
    rest_context_met: bool
    motion_threshold_status: str = "EXPERIMENTAL_5HZ_CHECKPOINT"
    # Eligibility flags (explicit per-output gating)
    eligible_for_hr: bool = False
    eligible_for_hrv_short: bool = False
    eligible_for_hrv_standard: bool = False
    rejection_reasons: List[str] = field(default_factory=list)
    primary_rejection_reason: Optional[str] = None
    algorithm_version: str = SQI_ALGORITHM_VERSION
    timebase_status: str = "VALID_NOMINAL"
    timebase_valid_for_physiology: bool = True

    def to_dict(self) -> Dict[str, Any]:
        d = asdict(self)
        d["sqi"] = self.sqi.value
        return d


def assess_ecg_signal_quality(
    raw_samples: Sequence[float],
    vis_filtered: Sequence[float],
    qrs_filtered: Sequence[float],
    baseline_wander: Sequence[float],
    *,
    sample_rate_hz: float = 250.0,
    ecg_unit: str = "adc_counts",
    is_lead_off: bool = False,
    is_saturated_flag: bool = False,
    sequence_gaps: int = 0,
    motion_index: Optional[float] = None,
    motion_activity: Optional[str] = None,
    rr_intervals_ms: Optional[Sequence[float]] = None,
    timebase: Optional[EcgTimebaseAssessment] = None,
) -> EcgSqiAssessment:
    """
    Compute comprehensive Signal Quality Index and explicit eligibility gates
    for a window of AD8232 ECG + MPU6050 telemetry.
    """
    n = len(raw_samples)
    nominal_duration_s = (n / sample_rate_hz) if sample_rate_hz > 0 else 0.0
    duration_s = (
        float(timebase.active_duration_seconds)
        if (timebase is not None and timebase.active_duration_seconds > 0)
        else nominal_duration_s
    )
    reasons: List[str] = []

    if n < max(25, int(sample_rate_hz * 0.5)):
        reasons.append("REJ_INSUFFICIENT_SAMPLES")
        return EcgSqiAssessment(
            sqi=SignalQuality.UNKNOWN,
            score=0.0,
            sample_count=n,
            duration_seconds=round(duration_s, 3),
            is_lead_off=bool(is_lead_off),
            saturated_fraction=0.0,
            flatline_detected=False,
            missing_gap_count=int(sequence_gaps),
            amplitude_span=0.0,
            qrs_band_rms=0.0,
            hf_noise_rms=0.0,
            baseline_drift_rms=0.0,
            snr_db=None,
            motion_index=motion_index,
            motion_activity=motion_activity,
            motion_degraded=False,
            rest_context_met=False,
            eligible_for_hr=False,
            eligible_for_hrv_short=False,
            eligible_for_hrv_standard=False,
            rejection_reasons=reasons,
            primary_rejection_reason=reasons[0],
        )

    raw_arr = np.asarray(raw_samples, dtype=np.float64)
    vis_arr = np.asarray(vis_filtered, dtype=np.float64) if len(vis_filtered) == n else raw_arr.copy()
    qrs_arr = np.asarray(qrs_filtered, dtype=np.float64) if len(qrs_filtered) == n else vis_arr.copy()
    base_arr = np.asarray(baseline_wander, dtype=np.float64) if len(baseline_wander) == n else np.zeros(n)

    # 1. Saturation inspection (centered 12-bit ADC rails +/-2048 or normalized rails +/-1.0)
    if ecg_unit == "adc_counts":
        sat_mask = (raw_arr <= -1980.0) | (raw_arr >= 1980.0)
        min_active_span = 18.0
    else:
        sat_mask = np.abs(raw_arr) >= 3.5
        min_active_span = 0.04

    sat_fraction = float(np.mean(sat_mask))
    is_sat = bool(is_saturated_flag or sat_fraction >= 0.02)

    # 2. Dynamic range & flatline check (look at AC filtered signal p99-p1 and raw span)
    ac_span = float(np.percentile(vis_arr, 99) - np.percentile(vis_arr, 1)) if n >= 10 else float(np.ptp(vis_arr))
    raw_span = float(np.ptp(raw_arr))
    # Flatline check: tiny variation or >75% near-zero derivative over 1s blocks
    diffs = np.abs(np.diff(raw_arr)) if n > 1 else np.array([0.0])
    flat_step_eps = 1.5 if ecg_unit == "adc_counts" else 0.002
    flat_diff_frac = float(np.mean(diffs <= flat_step_eps)) if len(diffs) > 0 else 1.0
    flatline = bool(ac_span < min_active_span or (flat_diff_frac >= 0.90 and ac_span < min_active_span * 2.5))

    # 3. Spectral SNR & noise estimation on filtered ECG (avoiding causal group-delay subtraction artifacts):
    # - Real ECG QRS waves are sparse/impulsive (high crest ratio p99 / MAD, typically 16-32 dB);
    #   pure Gaussian white noise has p99(|x|) / (1.4826 * median(|x|)) ~= 3.82 (~11.6 dB).
    qrs_rms = float(np.sqrt(np.mean(qrs_arr ** 2)))
    vis_rms = float(np.sqrt(np.mean(vis_arr ** 2)))
    qrs_abs = np.abs(qrs_arr)
    qrs_signal_peak = float(np.percentile(qrs_abs, 99)) if n >= 20 else float(np.max(qrs_abs))
    qrs_bg_mad = float(np.median(qrs_abs)) * 1.4826
    vis_hf_diff = np.diff(vis_arr) if n > 1 else np.array([0.0])
    hf_noise_rms = float(np.median(np.abs(vis_hf_diff))) * 1.4826 / math.sqrt(2.0)

    base_centered = base_arr - np.mean(base_arr)
    baseline_drift_rms = float(np.sqrt(np.mean(base_centered ** 2)))

    # Post-filter noise floor vs QRS peak amplitude
    noise_floor = max(qrs_bg_mad, hf_noise_rms, 1e-6)
    snr_ratio = max(qrs_signal_peak, vis_rms * 1.5, 1e-6) / noise_floor
    snr_db = float(round(20.0 * math.log10(snr_ratio), 2))

    # 4. Continuity & RR plausibility checks
    gaps = max(0, int(sequence_gaps))
    implausible_rr_frac = 0.0
    if rr_intervals_ms and len(rr_intervals_ms) > 0:
        bad_rr = sum(1 for rr in rr_intervals_ms if rr < 250.0 or rr > 2200.0)
        implausible_rr_frac = bad_rr / float(len(rr_intervals_ms))

    # 5. Motion-aware assessment (MPU6050 5 Hz checkpoints — experimental threshold)
    motion_degraded = False
    motion_severe = False
    rest_met = True
    if motion_index is not None and math.isfinite(motion_index):
        if motion_index > EXPERIMENTAL_MOTION_SEVERE_INDEX:
            motion_degraded = True
            motion_severe = True
            rest_met = False
        elif motion_index > EXPERIMENTAL_MOTION_REST_MAX_INDEX:
            motion_degraded = True
            rest_met = False
    elif motion_activity and motion_activity.lower() not in ("rest", "stationary", "sedentary", "unknown"):
        motion_degraded = True
        rest_met = False

    # 6. Hard rejection & score deduction
    score = 1.0
    if is_lead_off:
        reasons.append("REJ_LEAD_OFF")
        score = 0.0
    if is_sat:
        reasons.append("REJ_SATURATION")
        score = min(score, 0.1)
    if flatline:
        reasons.append("REJ_FLATLINE")
        score = min(score, 0.1)
    if gaps >= 3 or (duration_s > 0 and gaps / max(1.0, duration_s / 5.0) >= 2.0):
        reasons.append("REJ_PACKET_DISCONTINUITY")
        score -= 0.45
    elif gaps > 0:
        reasons.append("WARN_MINOR_PACKET_GAP")
        score -= 0.15

    if snr_db < 13.0 and not flatline and not is_lead_off and not is_sat:
        reasons.append("REJ_EXCESSIVE_NOISE")
        score -= 0.45
    elif snr_db < 16.5:
        reasons.append("WARN_MODERATE_NOISE")
        score -= 0.25

    if baseline_drift_rms > max(vis_rms * 4.5, 450.0 if ecg_unit == "adc_counts" else 1.5):
        reasons.append("WARN_BASELINE_INSTABILITY")
        score -= 0.20

    if motion_severe:
        reasons.append("REJ_MOTION_ARTIFACT_SEVERE")
        score -= 0.45
    elif motion_degraded:
        reasons.append("WARN_MOTION_MODERATE")
        score -= 0.20

    if implausible_rr_frac > 0.35:
        reasons.append("REJ_IMPLAUSIBLE_RR")
        score -= 0.40

    tb_valid = True
    tb_status = "VALID_NOMINAL"
    tb_hrv_ok = True
    if timebase is not None:
        tb_status = timebase.status
        tb_valid = bool(timebase.valid_for_physiology)
        tb_hrv_ok = bool(timebase.hrv_continuous_valid)
        if not tb_valid:
            for r in timebase.rejection_reasons:
                if r not in reasons:
                    reasons.append(r)
            score = min(score, 0.35)

    score = max(0.0, min(1.0, round(score, 3)))

    # Map score + hard faults to SQI class
    hard_fault = (
        is_lead_off
        or is_sat
        or flatline
        or ("REJ_EXCESSIVE_NOISE" in reasons)
        or ("REJ_IMPLAUSIBLE_RR" in reasons)
        or ("REJ_PACKET_DISCONTINUITY" in reasons)
        or (not tb_valid)
        or motion_severe
    )
    if hard_fault or score < 0.40:
        sqi = SignalQuality.POOR
    elif score >= 0.78 and not motion_degraded and gaps == 0:
        sqi = SignalQuality.GOOD
    else:
        sqi = SignalQuality.FAIR

    eligible_hr = tb_valid and sqi in (SignalQuality.GOOD, SignalQuality.FAIR) and duration_s >= 3.0
    eligible_hrv_short = (
        tb_valid
        and tb_hrv_ok
        and sqi == SignalQuality.GOOD
        and duration_s >= 60.0
        and gaps == 0
        and rest_met
        and not is_lead_off
        and not is_sat
    )
    eligible_hrv_standard = (
        tb_valid
        and tb_hrv_ok
        and sqi == SignalQuality.GOOD
        and duration_s >= 300.0
        and gaps == 0
        and rest_met
        and not is_lead_off
        and not is_sat
    )

    if not reasons and sqi == SignalQuality.GOOD:
        primary_reason = None
    elif reasons:
        primary_reason = reasons[0]
    else:
        primary_reason = None

    return EcgSqiAssessment(
        sqi=sqi,
        score=score,
        sample_count=n,
        duration_seconds=round(duration_s, 3),
        is_lead_off=bool(is_lead_off),
        saturated_fraction=round(sat_fraction, 4),
        flatline_detected=flatline,
        missing_gap_count=gaps,
        amplitude_span=round(ac_span if ac_span > 0 else raw_span, 3),
        qrs_band_rms=round(qrs_rms, 3),
        hf_noise_rms=round(hf_noise_rms, 3),
        baseline_drift_rms=round(baseline_drift_rms, 3),
        snr_db=snr_db,
        motion_index=motion_index,
        motion_activity=motion_activity,
        motion_degraded=motion_degraded,
        rest_context_met=rest_met,
        eligible_for_hr=eligible_hr,
        eligible_for_hrv_short=eligible_hrv_short,
        eligible_for_hrv_standard=eligible_hrv_standard,
        rejection_reasons=reasons,
        primary_rejection_reason=primary_reason,
        timebase_status=tb_status,
        timebase_valid_for_physiology=tb_valid,
    )
