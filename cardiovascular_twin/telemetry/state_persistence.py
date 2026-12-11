"""
state_persistence.py
====================
Persistence repository for continuous personal baseline and Digital Twin state.

Strict constraints:
- Operates under authenticated user_id scoping (patient isolation).
- Minimal schema extension (stores serialized state dictionaries from existing engines).
- Enforces window-level idempotency via cryptographic window hashes.
"""

from __future__ import annotations

import hashlib
import json
import sqlite3
import time
from typing import Any, Callable, Dict, List, Optional, Tuple

from .baseline_adapter import TelemetryBaselineAdapter
from .db_compat import DB_INTEGRITY_ERRORS, DB_OPERATIONAL_ERRORS
from .models import ProcessedTelemetryWindow
from .twin_catalog import BIOMARKER_MODEL_VERSION, TWIN_ALGORITHM_VERSION


class StatePersistenceRepository:
    """Manages SQLite storage for personal baseline and continuous Digital Twin state.
    
    Parameters
    ----------
    db_target : Callable[[], sqlite3.Connection]
        Function returning an open SQLite connection with Row factory.
    """

    def __init__(self, db_target: Callable[[], sqlite3.Connection]) -> None:
        self._get_db = db_target

    # ------------------------------------------------------------------ #
    # Window hash & idempotency
    # ------------------------------------------------------------------ #
    @staticmethod
    def compute_window_hash(user_id: int, window: ProcessedTelemetryWindow) -> str:
        """Deterministic SHA256 digest identifying a telemetry window for a patient."""
        sorted_batches = ",".join(sorted(window.source_batch_ids))
        content = f"{user_id}:{window.window_start:.3f}:{window.window_end:.3f}:{sorted_batches}"
        return hashlib.sha256(content.encode("utf-8")).hexdigest()

    def is_window_assimilated(self, user_id: int, window_hash: str) -> bool:
        """Check if this window has already been assimilated for this patient."""
        with self._get_db() as conn:
            row = conn.execute(
                "SELECT 1 FROM assimilated_telemetry_windows WHERE user_id = ? AND window_hash = ?",
                (user_id, window_hash),
            ).fetchone()
            return row is not None

    def record_assimilated_window(
        self, user_id: int, window_hash: str, window_start: float, window_end: float
    ) -> bool:
        """Record window hash into assimilated log; returns False if duplicate."""
        now = time.time()
        with self._get_db() as conn:
            try:
                conn.execute(
                    """
                    INSERT INTO assimilated_telemetry_windows(
                        user_id, window_hash, window_start, window_end, created_at
                    ) VALUES (?, ?, ?, ?, ?)
                    """,
                    (user_id, window_hash, window_start, window_end, now),
                )
                return True
            except DB_INTEGRITY_ERRORS:
                return False

    # ------------------------------------------------------------------ #
    # Batch-level deduplication (prevents overlap between ingest & range)
    # ------------------------------------------------------------------ #
    def get_assimilated_batch_ids(self, user_id: int, batch_ids: List[str]) -> set:
        """Return subset of batch_ids already assimilated for user_id."""
        if not batch_ids:
            return set()
        placeholders = ",".join("?" for _ in batch_ids)
        with self._get_db() as conn:
            try:
                rows = conn.execute(
                    f"SELECT batch_id FROM assimilated_telemetry_batches WHERE user_id = ? AND batch_id IN ({placeholders})",
                    [user_id, *batch_ids],
                ).fetchall()
                return {str(r["batch_id"]) for r in rows}
            except DB_OPERATIONAL_ERRORS:
                return set()

    def record_assimilated_batches(
        self,
        conn: sqlite3.Connection,
        user_id: int,
        batch_ids: List[str],
        window_hash: str,
        now_ts: float,
    ) -> None:
        for bid in batch_ids:
            conn.execute(
                """
                INSERT OR IGNORE INTO assimilated_telemetry_batches(
                    user_id, batch_id, window_hash, assimilated_at
                ) VALUES (?, ?, ?, ?)
                """,
                (user_id, str(bid), window_hash, now_ts),
            )

    # ------------------------------------------------------------------ #
    # Personal baseline state
    # ------------------------------------------------------------------ #
    def load_baseline_adapter(
        self, user_id: int, warmup_samples: int = 14
    ) -> TelemetryBaselineAdapter:
        """Load personal baseline adapter for patient, or return clean calibrating instance."""
        with self._get_db() as conn:
            row = conn.execute(
                "SELECT state_json FROM personal_baseline_state WHERE user_id = ?",
                (user_id,),
            ).fetchone()
            if not row:
                return TelemetryBaselineAdapter(warmup_samples=warmup_samples)
            data = json.loads(row["state_json"])
            return TelemetryBaselineAdapter.from_dict(data)

    def save_baseline_adapter(self, user_id: int, adapter: TelemetryBaselineAdapter) -> None:
        """Persist personal baseline adapter for patient."""
        now = time.time()
        serialized = json.dumps(adapter.to_dict())
        with self._get_db() as conn:
            conn.execute(
                """
                INSERT INTO personal_baseline_state(user_id, state_json, updated_at)
                VALUES (?, ?, ?)
                ON CONFLICT(user_id) DO UPDATE SET
                    state_json = excluded.state_json,
                    updated_at = excluded.updated_at
                """,
                (user_id, serialized, now),
            )

    # ------------------------------------------------------------------ #
    # Continuous twin state
    # ------------------------------------------------------------------ #
    def load_twin_state(self, user_id: int) -> Optional[Dict[str, Any]]:
        """Load the latest continuous Digital Twin state snapshot for patient."""
        with self._get_db() as conn:
            row = conn.execute(
                "SELECT state_json, last_window_end, updated_at FROM continuous_twin_state WHERE user_id = ?",
                (user_id,),
            ).fetchone()
            if not row:
                return None
            state = json.loads(row["state_json"])
            state["last_window_end"] = row["last_window_end"]
            state["updated_at"] = row["updated_at"]
            return state

    def save_twin_state(
        self, user_id: int, state_snapshot: Dict[str, Any], last_window_end: float
    ) -> None:
        """Persist continuous Digital Twin snapshot for patient."""
        now = time.time()
        serialized = json.dumps(state_snapshot)
        with self._get_db() as conn:
            conn.execute(
                """
                INSERT INTO continuous_twin_state(user_id, state_json, last_window_end, updated_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(user_id) DO UPDATE SET
                    state_json = excluded.state_json,
                    last_window_end = excluded.last_window_end,
                    updated_at = excluded.updated_at
                """,
                (user_id, serialized, last_window_end, now),
            )

    def commit_assimilation_transaction(
        self,
        user_id: int,
        adapter: TelemetryBaselineAdapter,
        window_hash: str,
        window_start: float,
        window_end: float,
        source_batch_ids: List[str],
        sufficiency_status: str,
        history_payload: Dict[str, Any],
        twin_snapshot: Optional[Dict[str, Any]] = None,
        algorithm_version: str = TWIN_ALGORITHM_VERSION,
        model_version: str = BIOMARKER_MODEL_VERSION,
    ) -> int:
        """Atomically persist baseline, optional twin state, idempotency records, and versioned history."""
        now = time.time()
        baseline_json = json.dumps(adapter.to_dict())
        twin_json = json.dumps(twin_snapshot) if twin_snapshot is not None else None
        history_json = json.dumps(history_payload)

        with self._get_db() as conn:
            conn.execute(
                """
                INSERT INTO personal_baseline_state(user_id, state_json, updated_at)
                VALUES (?, ?, ?)
                ON CONFLICT(user_id) DO UPDATE SET
                    state_json = excluded.state_json,
                    updated_at = excluded.updated_at
                """,
                (user_id, baseline_json, now),
            )
            if twin_json is not None:
                conn.execute(
                    """
                    INSERT INTO continuous_twin_state(user_id, state_json, last_window_end, updated_at)
                    VALUES (?, ?, ?, ?)
                    ON CONFLICT(user_id) DO UPDATE SET
                        state_json = excluded.state_json,
                        last_window_end = excluded.last_window_end,
                        updated_at = excluded.updated_at
                    """,
                    (user_id, twin_json, window_end, now),
                )
            conn.execute(
                """
                INSERT INTO assimilated_telemetry_windows(
                    user_id, window_hash, window_start, window_end, created_at
                ) VALUES (?, ?, ?, ?, ?)
                """,
                (user_id, window_hash, window_start, window_end, now),
            )
            try:
                self.record_assimilated_batches(conn, user_id, source_batch_ids, window_hash, now)
            except DB_OPERATIONAL_ERRORS:
                pass

            version = 1
            try:
                ver_row = conn.execute(
                    "SELECT COALESCE(MAX(version), 0) AS max_v FROM digital_twin_state_history WHERE user_id = ?",
                    (user_id,),
                ).fetchone()
                version = int(ver_row["max_v"] if ver_row else 0) + 1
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
                        version,
                        algorithm_version,
                        model_version,
                        sufficiency_status,
                        window_start,
                        window_end,
                        window_hash,
                        history_json,
                        now,
                    ),
                )
            except DB_OPERATIONAL_ERRORS:
                pass
            return version

    def get_twin_history(
        self, user_id: int, limit: int = 20, offset: int = 0
    ) -> Dict[str, Any]:
        """Return bounded paginated twin state history for user_id."""
        safe_limit = min(max(int(limit), 1), 100)
        safe_offset = max(int(offset), 0)
        with self._get_db() as conn:
            try:
                total = int(
                    conn.execute(
                        "SELECT COUNT(*) FROM digital_twin_state_history WHERE user_id = ?",
                        (user_id,),
                    ).fetchone()[0]
                )
                rows = conn.execute(
                    """
                    SELECT version, algorithm_version, model_version, sufficiency_status,
                           window_start, window_end, window_hash, state_json, created_at
                    FROM digital_twin_state_history
                    WHERE user_id = ?
                    ORDER BY version DESC, id DESC
                    LIMIT ? OFFSET ?
                    """,
                    (user_id, safe_limit, safe_offset),
                ).fetchall()
            except DB_OPERATIONAL_ERRORS:
                return {
                    "count": 0,
                    "total": 0,
                    "limit": safe_limit,
                    "offset": safe_offset,
                    "has_more": False,
                    "history": [],
                }
        entries: List[Dict[str, Any]] = []
        for r in rows:
            try:
                payload = json.loads(r["state_json"])
            except Exception:
                payload = {}
            entries.append({
                "version": int(r["version"]),
                "algorithm_version": r["algorithm_version"],
                "model_version": r["model_version"],
                "sufficiency_status": r["sufficiency_status"],
                "window_start": r["window_start"],
                "window_end": r["window_end"],
                "window_hash": r["window_hash"],
                "created_at": r["created_at"],
                "state_summary": payload,
            })
        return {
            "count": len(entries),
            "total": total,
            "limit": safe_limit,
            "offset": safe_offset,
            "has_more": (safe_offset + len(entries)) < total,
            "history": entries,
        }

    def reset_user_baseline(self, user_id: int, reset_windows: bool = True) -> None:
        """Clear persisted personal baseline (and optionally assimilated window log)."""
        with self._get_db() as conn:
            conn.execute(
                "DELETE FROM personal_baseline_state WHERE user_id = ?", (user_id,)
            )
            conn.execute(
                "DELETE FROM continuous_twin_state WHERE user_id = ?", (user_id,)
            )
            if reset_windows:
                conn.execute(
                    "DELETE FROM assimilated_telemetry_windows WHERE user_id = ?",
                    (user_id,),
                )
                try:
                    conn.execute(
                        "DELETE FROM assimilated_telemetry_batches WHERE user_id = ?",
                        (user_id,),
                    )
                except DB_OPERATIONAL_ERRORS:
                    pass
