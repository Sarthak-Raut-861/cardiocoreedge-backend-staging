"""
ecg_filtering.py — Phase E2: Stateful Causal ECG Digital Filtering
=================================================================
Implements documented, stateful IIR (Second-Order Sections) digital filters
suitable for 250 Hz AD8232 Lead-I telemetry and reference ECG validation.

Separates:
1. Visualization filtering (`0.5 - 40.0 Hz` + optional `50/60 Hz` mains notch)
   preserving P/QRS/T morphology while removing baseline wander & EMG noise.
2. QRS detection filtering (`5.0 - 15.0 Hz` bandpass + optional mains notch)
   suppressing P/T waves and motion drift prior to Pan-Tompkins differentiation.

Strict guarantees:
- Causal processing (`scipy.signal.sosfilt`) so streaming and batch filtering match
  without future-sample lookahead distortion.
- Preserves continuous SOS filter state (`zi`) across contiguous telemetry batches.
- Automatically resets filter state on session changes, sample-rate changes,
  reboots, sequence gaps, or wall-clock discontinuities, while masking the
  initialization transient (`transient_mask_samples`).
- Never overwrites or mutates raw input ECG samples.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from functools import lru_cache
import math
from typing import Any, Dict, List, Optional, Sequence, Tuple

import numpy as np
from scipy import signal


FILTER_VERSION = "ecg_filter_sos_v1.0.0"


@dataclass(frozen=True)
class EcgFilterConfig:
    """Configurable causal filter parameters for 250 Hz ECG processing."""

    sample_rate_hz: float = 250.0
    # Visualization stream parameters (0.5 - 40 Hz diagnostic-bandwidth morphology)
    vis_highpass_hz: float = 0.5
    vis_lowpass_hz: float = 40.0
    vis_order: int = 2
    # Powerline notch: 50 Hz default for India; supports 60 Hz or None
    notch_hz: Optional[float] = 50.0
    notch_q: float = 30.0
    # QRS detection passband (Pan-Tompkins band)
    qrs_low_hz: float = 5.0
    qrs_high_hz: float = 15.0
    qrs_order: int = 2
    # Transient warmup duration masked after any state reset (seconds)
    transient_mask_s: float = 0.5
    # Maximum gap between contiguous batch timestamps before forcing state reset
    max_contiguous_gap_s: float = 0.35

    def __post_init__(self) -> None:
        if not math.isfinite(self.sample_rate_hz) or self.sample_rate_hz < 50.0 or self.sample_rate_hz > 2000.0:
            raise ValueError(f"Unsupported ECG sample_rate_hz: {self.sample_rate_hz}")
        nyq = self.sample_rate_hz * 0.5
        if self.vis_highpass_hz <= 0.0 or self.vis_highpass_hz >= nyq * 0.5:
            raise ValueError(f"Invalid vis_highpass_hz={self.vis_highpass_hz} for fs={self.sample_rate_hz}")
        if self.vis_lowpass_hz <= self.vis_highpass_hz or self.vis_lowpass_hz >= nyq:
            raise ValueError(f"Invalid vis_lowpass_hz={self.vis_lowpass_hz} for fs={self.sample_rate_hz}")
        if self.qrs_low_hz <= 0.0 or self.qrs_high_hz <= self.qrs_low_hz or self.qrs_high_hz >= nyq:
            raise ValueError(f"Invalid QRS bandpass {self.qrs_low_hz}-{self.qrs_high_hz} Hz for fs={self.sample_rate_hz}")
        if self.notch_hz is not None and self.notch_hz not in (50.0, 60.0):
            raise ValueError(f"notch_hz must be 50.0, 60.0, or None; got {self.notch_hz}")


@dataclass
class EcgFilteredResult:
    """Output of applying causal ECG visualization + QRS filters."""

    sample_rate_hz: float
    notch_hz: Optional[float]
    raw_samples: List[float]
    vis_filtered: List[float]
    qrs_filtered: List[float]
    baseline_wander: List[float]
    valid_mask: List[bool]
    discontinuity_resets: int
    transient_masked_samples: int
    filter_version: str = FILTER_VERSION

    def to_metadata(self) -> Dict[str, Any]:
        return {
            "filter_version": self.filter_version,
            "sample_rate_hz": self.sample_rate_hz,
            "notch_hz": self.notch_hz,
            "sample_count": len(self.raw_samples),
            "discontinuity_resets": self.discontinuity_resets,
            "transient_masked_samples": self.transient_masked_samples,
        }


@lru_cache(maxsize=32)
def _design_notch_sos(notch_hz: Optional[float], fs: float, q: float) -> Optional[np.ndarray]:
    if notch_hz is None or notch_hz >= fs * 0.48:
        return None
    b, a = signal.iirnotch(w0=notch_hz, Q=q, fs=fs)
    return signal.tf2sos(b, a)


@lru_cache(maxsize=32)
def _design_vis_sos_cached(
    fs: float,
    vis_order: int,
    vis_highpass_hz: float,
    vis_lowpass_hz: float,
    notch_hz: Optional[float],
    notch_q: float,
) -> Tuple[Optional[np.ndarray], np.ndarray]:
    notch = _design_notch_sos(notch_hz, fs, notch_q)
    hp = signal.butter(vis_order, vis_highpass_hz, btype="highpass", fs=fs, output="sos")
    lp = signal.butter(vis_order * 2, vis_lowpass_hz, btype="lowpass", fs=fs, output="sos")
    bp = np.vstack([hp, lp])
    return notch, bp


def _design_vis_sos(cfg: EcgFilterConfig) -> Tuple[Optional[np.ndarray], np.ndarray]:
    """Return (notch_sos, bandpass_sos) for ECG morphology visualization."""
    return _design_vis_sos_cached(
        float(cfg.sample_rate_hz),
        int(cfg.vis_order),
        float(cfg.vis_highpass_hz),
        float(cfg.vis_lowpass_hz),
        cfg.notch_hz,
        float(cfg.notch_q),
    )


@lru_cache(maxsize=32)
def _design_qrs_sos_cached(fs: float, qrs_order: int, qrs_low_hz: float, qrs_high_hz: float) -> np.ndarray:
    return signal.butter(
        qrs_order,
        [qrs_low_hz, qrs_high_hz],
        btype="bandpass",
        fs=fs,
        output="sos",
    )


def _design_qrs_sos(cfg: EcgFilterConfig) -> np.ndarray:
    """Design 5-15 Hz Butterworth bandpass SOS for QRS enhancement."""
    return _design_qrs_sos_cached(
        float(cfg.sample_rate_hz),
        int(cfg.qrs_order),
        float(cfg.qrs_low_hz),
        float(cfg.qrs_high_hz),
    )


@lru_cache(maxsize=32)
def _design_baseline_sos_cached(fs: float, vis_highpass_hz: float) -> np.ndarray:
    return signal.butter(2, vis_highpass_hz, btype="lowpass", fs=fs, output="sos")


def _design_baseline_sos(cfg: EcgFilterConfig) -> np.ndarray:
    """Design 0.5 Hz low-pass SOS to estimate baseline wander magnitude."""
    return _design_baseline_sos_cached(float(cfg.sample_rate_hz), float(cfg.vis_highpass_hz))


class StatefulEcgFilter:
    """
    Stateful causal SOS filter processor for 250 Hz AD8232 ECG telemetry.

    Maintains separate filter states for:
    - optional mains notch (`50 Hz` or `60 Hz`)
    - visualization morphology filter (`0.5 - 40 Hz`)
    - QRS detector bandpass (`5 - 15 Hz`)
    - baseline wander estimator (`< 0.5 Hz`)
    """

    def __init__(self, config: Optional[EcgFilterConfig] = None) -> None:
        self.config = config or EcgFilterConfig()
        self._notch_sos, self._vis_sos = _design_vis_sos(self.config)
        self._qrs_sos = _design_qrs_sos(self.config)
        self._base_sos = _design_baseline_sos(self.config)

        self._zi_notch: Optional[np.ndarray] = None
        self._zi_vis: Optional[np.ndarray] = None
        self._zi_qrs_notch: Optional[np.ndarray] = None
        self._zi_qrs: Optional[np.ndarray] = None
        self._zi_base: Optional[np.ndarray] = None

        self._session_id: Optional[str] = None
        self._last_end_ts: Optional[float] = None
        self._transient_remaining: int = 0
        self.reset_count: int = 0

    def reset(self, initial_sample: float = 0.0) -> None:
        """Reset all SOS filter states safely with steady-state initialization."""
        init_val = float(initial_sample) if math.isfinite(initial_sample) else 0.0
        self._zi_notch = (
            signal.sosfilt_zi(self._notch_sos) * init_val
            if self._notch_sos is not None
            else None
        )
        self._zi_vis = signal.sosfilt_zi(self._vis_sos) * init_val
        self._zi_qrs_notch = (
            signal.sosfilt_zi(self._notch_sos) * init_val
            if self._notch_sos is not None
            else None
        )
        self._zi_qrs = signal.sosfilt_zi(self._qrs_sos) * init_val
        self._zi_base = signal.sosfilt_zi(self._base_sos) * init_val
        self._transient_remaining = max(0, int(round(self.config.transient_mask_s * self.config.sample_rate_hz)))
        self.reset_count += 1

    def _needs_reset(
        self,
        *,
        session_id: Optional[str],
        start_timestamp: Optional[float],
        sequence_gaps: int,
        reboot_detected: bool,
    ) -> bool:
        if self._zi_vis is None:
            return True
        if session_id is not None and self._session_id is not None and session_id != self._session_id:
            return True
        if reboot_detected or sequence_gaps > 0:
            return True
        if start_timestamp is not None and self._last_end_ts is not None:
            gap = start_timestamp - self._last_end_ts
            # Reset on large gap (> 0.35s) or backward clock jump
            if gap > self.config.max_contiguous_gap_s or gap < -0.1:
                return True
        return False

    def process_chunk(
        self,
        samples: Sequence[float],
        *,
        session_id: Optional[str] = None,
        start_timestamp: Optional[float] = None,
        end_timestamp: Optional[float] = None,
        sequence_gaps: int = 0,
        reboot_detected: bool = False,
    ) -> EcgFilteredResult:
        """
        Filter one telemetry batch or contiguous chunk causally while preserving state.
        Returns raw copy + visualization-filtered + QRS-filtered + baseline + validity mask.
        """
        raw_list: List[float] = []
        clean_arr: List[float] = []
        finite_mask: List[bool] = []
        last_valid = 0.0

        for s in samples:
            val = float(s) if s is not None else float("nan")
            if math.isfinite(val):
                raw_list.append(val)
                clean_arr.append(val)
                finite_mask.append(True)
                last_valid = val
            else:
                raw_list.append(0.0)
                clean_arr.append(last_valid)
                finite_mask.append(False)

        n = len(clean_arr)
        if n == 0:
            return EcgFilteredResult(
                sample_rate_hz=self.config.sample_rate_hz,
                notch_hz=self.config.notch_hz,
                raw_samples=[],
                vis_filtered=[],
                qrs_filtered=[],
                baseline_wander=[],
                valid_mask=[],
                discontinuity_resets=0,
                transient_masked_samples=0,
            )

        resets_here = 0
        if self._needs_reset(
            session_id=session_id,
            start_timestamp=start_timestamp,
            sequence_gaps=sequence_gaps,
            reboot_detected=reboot_detected,
        ):
            self.reset(initial_sample=clean_arr[0])
            resets_here = 1

        x = np.asarray(clean_arr, dtype=np.float64)

        # Remove DC/initial sample offset analytically when notch is applied or SOS bandpass runs
        # Note: sosfilt handles DC step via sosfilt_zi * x[0] cleanly.
        x_vis_in = x
        if self._notch_sos is not None and self._zi_notch is not None:
            x_vis_in, self._zi_notch = signal.sosfilt(self._notch_sos, x_vis_in, zi=self._zi_notch)
        vis_out, self._zi_vis = signal.sosfilt(self._vis_sos, x_vis_in, zi=self._zi_vis)

        x_qrs_in = x
        if self._notch_sos is not None and self._zi_qrs_notch is not None:
            x_qrs_in, self._zi_qrs_notch = signal.sosfilt(self._notch_sos, x_qrs_in, zi=self._zi_qrs_notch)
        qrs_out, self._zi_qrs = signal.sosfilt(self._qrs_sos, x_qrs_in, zi=self._zi_qrs)

        base_out, self._zi_base = signal.sosfilt(self._base_sos, x, zi=self._zi_base)

        valid_mask: List[bool] = []
        masked_count = 0
        for i in range(n):
            is_transient = self._transient_remaining > 0
            if is_transient:
                self._transient_remaining -= 1
                masked_count += 1
            valid_mask.append(bool(finite_mask[i] and not is_transient))

        self._session_id = session_id if session_id is not None else self._session_id
        if end_timestamp is not None:
            self._last_end_ts = end_timestamp
        elif start_timestamp is not None:
            self._last_end_ts = start_timestamp + (n / self.config.sample_rate_hz)

        return EcgFilteredResult(
            sample_rate_hz=self.config.sample_rate_hz,
            notch_hz=self.config.notch_hz,
            raw_samples=raw_list,
            vis_filtered=[round(float(v), 4) for v in vis_out],
            qrs_filtered=[round(float(v), 4) for v in qrs_out],
            baseline_wander=[round(float(v), 4) for v in base_out],
            valid_mask=valid_mask,
            discontinuity_resets=resets_here,
            transient_masked_samples=masked_count,
        )
