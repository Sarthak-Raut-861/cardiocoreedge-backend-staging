"""
dedup_remediation.py
====================
Phase D2.6.1: Non-destructive BLE ECG duplicate packet detection,
provenance-aware deduplicated read projection, and idempotent/reversible
technical baseline remediation.

Strict constraints:
- Never mutates or deletes original raw telemetry rows or historical twin states.
- Only strips packets backed by reliable forensic evidence:
  adjacent duplicate (sequence_number, 25-sample chunk) pairs when valid
  per-packet `ecg_sequence_numbers` metadata aligns with `ecg_samples`
  (`len(ecg_samples) == len(ecg_sequence_numbers) * 25`).
- Preserves raw counts and flags alongside deduplicated views.
"""

from __future__ import annotations

from dataclasses import dataclass
import hashlib
import json
import sqlite3
import time
from pathlib import Path
from typing import Any, Dict, List, Mapping, Optional, Sequence, Tuple

from src.adaptive_engine import PersonalBaselineTracker, RunningStats
from .baseline_adapter import (
    PHYSIOLOGICAL_CHANNELS,
    TECHNICAL_CHANNELS,
    BaselineLifecycleState,
    TelemetryBaselineAdapter,
)
from .models import TelemetryObservation
from .processor import TelemetryProcessor
from .repository import TelemetryRepository
from .twin_catalog import BIOMARKER_MODEL_VERSION, TWIN_ALGORITHM_VERSION

REMEDIATION_VERSION = "d2.6.1-remediation-1.0.0"
DETECTION_METHODOLOGY = "adjacent_same_seq_and_identical_25_sample_chunk"
SAMPLES_PER_BLE_PACKET = 25


@dataclass(frozen=True)
class BatchDeduplicationResult:
    """Result of forensic packet-level inspection on a single batch."""

    integrity_status: str
    duplicate_packet_count: int
    original_sample_count: int
    deduplicated_sample_count: int
    original_packet_count: int
    deduplicated_packet_count: int
    deduplicated_samples: List[float]
    deduplicated_sequence_numbers: List[int]
    raw_sequence_gaps: int
    recomputed_sequence_gaps: int
    remediation_metadata: Dict[str, Any]


def _recompute_forward_gaps(seqs: Sequence[int]) -> int:
    if len(seqs) < 2:
        return 0
    gaps = 0
    for i in range(1, len(seqs)):
        prev_s = int(seqs[i - 1]) & 0xFF
        curr_s = int(seqs[i]) & 0xFF
        expected = (prev_s + 1) & 0xFF
        delta = (curr_s - expected) & 0xFF
        if delta != 0 and delta < 128:
            gaps += 1
    return gaps


def inspect_and_deduplicate_ecg_payload(
    ecg_samples: Optional[Sequence[Any]],
    ecg_sequence_numbers: Optional[Sequence[Any]],
    *,
    raw_sample_count: Optional[int] = None,
    raw_packet_count: Optional[int] = None,
    raw_sequence_gaps: int = 0,
    samples_per_packet: int = SAMPLES_PER_BLE_PACKET,
    batch_id: Optional[str] = None,
    session_id: Optional[str] = None,
) -> BatchDeduplicationResult:
    """
    Forensically inspect a telemetry batch's packet sequences and sample chunks.

    Does NOT strip sequential packets (e.g. `seq 10 -> 11`) even if their ADC
    values are identical. Only strips consecutive identical pairs where BOTH:
      1. `ecg_sequence_numbers[i] == last_kept_seq`
      2. The exact 25-sample chunk `ecg_samples[i*25:(i+1)*25]` equals the prior chunk.
    """
    samples = [float(x) for x in (ecg_samples or [])]
    seqs = [int(x) for x in (ecg_sequence_numbers or [])]
    orig_samples = int(raw_sample_count) if raw_sample_count is not None else len(samples)
    orig_pkts = int(raw_packet_count) if raw_packet_count is not None else (len(seqs) or 1)
    raw_gaps = int(raw_sequence_gaps or 0)

    if not samples:
        return BatchDeduplicationResult(
            integrity_status="CLEAN",
            duplicate_packet_count=0,
            original_sample_count=orig_samples,
            deduplicated_sample_count=0,
            original_packet_count=orig_pkts,
            deduplicated_packet_count=orig_pkts,
            deduplicated_samples=[],
            deduplicated_sequence_numbers=seqs,
            raw_sequence_gaps=raw_gaps,
            recomputed_sequence_gaps=raw_gaps,
            remediation_metadata={},
        )

    if not seqs or len(samples) != len(seqs) * samples_per_packet:
        # Legacy batch lacking aligned per-packet GATT sequence metadata; keep untouched.
        return BatchDeduplicationResult(
            integrity_status="LEGACY_NO_PKT_SEQ",
            duplicate_packet_count=0,
            original_sample_count=orig_samples,
            deduplicated_sample_count=len(samples),
            original_packet_count=orig_pkts,
            deduplicated_packet_count=orig_pkts,
            deduplicated_samples=samples,
            deduplicated_sequence_numbers=seqs,
            raw_sequence_gaps=raw_gaps,
            recomputed_sequence_gaps=raw_gaps,
            remediation_metadata={},
        )

    kept_samples: List[float] = []
    kept_seqs: List[int] = []
    dup_pkts = 0
    prev_seq: Optional[int] = None
    prev_chunk: Optional[List[float]] = None

    for idx, seq_val in enumerate(seqs):
        chunk = samples[idx * samples_per_packet : (idx + 1) * samples_per_packet]
        seq_u8 = seq_val & 0xFF
        if prev_seq is not None and seq_u8 == prev_seq and chunk == prev_chunk:
            dup_pkts += 1
            continue
        kept_samples.extend(chunk)
        kept_seqs.append(seq_u8)
        prev_seq = seq_u8
        prev_chunk = chunk

    if dup_pkts == 0:
        return BatchDeduplicationResult(
            integrity_status="CLEAN",
            duplicate_packet_count=0,
            original_sample_count=orig_samples,
            deduplicated_sample_count=len(samples),
            original_packet_count=orig_pkts,
            deduplicated_packet_count=len(kept_seqs),
            deduplicated_samples=samples,
            deduplicated_sequence_numbers=seqs,
            raw_sequence_gaps=raw_gaps,
            recomputed_sequence_gaps=raw_gaps,
            remediation_metadata={},
        )

    recomputed_gaps = _recompute_forward_gaps(kept_seqs)
    dedup_samples_cnt = len(kept_samples)
    dedup_pkt_cnt = len(kept_seqs)
    meta = {
        "remediation_version": REMEDIATION_VERSION,
        "detection_methodology": DETECTION_METHODOLOGY,
        "processed_at": time.time(),
        "source_batch_id": batch_id,
        "source_session_id": session_id,
        "original_sample_count": orig_samples,
        "deduplicated_sample_count": dedup_samples_cnt,
        "duplicate_packet_count": dup_pkts,
        "raw_sequence_gaps": raw_gaps,
        "recomputed_sequence_gaps": recomputed_gaps,
    }
    return BatchDeduplicationResult(
        integrity_status="DUPLICATE_PACKETS_DETECTED",
        duplicate_packet_count=dup_pkts,
        original_sample_count=orig_samples,
        deduplicated_sample_count=dedup_samples_cnt,
        original_packet_count=orig_pkts,
        deduplicated_packet_count=dedup_pkt_cnt,
        deduplicated_samples=kept_samples,
        deduplicated_sequence_numbers=kept_seqs,
        raw_sequence_gaps=raw_gaps,
        recomputed_sequence_gaps=recomputed_gaps,
        remediation_metadata=meta,
    )


def apply_deduplicated_projection_to_batch_dict(d: Dict[str, Any]) -> Dict[str, Any]:
    """
    Provenance-aware read helper for a serialized telemetry batch dictionary.
    Replaces `ecg_samples`, `sample_count`, `packet_count`, `ecg_sequence_numbers`,
    and `ecg_sequence_gaps` with forensically verified unique packets while
    retaining `raw_*` provenance fields.
    """
    ecg = d.get("ecg_samples") or []
    seqs = d.get("ecg_sequence_numbers") or []
    orig_cnt = int(d.get("original_sample_count") or d.get("sample_count") or len(ecg))
    raw_pkts = int(d.get("packet_count") or len(seqs) or 1)
    raw_gaps = int(d.get("ecg_sequence_gaps") or 0)

    res = inspect_and_deduplicate_ecg_payload(
        ecg,
        seqs,
        raw_sample_count=orig_cnt,
        raw_packet_count=raw_pkts,
        raw_sequence_gaps=raw_gaps,
        batch_id=d.get("batch_id"),
        session_id=d.get("session_id"),
    )

    if res.duplicate_packet_count > 0:
        d["raw_sample_count"] = res.original_sample_count
        d["raw_packet_count"] = res.original_packet_count
        d["raw_ecg_sequence_gaps"] = res.raw_sequence_gaps
        d["raw_ecg_sequence_numbers"] = seqs
        d["ecg_samples"] = res.deduplicated_samples
        d["ecg_sequence_numbers"] = res.deduplicated_sequence_numbers
        d["sample_count"] = res.deduplicated_sample_count
        d["packet_count"] = res.deduplicated_packet_count
        d["ecg_sequence_gaps"] = res.recomputed_sequence_gaps
        d["integrity_status"] = res.integrity_status
        d["duplicate_packet_count"] = res.duplicate_packet_count
        d["original_sample_count"] = res.original_sample_count
        d["deduplicated_sample_count"] = res.deduplicated_sample_count
        d["duplicate_telemetry_detected"] = True
        if not d.get("remediation_metadata"):
            d["remediation_metadata"] = res.remediation_metadata
    else:
        d["integrity_status"] = d.get("integrity_status") or res.integrity_status
        d["duplicate_packet_count"] = int(d.get("duplicate_packet_count") or 0)
        d["original_sample_count"] = int(d.get("original_sample_count") or orig_cnt)
        d["deduplicated_sample_count"] = int(
            d.get("deduplicated_sample_count") or res.deduplicated_sample_count
        )
        d["duplicate_telemetry_detected"] = (
            d["integrity_status"] == "DUPLICATE_PACKETS_DETECTED"
        )
    return d


def enrich_session_row_provenance(
    conn: sqlite3.Connection, user_id: int, sess_dict: Dict[str, Any]
) -> Dict[str, Any]:
    """Attach provenance & deduplicated sample metrics to a recording session response."""
    sid = sess_dict.get("session_id")
    if not sid:
        return sess_dict
    agg = conn.execute(
        """
        SELECT
            COUNT(*) AS row_cnt,
            SUM(COALESCE(sample_count, 0)) AS raw_smp,
            SUM(COALESCE(deduplicated_sample_count, sample_count, 0)) AS dedup_smp,
            SUM(COALESCE(duplicate_packet_count, 0)) AS dup_pkts,
            SUM(CASE WHEN integrity_status = 'DUPLICATE_PACKETS_DETECTED' THEN 1 ELSE 0 END) AS dup_batches,
            SUM(CASE WHEN integrity_status = 'DUPLICATE_PACKETS_DETECTED' THEN COALESCE(ecg_sequence_gaps, 0) ELSE 0 END) AS raw_dup_gaps
        FROM telemetry_batches
        WHERE user_id = ? AND session_id = ?
        """,
        (user_id, sid),
    ).fetchone()

    raw_total = int(sess_dict.get("original_sample_count") or sess_dict.get("total_samples") or 0)
    dedup_total = (
        int(agg["dedup_smp"] or 0)
        if agg and agg["dup_batches"]
        else int(sess_dict.get("deduplicated_sample_count") or raw_total)
    )
    dup_pkts = int(sess_dict.get("duplicate_packet_count") or (agg["dup_pkts"] if agg else 0) or 0)
    status = sess_dict.get("integrity_status") or (
        "DUPLICATE_PACKETS_DETECTED" if dup_pkts > 0 else "CLEAN"
    )
    sess_dict["raw_total_samples"] = raw_total
    sess_dict["original_sample_count"] = raw_total
    sess_dict["deduplicated_sample_count"] = dedup_total
    sess_dict["duplicate_packet_count"] = dup_pkts
    sess_dict["integrity_status"] = status
    sess_dict["duplicate_telemetry_detected"] = status == "DUPLICATE_PACKETS_DETECTED"
    raw_seq_gaps = int(sess_dict.get("sequence_gaps") or 0)
    sess_dict["raw_sequence_gaps"] = raw_seq_gaps
    if status == "DUPLICATE_PACKETS_DETECTED":
        sess_dict["total_samples"] = dedup_total
        # Check stored remediation_metadata_json for recomputed gaps if available
        remed_raw = sess_dict.get("remediation_metadata_json")
        if isinstance(remed_raw, str) and remed_raw:
            try:
                remed_parsed = json.loads(remed_raw)
                if "recomputed_gaps" in remed_parsed:
                    sess_dict["sequence_gaps"] = int(remed_parsed["recomputed_gaps"])
            except Exception:
                pass
        elif "recomputed_gaps" in (sess_dict.get("remediation_metadata") or {}):
            sess_dict["sequence_gaps"] = int(sess_dict["remediation_metadata"]["recomputed_gaps"])
        else:
            # Subtract spurious 1-gap-per-duplicate-packet when unannotated in session summary
            sess_dict["sequence_gaps"] = max(0, raw_seq_gaps - dup_pkts)
    return sess_dict


def remediate_historical_duplication(
    db_path: Path | str,
    *,
    expected_email: str = "sarthak123@gmail.com",
    expected_user_id: int = 13,
    target_session_ids: Optional[Sequence[str]] = None,
    dry_run: bool = True,
) -> Dict[str, Any]:
    """
    Non-destructive, idempotent, and reversible historical remediation:
    1. Verifies target user account by BOTH email and numeric ID.
    2. Inspects stored batches, tags affected rows with additive integrity metadata
       (never overwriting raw `ecg_samples` or `sample_count`).
    3. Recomputes technical baseline channels (`motion_index`, `accel_magnitude_mg`,
       `ecg_amplitude_range`) across deduplicated 5s windows while preserving
       unaffected physiological baseline channels untouched.
    4. Stores pre-remediation snapshot for full reversibility and appends one
       idempotent remediation version entry into `digital_twin_state_history`.
    """
    db_file = Path(db_path)
    if not db_file.exists():
        raise FileNotFoundError(f"SQLite database not found: {db_file}")

    conn = sqlite3.connect(str(db_file), timeout=30.0)
    conn.row_factory = sqlite3.Row
    try:
        user_row = conn.execute(
            "SELECT id, email, name, role FROM users WHERE LOWER(email) = LOWER(?)",
            (expected_email,),
        ).fetchone()
        if not user_row:
            raise ValueError(
                f"Expected patient account '{expected_email}' not found; aborting safely."
            )
        if int(user_row["id"]) != int(expected_user_id) or str(user_row["role"]) != "patient":
            raise ValueError(
                f"Account verification mismatch for '{expected_email}': "
                f"found id={user_row['id']} role={user_row['role']}, expected id={expected_user_id} role=patient"
            )

        user_id = int(user_row["id"])
        batch_rows = conn.execute(
            """
            SELECT * FROM telemetry_batches
            WHERE user_id = ?
            ORDER BY start_timestamp ASC, sequence_number ASC, id ASC
            """,
            (user_id,),
        ).fetchall()

        target_set = set(target_session_ids) if target_session_ids else None
        repo = TelemetryRepository(conn)
        clean_obs_by_session: Dict[str, List[TelemetryObservation]] = {}
        session_stats: Dict[str, Dict[str, Any]] = {}
        batch_updates: List[Tuple[str, int, int, int, str, int]] = []
        now = time.time()

        for row in batch_rows:
            sid = str(row["session_id"])
            ecg = json.loads(row["ecg_samples"]) if row["ecg_samples"] else []
            seqs = json.loads(row["ecg_sequence_numbers"]) if row["ecg_sequence_numbers"] else []
            orig_cnt = int(row["sample_count"] or len(ecg))
            raw_pkts = int(row["packet_count"] or len(seqs) or 1)
            raw_gaps = int(row["ecg_sequence_gaps"] or 0)

            res = inspect_and_deduplicate_ecg_payload(
                ecg,
                seqs,
                raw_sample_count=orig_cnt,
                raw_packet_count=raw_pkts,
                raw_sequence_gaps=raw_gaps,
                batch_id=row["batch_id"],
                session_id=sid,
            )

            s_agg = session_stats.setdefault(
                sid,
                {
                    "batches": 0,
                    "batches_with_dups": 0,
                    "raw_samples": 0,
                    "dedup_samples": 0,
                    "dup_packets": 0,
                    "raw_gaps": 0,
                    "recomputed_gaps": 0,
                },
            )
            s_agg["batches"] += 1
            s_agg["raw_samples"] += orig_cnt
            s_agg["dedup_samples"] += res.deduplicated_sample_count
            s_agg["dup_packets"] += res.duplicate_packet_count
            s_agg["raw_gaps"] += raw_gaps
            s_agg["recomputed_gaps"] += res.recomputed_sequence_gaps
            if res.duplicate_packet_count > 0:
                s_agg["batches_with_dups"] += 1

            meta_json = json.dumps(res.remediation_metadata) if res.remediation_metadata else None
            batch_updates.append(
                (
                    res.integrity_status,
                    res.duplicate_packet_count,
                    res.original_sample_count,
                    res.deduplicated_sample_count,
                    meta_json,
                    int(row["id"]),
                )
            )

            if target_set is None or sid in target_set or True:
                obs = repo._row_to_observation(row)
                obs.ecg_samples = list(res.deduplicated_samples)
                obs.sample_count = res.deduplicated_sample_count
                obs.packet_count = res.deduplicated_packet_count
                obs.ecg_sequence_gaps = res.recomputed_sequence_gaps
                clean_obs_by_session.setdefault(sid, []).append(obs)

        # Load current baseline state ("before")
        pb_row = conn.execute(
            "SELECT state_json, updated_at FROM personal_baseline_state WHERE user_id = ?",
            (user_id,),
        ).fetchone()
        before_state = json.loads(pb_row["state_json"]) if pb_row else {}
        # If previously remediated, allow comparison against pre-remediation snapshot if present
        before_tracker_stats = (
            dict(before_state.get("tracker", {}).get("stats", {}))
            if before_state
            else {}
        )
        before_durations = dict(before_state.get("channel_durations", {}))

        # Recompute technical channels across deduplicated 5s windows per session
        processor = TelemetryProcessor()
        new_adapter = TelemetryBaselineAdapter(baseline_version=REMEDIATION_VERSION)
        # Copy unaffected physiological channels verbatim from existing tracker
        if before_state and "tracker" in before_state:
            old_tracker = PersonalBaselineTracker.from_dict(before_state["tracker"])
            for phys_ch in PHYSIOLOGICAL_CHANNELS:
                if phys_ch in old_tracker.stats:
                    st = old_tracker.stats[phys_ch]
                    copied = RunningStats()
                    copied.n = st.n
                    copied.mean = st.mean
                    copied.m2 = st.m2
                    new_adapter.tracker.stats[phys_ch] = copied
                    if phys_ch in old_tracker.recent:
                        new_adapter.tracker.recent[phys_ch] = list(old_tracker.recent[phys_ch])
                if phys_ch in before_durations:
                    new_adapter.channel_durations[phys_ch] = float(before_durations[phys_ch])
                if phys_ch in before_state.get("channel_last_ts", {}):
                    new_adapter.channel_last_ts[phys_ch] = float(
                        before_state["channel_last_ts"][phys_ch]
                    )

        clean_windows_count = 0
        for sid, obs_list in sorted(
            clean_obs_by_session.items(),
            key=lambda kv: kv[1][0].start_timestamp if kv[1] else 0.0,
        ):
            # Exclude empty 0-sample heartbeat/motion keepalive fragments when real ECG
            # batches exist in the same session, preserving normal 5s motion-only tests.
            has_ecg_in_session = any(o.sample_count > 0 for o in obs_list)
            eligible_obs = (
                [o for o in obs_list if o.sample_count > 0]
                if has_ecg_in_session
                else obs_list
            )
            windows = processor.process_observations(
                user_id=user_id,
                observations=eligible_obs,
                window_size_seconds=5.0,
            )
            for win in windows:
                if win.window_duration_seconds <= 0.0:
                    continue
                res = new_adapter.process_window(win)
                if res.updated_features:
                    clean_windows_count += 1

        after_state = new_adapter.to_dict()
        # Preserve original pre-remediation snapshot on first run for reversibility
        pre_snapshot = before_state.get("remediation_pre_snapshot") or {
            "tracker_stats": before_tracker_stats,
            "channel_durations": before_durations,
            "captured_at": pb_row["updated_at"] if pb_row else now,
        }
        provenance = {
            "remediation_version": REMEDIATION_VERSION,
            "verified_user_id": user_id,
            "verified_email": str(user_row["email"]),
            "affected_sessions": sorted(
                sid for sid, st in session_stats.items() if st["dup_packets"] > 0
            ),
            "clean_windows_recomputed": clean_windows_count,
            "applied_at": now,
        }
        after_state["remediation_pre_snapshot"] = pre_snapshot
        after_state["remediation_provenance"] = provenance

        after_tracker_stats = after_state.get("tracker", {}).get("stats", {})
        after_durations = after_state.get("channel_durations", {})

        report = {
            "dry_run": dry_run,
            "user": dict(user_row),
            "sessions_audited": session_stats,
            "clean_windows_recomputed": clean_windows_count,
            "before_technical_baseline": {
                ch: before_tracker_stats.get(ch) for ch in TECHNICAL_CHANNELS
            },
            "after_technical_baseline": {
                ch: after_tracker_stats.get(ch) for ch in TECHNICAL_CHANNELS
            },
            "before_physiological_baseline": {
                ch: before_tracker_stats.get(ch) for ch in PHYSIOLOGICAL_CHANNELS
            },
            "after_physiological_baseline": {
                ch: after_tracker_stats.get(ch) for ch in PHYSIOLOGICAL_CHANNELS
            },
            "before_durations_s": {
                ch: round(float(before_durations.get(ch, 0.0)), 3)
                for ch in TECHNICAL_CHANNELS
            },
            "after_durations_s": {
                ch: round(float(after_durations.get(ch, 0.0)), 3)
                for ch in TECHNICAL_CHANNELS
            },
            "remediation_version": REMEDIATION_VERSION,
        }

        if dry_run:
            return report

        # Apply atomically inside one transaction
        remed_hash = hashlib.sha256(
            json.dumps(
                {
                    "version": REMEDIATION_VERSION,
                    "user_id": user_id,
                    "after_stats": after_tracker_stats,
                    "sessions": sorted(provenance["affected_sessions"]),
                },
                sort_keys=True,
            ).encode()
        ).hexdigest()

        with conn:
            conn.executemany(
                """
                UPDATE telemetry_batches
                SET integrity_status = ?,
                    duplicate_packet_count = ?,
                    original_sample_count = COALESCE(original_sample_count, ?),
                    deduplicated_sample_count = ?,
                    remediation_metadata_json = ?
                WHERE id = ?
                """,
                batch_updates,
            )

            for sid, st in session_stats.items():
                sess_status = (
                    "DUPLICATE_PACKETS_DETECTED" if st["dup_packets"] > 0 else "CLEAN"
                )
                sess_meta = json.dumps(
                    {
                        "remediation_version": REMEDIATION_VERSION,
                        "detection_methodology": DETECTION_METHODOLOGY,
                        "processed_at": now,
                        "batches_with_dups": st["batches_with_dups"],
                        "raw_samples": st["raw_samples"],
                        "deduplicated_samples": st["dedup_samples"],
                        "duplicate_packets": st["dup_packets"],
                        "raw_gaps": st["raw_gaps"],
                        "recomputed_gaps": st["recomputed_gaps"],
                    }
                )
                conn.execute(
                    """
                    UPDATE recording_sessions
                    SET integrity_status = ?,
                        duplicate_packet_count = ?,
                        original_sample_count = COALESCE(original_sample_count, total_samples),
                        deduplicated_sample_count = ?,
                        remediation_metadata_json = ?
                    WHERE user_id = ? AND session_id = ?
                    """,
                    (
                        sess_status,
                        st["dup_packets"],
                        st["dedup_samples"],
                        sess_meta,
                        user_id,
                        sid,
                    ),
                )

            conn.execute(
                """
                INSERT INTO personal_baseline_state(user_id, state_json, updated_at)
                VALUES (?, ?, ?)
                ON CONFLICT(user_id) DO UPDATE SET
                    state_json = excluded.state_json,
                    updated_at = excluded.updated_at
                """,
                (user_id, json.dumps(after_state), now),
            )

            # Append versioned remediation entry idempotently
            existing_hist = conn.execute(
                "SELECT id FROM digital_twin_state_history WHERE user_id = ? AND window_hash = ?",
                (user_id, remed_hash),
            ).fetchone()
            if not existing_hist:
                max_ver_row = conn.execute(
                    "SELECT COALESCE(MAX(version), 0) v FROM digital_twin_state_history WHERE user_id = ?",
                    (user_id,),
                ).fetchone()
                next_ver = int(max_ver_row["v"]) + 1
                conn.execute(
                    """
                    INSERT INTO digital_twin_state_history(
                        user_id, version, algorithm_version, model_version,
                        sufficiency_status, window_start, window_end, window_hash,
                        state_json, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        user_id,
                        next_ver,
                        TWIN_ALGORITHM_VERSION,
                        BIOMARKER_MODEL_VERSION,
                        "PARTIAL_HARDWARE_ONLY",
                        0.0,
                        now,
                        remed_hash,
                        json.dumps(
                            {
                                "event": "D2_6_1_TECHNICAL_BASELINE_REMEDIATION",
                                "remediation_version": REMEDIATION_VERSION,
                                "affected_sessions": provenance["affected_sessions"],
                                "clean_windows_recomputed": clean_windows_count,
                                "motion_n": after_tracker_stats.get("motion_index", {}).get("n", 0),
                                "hr_n": 0,
                                "hrv_n": 0,
                            }
                        ),
                        now,
                    ),
                )
        report["remediation_history_hash"] = remed_hash
        return report
    finally:
        conn.close()


def revert_remediated_baseline(
    db_path: Path | str, *, user_id: int = 13
) -> Dict[str, Any]:
    """Restore pre-remediation technical baseline stats cleanly if rollback is ever requested."""
    conn = sqlite3.connect(str(db_path), timeout=30.0)
    conn.row_factory = sqlite3.Row
    try:
        row = conn.execute(
            "SELECT state_json FROM personal_baseline_state WHERE user_id = ?",
            (user_id,),
        ).fetchone()
        if not row:
            return {"reverted": False, "reason": "No baseline state found"}
        state = json.loads(row["state_json"])
        pre = state.get("remediation_pre_snapshot")
        if not pre:
            return {"reverted": False, "reason": "No pre-remediation snapshot present"}
        tracker = state.get("tracker", {})
        tracker["stats"] = pre.get("tracker_stats", {})
        restored = {
            **state,
            "tracker": tracker,
            "channel_durations": pre.get("channel_durations", {}),
        }
        restored.pop("remediation_provenance", None)
        with conn:
            conn.execute(
                "UPDATE personal_baseline_state SET state_json = ?, updated_at = ? WHERE user_id = ?",
                (json.dumps(restored), time.time(), user_id),
            )
        return {"reverted": True, "user_id": user_id}
    finally:
        conn.close()
