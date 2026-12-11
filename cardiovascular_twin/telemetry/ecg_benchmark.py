"""
ecg_benchmark.py — Phase E6: MIT-BIH & Synthetic Reference Validation Runner
===========================================================================
Benchmarks the Phase E causal filtering, SQI, Pan-Tompkins QRS detection,
Heart Rate, and HRV pipeline against PhysioNet MIT-BIH Arrhythmia Database
reference beat annotations (resampled to CardioCoreEdge 250 Hz and native 360 Hz),
plus noise-robustness, missing-sample, and batch-boundary equivalence checks.

Note: Reference dataset accuracy NEVER replaces human hardware electrical safety
validation (AD8232 USB isolation remains unverified; hardware_electrical_safety_validated
stays False).
"""

from __future__ import annotations

import json
import math
import time
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

import numpy as np
from scipy import signal

from .ecg_qrs import (
    QRS_ALGORITHM_VERSION,
    analyze_ecg_observations,
    analyze_ecg_signal,
)
from .models import SignalQuality, TelemetryObservation


# Standard AAMI/WFDB QRS beat annotation symbols (excluding rhythm/signal quality markers)
MITDB_BEAT_SYMBOLS = {
    "N", "L", "R", "B", "A", "a", "J", "S", "V", "r", "F", "e", "j", "n", "E", "/", "f", "Q", "?"
}

DEFAULT_MITDB_RECORDS = ["100", "101", "103", "105", "108", "113", "117", "119", "200", "209"]


def match_peaks_aami(
    ref_samples: Sequence[int],
    det_samples: Sequence[int],
    *,
    sample_rate_hz: float,
    tolerance_ms: float = 150.0,
) -> Dict[str, Any]:
    """
    One-to-one greedy nearest-neighbor matching between reference R annotations
    and detected R peaks within `tolerance_ms`.
    """
    tol_samples = int(round((tolerance_ms / 1000.0) * sample_rate_hz))
    ref = sorted(int(x) for x in ref_samples)
    det = sorted(int(x) for x in det_samples)

    matched_errors_ms: List[float] = []
    used_det = set()
    j_start = 0

    for r in ref:
        while j_start < len(det) and det[j_start] < r - tol_samples:
            j_start += 1
        best_j = None
        best_dist = tol_samples + 1
        j = j_start
        while j < len(det) and det[j] <= r + tol_samples:
            if j not in used_det:
                d = abs(det[j] - r)
                if d < best_dist:
                    best_dist = d
                    best_j = j
            j += 1
        if best_j is not None:
            used_det.add(best_j)
            err_ms = (abs(det[best_j] - r) / sample_rate_hz) * 1000.0
            matched_errors_ms.append(err_ms)

    tp = len(matched_errors_ms)
    fn = len(ref) - tp
    fp = len(det) - tp
    sens = (tp / float(tp + fn)) * 100.0 if (tp + fn) > 0 else 0.0
    ppv = (tp / float(tp + fp)) * 100.0 if (tp + fp) > 0 else 0.0
    f1 = (2.0 * tp / float(2 * tp + fp + fn)) * 100.0 if (2 * tp + fp + fn) > 0 else 0.0

    return {
        "tp": tp,
        "fp": fp,
        "fn": fn,
        "sensitivity_pct": round(sens, 3),
        "ppv_pct": round(ppv, 3),
        "f1_pct": round(f1, 3),
        "mean_abs_timing_error_ms": round(float(np.mean(matched_errors_ms)), 3) if matched_errors_ms else None,
        "median_abs_timing_error_ms": round(float(np.median(matched_errors_ms)), 3) if matched_errors_ms else None,
        "p95_abs_timing_error_ms": round(float(np.percentile(matched_errors_ms, 95)), 3) if matched_errors_ms else None,
    }


def _reference_hr_and_rr(ref_times_s: Sequence[float]) -> Tuple[Optional[float], np.ndarray]:
    if len(ref_times_s) < 3:
        return None, np.asarray([], dtype=np.float64)
    rr_ms = np.diff(np.asarray(ref_times_s, dtype=np.float64)) * 1000.0
    valid_rr = rr_ms[(rr_ms >= 300.0) & (rr_ms <= 1800.0)]
    if len(valid_rr) < 2:
        return None, valid_rr
    med_rr = float(np.median(valid_rr))
    bpm = 60000.0 / med_rr if med_rr > 0 else None
    return (round(bpm, 2) if bpm is not None else None), valid_rr


def _reference_hrv(valid_rr_ms: np.ndarray) -> Tuple[Optional[float], Optional[float]]:
    """Reference RMSSD and SDNN on contiguous valid reference NN intervals."""
    if len(valid_rr_ms) < 20:
        return None, None
    med = float(np.median(valid_rr_ms))
    keep = np.abs(valid_rr_ms - med) <= 0.20 * med
    # Consecutive RMSSD differences only where adjacent intervals are kept
    diffs = [
        valid_rr_ms[i + 1] - valid_rr_ms[i]
        for i in range(len(valid_rr_ms) - 1)
        if keep[i] and keep[i + 1]
    ]
    kept = valid_rr_ms[keep]
    if len(kept) < 15 or len(diffs) < 10:
        return None, None
    rmssd = float(np.sqrt(np.mean(np.square(diffs))))
    sdnn = float(np.std(kept, ddof=1))
    return round(rmssd, 2), round(sdnn, 2)


def run_mitbih_benchmark(
    cache_dir: Path,
    records: Sequence[str] = DEFAULT_MITDB_RECORDS,
    *,
    target_fs: float = 250.0,
    notch_hz: Optional[float] = 60.0,
    max_seconds: Optional[float] = None,
) -> Dict[str, Any]:
    """
    Download (into cache_dir if absent) and evaluate selected MIT-BIH records
    at `target_fs` (default 250 Hz via polyphase resampling from 360 Hz).
    """
    import wfdb

    cache_dir = Path(cache_dir)
    cache_dir.mkdir(parents=True, exist_ok=True)

    per_record: List[Dict[str, Any]] = []
    tot_tp = 0
    tot_fp = 0
    tot_fn = 0
    timing_errs: List[float] = []
    hr_abs_errs: List[float] = []
    rr_abs_errs: List[float] = []
    rmssd_abs_errs: List[float] = []
    sdnn_abs_errs: List[float] = []
    latencies_ms: List[float] = []

    for rec_id in records:
        rec_path = cache_dir / rec_id
        if not (rec_path.with_suffix(".dat").exists() and rec_path.with_suffix(".atr").exists()):
            wfdb.dl_files(
                "mitdb",
                str(cache_dir),
                [f"{rec_id}.hea", f"{rec_id}.dat", f"{rec_id}.atr"],
            )

        record = wfdb.rdrecord(str(rec_path), channels=[0])
        ann = wfdb.rdann(str(rec_path), "atr")

        orig_fs = float(record.fs)
        sig_mv = np.asarray(record.p_signal[:, 0], dtype=np.float64)
        # Replace any non-finite PhysioNet samples linearly
        if not np.all(np.isfinite(sig_mv)):
            idx = np.arange(len(sig_mv))
            good = np.isfinite(sig_mv)
            sig_mv = np.interp(idx, idx[good], sig_mv[good])

        if max_seconds is not None and max_seconds > 0:
            max_orig = int(round(max_seconds * orig_fs))
            sig_mv = sig_mv[:max_orig]

        if abs(target_fs - orig_fs) > 1e-6:
            # Exact rational resampling 360 -> 250 Hz is 25/36
            from fractions import Fraction
            frac = Fraction(int(round(target_fs)), int(round(orig_fs)))
            proc_sig = signal.resample_poly(sig_mv, up=frac.numerator, down=frac.denominator)
            fs = float(target_fs)
        else:
            proc_sig = sig_mv
            fs = orig_fs

        max_time_s = len(proc_sig) / fs
        beat_mask = [i for i, sym in enumerate(ann.symbol) if sym in MITDB_BEAT_SYMBOLS]
        ref_times_s = [float(ann.sample[i]) / orig_fs for i in beat_mask if (float(ann.sample[i]) / orig_fs) < max_time_s]
        # Skip initial 0.6s transient mask window in reference beats too so warmup doesn't penalize unfairly
        ref_eval_times_s = [t for t in ref_times_s if t >= 0.6]
        ref_eval_samples = [int(round(t * fs)) for t in ref_eval_times_s]

        t0 = time.perf_counter()
        res = analyze_ecg_signal(
            proc_sig,
            sample_rate_hz=fs,
            ecg_unit="mV",
            notch_hz=notch_hz,
            start_timestamp_s=0.0,
        )
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        latencies_ms.append(elapsed_ms)

        det_samples = [p.sample_index for p in res.r_peaks if p.timestamp_s >= 0.6]
        match = match_peaks_aami(ref_eval_samples, det_samples, sample_rate_hz=fs, tolerance_ms=150.0)

        tot_tp += match["tp"]
        tot_fp += match["fp"]
        tot_fn += match["fn"]
        if match["mean_abs_timing_error_ms"] is not None:
            timing_errs.append(float(match["mean_abs_timing_error_ms"]))

        ref_bpm, ref_rr = _reference_hr_and_rr(ref_eval_times_s)
        det_bpm = res.heart_rate.bpm
        hr_err = round(abs(det_bpm - ref_bpm), 3) if (det_bpm is not None and ref_bpm is not None) else None
        if hr_err is not None:
            hr_abs_errs.append(hr_err)

        det_med_rr = float(np.median(res.rr_intervals_ms)) if res.rr_intervals_ms else None
        ref_med_rr = float(np.median(ref_rr)) if len(ref_rr) > 0 else None
        rr_err = round(abs(det_med_rr - ref_med_rr), 3) if (det_med_rr is not None and ref_med_rr is not None) else None
        if rr_err is not None:
            rr_abs_errs.append(rr_err)

        ref_rmssd, ref_sdnn = _reference_hrv(ref_rr)
        rmssd_err = (
            round(abs(res.hrv.rmssd_ms - ref_rmssd), 3)
            if (res.hrv.rmssd_ms is not None and ref_rmssd is not None)
            else None
        )
        sdnn_err = (
            round(abs(res.hrv.sdnn_ms - ref_sdnn), 3)
            if (res.hrv.sdnn_ms is not None and ref_sdnn is not None)
            else None
        )
        if rmssd_err is not None:
            rmssd_abs_errs.append(rmssd_err)
        if sdnn_err is not None:
            sdnn_abs_errs.append(sdnn_err)

        per_record.append(
            {
                "record": rec_id,
                "duration_s": round(max_time_s, 2),
                "sample_rate_hz": fs,
                "ref_beats": len(ref_eval_samples),
                "det_peaks": len(det_samples),
                **match,
                "sqi": res.sqi_assessment.sqi.value,
                "sqi_score": res.sqi_assessment.score,
                "snr_db": res.sqi_assessment.snr_db,
                "ref_hr_bpm": ref_bpm,
                "det_hr_bpm": det_bpm,
                "hr_abs_error_bpm": hr_err,
                "rr_median_abs_error_ms": rr_err,
                "ref_rmssd_ms": ref_rmssd,
                "det_rmssd_ms": res.hrv.rmssd_ms,
                "rmssd_abs_error_ms": rmssd_err,
                "ref_sdnn_ms": ref_sdnn,
                "det_sdnn_ms": res.hrv.sdnn_ms,
                "sdnn_abs_error_ms": sdnn_err,
                "processing_time_ms": round(elapsed_ms, 2),
            }
        )

    agg_sens = (tot_tp / float(tot_tp + tot_fn)) * 100.0 if (tot_tp + tot_fn) > 0 else 0.0
    agg_ppv = (tot_tp / float(tot_tp + tot_fp)) * 100.0 if (tot_tp + tot_fp) > 0 else 0.0
    agg_f1 = (2.0 * tot_tp / float(2 * tot_tp + tot_fp + tot_fn)) * 100.0 if (2 * tot_tp + tot_fp + tot_fn) > 0 else 0.0

    # Extra robustness probes using first record (record 100) 60-second slice
    first_rec = cache_dir / records[0]
    rec0 = wfdb.rdrecord(str(first_rec), channels=[0], sampfrom=0, sampto=int(360 * 60))
    sig_250 = signal.resample_poly(np.asarray(rec0.p_signal[:, 0], dtype=np.float64), up=25, down=36)
    rng = np.random.default_rng(42)
    sig_power = float(np.var(sig_250))

    noise_suite: List[Dict[str, Any]] = []
    for snr_target_db in (20.0, 10.0, 5.0):
        noise_std = math.sqrt(sig_power / (10.0 ** (snr_target_db / 10.0)))
        noisy = sig_250 + rng.normal(0.0, noise_std, size=len(sig_250))
        nres = analyze_ecg_signal(noisy, sample_rate_hz=250.0, ecg_unit="mV", notch_hz=notch_hz)
        noise_suite.append(
            {
                "injected_snr_db": snr_target_db,
                "sqi": nres.sqi_assessment.sqi.value,
                "sqi_score": nres.sqi_assessment.score,
                "estimated_snr_db": nres.sqi_assessment.snr_db,
                "eligible_for_hr": nres.heart_rate.eligible,
                "detected_hr_bpm": nres.heart_rate.bpm,
                "rejection_reason": nres.heart_rate.rejection_reason,
                "detected_peaks": len(nres.r_peaks),
            }
        )

    # Contiguous batch equivalence vs monolithic analysis (12 chunks x 5s)
    obs_list: List[TelemetryObservation] = []
    for k in range(12):
        s_i = k * 1250
        chunk = (sig_250[s_i : s_i + 1250] * 400.0).tolist()
        obs_list.append(
            TelemetryObservation(
                user_id=999,
                device_id="mitdb-bench",
                session_id="mitdb-100-equiv",
                batch_id=f"b-{k}",
                sequence_number=k,
                start_timestamp=float(k * 5),
                end_timestamp=float((k + 1) * 5),
                server_received_timestamp=float((k + 1) * 5),
                signal_quality=SignalQuality.UNKNOWN,
                ecg_samples=chunk,
                ecg_sample_rate=250.0,
                sample_count=len(chunk),
                ecg_unit="adc_counts",
            )
        )
    mono_res = analyze_ecg_signal(sig_250 * 400.0, sample_rate_hz=250.0, ecg_unit="adc_counts", notch_hz=notch_hz)
    batch_res = analyze_ecg_observations(obs_list, notch_hz=notch_hz)

    return {
        "algorithm_version": QRS_ALGORITHM_VERSION,
        "dataset": f"PhysioNet MIT-BIH Arrhythmia Database (wfdb {wfdb.__version__})",
        "target_sample_rate_hz": target_fs,
        "notch_hz": notch_hz,
        "record_count": len(per_record),
        "aggregate": {
            "total_ref_beats": tot_tp + tot_fn,
            "total_tp": tot_tp,
            "total_fp": tot_fp,
            "total_fn": tot_fn,
            "sensitivity_pct": round(agg_sens, 3),
            "ppv_pct": round(agg_ppv, 3),
            "f1_pct": round(agg_f1, 3),
            "mean_record_timing_error_ms": round(float(np.mean(timing_errs)), 3) if timing_errs else None,
            "hr_mae_bpm": round(float(np.mean(hr_abs_errs)), 3) if hr_abs_errs else None,
            "rr_median_mae_ms": round(float(np.mean(rr_abs_errs)), 3) if rr_abs_errs else None,
            "rmssd_mae_ms": round(float(np.mean(rmssd_abs_errs)), 3) if rmssd_abs_errs else None,
            "sdnn_mae_ms": round(float(np.mean(sdnn_abs_errs)), 3) if sdnn_abs_errs else None,
            "mean_record_latency_ms": round(float(np.mean(latencies_ms)), 2) if latencies_ms else None,
        },
        "per_record": per_record,
        "noise_robustness": noise_suite,
        "batch_equivalence": {
            "monolithic_peaks": len(mono_res.r_peaks),
            "chunked_12x5s_peaks": len(batch_res.r_peaks),
            "monolithic_hr_bpm": mono_res.heart_rate.bpm,
            "chunked_12x5s_hr_bpm": batch_res.heart_rate.bpm,
        },
        "hardware_electrical_safety_validated": False,
    }


def save_benchmark_report(report: Dict[str, Any], output_path: Path) -> None:
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(json.dumps(report, indent=2), encoding="utf-8")
