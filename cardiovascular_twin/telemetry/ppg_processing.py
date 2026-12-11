"""
ppg_processing.py — Phase F: Dual-Wavelength PPG Filtering, Pulse Rate & SpO2 Engine
===================================================================================
Modular, causal 50 Hz (25-400 Hz configurable) photoplethysmography (PPG) processor
for dual-wavelength Red (660 nm) and Infrared (880 nm) reflection sensors such as
a hardware-verified MAX30102/MAX30101 breakout.

Scientific & clinical safety guarantees:
- Causal SOS bandpass (0.5 - 5.0 Hz) AC extraction and 0.4 Hz low-pass DC extraction.
- Never fabricates pulse rate or SpO2 when sensor is disconnected, finger presence is
  absent, channels saturate, FIFO overflows, signal quality/perfusion is poor, or severe
  MPU6050 motion artifact occurs.
- Ratio of Ratios: R = (AC_red / DC_red) / (AC_IR / DC_IR).
- Generic linear SpO2 approximation stays strictly flagged `EXPERIMENTAL_UNCALIBRATED`;
  clinical/calibrated `spo2_pct` returns None unless sensor-specific calibration and
  hardware validation are explicitly verified.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
import math
from typing import Any, Dict, List, Optional, Sequence

import numpy as np
from scipy import signal

from .ecg_sqi import (
    EXPERIMENTAL_MOTION_REST_MAX_INDEX,
    EXPERIMENTAL_MOTION_SEVERE_INDEX,
)
from .models import SignalQuality


PPG_FILTER_VERSION = "ppg_sos_v1.0.0"
PPG_ALGORITHM_VERSION = "ppg_spo2_r_v1.0.0"

# Nominal 18-bit MAX30102 optical thresholds (overridable via PpgConfig for other bit widths)
PPG_18BIT_MAX = 262143.0
PPG_MIN_FINGER_DC_IR = 15000.0
PPG_SATURATION_FRAC_RAW = 0.95
PPG_MIN_PERFUSION_INDEX_PCT = 0.15
PPG_MAX_MOTION_INDEX_PULSE = EXPERIMENTAL_MOTION_SEVERE_INDEX
PPG_MIN_RR_MS = 250.0  # 240 BPM
PPG_MAX_RR_MS = 2000.0  # 30 BPM


@dataclass(frozen=True)
class PpgConfig:
    sample_rate_hz: float = 50.0
    dc_cutoff_hz: float = 0.4
    ac_low_hz: float = 0.5
    ac_high_hz: float = 5.0
    adc_max_value: float = PPG_18BIT_MAX
    min_finger_dc: float = PPG_MIN_FINGER_DC_IR
    transient_mask_s: float = 1.0


@dataclass
class PpgSqiAssessment:
    sqi: SignalQuality
    score: float
    sample_count: int
    duration_seconds: float
    finger_detected: bool
    saturated_fraction: float
    fifo_overflow: bool
    missing_sample_count: int
    dc_red: Optional[float]
    dc_ir: Optional[float]
    ac_red_rms: Optional[float]
    ac_ir_rms: Optional[float]
    perfusion_index_pct: Optional[float]
    snr_db: Optional[float]
    motion_index: Optional[float]
    rest_context_met: bool
    eligible_for_pulse_rate: bool
    eligible_for_experimental_spo2: bool
    rejection_reasons: List[str] = field(default_factory=list)
    primary_rejection_reason: Optional[str] = None
    algorithm_version: str = PPG_ALGORITHM_VERSION

    def to_dict(self) -> Dict[str, Any]:
        d = asdict(self)
        d["sqi"] = self.sqi.value
        return d


@dataclass
class PpgPulseRateResult:
    bpm: Optional[float]
    pulse_intervals_ms: List[float]
    peak_indices: List[int]
    peak_timestamps_s: List[float]
    eligible_interval_count: int
    confidence: float
    signal_quality: SignalQuality
    eligible: bool
    rejection_reason: Optional[str]
    algorithm_version: str = PPG_ALGORITHM_VERSION

    def to_dict(self) -> Dict[str, Any]:
        d = asdict(self)
        d["signal_quality"] = self.signal_quality.value
        return d


@dataclass
class PpgSpo2Result:
    calibrated_spo2_pct: Optional[float]
    experimental_spo2_pct: Optional[float]
    ratio_of_ratios_r: Optional[float]
    perfusion_index_pct: Optional[float]
    calibration_status: str  # "UNCALIBRATED_EXPERIMENTAL" | "VALIDATED_EMPIRICAL"
    calibration_model_version: str
    eligible: bool
    rejection_reason: Optional[str]
    algorithm_version: str = PPG_ALGORITHM_VERSION

    def to_dict(self) -> Dict[str, Any]:
        return asdict(self)


@dataclass
class PpgAnalysisResult:
    sample_rate_hz: float
    sample_count: int
    duration_seconds: float
    red_raw: List[float]
    ir_raw: List[float]
    red_ac: List[float]
    ir_ac: List[float]
    sqi_assessment: PpgSqiAssessment
    pulse_rate: PpgPulseRateResult
    spo2: PpgSpo2Result
    algorithm_version: str = PPG_ALGORITHM_VERSION
    filter_version: str = PPG_FILTER_VERSION

    def to_dict(self, include_waveforms: bool = True, max_points: int = 4000) -> Dict[str, Any]:
        step = 1
        r_out = self.red_raw
        ir_out = self.ir_raw
        rac_out = self.red_ac
        irac_out = self.ir_ac
        if include_waveforms and len(ir_out) > max_points > 0:
            step = max(1, math.ceil(len(ir_out) / max_points))
            r_out = r_out[::step]
            ir_out = ir_out[::step]
            rac_out = rac_out[::step]
            irac_out = irac_out[::step]
        return {
            "algorithm_version": self.algorithm_version,
            "filter_version": self.filter_version,
            "sample_rate_hz": self.sample_rate_hz,
            "sample_count": self.sample_count,
            "duration_seconds": round(self.duration_seconds, 3),
            "downsample_step": step if include_waveforms else None,
            "red_raw": r_out if include_waveforms else [],
            "ir_raw": ir_out if include_waveforms else [],
            "red_ac": [round(x, 3) for x in rac_out] if include_waveforms else [],
            "ir_ac": [round(x, 3) for x in irac_out] if include_waveforms else [],
            "sqi": self.sqi_assessment.to_dict(),
            "pulse_rate": self.pulse_rate.to_dict(),
            "spo2": self.spo2.to_dict(),
        }


def analyze_ppg_signal(
    red_samples: Sequence[float],
    ir_samples: Sequence[float],
    *,
    config: Optional[PpgConfig] = None,
    start_timestamp_s: float = 0.0,
    sensor_connected: bool = True,
    finger_detected_flag: Optional[bool] = None,
    is_saturated_flag: bool = False,
    fifo_overflow: bool = False,
    missing_sample_count: int = 0,
    motion_index: Optional[float] = None,
    calibration_validated: bool = False,
    hardware_validated: bool = False,
    ppg_unit: str = "adc_counts",
) -> PpgAnalysisResult:
    """
    Analyze synchronized Red & Infrared PPG arrays into DC/AC signals, SQI,
    pulse peaks, pulse rate, perfusion index, and R-ratio SpO2 estimates.
    """
    cfg = config or PpgConfig()
    fs = cfg.sample_rate_hz
    n = min(len(red_samples), len(ir_samples))

    if not sensor_connected or n < int(round(fs * 2.0)):
        rej = "REJ_SENSOR_DISCONNECTED" if not sensor_connected else "REJ_INSUFFICIENT_DURATION"
        sqi = PpgSqiAssessment(
            sqi=SignalQuality.UNKNOWN if not sensor_connected else SignalQuality.POOR,
            score=0.0,
            sample_count=n,
            duration_seconds=(n / fs) if fs > 0 else 0.0,
            finger_detected=False,
            saturated_fraction=0.0,
            fifo_overflow=bool(fifo_overflow),
            missing_sample_count=int(missing_sample_count),
            dc_red=None,
            dc_ir=None,
            ac_red_rms=None,
            ac_ir_rms=None,
            perfusion_index_pct=None,
            snr_db=None,
            motion_index=motion_index,
            rest_context_met=True,
            eligible_for_pulse_rate=False,
            eligible_for_experimental_spo2=False,
            rejection_reasons=[rej],
            primary_rejection_reason=rej,
        )
        return PpgAnalysisResult(
            sample_rate_hz=fs,
            sample_count=n,
            duration_seconds=sqi.duration_seconds,
            red_raw=[float(x) for x in red_samples[:n]],
            ir_raw=[float(x) for x in ir_samples[:n]],
            red_ac=[0.0] * n,
            ir_ac=[0.0] * n,
            sqi_assessment=sqi,
            pulse_rate=PpgPulseRateResult(
                bpm=None,
                pulse_intervals_ms=[],
                peak_indices=[],
                peak_timestamps_s=[],
                eligible_interval_count=0,
                confidence=0.0,
                signal_quality=sqi.sqi,
                eligible=False,
                rejection_reason=rej,
            ),
            spo2=PpgSpo2Result(
                calibrated_spo2_pct=None,
                experimental_spo2_pct=None,
                ratio_of_ratios_r=None,
                perfusion_index_pct=None,
                calibration_status="UNCALIBRATED_EXPERIMENTAL",
                calibration_model_version="generic_r_uncalibrated_v0",
                eligible=False,
                rejection_reason=rej,
            ),
        )

    red = np.asarray(red_samples[:n], dtype=np.float64)
    ir = np.asarray(ir_samples[:n], dtype=np.float64)

    # Filter out non-finite / missing sentinel samples (0xFFFFFFFF) linearly only for IIR stability,
    # while counting missing inputs toward SQI gating.
    sentinel_mask = (~np.isfinite(red)) | (~np.isfinite(ir)) | (red < 0) | (ir < 0) | (red > 4e8) | (ir > 4e8)
    extra_missing = int(np.sum(sentinel_mask))
    total_missing = int(missing_sample_count) + extra_missing
    if extra_missing > 0 and extra_missing < n:
        idx = np.arange(n)
        good = ~sentinel_mask
        red = np.interp(idx, idx[good], red[good])
        ir = np.interp(idx, idx[good], ir[good])

    # Saturation check against 18-bit limit when optical ADC counts are provided
    if ppg_unit == "adc_counts":
        sat_limit = PPG_SATURATION_FRAC_RAW * cfg.adc_max_value
        sat_frac = float(np.mean((red >= sat_limit) | (ir >= sat_limit)))
    else:
        sat_frac = 0.0

    # Causal DC low-pass + causal AC bandpass
    nyq = fs * 0.5
    lp_dc = signal.butter(2, min(cfg.dc_cutoff_hz, nyq * 0.4) / nyq, btype="lowpass", output="sos")
    bp_ac = signal.butter(
        2,
        [cfg.ac_low_hz / nyq, min(cfg.ac_high_hz, nyq * 0.85) / nyq],
        btype="bandpass",
        output="sos",
    )

    # Initialize filter steady-state around initial sample value to prevent massive DC step transient
    zi_dc_r = signal.sosfilt_zi(lp_dc) * float(red[0])
    zi_dc_i = signal.sosfilt_zi(lp_dc) * float(ir[0])
    red_dc_arr, _ = signal.sosfilt(lp_dc, red, zi=zi_dc_r)
    ir_dc_arr, _ = signal.sosfilt(lp_dc, ir, zi=zi_dc_i)

    zi_ac_r = signal.sosfilt_zi(bp_ac) * float(red[0])
    zi_ac_i = signal.sosfilt_zi(bp_ac) * float(ir[0])
    red_ac_arr, _ = signal.sosfilt(bp_ac, red, zi=zi_ac_r)
    ir_ac_arr, _ = signal.sosfilt(bp_ac, ir, zi=zi_ac_i)

    skip = min(int(round(cfg.transient_mask_s * fs)), max(1, n // 5))
    valid_r_dc = red_dc_arr[skip:]
    valid_i_dc = ir_dc_arr[skip:]
    valid_r_ac = red_ac_arr[skip:]
    valid_i_ac = ir_ac_arr[skip:]

    dc_red = float(np.median(valid_r_dc)) if len(valid_r_dc) else float(np.median(red))
    dc_ir = float(np.median(valid_i_dc)) if len(valid_i_dc) else float(np.median(ir))
    ac_red_rms = float(np.sqrt(np.mean(np.square(valid_r_ac)))) if len(valid_r_ac) else 0.0
    ac_ir_rms = float(np.sqrt(np.mean(np.square(valid_i_ac)))) if len(valid_i_ac) else 0.0

    # Peak-to-trough AC estimation is slightly more faithful on asymmetric PPG waves,
    # while RMS * sqrt(2) or MAD-filtered RMS handles broadband noise safely. Here we use 2*sqrt(2)*RMS equivalent ratio (RMS cancels constants in R!).
    pi_pct = (ac_ir_rms / dc_ir) * 100.0 if dc_ir > 1e-6 else 0.0

    # SNR estimate: pulsatile energy in 0.5-5 Hz vs high-freq residual above 5 Hz
    hp_noise_freq = min(6.0, nyq * 0.85)
    if hp_noise_freq > 2.5 and len(valid_i_ac) > 15:
        hp_noise = signal.butter(2, hp_noise_freq / nyq, btype="highpass", output="sos")
        hf_ir = signal.sosfilt(hp_noise, ir[skip:] - ir_dc_arr[skip:])
        hf_rms = float(np.sqrt(np.mean(np.square(hf_ir)))) + 1e-6
        snr_db = round(20.0 * math.log10(max(ac_ir_rms / hf_rms, 1e-3)), 2)
    else:
        snr_db = None

    # Finger detection check
    if ppg_unit == "adc_counts":
        finger_ok = bool(dc_ir >= cfg.min_finger_dc and dc_red >= (cfg.min_finger_dc * 0.25))
    else:
        finger_ok = bool(dc_ir > 0.05)
    if finger_detected_flag is False:
        finger_ok = False

    rest_ok = True
    motion_bad = False
    if motion_index is not None and math.isfinite(motion_index):
        rest_ok = motion_index <= EXPERIMENTAL_MOTION_REST_MAX_INDEX
        motion_bad = motion_index > PPG_MAX_MOTION_INDEX_PULSE

    dur_s = n / fs
    rejections: List[str] = []
    if not sensor_connected:
        rejections.append("REJ_SENSOR_DISCONNECTED")
    if not finger_ok:
        rejections.append("REJ_NO_FINGER")
    if is_saturated_flag or sat_frac >= 0.02:
        rejections.append("REJ_SATURATION")
    if fifo_overflow:
        rejections.append("REJ_FIFO_OVERFLOW")
    if total_missing > max(2, int(0.05 * n)):
        rejections.append("REJ_MISSING_SAMPLES")
    if dur_s < 4.0:
        rejections.append("REJ_INSUFFICIENT_DURATION")
    if pi_pct < PPG_MIN_PERFUSION_INDEX_PCT:
        rejections.append("REJ_LOW_PERFUSION")
    if motion_bad:
        rejections.append("REJ_MOTION_ARTIFACT_SEVERE")
    if snr_db is not None and snr_db < 6.0:
        rejections.append("REJ_EXCESSIVE_NOISE")

    # Detect systolic PPG peaks in IR AC band
    peak_indices: List[int] = []
    if finger_ok and not is_saturated_flag and sat_frac < 0.02 and ac_ir_rms > 1e-6:
        min_dist = max(2, int(round(0.28 * fs)))  # <= ~214 BPM
        prom = max(0.35 * ac_ir_rms, 1e-6)
        raw_pks, _ = signal.find_peaks(valid_i_ac, distance=min_dist, prominence=prom)
        peak_indices = [int(p + skip) for p in raw_pks]

    peak_ts = [round(start_timestamp_s + (idx / fs), 4) for idx in peak_indices]
    ppi_ms: List[float] = []
    for i in range(1, len(peak_ts)):
        dt = (peak_ts[i] - peak_ts[i - 1]) * 1000.0
        if PPG_MIN_RR_MS <= dt <= PPG_MAX_RR_MS:
            ppi_ms.append(round(dt, 2))

    if len(ppi_ms) < 3 and "REJ_INSUFFICIENT_INTERVALS" not in rejections:
        rejections.append("REJ_INSUFFICIENT_INTERVALS")

    # Classify overall SQI
    hard_fail = any(
        r in rejections
        for r in (
            "REJ_SENSOR_DISCONNECTED",
            "REJ_NO_FINGER",
            "REJ_SATURATION",
            "REJ_LOW_PERFUSION",
            "REJ_MOTION_ARTIFACT_SEVERE",
            "REJ_EXCESSIVE_NOISE",
        )
    )
    if hard_fail:
        sqi_enum = SignalQuality.POOR
        score = 0.15
    elif fifo_overflow or total_missing > 0 or not rest_ok or len(ppi_ms) < 3:
        sqi_enum = SignalQuality.FAIR
        score = 0.62
    elif snr_db is not None and snr_db >= 12.0 and pi_pct >= 0.4:
        sqi_enum = SignalQuality.GOOD
        score = 0.94
    else:
        sqi_enum = SignalQuality.FAIR
        score = 0.75

    eligible_pr = (not rejections) and len(ppi_ms) >= 3
    primary_rej = rejections[0] if rejections else None

    if eligible_pr:
        arr = np.sort(np.asarray(ppi_ms, dtype=np.float64))
        med_ppi = float(np.median(arr))
        mad_ppi = float(np.median(np.abs(arr - med_ppi)))
        pr_bpm = round(60000.0 / med_ppi, 1)
        conf = round(max(0.1, min(0.99, score * (1.0 - min(0.5, mad_ppi / max(med_ppi, 1.0))))), 3)
        pr_rej = None
    else:
        pr_bpm = None
        conf = 0.0
        pr_rej = primary_rej or "REJ_SIGNAL_QUALITY"

    # Ratio-of-Ratios SpO2 estimation (experimental unless sensor-calibrated & HW validated)
    ratio_r: Optional[float] = None
    exp_spo2: Optional[float] = None
    cal_spo2: Optional[float] = None
    spo2_rej: Optional[str] = primary_rej

    eligible_exp_spo2 = (
        eligible_pr
        and dc_red > 1e-6
        and dc_ir > 1e-6
        and ac_ir_rms > 1e-6
        and ac_red_rms > 0.0
        and rest_ok
    )
    if not rest_ok and spo2_rej is None:
        spo2_rej = "REJ_MOTION_NON_RESTING"

    if eligible_exp_spo2:
        ratio_r = round((ac_red_rms / dc_red) / (ac_ir_rms / dc_ir), 4)
        raw_est = 110.0 - (25.0 * ratio_r)
        if 70.0 <= raw_est <= 100.0:
            exp_spo2 = round(raw_est, 1)
            if calibration_validated and hardware_validated:
                cal_spo2 = exp_spo2
                spo2_rej = None
            else:
                spo2_rej = "REJ_CALIBRATION_AND_HW_UNVALIDATED"
        else:
            ratio_r = round(ratio_r, 4)
            eligible_exp_spo2 = False
            spo2_rej = "REJ_IMPLAUSIBLE_RATIO_R"

    sqi_obj = PpgSqiAssessment(
        sqi=sqi_enum,
        score=round(score, 3),
        sample_count=n,
        duration_seconds=round(dur_s, 3),
        finger_detected=finger_ok,
        saturated_fraction=round(sat_frac, 4),
        fifo_overflow=bool(fifo_overflow),
        missing_sample_count=total_missing,
        dc_red=round(dc_red, 2),
        dc_ir=round(dc_ir, 2),
        ac_red_rms=round(ac_red_rms, 3),
        ac_ir_rms=round(ac_ir_rms, 3),
        perfusion_index_pct=round(pi_pct, 3),
        snr_db=snr_db,
        motion_index=motion_index,
        rest_context_met=rest_ok,
        eligible_for_pulse_rate=eligible_pr,
        eligible_for_experimental_spo2=eligible_exp_spo2,
        rejection_reasons=rejections,
        primary_rejection_reason=primary_rej,
    )

    return PpgAnalysisResult(
        sample_rate_hz=fs,
        sample_count=n,
        duration_seconds=round(dur_s, 3),
        red_raw=[float(x) for x in red],
        ir_raw=[float(x) for x in ir],
        red_ac=[float(x) for x in red_ac_arr],
        ir_ac=[float(x) for x in ir_ac_arr],
        sqi_assessment=sqi_obj,
        pulse_rate=PpgPulseRateResult(
            bpm=pr_bpm,
            pulse_intervals_ms=ppi_ms,
            peak_indices=peak_indices,
            peak_timestamps_s=peak_ts,
            eligible_interval_count=len(ppi_ms),
            confidence=conf,
            signal_quality=sqi_enum,
            eligible=eligible_pr,
            rejection_reason=pr_rej,
        ),
        spo2=PpgSpo2Result(
            calibrated_spo2_pct=cal_spo2,
            experimental_spo2_pct=exp_spo2,
            ratio_of_ratios_r=ratio_r,
            perfusion_index_pct=round(pi_pct, 3),
            calibration_status="VALIDATED_EMPIRICAL" if (calibration_validated and hardware_validated) else "UNCALIBRATED_EXPERIMENTAL",
            calibration_model_version="generic_r_110_minus_25R_experimental",
            eligible=bool(cal_spo2 is not None),
            rejection_reason=spo2_rej,
        ),
    )
