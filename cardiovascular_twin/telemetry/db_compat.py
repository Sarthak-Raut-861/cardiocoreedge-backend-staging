"""
db_compat.py — Phase D2.7: Dual SQLite + PostgreSQL Database Compatibility & Pool Layer
=======================================================================================
Allows CardioCoreEdge to run transparently against:
1. Local SQLite (`DB_PATH` / `CARDIOCORE_DB_PATH` / `sqlite:///...`)
2. PostgreSQL 15+ (`DATABASE_URL=postgresql://...` or `postgresql+psycopg://...`)

Design goals:
- Zero breakage of existing 250+ SQLite tests (`monkeypatch.setattr(server, "DB_PATH", ...)`).
- Safe `?` -> `%s` placeholder translation outside string literals for `psycopg` v3.
- `CompatRow` implementing `sqlite3.Row` parity (`row["col"]`, `row[0]`, `row.keys()`, `dict(row)`).
- Full `POSTGRES_SCHEMA_SQL` covering all 21 authoritative CardioCore tables, FKs,
  unique constraints, and indexes with `BIGSERIAL` PKs.
- Automatic `RETURNING id` -> `cursor.lastrowid` on PostgreSQL `INSERT` statements.
"""

from __future__ import annotations

import logging
import os
import re
import sqlite3
import threading
from typing import Any, Dict, Iterable, List, Mapping, Optional, Sequence, Tuple, Union

try:
    import psycopg
    from psycopg_pool import ConnectionPool
    HAS_PSYCOPG = True
    DB_INTEGRITY_ERRORS: Tuple[type[BaseException], ...] = (sqlite3.IntegrityError, psycopg.IntegrityError)
    DB_OPERATIONAL_ERRORS: Tuple[type[BaseException], ...] = (sqlite3.OperationalError, psycopg.OperationalError)
except ImportError:  # pragma: no cover
    psycopg = None  # type: ignore
    ConnectionPool = None  # type: ignore
    HAS_PSYCOPG = False
    DB_INTEGRITY_ERRORS = (sqlite3.IntegrityError,)
    DB_OPERATIONAL_ERRORS = (sqlite3.OperationalError,)

logger = logging.getLogger("cardiocore.db")

TABLES_WITH_ID_PK = frozenset({
    "users",
    "doctor_patient_assignments",
    "access_audit_logs",
    "telemetry_batches",
    "assimilated_telemetry_windows",
    "wearable_devices",
    "recording_sessions",
    "assimilated_telemetry_batches",
    "digital_twin_state_history",
    "derived_ecg_measurements",
    "derived_ecg_peaks",
    "raw_ppg_batches",
    "derived_ppg_measurements",
    "patient_lab_results",
    "patient_medications",
    "twin_anomalies",
})

# Authoritative PostgreSQL DDL matching SQLite 21-table schema + constraints & indexes
POSTGRES_SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS users (
    id BIGSERIAL PRIMARY KEY,
    email TEXT UNIQUE NOT NULL,
    name TEXT NOT NULL,
    pw_hash TEXT NOT NULL,
    salt TEXT NOT NULL,
    created_at DOUBLE PRECISION NOT NULL,
    role TEXT NOT NULL DEFAULT 'patient'
);

CREATE TABLE IF NOT EXISTS doctor_profiles (
    user_id BIGINT PRIMARY KEY REFERENCES users(id),
    full_name TEXT NOT NULL,
    specialty TEXT DEFAULT 'Cardiology',
    medical_council TEXT,
    registration_number TEXT,
    institution TEXT,
    verification_status TEXT NOT NULL DEFAULT 'PENDING',
    verified_at DOUBLE PRECISION,
    verified_by TEXT,
    created_at DOUBLE PRECISION NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_doctor_reg_num
    ON doctor_profiles(registration_number)
    WHERE registration_number IS NOT NULL AND registration_number != '';

CREATE TABLE IF NOT EXISTS doctor_patient_assignments (
    id BIGSERIAL PRIMARY KEY,
    patient_user_id BIGINT NOT NULL REFERENCES users(id),
    doctor_user_id BIGINT NOT NULL REFERENCES users(id),
    scope TEXT NOT NULL DEFAULT 'telemetry_and_twin',
    status TEXT NOT NULL DEFAULT 'ACTIVE',
    granted_at DOUBLE PRECISION NOT NULL,
    revoked_at DOUBLE PRECISION,
    notes TEXT,
    UNIQUE(patient_user_id, doctor_user_id)
);
CREATE INDEX IF NOT EXISTS idx_assign_doctor_status ON doctor_patient_assignments(doctor_user_id, status);
CREATE INDEX IF NOT EXISTS idx_assign_patient_status ON doctor_patient_assignments(patient_user_id, status);

CREATE TABLE IF NOT EXISTS access_audit_logs (
    id BIGSERIAL PRIMARY KEY,
    actor_user_id BIGINT,
    actor_role TEXT,
    action TEXT NOT NULL,
    target_patient_id BIGINT,
    resource TEXT,
    outcome TEXT NOT NULL,
    detail TEXT,
    created_at DOUBLE PRECISION NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_audit_actor_time ON access_audit_logs(actor_user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_audit_target_time ON access_audit_logs(target_patient_id, created_at DESC);

CREATE TABLE IF NOT EXISTS tokens (
    token TEXT PRIMARY KEY,
    user_id BIGINT NOT NULL,
    expires_at DOUBLE PRECISION NOT NULL
);

CREATE TABLE IF NOT EXISTS profiles (
    user_id BIGINT PRIMARY KEY,
    data TEXT NOT NULL,
    updated_at DOUBLE PRECISION NOT NULL
);

CREATE TABLE IF NOT EXISTS telemetry_batches (
    id BIGSERIAL PRIMARY KEY,
    batch_id TEXT UNIQUE NOT NULL,
    user_id BIGINT NOT NULL,
    device_id TEXT NOT NULL,
    session_id TEXT NOT NULL,
    sequence_number INTEGER NOT NULL,
    start_timestamp DOUBLE PRECISION NOT NULL,
    end_timestamp DOUBLE PRECISION NOT NULL,
    device_timestamp DOUBLE PRECISION,
    mobile_received_timestamp DOUBLE PRECISION,
    server_received_timestamp DOUBLE PRECISION NOT NULL,
    signal_quality TEXT NOT NULL,
    heart_rate DOUBLE PRECISION,
    hrv DOUBLE PRECISION,
    spo2 DOUBLE PRECISION,
    temperature DOUBLE PRECISION,
    battery DOUBLE PRECISION,
    motion_activity TEXT,
    motion_index DOUBLE PRECISION,
    sample_count INTEGER DEFAULT 0,
    packet_count INTEGER DEFAULT 0,
    is_urgent INTEGER DEFAULT 0,
    ecg_samples TEXT,
    created_at DOUBLE PRECISION NOT NULL,
    schema_version TEXT DEFAULT '1.0.0',
    ecg_unit TEXT DEFAULT 'normalized',
    ecg_sample_rate DOUBLE PRECISION DEFAULT 250.0,
    is_lead_off INTEGER DEFAULT 0,
    is_saturated INTEGER DEFAULT 0,
    sensor_availability_json TEXT,
    motion_ax_mg INTEGER,
    motion_ay_mg INTEGER,
    motion_az_mg INTEGER,
    accel_magnitude_mg INTEGER,
    device_uptime_s INTEGER,
    device_reboot_detected INTEGER DEFAULT 0,
    ecg_sequence_numbers TEXT,
    ecg_sequence_gaps INTEGER DEFAULT 0,
    integrity_status TEXT DEFAULT 'CLEAN',
    duplicate_packet_count INTEGER DEFAULT 0,
    original_sample_count INTEGER,
    deduplicated_sample_count INTEGER,
    remediation_metadata_json TEXT,
    UNIQUE(user_id, session_id, sequence_number)
);
CREATE INDEX IF NOT EXISTS idx_telemetry_user_time ON telemetry_batches(user_id, start_timestamp DESC);
CREATE INDEX IF NOT EXISTS idx_telemetry_user_device_time ON telemetry_batches(user_id, device_id, start_timestamp DESC);
CREATE INDEX IF NOT EXISTS idx_telemetry_user_session_seq ON telemetry_batches(user_id, session_id, sequence_number ASC);

CREATE TABLE IF NOT EXISTS personal_baseline_state (
    user_id BIGINT PRIMARY KEY,
    state_json TEXT NOT NULL,
    updated_at DOUBLE PRECISION NOT NULL
);

CREATE TABLE IF NOT EXISTS continuous_twin_state (
    user_id BIGINT PRIMARY KEY,
    state_json TEXT NOT NULL,
    last_window_end DOUBLE PRECISION NOT NULL,
    updated_at DOUBLE PRECISION NOT NULL
);

CREATE TABLE IF NOT EXISTS assimilated_telemetry_windows (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    window_hash TEXT UNIQUE NOT NULL,
    window_start DOUBLE PRECISION NOT NULL,
    window_end DOUBLE PRECISION NOT NULL,
    created_at DOUBLE PRECISION NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_assimilated_user ON assimilated_telemetry_windows(user_id, window_start);

CREATE TABLE IF NOT EXISTS wearable_devices (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    device_id TEXT NOT NULL,
    device_name TEXT NOT NULL,
    firmware_version TEXT,
    last_mtu INTEGER,
    sensor_availability_json TEXT,
    last_seen_at DOUBLE PRECISION NOT NULL,
    created_at DOUBLE PRECISION NOT NULL,
    UNIQUE(user_id, device_id)
);
CREATE INDEX IF NOT EXISTS idx_devices_user_seen ON wearable_devices(user_id, last_seen_at DESC);

CREATE TABLE IF NOT EXISTS recording_sessions (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    session_id TEXT NOT NULL,
    device_id TEXT NOT NULL,
    started_at DOUBLE PRECISION NOT NULL,
    ended_at DOUBLE PRECISION NOT NULL,
    firmware_version TEXT,
    negotiated_mtu INTEGER,
    total_batches INTEGER DEFAULT 0,
    total_samples INTEGER DEFAULT 0,
    sequence_gaps INTEGER DEFAULT 0,
    device_reboot_count INTEGER DEFAULT 0,
    status TEXT DEFAULT 'ACTIVE',
    created_at DOUBLE PRECISION NOT NULL,
    integrity_status TEXT DEFAULT 'CLEAN',
    duplicate_packet_count INTEGER DEFAULT 0,
    original_sample_count INTEGER,
    deduplicated_sample_count INTEGER,
    remediation_metadata_json TEXT,
    UNIQUE(user_id, session_id)
);
CREATE INDEX IF NOT EXISTS idx_sessions_user_started ON recording_sessions(user_id, ended_at DESC);

CREATE TABLE IF NOT EXISTS assimilated_telemetry_batches (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    batch_id TEXT NOT NULL,
    window_hash TEXT NOT NULL,
    assimilated_at DOUBLE PRECISION NOT NULL,
    UNIQUE(user_id, batch_id)
);
CREATE INDEX IF NOT EXISTS idx_assimilated_batches_user ON assimilated_telemetry_batches(user_id, batch_id);

CREATE TABLE IF NOT EXISTS digital_twin_state_history (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id),
    version INTEGER NOT NULL,
    algorithm_version TEXT NOT NULL,
    model_version TEXT NOT NULL,
    sufficiency_status TEXT NOT NULL,
    window_start DOUBLE PRECISION,
    window_end DOUBLE PRECISION,
    window_hash TEXT,
    state_json TEXT NOT NULL,
    created_at DOUBLE PRECISION NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_twin_history_user_time ON digital_twin_state_history(user_id, version DESC, id DESC);

CREATE TABLE IF NOT EXISTS derived_ecg_measurements (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    device_id TEXT,
    session_id TEXT NOT NULL,
    window_type TEXT NOT NULL,
    window_start DOUBLE PRECISION NOT NULL,
    window_end DOUBLE PRECISION NOT NULL,
    window_duration_s DOUBLE PRECISION NOT NULL,
    source_batch_ids_json TEXT,
    source_sample_count INTEGER NOT NULL DEFAULT 0,
    measurement_type TEXT NOT NULL,
    value DOUBLE PRECISION,
    unit TEXT NOT NULL,
    secondary_value DOUBLE PRECISION,
    signal_quality TEXT NOT NULL,
    confidence DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    eligibility_status TEXT NOT NULL,
    rejection_reason TEXT,
    algorithm_version TEXT NOT NULL,
    filter_version TEXT,
    sqi_version TEXT,
    processed_at DOUBLE PRECISION NOT NULL,
    provenance_json TEXT,
    metadata_json TEXT,
    UNIQUE(user_id, session_id, window_type, measurement_type, window_start, window_end, algorithm_version)
);
CREATE INDEX IF NOT EXISTS idx_derived_ecg_user_time ON derived_ecg_measurements(user_id, window_end DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_derived_ecg_user_session ON derived_ecg_measurements(user_id, session_id, window_type);

CREATE TABLE IF NOT EXISTS derived_ecg_peaks (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    session_id TEXT NOT NULL,
    batch_id TEXT NOT NULL,
    window_start DOUBLE PRECISION NOT NULL,
    window_end DOUBLE PRECISION NOT NULL,
    peak_sample_indices_json TEXT NOT NULL,
    peak_timestamps_json TEXT NOT NULL,
    rr_intervals_ms_json TEXT NOT NULL,
    nn_intervals_ms_json TEXT NOT NULL,
    signal_quality TEXT NOT NULL,
    eligibility_status TEXT NOT NULL,
    rejection_reason TEXT,
    algorithm_version TEXT NOT NULL,
    processed_at DOUBLE PRECISION NOT NULL,
    UNIQUE(user_id, batch_id, algorithm_version)
);
CREATE INDEX IF NOT EXISTS idx_derived_peaks_user_session ON derived_ecg_peaks(user_id, session_id, window_start ASC);

CREATE TABLE IF NOT EXISTS raw_ppg_batches (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    device_id TEXT NOT NULL,
    session_id TEXT NOT NULL,
    batch_id TEXT NOT NULL,
    sequence_number INTEGER NOT NULL DEFAULT 0,
    start_timestamp DOUBLE PRECISION NOT NULL,
    end_timestamp DOUBLE PRECISION NOT NULL,
    sample_rate_hz DOUBLE PRECISION NOT NULL DEFAULT 50.0,
    ppg_unit TEXT NOT NULL DEFAULT 'adc_counts',
    sensor_model TEXT NOT NULL DEFAULT 'UNSPECIFIED_OPTICAL',
    red_samples_json TEXT NOT NULL,
    ir_samples_json TEXT NOT NULL,
    sample_count INTEGER NOT NULL DEFAULT 0,
    finger_detected INTEGER NOT NULL DEFAULT 0,
    is_saturated INTEGER NOT NULL DEFAULT 0,
    fifo_overflow INTEGER NOT NULL DEFAULT 0,
    motion_index DOUBLE PRECISION,
    ppg_flags INTEGER NOT NULL DEFAULT 0,
    is_synthetic_or_bench INTEGER NOT NULL DEFAULT 0,
    received_at DOUBLE PRECISION NOT NULL,
    UNIQUE(user_id, batch_id)
);
CREATE INDEX IF NOT EXISTS idx_raw_ppg_user_session ON raw_ppg_batches(user_id, session_id, start_timestamp ASC, id ASC);

CREATE TABLE IF NOT EXISTS derived_ppg_measurements (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    device_id TEXT,
    session_id TEXT NOT NULL,
    window_type TEXT NOT NULL,
    window_start DOUBLE PRECISION NOT NULL,
    window_end DOUBLE PRECISION NOT NULL,
    window_duration_s DOUBLE PRECISION NOT NULL,
    source_batch_ids_json TEXT,
    source_sample_count INTEGER NOT NULL DEFAULT 0,
    measurement_type TEXT NOT NULL,
    value DOUBLE PRECISION,
    unit TEXT NOT NULL,
    secondary_value DOUBLE PRECISION,
    signal_quality TEXT NOT NULL,
    confidence DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    eligibility_status TEXT NOT NULL,
    calibration_status TEXT NOT NULL,
    rejection_reason TEXT,
    algorithm_version TEXT NOT NULL,
    filter_version TEXT,
    processed_at DOUBLE PRECISION NOT NULL,
    provenance_json TEXT,
    metadata_json TEXT,
    UNIQUE(user_id, session_id, window_type, measurement_type, window_start, window_end, algorithm_version)
);
CREATE INDEX IF NOT EXISTS idx_derived_ppg_user_time ON derived_ppg_measurements(user_id, window_end DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_derived_ppg_user_session ON derived_ppg_measurements(user_id, session_id, window_type);

CREATE TABLE IF NOT EXISTS patient_lab_results (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    biomarker_key TEXT NOT NULL,
    value DOUBLE PRECISION NOT NULL,
    unit TEXT NOT NULL,
    measured_at DOUBLE PRECISION NOT NULL,
    reference_low DOUBLE PRECISION,
    reference_high DOUBLE PRECISION,
    reference_text TEXT,
    abnormal_flag TEXT NOT NULL DEFAULT 'UNSPECIFIED',
    source_name TEXT NOT NULL DEFAULT 'patient_entry',
    validation_status TEXT NOT NULL DEFAULT 'PATIENT_REPORTED_LAB',
    notes TEXT,
    created_at DOUBLE PRECISION NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_lab_results_user_key_time ON patient_lab_results(user_id, biomarker_key, measured_at DESC, id DESC);

CREATE TABLE IF NOT EXISTS patient_medications (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    medication_name TEXT NOT NULL,
    medication_class TEXT NOT NULL DEFAULT 'other',
    dose TEXT,
    frequency TEXT,
    is_active INTEGER NOT NULL DEFAULT 1,
    started_at DOUBLE PRECISION,
    stopped_at DOUBLE PRECISION,
    source_name TEXT NOT NULL DEFAULT 'patient_entry',
    notes TEXT,
    created_at DOUBLE PRECISION NOT NULL,
    updated_at DOUBLE PRECISION NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_meds_user_active ON patient_medications(user_id, is_active, created_at DESC);

CREATE TABLE IF NOT EXISTS twin_anomalies (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    domain TEXT NOT NULL,
    channel TEXT NOT NULL,
    affected_factor TEXT NOT NULL,
    severity TEXT NOT NULL,
    observed_value DOUBLE PRECISION,
    baseline_mean DOUBLE PRECISION,
    baseline_std DOUBLE PRECISION,
    baseline_median DOUBLE PRECISION,
    baseline_mad DOUBLE PRECISION,
    z_score DOUBLE PRECISION,
    robust_z_score DOUBLE PRECISION,
    pct_change DOUBLE PRECISION,
    deviation_magnitude DOUBLE PRECISION,
    quality_status TEXT NOT NULL,
    eligibility TEXT NOT NULL,
    supporting_observations INTEGER NOT NULL DEFAULT 0,
    session_id TEXT,
    detected_at DOUBLE PRECISION NOT NULL,
    algorithm_version TEXT NOT NULL,
    explanation TEXT NOT NULL,
    acknowledged INTEGER NOT NULL DEFAULT 0,
    UNIQUE(user_id, domain, channel, session_id, detected_at)
);
CREATE INDEX IF NOT EXISTS idx_twin_anomalies_user_time ON twin_anomalies(user_id, detected_at DESC, id DESC);
"""


def normalize_postgres_url(url: str) -> str:
    clean = url.strip()
    if clean.startswith("postgres://"):
        return "postgresql://" + clean[len("postgres://") :]
    if clean.startswith("postgresql+psycopg://"):
        return "postgresql://" + clean[len("postgresql+psycopg://") :]
    return clean


def is_postgres_url(url: Optional[str] = None) -> bool:
    u = (url if url is not None else os.environ.get("DATABASE_URL", "")).strip().lower()
    return u.startswith("postgresql://") or u.startswith("postgresql+psycopg://") or u.startswith("postgres://")


class CompatRow:
    """sqlite3.Row-compatible mapping/sequence hybrid row for PostgreSQL cursors."""

    __slots__ = ("_columns", "_values", "_map")

    def __init__(self, columns: Sequence[str], values: Sequence[Any]) -> None:
        self._columns = list(columns)
        self._values = list(values)
        self._map = dict(zip(self._columns, self._values))

    def keys(self) -> List[str]:
        return list(self._columns)

    def __getitem__(self, key: Union[str, int, slice]) -> Any:
        if isinstance(key, str):
            return self._map[key]
        return self._values[key]

    def __contains__(self, key: object) -> bool:
        return key in self._map

    def __len__(self) -> int:
        return len(self._values)

    def __iter__(self):
        return iter(self._values)

    def __repr__(self) -> str:
        return f"CompatRow({self._map!r})"


def _rewrite_scalar_min_max(sql: str) -> str:
    """Rewrite 2+ arg SQLite scalar MIN(a, b)/MAX(a, b) to PostgreSQL LEAST/GREATEST without touching 1-arg aggregates."""
    out: List[str] = []
    in_quote = False
    i = 0
    n = len(sql)
    while i < n:
        ch = sql[i]
        if ch == "'":
            out.append(ch)
            if in_quote and i + 1 < n and sql[i + 1] == "'":
                out.append("'")
                i += 2
                continue
            in_quote = not in_quote
            i += 1
            continue
        if not in_quote and i + 4 <= n:
            seg = sql[i : i + 4].upper()
            prev_ok = i == 0 or not (sql[i - 1].isalnum() or sql[i - 1] == "_")
            if prev_ok and seg in ("MIN(", "MAX("):
                # Look ahead balanced parens for top-level comma (depth == 1)
                depth = 1
                j = i + 4
                sub_quote = False
                has_top_comma = False
                while j < n and depth > 0:
                    c = sql[j]
                    if c == "'":
                        if sub_quote and j + 1 < n and sql[j + 1] == "'":
                            j += 2
                            continue
                        sub_quote = not sub_quote
                    elif not sub_quote:
                        if c == "(":
                            depth += 1
                        elif c == ")":
                            depth -= 1
                        elif c == "," and depth == 1:
                            has_top_comma = True
                    j += 1
                if has_top_comma:
                    out.append("LEAST(" if seg == "MIN(" else "GREATEST(")
                    i += 4
                    continue
        out.append(ch)
        i += 1
    return "".join(out)


def translate_sqlite_sql_to_postgres(sql: str) -> Tuple[str, bool]:
    """Translate SQLite `?` placeholders and `INSERT OR IGNORE` to PostgreSQL SQL.

    Returns `(translated_sql, expect_returning_id)`.
    """
    trimmed = sql.strip().rstrip(";")

    # Translate INSERT OR IGNORE INTO tbl(...) VALUES (...) -> ON CONFLICT DO NOTHING
    is_insert_or_ignore = False
    m_ignore = re.match(r"^\s*INSERT\s+OR\s+IGNORE\s+INTO\s+(.+)$", trimmed, flags=re.IGNORECASE | re.DOTALL)
    if m_ignore:
        is_insert_or_ignore = True
        trimmed = "INSERT INTO " + m_ignore.group(1)

    # Convert `?` placeholders outside single-quoted literals to `%s`, escaping literal `%`
    out: List[str] = []
    in_quote = False
    i = 0
    n = len(trimmed)
    while i < n:
        ch = trimmed[i]
        if ch == "'":
            out.append(ch)
            if in_quote and i + 1 < n and trimmed[i + 1] == "'":
                out.append("'")
                i += 2
                continue
            in_quote = not in_quote
        elif ch == "?" and not in_quote:
            out.append("%s")
        elif ch == "%" and not in_quote:
            out.append("%%")
        elif ch == "%" and in_quote:
            out.append("%%")
        else:
            out.append(ch)
        i += 1
    translated = _rewrite_scalar_min_max("".join(out))

    if is_insert_or_ignore and not re.search(r"\bON\s+CONFLICT\b", translated, flags=re.IGNORECASE):
        translated = translated + " ON CONFLICT DO NOTHING"

    expect_id = False
    m_ins = re.match(r"^\s*INSERT\s+INTO\s+([A-Za-z_][A-Za-z0-9_]*)\b", translated, flags=re.IGNORECASE)
    if (
        m_ins
        and m_ins.group(1).lower() in TABLES_WITH_ID_PK
        and not is_insert_or_ignore
        and not re.search(r"\bRETURNING\b", translated, flags=re.IGNORECASE)
    ):
        translated = translated + " RETURNING id"
        expect_id = True

    return translated, expect_id


class CompatPgCursor:
    """psycopg cursor wrapper mimicking sqlite3.Cursor (row_factory, lastrowid, rowcount)."""

    def __init__(self, pg_cursor: Any, lastrowid: Optional[int] = None) -> None:
        self._cur = pg_cursor
        self.lastrowid = lastrowid
        self._cols: Optional[List[str]] = (
            [d.name for d in pg_cursor.description] if pg_cursor.description else None
        )

    @property
    def rowcount(self) -> int:
        return int(getattr(self._cur, "rowcount", 0) or 0)

    def fetchone(self) -> Optional[CompatRow]:
        row = self._cur.fetchone()
        if row is None:
            return None
        cols = self._cols or [f"c{i}" for i in range(len(row))]
        return CompatRow(cols, row)

    def fetchall(self) -> List[CompatRow]:
        rows = self._cur.fetchall()
        if not rows:
            return []
        cols = self._cols or [f"c{i}" for i in range(len(rows[0]))]
        return [CompatRow(cols, r) for r in rows]


class CompatPgConnection:
    """sqlite3.Connection-compatible facade over a psycopg connection."""

    def __init__(self, pg_conn: Any, pool: Optional[Any] = None) -> None:
        self._conn = pg_conn
        self._pool = pool
        self._closed = False
        self.row_factory = None

    def execute(self, sql: str, params: Union[Sequence[Any], Tuple[Any, ...]] = ()) -> CompatPgCursor:
        # Handle SQLite PRAGMA introspection cleanly when encountered
        low = sql.strip().lower()
        if low.startswith("pragma "):
            cur = self._conn.cursor()
            cur.execute("SELECT 1 WHERE FALSE")
            return CompatPgCursor(cur)

        pg_sql, expect_id = translate_sqlite_sql_to_postgres(sql)
        cur = self._conn.cursor()
        cur.execute(pg_sql, tuple(params) if params else None)
        last_id: Optional[int] = None
        if expect_id:
            row = cur.fetchone()
            if row is not None:
                last_id = int(row[0])
        return CompatPgCursor(cur, lastrowid=last_id)

    def executescript(self, sql: str) -> None:
        # Ignore SQLite DDL scripts when PostgreSQL schema is already managed; execute pure PostgreSQL DDL separately
        if "AUTOINCREMENT" in sql.upper() or "INTEGER PRIMARY KEY" in sql.upper():
            return
        with self._conn.cursor() as cur:
            cur.execute(sql)

    def commit(self) -> None:
        self._conn.commit()

    def rollback(self) -> None:
        self._conn.rollback()

    def close(self) -> None:
        if self._closed:
            return
        self._closed = True
        if self._pool is not None:
            self._pool.putconn(self._conn)
        else:
            self._conn.close()

    def __enter__(self) -> "CompatPgConnection":
        return self

    def __exit__(self, exc_type, exc_val, exc_tb) -> None:
        try:
            if exc_type is not None:
                self.rollback()
            else:
                self.commit()
        finally:
            self.close()


_PG_LOCK = threading.Lock()
_PG_POOLS: Dict[str, Any] = {}
_PG_INITIALIZED_URLS: set[str] = set()
_PG_VERIFIED_URLS: set[str] = set()

EXPECTED_POSTGRES_REVISION = "0001_phase_d2_7_initial"

REQUIRED_POSTGRES_TABLES_AND_COLUMNS: Dict[str, Tuple[str, ...]] = {
    "users": ("id", "email", "name", "pw_hash", "salt", "created_at", "role"),
    "doctor_profiles": ("user_id", "full_name", "verification_status", "created_at"),
    "doctor_patient_assignments": ("id", "patient_user_id", "doctor_user_id", "scope", "status"),
    "access_audit_logs": ("id", "actor_user_id", "action", "outcome", "created_at"),
    "tokens": ("token", "user_id", "expires_at"),
    "profiles": ("user_id", "data", "updated_at"),
    "wearable_devices": ("id", "user_id", "device_id", "last_seen_at"),
    "recording_sessions": ("id", "user_id", "device_id", "session_id", "integrity_status"),
    "telemetry_batches": ("id", "batch_id", "user_id", "session_id", "sequence_number", "integrity_status"),
    "personal_baseline_state": ("user_id", "state_json", "updated_at"),
    "continuous_twin_state": ("user_id", "state_json", "updated_at"),
    "assimilated_telemetry_windows": ("id", "user_id", "window_start", "window_end"),
    "assimilated_telemetry_batches": ("id", "user_id", "batch_id"),
    "digital_twin_state_history": ("id", "user_id", "version", "state_json"),
    "derived_ecg_measurements": ("id", "user_id", "session_id", "signal_quality", "eligibility_status"),
    "derived_ecg_peaks": ("id", "user_id", "session_id", "peak_timestamps_json", "eligibility_status"),
    "raw_ppg_batches": ("id", "batch_id", "user_id", "session_id"),
    "derived_ppg_measurements": ("id", "user_id", "session_id", "measurement_type"),
    "patient_lab_results": ("id", "user_id", "biomarker_key", "value", "measured_at"),
    "patient_medications": ("id", "user_id", "medication_name", "is_active"),
    "twin_anomalies": ("id", "user_id", "domain", "channel", "detected_at"),
}


class SchemaReadinessError(RuntimeError):
    """Sanitized fail-closed error raised when migrated cloud PostgreSQL schema is missing or outdated."""


def get_pg_pool(database_url: str) -> Any:
    if not HAS_PSYCOPG:
        raise RuntimeError("psycopg and psycopg_pool are required for PostgreSQL connections.")
    norm = normalize_postgres_url(database_url)
    with _PG_LOCK:
        pool = _PG_POOLS.get(norm)
        if pool is None:
            pool_max = max(2, int(os.environ.get("CARDIOCORE_PG_POOL_MAX", "5") or 5))
            pool = ConnectionPool(
                conninfo=norm,
                min_size=0,
                max_size=pool_max,
                check=ConnectionPool.check_connection,
                open=True,
            )
            _PG_POOLS[norm] = pool
        return pool


def ensure_postgres_schema(conn: CompatPgConnection) -> None:
    """Idempotently create all 21 authoritative PostgreSQL tables and indexes (dev/migration only)."""
    with conn._conn.cursor() as cur:
        cur.execute(POSTGRES_SCHEMA_SQL)
    conn.commit()


def verify_postgres_schema_ready(
    conn: CompatPgConnection,
    *,
    expected_revision: str = EXPECTED_POSTGRES_REVISION,
) -> Dict[str, Any]:
    """Read-only schema readiness verification for migrated PostgreSQL deployments (zero DDL)."""
    try:
        with conn._conn.cursor() as cur:
            cur.execute(
                """
                SELECT table_name
                FROM information_schema.tables
                WHERE table_schema = current_schema()
                """
            )
            present_tables = {str(r[0]) for r in cur.fetchall()}

            missing_tables = sorted(t for t in REQUIRED_POSTGRES_TABLES_AND_COLUMNS if t not in present_tables)
            if missing_tables:
                preview = ", ".join(missing_tables[:5])
                suffix = f" (+{len(missing_tables) - 5} more)" if len(missing_tables) > 5 else ""
                raise SchemaReadinessError(
                    f"PostgreSQL schema incomplete: missing required tables ({preview}{suffix}). "
                    "Run 'alembic upgrade head' with the migration role before starting the backend."
                )

            cur.execute(
                """
                SELECT table_name, column_name
                FROM information_schema.columns
                WHERE table_schema = current_schema()
                """
            )
            cols_by_table: Dict[str, set[str]] = {}
            for tbl_name, col_name in cur.fetchall():
                cols_by_table.setdefault(str(tbl_name), set()).add(str(col_name))

            missing_cols: List[str] = []
            for tbl_name, req_cols in REQUIRED_POSTGRES_TABLES_AND_COLUMNS.items():
                present_cols = cols_by_table.get(tbl_name, set())
                for col in req_cols:
                    if col not in present_cols:
                        missing_cols.append(f"{tbl_name}.{col}")
            if missing_cols:
                preview = ", ".join(missing_cols[:5])
                raise SchemaReadinessError(
                    f"PostgreSQL schema incompatible: missing required columns ({preview}). "
                    "Run 'alembic upgrade head' with the migration role."
                )

            if "alembic_version" not in present_tables:
                raise SchemaReadinessError(
                    "PostgreSQL Alembic migration metadata ('alembic_version') is missing. "
                    "Run 'alembic upgrade head' with the migration role before starting the backend."
                )

            cur.execute("SELECT version_num FROM alembic_version")
            revs = [str(r[0]) for r in cur.fetchall()]
            if expected_revision not in revs:
                found = ", ".join(revs) if revs else "none"
                raise SchemaReadinessError(
                    f"PostgreSQL Alembic revision mismatch (expected '{expected_revision}', found '{found}'). "
                    "Run 'alembic upgrade head' before starting the backend."
                )

            # Confirm application SELECT access against users/telemetry_batches without mutating anything
            cur.execute("SELECT 1 FROM users LIMIT 1")
            cur.fetchone()
            cur.execute("SELECT 1 FROM telemetry_batches LIMIT 1")
            cur.fetchone()
        conn._conn.rollback()
    except SchemaReadinessError:
        raise
    except Exception as exc:
        raise SchemaReadinessError(
            f"PostgreSQL schema readiness check failed ({type(exc).__name__}). "
            "Ensure migrations have been applied and runtime role holds SELECT/DML grants."
        ) from None

    return {
        "schema_ready": True,
        "tables_verified": len(REQUIRED_POSTGRES_TABLES_AND_COLUMNS),
        "alembic_revision": expected_revision,
    }


def open_postgres_connection(
    database_url: str,
    *,
    initialize_schema: Optional[bool] = None,
) -> CompatPgConnection:
    norm = normalize_postgres_url(database_url)
    pool = get_pg_pool(norm)
    raw_conn = pool.getconn()
    wrapper = CompatPgConnection(raw_conn, pool=pool)
    try:
        env = os.environ.get("CARDIOCORE_ENV", "development").strip().lower()
        is_cloud_env = env in ("staging", "production")

        if is_cloud_env:
            # Strict rule: cloud staging/production NEVER executes runtime DDL.
            if norm not in _PG_VERIFIED_URLS:
                with _PG_LOCK:
                    if norm not in _PG_VERIFIED_URLS:
                        verify_postgres_schema_ready(wrapper)
                        _PG_VERIFIED_URLS.add(norm)
            return wrapper

        allow_dev_ddl = (
            initialize_schema
            if initialize_schema is not None
            else (os.environ.get("CARDIOCORE_AUTO_CREATE_SCHEMA", "1").strip().lower() in ("1", "true", "yes"))
        )
        if allow_dev_ddl:
            if norm not in _PG_INITIALIZED_URLS:
                with _PG_LOCK:
                    if norm not in _PG_INITIALIZED_URLS:
                        ensure_postgres_schema(wrapper)
                        _PG_INITIALIZED_URLS.add(norm)
        elif norm not in _PG_VERIFIED_URLS:
            with _PG_LOCK:
                if norm not in _PG_VERIFIED_URLS:
                    verify_postgres_schema_ready(wrapper)
                    _PG_VERIFIED_URLS.add(norm)
        return wrapper
    except Exception:
        wrapper.close()
        raise


def close_all_pg_pools() -> None:
    with _PG_LOCK:
        for pool in _PG_POOLS.values():
            try:
                pool.close()
            except Exception:
                pass
        _PG_POOLS.clear()
        _PG_INITIALIZED_URLS.clear()
        _PG_VERIFIED_URLS.clear()
