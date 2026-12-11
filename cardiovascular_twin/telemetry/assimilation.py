"""
assimilation.py
===============
Digital Twin Assimilation Bridge.

Bridges ProcessedTelemetryWindow observations from the telemetry processing layer
to the personal baseline (Welford) and the existing Biomarker Digital Twin.

Strict constraints:
- Reuses existing Welford PersonalBaselineTracker (adaptive_engine.py).
- Reuses existing BiomarkerTwin and 11-step update cycle (biomarker_twin.py).
- Enforces window-level idempotency via StatePersistenceRepository.
- Preserves separation between WEARABLE observations and CLINICAL LAB data.
- Never fabricates laboratory lipid/biomarker measurements.
- Enforces strict patient isolation.
"""

from __future__ import annotations

import logging
import time
from collections import deque
from dataclasses import asdict, dataclass, field
from typing import Any, Callable, Dict, List, Mapping, Optional, Sequence, Tuple

from src.adaptive_engine import PersonalBaselineTracker
from src.biomarker_twin import BiomarkerTwin, TwinState
from .baseline_adapter import BaselineLifecycleState, BaselineUpdateResult, TelemetryBaselineAdapter
from .models import ProcessedTelemetryWindow, SignalQuality
from .state_persistence import StatePersistenceRepository
from .twin_catalog import BIOMARKER_MODEL_VERSION, TWIN_ALGORITHM_VERSION

logger = logging.getLogger("cardiocore.assimilation")


@dataclass
class AssimilationResult:
    """Complete result of a telemetry window assimilation step."""
    user_id: int
    window_start: float
    window_end: float
    window_hash: str
    already_assimilated: bool
    assimilated: bool
    baseline_update: Optional[BaselineUpdateResult]
    twin_state: Optional[Dict[str, Any]]
    source_batch_ids: List[str]
    device_ids: List[str]
    session_ids: List[str]
    processing_timestamp: float
    message: str

    def to_dict(self) -> Dict[str, Any]:
        return {
            "user_id": self.user_id,
            "window_start": self.window_start,
            "window_end": self.window_end,
            "window_hash": self.window_hash,
            "already_assimilated": self.already_assimilated,
            "assimilated": self.assimilated,
            "baseline_update": self.baseline_update.to_dict() if self.baseline_update else None,
            "twin_state": self.twin_state,
            "source_batch_ids": self.source_batch_ids,
            "device_ids": self.device_ids,
            "session_ids": self.session_ids,
            "processing_timestamp": self.processing_timestamp,
            "message": self.message,
        }


class DigitalTwinAssimilationService:
    """Orchestrates telemetry assimilation into personal baseline and Digital Twin.
    
    Parameters
    ----------
    persistence : StatePersistenceRepository
        Repository for baseline and twin state persistence and idempotency tracking.
    warmup_samples : int
        Number of valid window updates required for baseline to reach READY.
    """

    def __init__(
        self,
        persistence: StatePersistenceRepository,
        warmup_samples: int = 14,
    ) -> None:
        self.persistence = persistence
        self.warmup_samples = warmup_samples

    # ------------------------------------------------------------------ #
    # Twin instantiation / restoration helper
    # ------------------------------------------------------------------ #
    def _restore_or_create_twin(
        self, user_id: int, profile: Mapping[str, Any]
    ) -> Tuple[BiomarkerTwin, Optional[Dict[str, Any]]]:
        """Instantiate BiomarkerTwin and restore snapshot if persisted."""
        clean_profile = dict(profile)
        defaults = {
            "baseline_total_cholesterol": 190.0,
            "baseline_hdl": 50.0,
            "baseline_triglycerides": 130.0,
            "baseline_resting_hr": 65.0,
            "baseline_hrv_rmssd": 40.0,
            "baseline_systolic": 120.0,
            "baseline_diastolic": 80.0,
        }
        for k, v in defaults.items():
            if clean_profile.get(k) is None:
                clean_profile[k] = v

        twin = BiomarkerTwin(clean_profile)
        persisted = self.persistence.load_twin_state(user_id)
        if persisted and "snapshot" in persisted:
            snap = persisted["snapshot"]
            twin.days_seen = int(snap.get("days_seen", 0))
            twin.trend = snap.get("trend")
            twin.risk_history = deque(snap.get("risk_history", []), maxlen=twin.history_len)
            twin.biomarker_history = deque(snap.get("biomarker_history", []), maxlen=twin.history_len)
            twin.alerts_raised = snap.get("alerts_raised", [])
            if "baselines" in snap:
                twin.baselines = PersonalBaselineTracker.from_dict(snap["baselines"])
            if "state" in snap:
                st = snap["state"]
                twin.state = TwinState(**{k: v for k, v in st.items() if k in TwinState.__dataclass_fields__})
        return twin, persisted

    # ------------------------------------------------------------------ #
    # Main assimilation entry point
    # ------------------------------------------------------------------ #
    def assimilate_window(
        self,
        user_id: int,
        window: ProcessedTelemetryWindow,
        profile: Mapping[str, Any],
    ) -> AssimilationResult:
        """Assimilate one ProcessedTelemetryWindow for a user.
        
        Steps:
        1. Compute deterministic window hash and verify idempotency.
        2. Load user's personal baseline adapter.
        3. Extract eligible features and update baseline through Welford algorithm.
        4. Translate eligible wearable features into BiomarkerTwin observation format.
        5. Invoke BiomarkerTwin update cycle (preserving separation of wearable vs lab data).
        6. Persist updated baseline adapter and twin state.
        7. Record window hash to prevent duplicate assimilation.
        """
        now = time.time()
        # 0. Timestamp / duration guard
        if window.window_end <= window.window_start:
            return AssimilationResult(
                user_id=user_id,
                window_start=window.window_start,
                window_end=window.window_end,
                window_hash="",
                already_assimilated=False,
                assimilated=False,
                baseline_update=None,
                twin_state=None,
                source_batch_ids=window.source_batch_ids,
                device_ids=window.device_ids,
                session_ids=window.session_ids,
                processing_timestamp=now,
                message="Rejected invalid window with non-positive duration.",
            )

        win_hash = self.persistence.compute_window_hash(user_id, window)

        # 1. Window & Batch Idempotency Check
        existing_batches = self.persistence.get_assimilated_batch_ids(user_id, window.source_batch_ids)
        all_batches_seen = bool(window.source_batch_ids) and all(
            bid in existing_batches for bid in window.source_batch_ids
        )
        if self.persistence.is_window_assimilated(user_id, win_hash) or all_batches_seen:
            logger.info("Window %s already assimilated for user %s. Skipping.", win_hash[:8], user_id)
            current_twin = self.persistence.load_twin_state(user_id)
            return AssimilationResult(
                user_id=user_id,
                window_start=window.window_start,
                window_end=window.window_end,
                window_hash=win_hash,
                already_assimilated=True,
                assimilated=False,
                baseline_update=None,
                twin_state=current_twin.get("snapshot", {}).get("state") if current_twin else None,
                source_batch_ids=window.source_batch_ids,
                device_ids=window.device_ids,
                session_ids=window.session_ids,
                processing_timestamp=now,
                message="Window or source batches were previously assimilated. Idempotency enforced.",
            )

        # 2. Baseline update (handles invalid-quality rejection and out-of-order Welford safety)
        baseline_adapter = self.persistence.load_baseline_adapter(
            user_id, warmup_samples=self.warmup_samples
        )
        baseline_res = baseline_adapter.process_window(window)

        # 3. Translate usable physiological observations to Digital Twin input format
        # NOTE: In Phase D, HR/HRV are deferred to Phase E and SpO2 is disabled.
        # Motion/raw ADC alone MUST NOT invoke synthetic BiomarkerTwin updates.
        obs: Dict[str, Any] = {}
        if "resting_heart_rate" in baseline_res.updated_features:
            obs["resting_heart_rate"] = window.heart_rate.mean
        if "hrv_rmssd" in baseline_res.updated_features:
            obs["hrv_rmssd"] = window.hrv.mean
        if "spo2" in baseline_res.updated_features:
            obs["nocturnal_spo2_pct"] = window.spo2.mean

        has_physiological_vitals = bool(
            "resting_heart_rate" in obs or "hrv_rmssd" in obs
        )

        # Preserve separation: Lab biomarkers (TC, HDL, LDL, TG, CRP, DD)
        # come strictly from user profile / lab records, NEVER wearable observations.
        current_persisted = self.persistence.load_twin_state(user_id)
        last_window_end = (
            float(current_persisted["last_window_end"])
            if current_persisted and current_persisted.get("last_window_end") is not None
            else None
        )
        is_out_of_order = last_window_end is not None and window.window_end < last_window_end

        twin_state_dict: Optional[Dict[str, Any]] = None
        new_twin_snapshot: Optional[Dict[str, Any]] = None
        if has_physiological_vitals and not is_out_of_order:
            twin, _ = self._restore_or_create_twin(user_id, profile)
            day_idx = twin.days_seen
            twin.update(obs, day_index=day_idx)
            twin_state_dict = twin.state.to_dict()
            new_twin_snapshot = {"snapshot": twin.snapshot()}
        else:
            if current_persisted and "snapshot" in current_persisted:
                twin_state_dict = current_persisted["snapshot"].get("state")

        # Determine readiness & commit atomically in a single transaction
        has_motion = "motion_index" in baseline_res.updated_features or any(
            k in baseline_adapter.tracker.stats for k in ("motion_index", "accel_magnitude_mg")
        )
        suff_status = (
            "READY"
            if (twin_state_dict is not None and has_physiological_vitals)
            else ("PARTIAL_HARDWARE_ONLY" if (has_motion or window.ecg and window.ecg.sample_count > 0) else "INSUFFICIENT_DATA")
        )
        history_payload = {
            "updated_features": baseline_res.updated_features,
            "skipped_features": baseline_res.skipped_features,
            "out_of_order_window": is_out_of_order,
            "source_batch_count": len(window.source_batch_ids),
            "motion_n": baseline_adapter.tracker.stats["motion_index"].n if "motion_index" in baseline_adapter.tracker.stats else 0,
            "hr_n": baseline_adapter.tracker.stats["resting_heart_rate"].n if "resting_heart_rate" in baseline_adapter.tracker.stats else 0,
            "hrv_n": baseline_adapter.tracker.stats["hrv_rmssd"].n if "hrv_rmssd" in baseline_adapter.tracker.stats else 0,
        }
        self.persistence.commit_assimilation_transaction(
            user_id=user_id,
            adapter=baseline_adapter,
            window_hash=win_hash,
            window_start=window.window_start,
            window_end=window.window_end,
            source_batch_ids=window.source_batch_ids,
            sufficiency_status=suff_status,
            history_payload=history_payload,
            twin_snapshot=new_twin_snapshot,
            algorithm_version=TWIN_ALGORITHM_VERSION,
            model_version=BIOMARKER_MODEL_VERSION,
        )

        return AssimilationResult(
            user_id=user_id,
            window_start=window.window_start,
            window_end=window.window_end,
            window_hash=win_hash,
            already_assimilated=False,
            assimilated=has_physiological_vitals and not is_out_of_order,
            baseline_update=baseline_res,
            twin_state=twin_state_dict,
            source_batch_ids=window.source_batch_ids,
            device_ids=window.device_ids,
            session_ids=window.session_ids,
            processing_timestamp=now,
            message=(
                "Out-of-order physiological window updated Welford baseline without rewinding newer twin EWMA state."
                if (has_physiological_vitals and is_out_of_order)
                else (
                    "Window successfully assimilated."
                    if has_physiological_vitals
                    else (
                        "Personal baseline updated from valid motion channels; biomarker twin update paused until validated HR/HRV (Phase E)."
                        if baseline_res.updated_features
                        else "Insufficient valid physiological inputs in window; twin not updated."
                    )
                )
            ),
        )

    def assimilate_windows(
        self,
        user_id: int,
        windows: Sequence[ProcessedTelemetryWindow],
        profile: Mapping[str, Any],
    ) -> List[AssimilationResult]:
        """Assimilate a batch of windows in guaranteed chronological order."""
        ordered = sorted(windows, key=lambda w: (w.window_start, w.window_end))
        return [self.assimilate_window(user_id=user_id, window=w, profile=profile) for w in ordered]
