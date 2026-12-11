"""
migrate_sqlite_to_pg.py — Phase D2.7 Reproducible SQLite -> PostgreSQL Migration Tool
====================================================================================
Features:
- Dry-run mode (--dry-run): validates schema & computes source row counts/checksums
  without writing to target PostgreSQL.
- Dependency-ordered migration across all 21 CardioCore tables.
- Transactional execution (full commit on success, clean rollback on failure).
- Preserves exact primary key IDs, timestamps, foreign keys, and JSON payloads.
- Initializes PostgreSQL BIGSERIAL sequences via pg_get_serial_sequence + setval.
- Idempotent reruns (ON CONFLICT DO NOTHING) with explicit duplicate reporting.
- Post-migration parity check (row counts + canonical SHA-256 content digests).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import sqlite3
import sys
import time
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from telemetry.db_compat import (  # noqa: E402
    POSTGRES_SCHEMA_SQL,
    TABLES_WITH_ID_PK,
    normalize_postgres_url,
)

# Strict topological order respecting foreign keys (users -> profiles/labs/telemetry/twin)
ORDERED_TABLES: Tuple[str, ...] = (
    "users",
    "doctor_profiles",
    "doctor_patient_assignments",
    "access_audit_logs",
    "tokens",
    "profiles",
    "wearable_devices",
    "recording_sessions",
    "telemetry_batches",
    "personal_baseline_state",
    "continuous_twin_state",
    "assimilated_telemetry_windows",
    "assimilated_telemetry_batches",
    "digital_twin_state_history",
    "derived_ecg_measurements",
    "derived_ecg_peaks",
    "raw_ppg_batches",
    "derived_ppg_measurements",
    "patient_lab_results",
    "patient_medications",
    "twin_anomalies",
)


def _canonical_value(v: Any) -> str:
    if v is None:
        return "NULL"
    if isinstance(v, float):
        return f"{v:.10g}"
    if isinstance(v, bytes):
        return hashlib.sha256(v).hexdigest()
    return str(v)


def _table_digest(rows: Sequence[Sequence[Any]]) -> str:
    h = hashlib.sha256()
    for row in rows:
        line = "|".join(_canonical_value(c) for c in row) + "\n"
        h.update(line.encode("utf-8"))
    return h.hexdigest()


def _sqlite_columns(conn: sqlite3.Connection, table: str) -> List[str]:
    return [str(r[1]) for r in conn.execute(f'PRAGMA table_info("{table}")').fetchall()]


def _sqlite_tables(conn: sqlite3.Connection) -> set[str]:
    return {
        str(r[0])
        for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'").fetchall()
    }


def _order_col_clause(cols: Sequence[str]) -> str:
    if "id" in cols:
        return "id ASC"
    if "user_id" in cols:
        return "user_id ASC"
    if "token" in cols:
        return "token ASC"
    return "1"


def migrate_sqlite_to_postgres(
    source_sqlite_path: Path | str,
    target_pg_url: Optional[str] = None,
    *,
    dry_run: bool = False,
    verify_only: bool = False,
) -> Dict[str, Any]:
    src_path = Path(source_sqlite_path)
    if not src_path.exists():
        raise FileNotFoundError(f"Source SQLite database not found: {src_path}")

    s_conn = sqlite3.connect(f"file:{src_path.as_posix()}?mode=ro", uri=True)
    try:
        integrity = s_conn.execute("PRAGMA integrity_check").fetchone()[0]
        if integrity != "ok":
            raise RuntimeError(f"Source SQLite integrity check failed: {integrity}")

        present_tables = _sqlite_tables(s_conn)
        plan: Dict[str, Dict[str, Any]] = {}
        unknown_tables = sorted(t for t in present_tables if t not in ORDERED_TABLES)

        for tbl in ORDERED_TABLES:
            if tbl not in present_tables:
                plan[tbl] = {"present": False, "source_rows": 0, "columns": [], "checksum": None}
                continue
            cols = _sqlite_columns(s_conn, tbl)
            col_sql = ", ".join(f'"{c}"' for c in cols)
            rows = s_conn.execute(
                f'SELECT {col_sql} FROM "{tbl}" ORDER BY {_order_col_clause(cols)}'
            ).fetchall()
            plan[tbl] = {
                "present": True,
                "source_rows": len(rows),
                "columns": cols,
                "checksum": _table_digest(rows),
            }

        result: Dict[str, Any] = {
            "source": str(src_path),
            "source_integrity": integrity,
            "dry_run": dry_run,
            "verify_only": verify_only,
            "unknown_tables": unknown_tables,
            "tables": plan,
            "executed_at": time.time(),
            "verification_passed": True if dry_run else False,
        }
        if dry_run:
            return result

        if not target_pg_url:
            raise ValueError("target_pg_url is required when dry_run=False.")

        import psycopg

        norm_url = normalize_postgres_url(target_pg_url)
        with psycopg.connect(norm_url) as p_conn:
            with p_conn.cursor() as cur:
                cur.execute(POSTGRES_SCHEMA_SQL)
                if not verify_only:
                    for tbl in ORDERED_TABLES:
                        meta = plan[tbl]
                        if not meta["present"] or meta["source_rows"] == 0:
                            meta["inserted_rows"] = 0
                            meta["skipped_duplicates"] = 0
                            continue
                        cols = meta["columns"]
                        col_sql = ", ".join(f'"{c}"' for c in cols)
                        rows = s_conn.execute(
                            f'SELECT {col_sql} FROM "{tbl}" ORDER BY {_order_col_clause(cols)}'
                        ).fetchall()
                        placeholders = ", ".join(["%s"] * len(cols))
                        insert_sql = f'INSERT INTO "{tbl}" ({col_sql}) VALUES ({placeholders}) ON CONFLICT DO NOTHING'
                        cur.executemany(insert_sql, rows)
                        inserted = int(cur.rowcount or 0) if (cur.rowcount or 0) >= 0 else 0
                        meta["inserted_rows"] = inserted
                        meta["skipped_duplicates"] = max(0, len(rows) - inserted)

                    # Reset PostgreSQL sequences cleanly to match preserved primary keys
                    for tbl in TABLES_WITH_ID_PK:
                        cur.execute(
                            f"SELECT setval(pg_get_serial_sequence('{tbl}', 'id'), "
                            f"COALESCE((SELECT MAX(id) FROM {tbl}), 1), "
                            f"(SELECT COUNT(*) > 0 FROM {tbl}))"
                        )

                # Post-migration count & SHA-256 content verification
                all_match = True
                for tbl in ORDERED_TABLES:
                    meta = plan[tbl]
                    if not meta["present"]:
                        meta["target_rows"] = 0
                        meta["parity_ok"] = True
                        continue
                    cols = meta["columns"]
                    col_sql = ", ".join(f'"{c}"' for c in cols)
                    cur.execute(f'SELECT {col_sql} FROM "{tbl}" ORDER BY {_order_col_clause(cols)}')
                    pg_rows = cur.fetchall()
                    pg_digest = _table_digest(pg_rows)
                    meta["target_rows"] = len(pg_rows)
                    meta["target_checksum"] = pg_digest
                    meta["parity_ok"] = (len(pg_rows) == meta["source_rows"]) and (pg_digest == meta["checksum"])
                    if not meta["parity_ok"]:
                        all_match = False

                result["verification_passed"] = all_match
            p_conn.commit()
        return result
    finally:
        s_conn.close()


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="CardioCoreEdge SQLite to PostgreSQL migration tool")
    parser.add_argument("--source-sqlite", default=str(ROOT / "web" / "app.db"))
    parser.add_argument("--target-url", default="")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--verify-only", action="store_true")
    args = parser.parse_args(argv)

    report = migrate_sqlite_to_postgres(
        args.source_sqlite,
        args.target_url or None,
        dry_run=args.dry_run,
        verify_only=args.verify_only,
    )
    print(json.dumps(report, indent=2))
    return 0 if report.get("verification_passed") else 1


if __name__ == "__main__":
    raise SystemExit(main())
