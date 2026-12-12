"""
ecg_qrs.py — Phase E3: Pan-Tompkins 250 Hz QRS / R-Peak, HR & HRV Engine
=========================================================================
Implements an established, deterministic Pan-Tompkins QRS detector adapted
for 250 Hz (and arbitrary 50-2000 Hz) single-lead ECG signals, coupled with
strict RR vs NN validation, heart-rate estimation, and short/standard HRV
extraction.

Scientific & clinical safeguards:
- Causal preprocessing and discontinuity masking (no fabricated peaks across gaps).
- Dual-signal adaptive thresholding (MWI + bandpass) with 200 ms refractory period,
  360 ms T-wave slope discrimination, and 1.66x RR missed-beat searchback.
- Explicit separation of raw RR intervals from artifact-filtered NN intervals.
- Never calculates standard or experimental HRV on 5-second telemetry batches.
- Returns None with explicit rejection reasons whenever quality or evidence
  requirements fail.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
import math
from typing import Any, Dict, List, Optional, Sequence, Tuple

import numpy as np
from scipy import signal

from .ecg_filtering import EcgFilterConfig, FILTER_VERSION, StatefulEcgFilter
from .ecg_sqi import (
    EcgSqiAssessment,
    EcgTimebaseAssessment,
    SQI_ALGORITHM_VERSION,
    assess_ecg_signal_quality,
    assess_ecg_timebase,
)
from .models import SignalQuality, TelemetryObservation


QRS_ALGORITHM_VERSION = "pan_tompkins_250hz_v1.0.0"

# Valid physiological beat-to-beat bounds (30 BPM to 240 BPM)
MIN_RR_MS = 250.0
MAX_RR_MS = 2000.0
# Strict NN bounds for resting/normal HRV (35 BPM to 200 BPM)
MIN_NN_MS = 300.0
MAX_NN_MS = 1800.0
# Malik/Task Force relative artifact filter (+/- 20% from local median)
NN_RELATIVE_ARTIFACT_TOL = 0.20


@dataclass
class DetectedRPeak:
    """Single localized QRS / R-peak event."""

    sample_index: int
    timestamp_s: float
    segment_id: int
    amplitude: float
    used_searchback: bool = False

    def to_dict(self) -> Dict[str, Any]:
        return asdict(self)


@dataclass
class HeartRateResult:
    """Derived Heart Rate measurement with quality & provenance gating."""

    bpm: Optional[float]
    instantaneous_bpm_series: List[float]
    eligible_interval_count: int
    total_interval_count: int
    confidence: float
    signal_quality: SignalQuality
    eligible: bool
    rejection_reason: Optional[str]
    algorithm_version: str = QRS_ALGORITHM_VERSION

    def to_dict(self) -> Dict[str, Any]:
        d = asdict(self)
        d["signal_quality"] = self.signal_quality.value
        return d


@dataclass
class HrvResult:
    """
    Derived HRV measurement distinguishing raw RR from validated NN intervals
    and experimental short windows (60-299s) from standard 5-minute (>=300s) HRV.
    """

    window_class: str  # "NONE" | "EXPERIMENTAL_SHORT_60S" | "STANDARD_5MIN_300S"
    window_duration_s: float
    is_standard_hrv: bool
    is_experimental_short: bool
    rmssd_ms: Optional[float]
    sdnn_ms: Optional[float]
    mean_nn_ms: Optional[float]
    pnn50_pct: Optional[float]
    raw_rr_count: int
    nn_count: int
    artifact_rejected_count: int
    artifact_rejection_rate: float
    signal_quality: SignalQuality
    eligible: bool
    rejection_reason: Optional[str]
    algorithm_version: str = QRS_ALGORITHM_VERSION

    def to_dict(self) -> Dict[str, Any]:
        d = asdict(self)
        d["signal_quality"] = self.signal_quality.value
        return d


@dataclass
class EcgAnalysisResult:
    """Complete Phase E signal analysis result for a window or recording session."""

    sample_rate_hz: float
    sample_count: int
    duration_seconds: float
    notch_hz: Optional[float]
    raw_samples: List[float]
    vis_filtered: List[float]
    qrs_filtered: List[float]
    r_peaks: List[DetectedRPeak]
    rr_intervals_ms: List[float]
    nn_intervals_ms: List[float]
    sqi_assessment: EcgSqiAssessment
    heart_rate: HeartRateResult
    hrv: HrvResult
    experimental_short_hrv: Optional[HrvResult] = None
    timebase: Optional[EcgTimebaseAssessment] = None
    algorithm_version: str = QRS_ALGORITHM_VERSION
    filter_version: str = FILTER_VERSION
    sqi_version: str = SQI_ALGORITHM_VERSION

    def to_dict(self, include_waveforms: bool = True, max_waveform_points: int = 15000) -> Dict[str, Any]:
        raw_out = self.raw_samples
        vis_out = self.vis_filtered
        step = 1
        if include_waveforms and len(raw_out) > max_waveform_points > 0:
            step = max(1, math.ceil(len(raw_out) / max_waveform_points))
            raw_out = raw_out[::step]
            vis_out = vis_out[::step]
        nom_dur = (
            self.timebase.nominal_duration_seconds
            if self.timebase is not None
            else (round(self.sample_count / self.sample_rate_hz, 3) if self.sample_rate_hz > 0 else 0.0)
        )
        return {
            "algorithm_version": self.algorithm_version,
            "filter_version": self.filter_version,
            "sqi_version": self.sqi_version,
            "sample_rate_hz": self.sample_rate_hz,
            "nominal_sample_rate_hz": (
                self.timebase.nominal_sample_rate_hz if self.timebase is not None else self.sample_rate_hz
            ),
            "effective_sample_rate_hz": (
                self.timebase.effective_sample_rate_hz if self.timebase is not None else self.sample_rate_hz
            ),
            "wall_effective_sample_rate_hz": (
                self.timebase.wall_effective_sample_rate_hz if self.timebase is not None else self.sample_rate_hz
            ),
            "device_effective_sample_rate_hz": (
                self.timebase.device_effective_sample_rate_hz if self.timebase is not None else None
            ),
            "sample_count": self.sample_count,
            "duration_seconds": round(self.duration_seconds, 3),
            "nominal_duration_seconds": nom_dur,
            "active_duration_seconds": (
                self.timebase.active_duration_seconds if self.timebase is not None else round(self.duration_seconds, 3)
            ),
            "wall_duration_seconds": (
                self.timebase.wall_duration_seconds if self.timebase is not None else round(self.duration_seconds, 3)
            ),
            "device_timestamp_span_seconds": (
                self.timebase.device_timestamp_span_seconds if self.timebase is not None else None
            ),
            "timebase": self.timebase.to_dict() if self.timebase is not None else None,
            "notch_hz": self.notch_hz,
            "downsample_step": step if include_waveforms else None,
            "raw_samples": raw_out if include_waveforms else [],
            "filtered_samples": vis_out if include_waveforms else [],
            "r_peaks": [p.to_dict() for p in self.r_peaks],
            "r_peak_count": len(self.r_peaks),
            "rr_intervals_ms": [round(x, 2) for x in self.rr_intervals_ms],
            "nn_intervals_ms": [round(x, 2) for x in self.nn_intervals_ms],
            "sqi": self.sqi_assessment.to_dict(),
            "heart_rate": self.heart_rate.to_dict(),
            "hrv": self.hrv.to_dict(),
            "experimental_short_hrv": self.experimental_short_hrv.to_dict() if self.experimental_short_hrv else None,
        }


def _five_point_derivative(qrs_sig: np.ndarray, fs: float) -> np.ndarray:
    """Pan-Tompkins 5-point derivative with causal 2-sample delay alignment."""
    n = len(qrs_sig)
    if n < 5:
        return np.zeros(n, dtype=np.float64)
    # y[n] = (fs/8)*(-x[n-2] - 2x[n-1] + 2x[n+1] + x[n+2])
    deriv = np.zeros(n, dtype=np.float64)
    deriv[2:-2] = (
        -qrs_sig[:-4]
        - 2.0 * qrs_sig[1:-3]
        + 2.0 * qrs_sig[3:-1]
        + qrs_sig[4:]
    ) * (fs / 8.0)
    return deriv


def _moving_window_integration(sq_sig: np.ndarray, fs: float) -> np.ndarray:
    """150 ms causal moving-window integrator."""
    win = max(3, int(round(0.150 * fs)))
    kernel = np.ones(win, dtype=np.float64) / float(win)
    # Causal convolution normalized without lookahead
    full = np.convolve(sq_sig, kernel, mode="full")
    return full[: len(sq_sig)]


def _refine_r_peak_index(
    vis_sig: np.ndarray,
    qrs_sig: np.ndarray,
    mwi_idx: int,
    fs: float,
    valid_mask: Optional[Sequence[bool]],
    expected_polarity: Optional[int],
) -> Tuple[int, float, int]:
    """
    Refine MWI peak back onto the true ECG R-peak apex inside `[mwi_idx - 160ms, mwi_idx + 40ms]`.
    Returns `(refined_idx, amplitude, polarity_sign)`.
    """
    n = len(vis_sig)
    left = max(0, mwi_idx - int(round(0.160 * fs)))
    right = min(n - 1, mwi_idx + int(round(0.040 * fs)))
    if valid_mask is not None:
        while left <= right and not valid_mask[left]:
            left += 1
        while right >= left and not valid_mask[right]:
            right -= 1
    if left > right:
        idx = max(0, min(n - 1, mwi_idx))
        amp = float(vis_sig[idx])
        return idx, amp, (1 if amp >= 0 else -1)

    seg = vis_sig[left : right + 1]
    if expected_polarity == 1:
        rel = int(np.argmax(seg))
    elif expected_polarity == -1:
        rel = int(np.argmin(seg))
    else:
        rel = int(np.argmax(np.abs(seg)))

    refined = left + rel
    amp = float(vis_sig[refined])
    # Fallback to qrs_sig extremum if vis_sig is essentially flat here
    if abs(amp) < 1e-6:
        qseg = qrs_sig[left : right + 1]
        refined = left + int(np.argmax(np.abs(qseg)))
        amp = float(vis_sig[refined])
    pol = 1 if amp >= 0 else -1
    return refined, amp, pol


def detect_r_peaks_pan_tompkins(
    vis_filtered: Sequence[float],
    qrs_filtered: Sequence[float],
    *,
    sample_rate_hz: float = 250.0,
    timestamps_s: Optional[Sequence[float]] = None,
    segment_ids: Optional[Sequence[int]] = None,
    valid_mask: Optional[Sequence[bool]] = None,
    start_timestamp_s: float = 0.0,
) -> List[DetectedRPeak]:
    """
    Detect QRS complexes / R-peaks using Pan-Tompkins adaptive dual thresholding
    with 200 ms refractory period, T-wave discrimination, and missed-beat searchback.
    """
    n = len(qrs_filtered)
    if n < max(25, int(sample_rate_hz * 0.6)):
        return []

    fs = float(sample_rate_hz)
    qrs_arr = np.asarray(qrs_filtered, dtype=np.float64)
    vis_arr = np.asarray(vis_filtered, dtype=np.float64) if len(vis_filtered) == n else qrs_arr

    deriv = _five_point_derivative(qrs_arr, fs)
    squared = deriv ** 2
    mwi = _moving_window_integration(squared, fs)

    # Zero masked transient / discontinuity zones before peak scanning
    if valid_mask is not None and len(valid_mask) == n:
        vm_arr = np.asarray(valid_mask, dtype=bool)
        mwi_scan = np.where(vm_arr, mwi, 0.0)
    else:
        vm_arr = np.ones(n, dtype=bool)
        mwi_scan = mwi

    # Candidate local peaks spaced at least 150 ms apart
    min_cand_dist = max(1, int(round(0.150 * fs)))
    cand_indices, _ = signal.find_peaks(mwi_scan, distance=min_cand_dist)
    if len(cand_indices) == 0:
        return []

    # Robust threshold initialization on first up-to-2.5s window (using 90th percentile signal
    # to avoid extreme startup transient artifacts blinding the detector)
    init_end = min(n, int(round(2.5 * fs)))
    init_mwi = mwi_scan[:init_end]
    init_qrs = np.abs(qrs_arr[:init_end])
    pos_mwi = init_mwi[init_mwi > 0]
    if len(pos_mwi) == 0:
        return []

    spki = 0.35 * float(np.percentile(pos_mwi, 90))
    npki = 0.50 * float(np.percentile(pos_mwi, 50))
    if spki <= npki:
        spki = max(float(np.max(pos_mwi)) * 0.35, 1e-6)
        npki = spki * 0.2

    pos_qrs = init_qrs[vm_arr[:init_end]]
    spkf = 0.35 * float(np.percentile(pos_qrs, 95)) if len(pos_qrs) > 0 else 1e-3
    npkf = 0.50 * float(np.percentile(pos_qrs, 50)) if len(pos_qrs) > 0 else 1e-4

    thr_i1 = npki + 0.25 * (spki - npki)
    thr_i2 = 0.5 * thr_i1
    thr_f1 = npkf + 0.25 * (spkf - npkf)
    thr_f2 = 0.5 * thr_f1

    refractory_samples = int(round(0.200 * fs))
    twave_samples = int(round(0.360 * fs))

    accepted_events: List[Tuple[int, float, int, float, bool]] = []  # (mwi_idx, mwi_val, qrs_slope_idx, slope, searchback)
    rr_recent_1: List[int] = []
    rr_recent_2: List[int] = []
    expected_polarity: Optional[int] = None

    last_mwi_idx: Optional[int] = None
    last_max_slope: float = 0.0
    last_seg_id: Optional[int] = None

    def _window_slope(idx: int) -> float:
        lo = max(0, idx - int(round(0.08 * fs)))
        hi = min(n - 1, idx + int(round(0.02 * fs)))
        return float(np.max(np.abs(deriv[lo : hi + 1])))

    def _update_rr(rr_samp: int) -> Tuple[float, float]:
        rr_recent_1.append(rr_samp)
        if len(rr_recent_1) > 8:
            rr_recent_1.pop(0)
        rr_avg1 = sum(rr_recent_1) / float(len(rr_recent_1))
        if 0.92 * rr_avg1 <= rr_samp <= 1.16 * rr_avg1 or len(rr_recent_2) < 2:
            rr_recent_2.append(rr_samp)
            if len(rr_recent_2) > 8:
                rr_recent_2.pop(0)
        rr_avg2 = sum(rr_recent_2) / float(len(rr_recent_2)) if rr_recent_2 else rr_avg1
        return rr_avg1, rr_avg2

    for ci in range(len(cand_indices)):
        idx = int(cand_indices[ci])
        if not vm_arr[idx]:
            continue
        seg_id = int(segment_ids[idx]) if segment_ids is not None and len(segment_ids) == n else 0
        if last_seg_id is not None and seg_id != last_seg_id:
            # Segment break: clear RR history cleanly across missing packet gap
            last_mwi_idx = None
            rr_recent_1.clear()
            rr_recent_2.clear()
        last_seg_id = seg_id

        peaki = float(mwi_scan[idx])
        # Bandpass local extremum around MWI integration window
        lo_bp = max(0, idx - int(round(0.150 * fs)))
        hi_bp = min(n - 1, idx + int(round(0.020 * fs)))
        peakf = float(np.max(np.abs(qrs_arr[lo_bp : hi_bp + 1])))
        slope = _window_slope(idx)

        if last_mwi_idx is not None and (idx - last_mwi_idx) < refractory_samples:
            continue

        # Searchback check for missed beat when gap > 1.66 * rr_avg2
        if last_mwi_idx is not None and rr_recent_2:
            rr_avg2 = sum(rr_recent_2) / float(len(rr_recent_2))
            if (idx - last_mwi_idx) > 1.66 * rr_avg2:
                # Scan earlier candidates between last_mwi_idx + refractory and idx - refractory
                sb_best_idx = None
                sb_best_val = -1.0
                for prev_ci in range(ci - 1, -1, -1):
                    p_idx = int(cand_indices[prev_ci])
                    if p_idx <= last_mwi_idx + refractory_samples:
                        break
                    if idx - p_idx < refractory_samples:
                        continue
                    p_seg = int(segment_ids[p_idx]) if segment_ids is not None and len(segment_ids) == n else 0
                    if p_seg != seg_id or not vm_arr[p_idx]:
                        continue
                    p_val = float(mwi_scan[p_idx])
                    p_lo = max(0, p_idx - int(round(0.150 * fs)))
                    p_hi = min(n - 1, p_idx + int(round(0.020 * fs)))
                    p_bp = float(np.max(np.abs(qrs_arr[p_lo : p_hi + 1])))
                    if p_val > thr_i2 and p_bp > thr_f2 and p_val > sb_best_val:
                        sb_best_val = p_val
                        sb_best_idx = p_idx
                if sb_best_idx is not None:
                    sb_slope = _window_slope(sb_best_idx)
                    sb_lo = max(0, sb_best_idx - int(round(0.150 * fs)))
                    sb_hi = min(n - 1, sb_best_idx + int(round(0.020 * fs)))
                    sb_bp = float(np.max(np.abs(qrs_arr[sb_lo : sb_hi + 1])))
                    spki = 0.25 * sb_best_val + 0.75 * spki
                    spkf = 0.25 * sb_bp + 0.75 * spkf
                    thr_i1 = npki + 0.25 * (spki - npki)
                    thr_i2 = 0.5 * thr_i1
                    thr_f1 = npkf + 0.25 * (spkf - npkf)
                    thr_f2 = 0.5 * thr_f1
                    _update_rr(sb_best_idx - last_mwi_idx)
                    last_mwi_idx = sb_best_idx
                    last_max_slope = sb_slope
                    accepted_events.append((sb_best_idx, sb_best_val, sb_best_idx, sb_slope, True))

        is_qrs = peaki >= thr_i1 and peakf >= thr_f1

        # T-wave discrimination within 200-360 ms of previous QRS
        if is_qrs and last_mwi_idx is not None and (idx - last_mwi_idx) <= twave_samples:
            if last_max_slope > 0 and slope < 0.5 * last_max_slope:
                is_qrs = False

        if is_qrs:
            spki = 0.125 * peaki + 0.875 * spki
            spkf = 0.125 * peakf + 0.875 * spkf
            if last_mwi_idx is not None:
                _update_rr(idx - last_mwi_idx)
            last_mwi_idx = idx
            last_max_slope = slope
            accepted_events.append((idx, peaki, idx, slope, False))
        else:
            npki = 0.125 * peaki + 0.875 * npki
            npkf = 0.125 * peakf + 0.875 * npkf
            # Guard against extreme early outlier freezing spki unrealistically high
            if peaki > 0 and spki > npki * 25.0 and len(accepted_events) == 0:
                spki = 0.85 * spki + 0.15 * peaki

        thr_i1 = npki + 0.25 * (spki - npki)
        thr_i2 = 0.5 * thr_i1
        thr_f1 = npkf + 0.25 * (spkf - npkf)
        thr_f2 = 0.5 * thr_f1

    # Refine each accepted QRS event to true fiducial R-peak apex
    peaks: List[DetectedRPeak] = []
    min_peak_sep = int(round(0.200 * fs))
    pol_votes = 0

    for mwi_idx, _, _, _, used_sb in accepted_events:
        ref_idx, amp, pol = _refine_r_peak_index(
            vis_arr, qrs_arr, mwi_idx, fs, vm_arr, expected_polarity
        )
        if peaks and (ref_idx - peaks[-1].sample_index) < min_peak_sep:
            continue
        pol_votes += pol
        if len(peaks) >= 3 and expected_polarity is None:
            expected_polarity = 1 if pol_votes >= 0 else -1

        seg_id = int(segment_ids[ref_idx]) if segment_ids is not None and len(segment_ids) == n else 0
        ts = (
            float(timestamps_s[ref_idx])
            if timestamps_s is not None and len(timestamps_s) == n
            else float(start_timestamp_s + (ref_idx / fs))
        )
        peaks.append(
            DetectedRPeak(
                sample_index=ref_idx,
                timestamp_s=round(ts, 4),
                segment_id=seg_id,
                amplitude=round(amp, 4),
                used_searchback=used_sb,
            )
        )

    return peaks


def extract_rr_and_nn_intervals(
    peaks: Sequence[DetectedRPeak],
    *,
    sample_rate_hz: float = 250.0,
) -> Tuple[List[float], List[float], List[bool]]:
    """
    Compute contiguous RR intervals (in ms) from R-peaks and partition into
    artifact-filtered NN intervals (`adjacent_pair_mask` tracks whether NN[i] and NN[i+1]
    remain contiguous for RMSSD calculation without bridging rejected beats!).
    """
    if len(peaks) < 2:
        return [], [], []

    raw_rr: List[float] = []
    # Track segment_id + peak pairs so artifact gaps break RMSSD adjacency
    raw_pairs: List[Tuple[int, float, bool]] = []  # (segment_id, rr_ms, phys_valid)

    for i in range(1, len(peaks)):
        p_prev = peaks[i - 1]
        p_curr = peaks[i]
        if p_curr.segment_id != p_prev.segment_id:
            # Discontinuity / packet gap: do not synthesize RR interval across gap
            continue
        dt_s = p_curr.timestamp_s - p_prev.timestamp_s
        if dt_s <= 0 and sample_rate_hz > 0:
            dt_s = (p_curr.sample_index - p_prev.sample_index) / sample_rate_hz
        rr_ms = dt_s * 1000.0
        raw_rr.append(rr_ms)
        phys_ok = MIN_NN_MS <= rr_ms <= MAX_NN_MS
        raw_pairs.append((p_curr.segment_id, rr_ms, phys_ok))

    phys_vals = [rr for _, rr, ok in raw_pairs if ok]
    if not phys_vals:
        return raw_rr, [], []

    nn_list: List[float] = []
    adjacent_valid: List[bool] = []
    prev_was_kept_in_same_seg = False
    prev_seg = None

    for idx, (seg_id, rr_ms, phys_ok) in enumerate(raw_pairs):
        if seg_id != prev_seg:
            prev_was_kept_in_same_seg = False
            prev_seg = seg_id

        if not phys_ok:
            prev_was_kept_in_same_seg = False
            continue

        # Local median window of surrounding physically plausible RRs
        lo = max(0, idx - 3)
        hi = min(len(raw_pairs), idx + 4)
        local_vals = [raw_pairs[j][1] for j in range(lo, hi) if raw_pairs[j][2] and raw_pairs[j][0] == seg_id]
        if len(local_vals) >= 2:
            loc_med = float(np.median(local_vals))
            if abs(rr_ms - loc_med) > NN_RELATIVE_ARTIFACT_TOL * loc_med:
                prev_was_kept_in_same_seg = False
                continue

        nn_list.append(round(rr_ms, 2))
        if len(nn_list) >= 2:
            adjacent_valid.append(prev_was_kept_in_same_seg)
        prev_was_kept_in_same_seg = True

    return raw_rr, nn_list, adjacent_valid


def compute_heart_rate(
    rr_intervals_ms: Sequence[float],
    sqi_assessment: EcgSqiAssessment,
) -> HeartRateResult:
    """Compute robust rolling Heart Rate (BPM) gated by SQI and interval count."""
    eligible_rr = [rr for rr in rr_intervals_ms if MIN_NN_MS <= rr <= MAX_NN_MS]
    inst_bpm = [round(60000.0 / rr, 2) for rr in eligible_rr]

    if not sqi_assessment.eligible_for_hr:
        return HeartRateResult(
            bpm=None,
            instantaneous_bpm_series=[],
            eligible_interval_count=len(eligible_rr),
            total_interval_count=len(rr_intervals_ms),
            confidence=0.0,
            signal_quality=sqi_assessment.sqi,
            eligible=False,
            rejection_reason=sqi_assessment.primary_rejection_reason or f"SQI={sqi_assessment.sqi.value} not eligible for HR",
        )

    if len(eligible_rr) < 3:
        return HeartRateResult(
            bpm=None,
            instantaneous_bpm_series=inst_bpm,
            eligible_interval_count=len(eligible_rr),
            total_interval_count=len(rr_intervals_ms),
            confidence=0.0,
            signal_quality=sqi_assessment.sqi,
            eligible=False,
            rejection_reason=f"REJ_INSUFFICIENT_INTERVALS (need >=3 RR intervals, got {len(eligible_rr)})",
        )

    # Reject single outlier spikes via median + MAD-consistent trimming
    arr = np.asarray(eligible_rr, dtype=np.float64)
    med = float(np.median(arr))
    inliers = arr[np.abs(arr - med) <= 0.25 * med]
    if len(inliers) < 2:
        inliers = arr
    mean_rr_ms = float(np.mean(inliers))
    bpm = round(60000.0 / mean_rr_ms, 1)

    cov = float(np.std(inliers) / mean_rr_ms) if mean_rr_ms > 0 else 1.0
    conf = round(max(0.1, min(1.0, sqi_assessment.score * (1.0 - min(0.6, cov)))), 3)

    return HeartRateResult(
        bpm=bpm,
        instantaneous_bpm_series=inst_bpm,
        eligible_interval_count=len(eligible_rr),
        total_interval_count=len(rr_intervals_ms),
        confidence=conf,
        signal_quality=sqi_assessment.sqi,
        eligible=True,
        rejection_reason=None,
    )


def compute_hrv(
    raw_rr_intervals_ms: Sequence[float],
    nn_intervals_ms: Sequence[float],
    adjacent_valid: Sequence[bool],
    sqi_assessment: EcgSqiAssessment,
    *,
    force_experimental_short: bool = False,
) -> HrvResult:
    """
    Compute HRV (RMSSD, SDNN, Mean NN, pNN50) over validated NN intervals.
    Strictly distinguishes <60s (rejected), 60-299s (experimental short), and >=300s (standard 5-min).
    """
    dur = float(sqi_assessment.duration_seconds)
    raw_cnt = len(raw_rr_intervals_ms)
    nn_cnt = len(nn_intervals_ms)
    rej_cnt = max(0, raw_cnt - nn_cnt)
    rej_rate = round(rej_cnt / float(raw_cnt), 4) if raw_cnt > 0 else 0.0

    if dur < 60.0:
        return HrvResult(
            window_class="NONE",
            window_duration_s=round(dur, 2),
            is_standard_hrv=False,
            is_experimental_short=False,
            rmssd_ms=None,
            sdnn_ms=None,
            mean_nn_ms=None,
            pnn50_pct=None,
            raw_rr_count=raw_cnt,
            nn_count=nn_cnt,
            artifact_rejected_count=rej_cnt,
            artifact_rejection_rate=rej_rate,
            signal_quality=sqi_assessment.sqi,
            eligible=False,
            rejection_reason=f"REJ_WINDOW_TOO_SHORT ({dur:.1f}s < 60s minimum; 5s batches never produce HRV)",
        )

    is_standard_win = dur >= 300.0 and not force_experimental_short
    win_class = "STANDARD_5MIN_300S" if is_standard_win else "EXPERIMENTAL_SHORT_60S"
    min_nn_req = 100 if is_standard_win else 20

    if not sqi_assessment.eligible_for_hrv_short or (is_standard_win and not sqi_assessment.eligible_for_hrv_standard):
        return HrvResult(
            window_class=win_class,
            window_duration_s=round(dur, 2),
            is_standard_hrv=False,
            is_experimental_short=(not is_standard_win),
            rmssd_ms=None,
            sdnn_ms=None,
            mean_nn_ms=None,
            pnn50_pct=None,
            raw_rr_count=raw_cnt,
            nn_count=nn_cnt,
            artifact_rejected_count=rej_cnt,
            artifact_rejection_rate=rej_rate,
            signal_quality=sqi_assessment.sqi,
            eligible=False,
            rejection_reason=sqi_assessment.primary_rejection_reason or f"REJ_QUALITY_GATING (SQI={sqi_assessment.sqi.value}, rest={sqi_assessment.rest_context_met})",
        )

    if nn_cnt < min_nn_req:
        return HrvResult(
            window_class=win_class,
            window_duration_s=round(dur, 2),
            is_standard_hrv=False,
            is_experimental_short=(not is_standard_win),
            rmssd_ms=None,
            sdnn_ms=None,
            mean_nn_ms=None,
            pnn50_pct=None,
            raw_rr_count=raw_cnt,
            nn_count=nn_cnt,
            artifact_rejected_count=rej_cnt,
            artifact_rejection_rate=rej_rate,
            signal_quality=sqi_assessment.sqi,
            eligible=False,
            rejection_reason=f"REJ_INSUFFICIENT_NN_INTERVALS ({nn_cnt} < {min_nn_req})",
        )

    if rej_rate > 0.25:
        return HrvResult(
            window_class=win_class,
            window_duration_s=round(dur, 2),
            is_standard_hrv=False,
            is_experimental_short=(not is_standard_win),
            rmssd_ms=None,
            sdnn_ms=None,
            mean_nn_ms=None,
            pnn50_pct=None,
            raw_rr_count=raw_cnt,
            nn_count=nn_cnt,
            artifact_rejected_count=rej_cnt,
            artifact_rejection_rate=rej_rate,
            signal_quality=sqi_assessment.sqi,
            eligible=False,
            rejection_reason=f"REJ_EXCESSIVE_ARTIFACT_RATE ({rej_rate*100:.1f}% > 25%)",
        )

    nn_arr = np.asarray(nn_intervals_ms, dtype=np.float64)
    mean_nn = float(round(float(np.mean(nn_arr)), 2))
    sdnn = float(round(float(np.std(nn_arr, ddof=1)), 2)) if nn_cnt >= 2 else None

    # Compute successive differences ONLY across strictly adjacent normal-to-normal beats
    succ_diffs: List[float] = []
    for i in range(1, nn_cnt):
        adj_ok = adjacent_valid[i - 1] if (i - 1) < len(adjacent_valid) else True
        if adj_ok:
            succ_diffs.append(float(nn_arr[i] - nn_arr[i - 1]))

    if len(succ_diffs) < max(5, min_nn_req // 4):
        return HrvResult(
            window_class=win_class,
            window_duration_s=round(dur, 2),
            is_standard_hrv=False,
            is_experimental_short=(not is_standard_win),
            rmssd_ms=None,
            sdnn_ms=sdnn,
            mean_nn_ms=mean_nn,
            pnn50_pct=None,
            raw_rr_count=raw_cnt,
            nn_count=nn_cnt,
            artifact_rejected_count=rej_cnt,
            artifact_rejection_rate=rej_rate,
            signal_quality=sqi_assessment.sqi,
            eligible=False,
            rejection_reason="REJ_INSUFFICIENT_ADJACENT_NN_PAIRS",
        )

    diff_arr = np.asarray(succ_diffs, dtype=np.float64)
    rmssd = float(round(math.sqrt(float(np.mean(diff_arr ** 2))), 2))
    pnn50 = float(round(100.0 * float(np.mean(np.abs(diff_arr) > 50.0)), 2))

    return HrvResult(
        window_class=win_class,
        window_duration_s=round(dur, 2),
        is_standard_hrv=is_standard_win,
        is_experimental_short=(not is_standard_win),
        rmssd_ms=rmssd,
        sdnn_ms=sdnn,
        mean_nn_ms=mean_nn,
        pnn50_pct=pnn50,
        raw_rr_count=raw_cnt,
        nn_count=nn_cnt,
        artifact_rejected_count=rej_cnt,
        artifact_rejection_rate=rej_rate,
        signal_quality=sqi_assessment.sqi,
        eligible=True,
        rejection_reason=None,
    )


def analyze_ecg_signal(
    samples: Sequence[float],
    *,
    sample_rate_hz: float = 250.0,
    ecg_unit: str = "adc_counts",
    notch_hz: Optional[float] = 50.0,
    is_lead_off: bool = False,
    is_saturated: bool = False,
    sequence_gaps: int = 0,
    motion_index: Optional[float] = None,
    motion_activity: Optional[str] = None,
    start_timestamp_s: float = 0.0,
) -> EcgAnalysisResult:
    """Analyze a single contiguous ECG sample array with causal filtering, SQI, QRS, HR, and HRV."""
    cfg = EcgFilterConfig(sample_rate_hz=sample_rate_hz, notch_hz=notch_hz)
    flt = StatefulEcgFilter(cfg)
    fres = flt.process_chunk(
        samples,
        start_timestamp=start_timestamp_s,
        sequence_gaps=sequence_gaps,
    )

    n = len(fres.raw_samples)
    peaks = detect_r_peaks_pan_tompkins(
        fres.vis_filtered,
        fres.qrs_filtered,
        sample_rate_hz=sample_rate_hz,
        valid_mask=fres.valid_mask,
        start_timestamp_s=start_timestamp_s,
    )
    raw_rr, nn_list, adj_valid = extract_rr_and_nn_intervals(peaks, sample_rate_hz=sample_rate_hz)

    sqi = assess_ecg_signal_quality(
        fres.raw_samples,
        fres.vis_filtered,
        fres.qrs_filtered,
        fres.baseline_wander,
        sample_rate_hz=sample_rate_hz,
        ecg_unit=ecg_unit,
        is_lead_off=is_lead_off,
        is_saturated_flag=is_saturated,
        sequence_gaps=sequence_gaps,
        motion_index=motion_index,
        motion_activity=motion_activity,
        rr_intervals_ms=raw_rr,
    )

    # Clear peaks if hardware fault (lead-off / saturated / flatline) invalidates waveform
    if sqi.is_lead_off or is_saturated or sqi.flatline_detected or sqi.saturated_fraction >= 0.02:
        peaks = []
        raw_rr = []
        nn_list = []
        adj_valid = []

    hr = compute_heart_rate(raw_rr, sqi)
    hrv = compute_hrv(raw_rr, nn_list, adj_valid, sqi)
    exp_short = (
        compute_hrv(raw_rr, nn_list, adj_valid, sqi, force_experimental_short=True)
        if sqi.duration_seconds >= 60.0 and hrv.is_standard_hrv
        else (hrv if hrv.is_experimental_short else None)
    )

    return EcgAnalysisResult(
        sample_rate_hz=sample_rate_hz,
        sample_count=n,
        duration_seconds=(n / sample_rate_hz) if sample_rate_hz > 0 else 0.0,
        notch_hz=notch_hz,
        raw_samples=fres.raw_samples,
        vis_filtered=fres.vis_filtered,
        qrs_filtered=fres.qrs_filtered,
        r_peaks=peaks,
        rr_intervals_ms=raw_rr,
        nn_intervals_ms=nn_list,
        sqi_assessment=sqi,
        heart_rate=hr,
        hrv=hrv,
        experimental_short_hrv=exp_short,
    )


def analyze_ecg_observations(
    observations: Sequence[TelemetryObservation],
    *,
    notch_hz: Optional[float] = 50.0,
) -> EcgAnalysisResult:
    """
    Analyze a chronologically ordered sequence of deduplicated TelemetryObservations
    across contiguous batches, preserving filter state across batch boundaries and
    breaking segments cleanly on sequence gaps or reboots.
    """
    if not observations:
        return analyze_ecg_signal([], notch_hz=notch_hz)

    ordered = sorted(observations, key=lambda o: (o.start_timestamp, o.sequence_number))
    first = ordered[0]
    fs = float(first.ecg_sample_rate or 250.0)
    unit = str(first.ecg_unit or "adc_counts")

    cfg = EcgFilterConfig(sample_rate_hz=fs, notch_hz=notch_hz)
    flt = StatefulEcgFilter(cfg)

    all_raw: List[float] = []
    all_vis: List[float] = []
    all_qrs: List[float] = []
    all_base: List[float] = []
    all_valid: List[bool] = []
    all_ts: List[float] = []
    all_seg: List[int] = []

    seg_id = 0
    prev_end: Optional[float] = None
    prev_sess: Optional[str] = None

    total_gaps = 0
    lead_off_samples = 0
    sat_samples = 0
    total_samples = 0
    motion_vals: List[float] = []
    motion_acts: List[str] = []

    for obs in ordered:
        samples = obs.ecg_samples or []
        m = len(samples)
        if m == 0:
            continue

        gap = int(obs.ecg_sequence_gaps or 0)
        reboot = bool(obs.device_reboot_detected)
        sess_changed = prev_sess is not None and obs.session_id != prev_sess
        time_jump = prev_end is not None and (
            (obs.start_timestamp - prev_end) > cfg.max_contiguous_gap_s
            or (obs.start_timestamp - prev_end) < -0.1
        )
        if prev_end is not None and (gap > 0 or reboot or sess_changed or time_jump):
            seg_id += 1

        fres = flt.process_chunk(
            samples,
            session_id=obs.session_id,
            start_timestamp=obs.start_timestamp,
            end_timestamp=obs.end_timestamp,
            sequence_gaps=gap,
            reboot_detected=reboot,
        )

        batch_span = max(obs.end_timestamp - obs.start_timestamp, m / fs)
        dt_step = batch_span / float(m)
        batch_fault = bool(obs.is_lead_off or obs.is_saturated)

        for i in range(m):
            all_raw.append(fres.raw_samples[i])
            all_vis.append(fres.vis_filtered[i])
            all_qrs.append(fres.qrs_filtered[i])
            all_base.append(fres.baseline_wander[i])
            all_valid.append(bool(fres.valid_mask[i] and not batch_fault))
            all_ts.append(obs.start_timestamp + (i * dt_step))
            all_seg.append(seg_id)

        total_gaps += gap
        total_samples += m
        if obs.is_lead_off:
            lead_off_samples += m
        if obs.is_saturated:
            sat_samples += m
        if obs.motion_index is not None and math.isfinite(obs.motion_index):
            motion_vals.append(float(obs.motion_index))
        if obs.motion_activity:
            motion_acts.append(str(obs.motion_activity))

        prev_end = obs.end_timestamp
        prev_sess = obs.session_id

    if not all_raw:
        return analyze_ecg_signal([], sample_rate_hz=fs, ecg_unit=unit, notch_hz=notch_hz)

    peaks = detect_r_peaks_pan_tompkins(
        all_vis,
        all_qrs,
        sample_rate_hz=fs,
        timestamps_s=all_ts,
        segment_ids=all_seg,
        valid_mask=all_valid,
        start_timestamp_s=ordered[0].start_timestamp,
    )
    raw_rr, nn_list, adj_valid = extract_rr_and_nn_intervals(peaks, sample_rate_hz=fs)

    mean_motion = (sum(motion_vals) / len(motion_vals)) if motion_vals else None
    dom_activity = max(set(motion_acts), key=motion_acts.count) if motion_acts else None
    any_lead_off = (lead_off_samples / float(total_samples)) >= 0.10 if total_samples > 0 else False
    any_sat = (sat_samples / float(total_samples)) >= 0.10 if total_samples > 0 else False

    sqi = assess_ecg_signal_quality(
        all_raw,
        all_vis,
        all_qrs,
        all_base,
        sample_rate_hz=fs,
        ecg_unit=unit,
        is_lead_off=any_lead_off,
        is_saturated_flag=any_sat,
        sequence_gaps=total_gaps,
        motion_index=mean_motion,
        motion_activity=dom_activity,
        rr_intervals_ms=raw_rr,
        timebase=(tb := assess_ecg_timebase(ordered, nominal_sample_rate_hz=fs, max_contiguous_gap_s=cfg.max_contiguous_gap_s)),
    )

    if sqi.is_lead_off or any_sat or sqi.flatline_detected or sqi.saturated_fraction >= 0.02 or (not tb.valid_for_physiology):
        peaks = []
        raw_rr = []
        nn_list = []
        adj_valid = []

    hr = compute_heart_rate(raw_rr, sqi)
    hrv = compute_hrv(raw_rr, nn_list, adj_valid, sqi)
    exp_short = (
        compute_hrv(raw_rr, nn_list, adj_valid, sqi, force_experimental_short=True)
        if sqi.duration_seconds >= 60.0 and hrv.is_standard_hrv
        else (hrv if hrv.is_experimental_short else None)
    )

    return EcgAnalysisResult(
        sample_rate_hz=fs,
        sample_count=total_samples,
        duration_seconds=(tb.active_duration_seconds if tb.active_duration_seconds > 0 else ((total_samples / fs) if fs > 0 else 0.0)),
        notch_hz=notch_hz,
        raw_samples=all_raw,
        vis_filtered=all_vis,
        qrs_filtered=all_qrs,
        r_peaks=peaks,
        rr_intervals_ms=raw_rr,
        nn_intervals_ms=nn_list,
        sqi_assessment=sqi,
        heart_rate=hr,
        hrv=hrv,
        experimental_short_hrv=exp_short,
        timebase=tb,
    )
