"""
server.py — CardioCore patient portal backend (FastAPI)
=======================================================
Serves the patient-side web app (static SPA in ``static/``) and a JSON API:

    POST /api/auth/signup    {email, name, password}        -> session token
    POST /api/auth/login     {email, password}              -> session token
    POST /api/auth/logout
    GET  /api/me                                           -> user + profile status
    PUT  /api/profile        {profile fields}               -> saves questionnaire
    POST /api/twin/simulate  {days?, scenario?}             -> full twin estimate

Auth: PBKDF2-hashed passwords (120k iterations), random session tokens
(7-day expiry) sent as ``Authorization: Bearer <token>``.
Storage: SQLite (``app.db`` next to this file; git-ignored).

The scoring endpoint reuses the real engine: the saved questionnaire builds a
``UserProfile``, the OU simulator generates the daily wearable stream, and the
``BiomarkerTwin`` runs the full 72-factor → biomarker → risk pipeline.
"""

from __future__ import annotations

import hashlib
import hmac
import json
import logging
import math
import os
import re
import secrets
import sqlite3
import sys
import time
from pathlib import Path
from typing import Any, Dict, Optional

from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field, field_validator, model_validator

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

try:
    from . import clinical_rbac  # type: ignore  # noqa: E402
except ImportError:
    import clinical_rbac  # noqa: E402

from src.biomarker_twin import BiomarkerTwin  # noqa: E402
from src.data_simulator import PRESET_PROFILES, SimulatedWearableSource, UserProfile  # noqa: E402
from src.factors72 import ACTIVE_FACTOR_IDS, FACTORS, FACTOR_IDS, RETIRED_FACTOR_IDS  # noqa: E402
from telemetry.db_compat import (  # noqa: E402
    DB_INTEGRITY_ERRORS,
    EXPECTED_POSTGRES_REVISION,
    SchemaReadinessError,
    get_postgres_connection_diagnostics,
    is_postgres_url,
    open_postgres_connection,
    sanitize_pg_error,
    verify_postgres_schema_ready,
)
from telemetry.ops import (  # noqa: E402
    AUTH_RATE_LIMITER,
    METRICS,
    validate_runtime_environment,
)

logger = logging.getLogger("cardiocore.server")

DB_PATH = (
    Path(os.environ["CARDIOCORE_DB_PATH"].strip())
    if os.environ.get("CARDIOCORE_DB_PATH", "").strip()
    else Path(__file__).parent / "app.db"
)
TOKEN_TTL = 7 * 24 * 3600
EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
MAX_REQUEST_BODY_BYTES = 2 * 1024 * 1024  # 2 MB cap per request
DEFAULT_RETENTION_DAYS = 30

app = FastAPI(title="CardioCore Patient Portal", version="1.1.0")

# Local development CORS origins (overridable via CARDIOCORE_CORS_ORIGINS)
_cors_env = os.environ.get("CARDIOCORE_CORS_ORIGINS", "")
_cors_origins = (
    [o.strip() for o in _cors_env.split(",") if o.strip()]
    if _cors_env
    else [
        "http://localhost",
        "http://localhost:3000",
        "http://127.0.0.1:3000",
        "http://localhost:8000",
        "http://127.0.0.1:8000",
        "http://10.0.2.2:8000",
        "http://localhost:8001",
        "http://127.0.0.1:8001",
    ]
)
app.add_middleware(
    CORSMiddleware,
    allow_origins=_cors_origins,
    allow_credentials=False,
    allow_methods=["GET", "POST", "PUT", "DELETE", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type"],
)


@app.middleware("http")
async def enforce_request_size_limit(request: Request, call_next):
    content_len = request.headers.get("content-length")
    if content_len:
        try:
            if int(content_len) > MAX_REQUEST_BODY_BYTES:
                return JSONResponse(
                    status_code=413,
                    content={"detail": f"Request exceeds maximum size ({MAX_REQUEST_BODY_BYTES} bytes)"},
                )
        except ValueError:
            pass
    return await call_next(request)


# --------------------------------------------------------------------------- #
# Storage
# --------------------------------------------------------------------------- #
SCHEMA = """
CREATE TABLE IF NOT EXISTS users(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    email TEXT UNIQUE NOT NULL,
    name TEXT NOT NULL,
    pw_hash TEXT NOT NULL, salt TEXT NOT NULL,
    created_at REAL NOT NULL,
    role TEXT NOT NULL DEFAULT 'patient');
CREATE TABLE IF NOT EXISTS doctor_profiles(
    user_id INTEGER PRIMARY KEY REFERENCES users(id),
    full_name TEXT NOT NULL,
    specialty TEXT DEFAULT 'Cardiology',
    medical_council TEXT,
    registration_number TEXT,
    institution TEXT,
    verification_status TEXT NOT NULL DEFAULT 'PENDING',
    verified_at REAL,
    verified_by TEXT,
    created_at REAL NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS idx_doctor_reg_num
    ON doctor_profiles(registration_number)
    WHERE registration_number IS NOT NULL AND registration_number != '';
CREATE TABLE IF NOT EXISTS doctor_patient_assignments(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    patient_user_id INTEGER NOT NULL REFERENCES users(id),
    doctor_user_id INTEGER NOT NULL REFERENCES users(id),
    scope TEXT NOT NULL DEFAULT 'telemetry_and_twin',
    status TEXT NOT NULL DEFAULT 'ACTIVE',
    granted_at REAL NOT NULL,
    revoked_at REAL,
    notes TEXT,
    UNIQUE(patient_user_id, doctor_user_id));
CREATE INDEX IF NOT EXISTS idx_assign_doctor_status ON doctor_patient_assignments(doctor_user_id, status);
CREATE INDEX IF NOT EXISTS idx_assign_patient_status ON doctor_patient_assignments(patient_user_id, status);
CREATE TABLE IF NOT EXISTS access_audit_logs(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    actor_user_id INTEGER,
    actor_role TEXT,
    action TEXT NOT NULL,
    target_patient_id INTEGER,
    resource TEXT,
    outcome TEXT NOT NULL,
    detail TEXT,
    created_at REAL NOT NULL);
CREATE INDEX IF NOT EXISTS idx_audit_actor_time ON access_audit_logs(actor_user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_audit_target_time ON access_audit_logs(target_patient_id, created_at DESC);
CREATE TABLE IF NOT EXISTS tokens(
    token TEXT PRIMARY KEY, user_id INTEGER NOT NULL,
    expires_at REAL NOT NULL);
CREATE TABLE IF NOT EXISTS profiles(
    user_id INTEGER PRIMARY KEY,
    data TEXT NOT NULL,
    updated_at REAL NOT NULL);
CREATE TABLE IF NOT EXISTS telemetry_batches(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    batch_id TEXT UNIQUE NOT NULL,
    user_id INTEGER NOT NULL,
    device_id TEXT NOT NULL,
    session_id TEXT NOT NULL,
    sequence_number INTEGER NOT NULL,
    start_timestamp REAL NOT NULL,
    end_timestamp REAL NOT NULL,
    device_timestamp REAL,
    mobile_received_timestamp REAL,
    server_received_timestamp REAL NOT NULL,
    signal_quality TEXT NOT NULL,
    heart_rate REAL,
    hrv REAL,
    spo2 REAL,
    temperature REAL,
    battery REAL,
    motion_activity TEXT,
    motion_index REAL,
    sample_count INTEGER DEFAULT 0,
    packet_count INTEGER DEFAULT 0,
    is_urgent INTEGER DEFAULT 0,
    ecg_samples TEXT,
    created_at REAL NOT NULL,
    UNIQUE(user_id, session_id, sequence_number));
CREATE INDEX IF NOT EXISTS idx_telemetry_user_time ON telemetry_batches(user_id, start_timestamp DESC);
CREATE TABLE IF NOT EXISTS personal_baseline_state(
    user_id INTEGER PRIMARY KEY,
    state_json TEXT NOT NULL,
    updated_at REAL NOT NULL);
CREATE TABLE IF NOT EXISTS continuous_twin_state(
    user_id INTEGER PRIMARY KEY,
    state_json TEXT NOT NULL,
    last_window_end REAL NOT NULL,
    updated_at REAL NOT NULL);
CREATE TABLE IF NOT EXISTS assimilated_telemetry_windows(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL,
    window_hash TEXT UNIQUE NOT NULL,
    window_start REAL NOT NULL,
    window_end REAL NOT NULL,
    created_at REAL NOT NULL);
CREATE INDEX IF NOT EXISTS idx_assimilated_user ON assimilated_telemetry_windows(user_id, window_start);
CREATE TABLE IF NOT EXISTS wearable_devices(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL,
    device_id TEXT NOT NULL,
    device_name TEXT NOT NULL,
    firmware_version TEXT,
    last_mtu INTEGER,
    sensor_availability_json TEXT,
    last_seen_at REAL NOT NULL,
    created_at REAL NOT NULL,
    UNIQUE(user_id, device_id));
CREATE INDEX IF NOT EXISTS idx_devices_user_seen ON wearable_devices(user_id, last_seen_at DESC);
CREATE TABLE IF NOT EXISTS recording_sessions(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL,
    session_id TEXT NOT NULL,
    device_id TEXT NOT NULL,
    started_at REAL NOT NULL,
    ended_at REAL NOT NULL,
    firmware_version TEXT,
    negotiated_mtu INTEGER,
    total_batches INTEGER DEFAULT 0,
    total_samples INTEGER DEFAULT 0,
    sequence_gaps INTEGER DEFAULT 0,
    device_reboot_count INTEGER DEFAULT 0,
    status TEXT DEFAULT 'ACTIVE',
    created_at REAL NOT NULL,
    UNIQUE(user_id, session_id));
CREATE INDEX IF NOT EXISTS idx_sessions_user_started ON recording_sessions(user_id, ended_at DESC);
CREATE INDEX IF NOT EXISTS idx_telemetry_user_device_time ON telemetry_batches(user_id, device_id, start_timestamp DESC);
CREATE INDEX IF NOT EXISTS idx_telemetry_user_session_seq ON telemetry_batches(user_id, session_id, sequence_number ASC);
CREATE TABLE IF NOT EXISTS assimilated_telemetry_batches(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL,
    batch_id TEXT NOT NULL,
    window_hash TEXT NOT NULL,
    assimilated_at REAL NOT NULL,
    UNIQUE(user_id, batch_id)
);
CREATE INDEX IF NOT EXISTS idx_assimilated_batches_user ON assimilated_telemetry_batches(user_id, batch_id);
CREATE TABLE IF NOT EXISTS digital_twin_state_history(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL REFERENCES users(id),
    version INTEGER NOT NULL,
    algorithm_version TEXT NOT NULL,
    model_version TEXT NOT NULL,
    sufficiency_status TEXT NOT NULL,
    window_start REAL,
    window_end REAL,
    window_hash TEXT,
    state_json TEXT NOT NULL,
    created_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_twin_history_user_time ON digital_twin_state_history(user_id, version DESC, id DESC);
"""

_TELEMETRY_MIGRATIONS = (
    ("schema_version", "TEXT DEFAULT '1.0.0'"),
    ("ecg_unit", "TEXT DEFAULT 'normalized'"),
    ("ecg_sample_rate", "REAL DEFAULT 250.0"),
    ("is_lead_off", "INTEGER DEFAULT 0"),
    ("is_saturated", "INTEGER DEFAULT 0"),
    ("sensor_availability_json", "TEXT"),
    ("motion_ax_mg", "INTEGER"),
    ("motion_ay_mg", "INTEGER"),
    ("motion_az_mg", "INTEGER"),
    ("accel_magnitude_mg", "INTEGER"),
    ("device_uptime_s", "INTEGER"),
    ("device_reboot_detected", "INTEGER DEFAULT 0"),
    ("ecg_sequence_numbers", "TEXT"),
    ("ecg_sequence_gaps", "INTEGER DEFAULT 0"),
    ("integrity_status", "TEXT DEFAULT 'CLEAN'"),
    ("duplicate_packet_count", "INTEGER DEFAULT 0"),
    ("original_sample_count", "INTEGER"),
    ("deduplicated_sample_count", "INTEGER"),
    ("remediation_metadata_json", "TEXT"),
)

_SESSION_MIGRATIONS = (
    ("integrity_status", "TEXT DEFAULT 'CLEAN'"),
    ("duplicate_packet_count", "INTEGER DEFAULT 0"),
    ("original_sample_count", "INTEGER"),
    ("deduplicated_sample_count", "INTEGER"),
    ("remediation_metadata_json", "TEXT"),
)

_USER_MIGRATIONS = (
    ("role", "TEXT NOT NULL DEFAULT 'patient'"),
)


def _run_migrations(conn: sqlite3.Connection) -> None:
    """Safely adds additive Phase D, D2.1 & D2.6.1 columns to existing SQLite tables."""
    user_cols = {
        row["name"]
        for row in conn.execute("PRAGMA table_info(users)").fetchall()
    }
    for col_name, col_def in _USER_MIGRATIONS:
        if col_name not in user_cols:
            conn.execute(f"ALTER TABLE users ADD COLUMN {col_name} {col_def}")

    cols = {
        row["name"]
        for row in conn.execute("PRAGMA table_info(telemetry_batches)").fetchall()
    }
    for col_name, col_def in _TELEMETRY_MIGRATIONS:
        if col_name not in cols:
            conn.execute(f"ALTER TABLE telemetry_batches ADD COLUMN {col_name} {col_def}")

    sess_cols = {
        row["name"]
        for row in conn.execute("PRAGMA table_info(recording_sessions)").fetchall()
    }
    for col_name, col_def in _SESSION_MIGRATIONS:
        if col_name not in sess_cols:
            conn.execute(f"ALTER TABLE recording_sessions ADD COLUMN {col_name} {col_def}")

    from telemetry.ecg_persistence import ensure_phase_e_schema
    from telemetry.ppg_persistence import ensure_phase_f_schema
    from telemetry.lab_biomarkers import ensure_phase_h_schema
    ensure_phase_e_schema(conn)
    ensure_phase_f_schema(conn)
    ensure_phase_h_schema(conn)


def db():
    """Open a connection to PostgreSQL (if DATABASE_URL is postgresql://...) or SQLite."""
    db_url = os.environ.get("DATABASE_URL", "").strip()
    env = os.environ.get("CARDIOCORE_ENV", "development").strip().lower()
    if is_postgres_url(db_url):
        return open_postgres_connection(db_url)
    if env in ("staging", "production"):
        raise SchemaReadinessError(
            "PostgreSQL DATABASE_URL is required in staging/production; SQLite fallback is disabled."
        )
    conn = sqlite3.connect(DB_PATH, timeout=30.0)
    conn.row_factory = sqlite3.Row
    conn.executescript(SCHEMA)
    _run_migrations(conn)
    return conn


def prune_expired_tokens(now_ts: Optional[float] = None) -> int:
    """Safely delete expired rows from `tokens` without touching active sessions or telemetry."""
    cutoff = time.time() if now_ts is None else float(now_ts)
    with db() as conn:
        cur = conn.execute("DELETE FROM tokens WHERE expires_at < ?", (cutoff,))
        return int(cur.rowcount or 0)


def init_db() -> None:
    env_errors = validate_runtime_environment()
    if env_errors:
        raise RuntimeError("Invalid deployment configuration: " + " | ".join(env_errors))
    pg_url = os.environ.get("DATABASE_URL", "")
    if is_postgres_url(pg_url):
        diag = get_postgres_connection_diagnostics(pg_url)
        logger.info(
            "Initializing PostgreSQL database connection (host=%s port=%d endpoint=%s sslmode=%s ipv4_prefer=%s)",
            diag["host"],
            diag["port"],
            diag["endpoint_mode"],
            diag["sslmode"],
            diag["ipv4_resolution_enabled"],
        )
    try:
        with db() as conn:
            pass
    except Exception as exc:
        if is_postgres_url(pg_url):
            logger.error("PostgreSQL startup connection check failed: %s", sanitize_pg_error(exc, pg_url))
        raise
    prune_expired_tokens()


@app.exception_handler(Exception)
async def unhandled_error(request, exc: Exception):
    """Surface unexpected or transient DB availability errors cleanly without leaking sensitive payloads."""
    from fastapi.responses import JSONResponse
    from telemetry.db_compat import HAS_PSYCOPG, PoolTimeout, SchemaReadinessError, psycopg as _pg_mod

    is_db_unavail = isinstance(exc, SchemaReadinessError)
    if PoolTimeout is not None and isinstance(exc, PoolTimeout):
        is_db_unavail = True
    if HAS_PSYCOPG and _pg_mod is not None and isinstance(exc, _pg_mod.OperationalError):
        is_db_unavail = True
    if is_db_unavail:
        return JSONResponse(
            status_code=503,
            content={"detail": "Database connection temporarily unavailable. Please retry shortly."},
            headers={"Retry-After": "2"},
        )
    return JSONResponse(status_code=500, content={"detail": f"Server error: {type(exc).__name__}"})


@app.get("/api/health/live")
def health_live():
    """Unauthenticated liveness probe (zero PII, zero DB dependency)."""
    return {
        "ok": True,
        "status": "alive",
        "env": os.environ.get("CARDIOCORE_ENV", "development"),
        "protocol_version": "1.1.0",
    }


@app.get("/api/health/ready")
def health_ready():
    """Database connectivity, schema-readiness & hardware-gate probe (zero PII, zero DDL)."""
    pg_url = os.environ.get("DATABASE_URL", "")
    dialect = "postgresql" if is_postgres_url(pg_url) else "sqlite"
    env = os.environ.get("CARDIOCORE_ENV", "development").strip().lower()
    enforce_migrated_schema = dialect == "postgresql" and (
        env in ("staging", "production")
        or os.environ.get("CARDIOCORE_AUTO_CREATE_SCHEMA", "1").strip().lower() not in ("1", "true", "yes")
    )
    schema_info: Dict[str, Any] = {"schema_ready": True}
    pg_conn_meta: Optional[Dict[str, Any]] = None
    if dialect == "postgresql":
        diag = get_postgres_connection_diagnostics(pg_url)
        pg_conn_meta = {
            "endpoint_mode": diag["endpoint_mode"],
            "sslmode": diag["sslmode"],
            "ipv4_resolution_enabled": diag["ipv4_resolution_enabled"],
        }
    try:
        with db() as conn:
            conn.execute("SELECT 1").fetchone()
            if enforce_migrated_schema:
                schema_info = verify_postgres_schema_ready(conn, expected_revision=EXPECTED_POSTGRES_REVISION)
    except Exception as exc:
        err_msg = str(exc) if isinstance(exc, SchemaReadinessError) else type(exc).__name__
        payload: Dict[str, Any] = {
            "ok": False,
            "status": "not_ready",
            "db_backend": dialect,
            "schema_ready": False,
            "error": err_msg,
        }
        if pg_conn_meta is not None:
            payload["pg_connection"] = pg_conn_meta
        return JSONResponse(status_code=503, content=payload)
    payload = {
        "ok": True,
        "status": "ready",
        "db_backend": dialect,
        **schema_info,
        "protocol_version": "1.1.0",
        "hardware_safety_gates": {
            "hardware_electrical_safety_validated": False,
            "ppg_firmware_enabled": False,
            "spo2_calibration_validated": False,
        },
    }
    if pg_conn_meta is not None:
        payload["pg_connection"] = pg_conn_meta
    return payload


@app.get("/api/metrics")
def operational_metrics(
    authorization: Optional[str] = Header(None),
    x_admin_key: Optional[str] = Header(None, alias="X-Admin-Key"),
):
    """Admin-only non-PII operational telemetry, DB & failure counters."""
    expected_admin = os.environ.get("CARDIOCORE_ADMIN_PROVISION_KEY", "").strip()
    admin_ok = bool(expected_admin and x_admin_key and hmac.compare_digest(x_admin_key.strip(), expected_admin))
    if not admin_ok:
        user = current_user(authorization)
        role = user["role"] if "role" in user.keys() and user["role"] else "patient"
        if role != "admin":
            raise HTTPException(403, "Administrator role or valid X-Admin-Key required")

    dialect = "postgresql" if is_postgres_url() else "sqlite"
    with db() as conn:
        n_batches = int(conn.execute("SELECT COUNT(*) c FROM telemetry_batches").fetchone()["c"])
        n_sessions = int(conn.execute("SELECT COUNT(*) c FROM recording_sessions").fetchone()["c"])
        n_users = int(conn.execute("SELECT COUNT(*) c FROM users").fetchone()["c"])
        n_labs = int(conn.execute("SELECT COUNT(*) c FROM patient_lab_results").fetchone()["c"])
        n_anomalies = int(conn.execute("SELECT COUNT(*) c FROM twin_anomalies").fetchone()["c"])
    max_batches = int(os.environ.get("CARDIOCORE_STAGING_MAX_BATCHES", "0") or 0)
    return {
        "ok": True,
        "db_backend": dialect,
        "aggregate_counts": {
            "users_count": n_users,
            "telemetry_batches_count": n_batches,
            "recording_sessions_count": n_sessions,
            "lab_results_count": n_labs,
            "anomalies_count": n_anomalies,
        },
        "staging_quota": {
            "max_telemetry_batches": max_batches if max_batches > 0 else None,
            "current_telemetry_batches": n_batches,
            "quota_reached": bool(max_batches > 0 and n_batches >= max_batches),
            "auto_prune_enabled": False,
        },
        "runtime_counters": METRICS.snapshot(),
    }


@app.get("/api/health")
def health():
    with db() as conn:
        n_users = conn.execute("SELECT COUNT(*) c FROM users").fetchone()["c"]
        n_batches = conn.execute("SELECT COUNT(*) c FROM telemetry_batches").fetchone()["c"]
    return {
        "ok": True,
        "users": int(n_users),
        "telemetry_batches": int(n_batches),
        "protocol_version": "1.1.0",
        "phase": "D",
    }


def hash_password(password: str, salt: str) -> str:
    return hashlib.pbkdf2_hmac("sha256", password.encode(), bytes.fromhex(salt), 120_000).hex()


# --------------------------------------------------------------------------- #
# Auth helpers
# --------------------------------------------------------------------------- #
def _migrate_legacy_token(raw_token: str, token_digest: str, user_id: int, expires_at: float) -> None:
    """Atomically replace a legacy plaintext token row with its SHA-256 digest."""
    if is_postgres_url():
        with db() as conn:
            conn.execute(
                "INSERT OR IGNORE INTO tokens(token, user_id, expires_at) VALUES (?, ?, ?)",
                (token_digest, user_id, expires_at),
            )
            conn.execute("DELETE FROM tokens WHERE token = ?", (raw_token,))
        return

    conn = sqlite3.connect(DB_PATH, timeout=30.0, isolation_level=None)
    try:
        conn.execute("BEGIN IMMEDIATE")
        conn.execute(
            "INSERT OR IGNORE INTO tokens(token, user_id, expires_at) VALUES (?, ?, ?)",
            (token_digest, user_id, expires_at),
        )
        conn.execute("DELETE FROM tokens WHERE token = ?", (raw_token,))
        conn.execute("COMMIT")
    except Exception:
        try:
            conn.execute("ROLLBACK")
        except Exception:
            pass
        raise
    finally:
        conn.close()


def current_user(authorization: Optional[str]) -> sqlite3.Row:
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(401, "Not authenticated")
    token = authorization.split(" ", 1)[1].strip()
    if not token:
        raise HTTPException(401, "Not authenticated")
    token_digest = clinical_rbac.hash_session_token(token)
    needs_migration = False
    is_expired = False
    with db() as conn:
        row = conn.execute(
            "SELECT u.*, t.token AS stored_token, t.expires_at "
            "FROM tokens t JOIN users u ON u.id = t.user_id "
            "WHERE t.token = ? OR t.token = ?",
            (token_digest, token),
        ).fetchone()
        if not row:
            raise HTTPException(401, "Session expired – please log in again")
        if row["expires_at"] < time.time():
            conn.execute("DELETE FROM tokens WHERE token = ?", (row["stored_token"],))
            is_expired = True
        elif row["stored_token"] == token and row["stored_token"] != token_digest:
            needs_migration = True
            mig_user_id = int(row["id"])
            mig_expires = float(row["expires_at"])

    if is_expired:
        raise HTTPException(401, "Session expired – please log in again")

    if needs_migration:
        _migrate_legacy_token(token, token_digest, mig_user_id, mig_expires)

    return row


# --------------------------------------------------------------------------- #
# Models
# --------------------------------------------------------------------------- #
class SignupIn(BaseModel):
    email: str
    name: str = Field(min_length=1, max_length=80)
    password: str = Field(min_length=6, max_length=128)


class LoginIn(BaseModel):
    email: str
    password: str


class ProfileIn(BaseModel):
    # identity / basics (F48, F49, F50, F51, F52, F53, F54)
    age: int = Field(ge=18, le=100)
    sex: str = Field(pattern="^(male|female)$")
    height_cm: float = Field(gt=100, le=230)
    weight_kg: float = Field(gt=30, le=300)
    waist_cm: Optional[float] = Field(default=None, ge=50, le=200)
    hip_cm: Optional[float] = Field(default=None, ge=50, le=220)
    ethnicity: str = Field(default="other")          # category, mapped to F52 score
    # medical history (F55-F60) — simple yes/no questions
    diabetic: bool = False                            # diabetes / pre-diabetes
    high_chol: bool = False                           # diagnosed high cholesterol
    hypertension: bool = False                        # hypertension history
    clot: bool = False                                # previous blood clot
    thyroid: bool = False                             # thyroid disorder
    family_history: bool = False                      # family history of heart disease
    # diet questionnaire (F61-F65) — frequency words, mapped to 0-1 server-side
    sat_fat_freq: str = Field(default="sometimes", pattern="^(never|rarely|sometimes|often|very_often)$")
    sugar_freq: str = Field(default="sometimes", pattern="^(never|rarely|sometimes|often|very_often)$")
    veg_freq: str = Field(default="sometimes", pattern="^(never|rarely|sometimes|often|very_often)$")
    alcohol_freq: str = Field(default="rarely", pattern="^(never|rarely|sometimes|often|very_often)$")
    omega3_freq: str = Field(default="sometimes", pattern="^(never|rarely|sometimes|often|very_often)$")
    # smoking (F66, F67) — computed from status + consumption
    smoke_status: str = Field(default="never", pattern="^(never|current|former)$")
    cigarettes_per_day: float = Field(default=0, ge=0, le=80)
    years_smoked: float = Field(default=0, ge=0, le=70)
    # optional known baselines (personalize the simulation)
    baseline_resting_hr: Optional[float] = Field(default=None, ge=35, le=130)
    baseline_hrv_rmssd: Optional[float] = Field(default=None, ge=8, le=180)
    baseline_systolic: Optional[float] = Field(default=None, ge=80, le=220)
    baseline_diastolic: Optional[float] = Field(default=None, ge=50, le=140)
    baseline_total_cholesterol: Optional[float] = Field(default=None, ge=100, le=400)
    baseline_hdl: Optional[float] = Field(default=None, ge=20, le=120)
    baseline_triglycerides: Optional[float] = Field(default=None, ge=40, le=600)


class MotionIn(BaseModel):
    timestamp: Optional[float] = None
    activityLevel: Optional[str] = Field(default=None, max_length=32)
    motionIndex: Optional[float] = Field(default=None, ge=0.0, le=10.0)
    acceleration: Optional[Dict[str, float]] = None
    axMg: Optional[int] = Field(default=None, ge=-4000, le=4000)
    ayMg: Optional[int] = Field(default=None, ge=-4000, le=4000)
    azMg: Optional[int] = Field(default=None, ge=-4000, le=4000)
    accelMagnitudeMg: Optional[int] = Field(default=None, ge=0, le=7000)
    unit: Optional[str] = Field(default="g", pattern="^(mg|g)$")

    @field_validator("acceleration")
    @classmethod
    def validate_accel_dict(cls, v: Optional[Dict[str, float]]) -> Optional[Dict[str, float]]:
        if v is None:
            return None
        for axis in ("x", "y", "z"):
            if axis in v and v[axis] is not None:
                val = float(v[axis])
                if not math.isfinite(val) or val < -4.0 or val > 4.0:
                    raise ValueError(f"Acceleration axis {axis} out of +/-4g range: {val}")
        return v


class TelemetryBatchIn(BaseModel):
    schemaVersion: str = Field(default="1.0.0", pattern=r"^(1\.0\.0|1\.1\.0)$")
    batchId: str = Field(min_length=1, max_length=120)
    deviceId: str = Field(min_length=1, max_length=80)
    deviceName: Optional[str] = Field(default=None, max_length=80)
    sessionId: str = Field(min_length=1, max_length=120)
    sequenceNumber: int = Field(ge=0, le=2_000_000_000)
    startTimestamp: float
    endTimestamp: float
    deviceTimestamp: Optional[float] = None
    mobileReceivedTimestamp: Optional[float] = None
    signalQuality: str = Field(default="UNKNOWN", pattern="^(GOOD|FAIR|POOR|UNKNOWN)$")

    heartRate: Optional[float] = Field(default=None, ge=20, le=250)
    hrv: Optional[float] = Field(default=None, ge=0, le=350)
    spo2: Optional[float] = Field(default=None, ge=50, le=100)
    temperature: Optional[float] = Field(default=None, ge=25, le=45)
    battery: Optional[float] = Field(default=None, ge=0, le=100)
    motion: Optional[MotionIn] = None

    ecgSamples: list[float] = Field(default=[], max_length=2500)
    ecgSampleRate: Optional[float] = Field(default=250.0, ge=1, le=1000)
    ecgUnit: str = Field(default="normalized", pattern="^(adc_counts|normalized)$")
    sampleCount: Optional[int] = Field(default=0, ge=0, le=2500)
    packetCount: Optional[int] = Field(default=0, ge=0, le=500)
    isUrgent: Optional[bool] = False

    isLeadOff: bool = False
    isSaturated: bool = False
    sensorAvailability: Optional[Dict[str, bool]] = None
    firmwareVersion: Optional[str] = Field(default=None, max_length=32)
    negotiatedMtu: Optional[int] = Field(default=None, ge=23, le=517)
    deviceUptimeSeconds: Optional[int] = Field(default=None, ge=0)
    deviceRebootDetected: bool = False
    ecgSequenceNumbers: list[int] = Field(default=[], max_length=120)
    ecgSequenceGaps: int = Field(default=0, ge=0, le=10000)

    @model_validator(mode="after")
    def validate_physical_contracts(self) -> "TelemetryBatchIn":
        if not math.isfinite(self.startTimestamp) or not math.isfinite(self.endTimestamp):
            raise ValueError("Timestamps must be finite numbers")
        if self.endTimestamp < self.startTimestamp:
            raise ValueError("endTimestamp must be >= startTimestamp")

        for s in self.ecgSamples:
            if not math.isfinite(s):
                raise ValueError("ECG sample contains non-finite value")
            if self.ecgUnit == "adc_counts":
                if s < -2048.0 or s > 2047.0:
                    raise ValueError(
                        f"Centered 12-bit ADC count {s} outside [-2048, 2047]"
                    )
            else:
                if s < -10.0 or s > 10.0:
                    raise ValueError(f"Normalized ECG value {s} outside [-10, 10]")

        for seq in self.ecgSequenceNumbers:
            if seq < 0 or seq > 255:
                raise ValueError(f"GATT ECG packet sequence {seq} outside uint8 [0, 255]")
        return self


class PpgBatchIn(BaseModel):
    schemaVersion: str = Field(default="1.1.0", pattern=r"^(1\.1\.0|1\.2\.0)$")
    batchId: str = Field(min_length=1, max_length=120)
    deviceId: str = Field(min_length=1, max_length=80)
    sessionId: str = Field(min_length=1, max_length=120)
    sequenceNumber: int = Field(default=0, ge=0, le=2_000_000_000)
    startTimestamp: float
    endTimestamp: float
    sampleRateHz: float = Field(default=50.0, ge=10.0, le=400.0)
    ppgUnit: str = Field(default="adc_counts", pattern="^(adc_counts|normalized)$")
    sensorModel: str = Field(default="MAX30102_UNVERIFIED", max_length=64)
    redSamples: list[float] = Field(default=[], max_length=2500)
    irSamples: list[float] = Field(default=[], max_length=2500)
    fingerDetected: Optional[bool] = None
    isSaturated: bool = False
    fifoOverflow: bool = False
    motionIndex: Optional[float] = Field(default=None, ge=0.0, le=5.0)
    ppgFlags: int = Field(default=0, ge=0, le=255)
    isSyntheticOrBench: bool = False

    @model_validator(mode="after")
    def validate_ppg_contracts(self) -> "PpgBatchIn":
        if not math.isfinite(self.startTimestamp) or not math.isfinite(self.endTimestamp):
            raise ValueError("PPG timestamps must be finite")
        if self.endTimestamp < self.startTimestamp:
            raise ValueError("PPG endTimestamp must be >= startTimestamp")
        for v in self.redSamples:
            if not math.isfinite(v):
                raise ValueError("Red PPG sample contains non-finite value")
        for v in self.irSamples:
            if not math.isfinite(v):
                raise ValueError("IR PPG sample contains non-finite value")
        return self


class RetentionPolicyIn(BaseModel):
    maxAgeDays: Optional[float] = Field(default=DEFAULT_RETENTION_DAYS, ge=0.0, le=3650.0)
    maxBatches: Optional[int] = Field(default=None, ge=1, le=500_000)


# frequency words -> normalized 0-1 factor values
FREQ_MAP = {"never": 0.05, "rarely": 0.25, "sometimes": 0.5, "often": 0.75, "very_often": 0.95}
# ethnicity categories -> population risk background (F52)
ETHNICITY_MAP = {
    "european": 0.30, "east_asian": 0.30, "south_asian": 0.55,
    "african": 0.45, "hispanic": 0.35, "middle_eastern": 0.40, "other": 0.30,
}


def smoking_scores(status: str, cigs_per_day: float, years: float) -> tuple[float, float]:
    """Return (F66 intensity 0-1, F67 pack-years). Pack-years = cigs×years/20."""
    cigs = max(0.0, float(cigs_per_day))
    years = max(0.0, float(years))
    pack_years = min(cigs * years / 20.0, 80.0)
    if status != "current":
        return 0.0, pack_years          # former smokers keep pack-year risk
    if cigs <= 5:
        intensity = 0.3
    elif cigs <= 10:
        intensity = 0.5
    elif cigs <= 20:
        intensity = 0.75
    else:
        intensity = 1.0
    return intensity, pack_years


# --------------------------------------------------------------------------- #
# Profile -> engine mapping
# --------------------------------------------------------------------------- #
def profile_to_user_profile(p: Dict[str, Any]) -> UserProfile:
    whr = None
    if p.get("waist_cm") and p.get("hip_cm"):
        whr = round(p["waist_cm"] / p["hip_cm"], 3)
    intensity, pack_years = smoking_scores(
        p.get("smoke_status", "never"), p.get("cigarettes_per_day", 0), p.get("years_smoked", 0))
    preset = PRESET_PROFILES["typical"]

    def base(name):
        v = p.get(name)
        return float(v) if v not in (None, "") else float(getattr(preset, name))

    return UserProfile(
        name=p.get("name", "Patient"),
        age=int(p["age"]), sex=p["sex"],
        height_cm=float(p["height_cm"]), weight_kg=float(p["weight_kg"]),
        waist_cm=p.get("waist_cm"), waist_hip_ratio=whr,
        ethnicity_risk=ETHNICITY_MAP.get(p.get("ethnicity", "other"), 0.3),
        smoker=(p.get("smoke_status") == "current"),
        diabetic=bool(p.get("diabetic")),
        family_history=bool(p.get("family_history")),
        # yes/no -> graded history factors
        chol_history=0.85 if p.get("high_chol") else 0.05,
        htn_history=0.85 if p.get("hypertension") else 0.05,
        clot_history=0.90 if p.get("clot") else 0.0,
        thyroid=0.80 if p.get("thyroid") else 0.03,
        # frequency words -> normalized factors (protective ones inverted)
        smoking_intensity=intensity,
        pack_years=pack_years if pack_years > 0 else (12.0 if p.get("smoke_status") == "current" else 0.0),
        sat_fat=FREQ_MAP[p.get("sat_fat_freq", "sometimes")],
        sugar=FREQ_MAP[p.get("sugar_freq", "sometimes")],
        vegetables=1 - FREQ_MAP[p.get("veg_freq", "sometimes")],
        alcohol=FREQ_MAP[p.get("alcohol_freq", "rarely")],
        omega3=1 - FREQ_MAP[p.get("omega3_freq", "sometimes")],
        baseline_resting_hr=base("baseline_resting_hr"),
        baseline_hrv_rmssd=base("baseline_hrv_rmssd"),
        baseline_systolic=base("baseline_systolic"),
        baseline_diastolic=base("baseline_diastolic"),
        baseline_total_cholesterol=base("baseline_total_cholesterol"),
        baseline_hdl=base("baseline_hdl"),
        baseline_triglycerides=base("baseline_triglycerides"),
    )


def run_twin_estimate(profile: Dict[str, Any], days: int = 60,
                      scenario: str = "stable", seed: int = 42) -> Dict[str, Any]:
    """Full engine run for the patient's profile -> JSON-safe result dict."""
    import datetime as _dt

    user = profile_to_user_profile(profile)
    twin = BiomarkerTwin(user.to_dict())
    source = SimulatedWearableSource(user, scenario=scenario, seed=seed, lab_interval_days=None)
    for i, obs in enumerate(source.next_days(days)):
        twin.update(obs, day_index=i)
    s = twin.state

    # cluster population scatter (same deterministic fit as the twin's assigner)
    from src.biomarker_twin import BiomarkerClusterer, generate_cohort
    cohort_X, cohort_cvd = generate_cohort(160, seed=7)
    clusterer = BiomarkerClusterer().fit(cohort_X, cohort_cvd)
    pts = clusterer.cohort_points_2d(cohort_X)
    step = max(1, len(pts) // 90)  # subsample for payload size
    scatter = [{"x": round(float(pts.iloc[i]["pc1"]), 2),
                "y": round(float(pts.iloc[i]["pc2"]), 2),
                "cluster": pts.iloc[i]["cluster"]} for i in range(0, len(pts), step)]

    trajectory = []
    for i, (_, cvd), row in zip(range(len(twin.risk_history)), twin.risk_history, twin.biomarker_history):
        trajectory.append({"day": i, "cvd": round(float(cvd), 4),
                           **{b: round(float(row[b]), 2) for b in ("TC", "HDL", "LDL", "TG", "CRP", "DD")}})
    factors = [
        {"id": fid, "name": FACTORS[fid].name, "category": FACTORS[fid].category,
         "value": s.factors.get(fid), "reading": FACTORS[fid].direction}
        for fid in FACTOR_IDS
    ]
    intensity, pack_years = smoking_scores(
        profile.get("smoke_status", "never"),
        profile.get("cigarettes_per_day", 0), profile.get("years_smoked", 0))
    return {
        "patient": {
            "name": user.name, "age": user.age, "sex": user.sex, "bmi": user.bmi,
            "waist_hip_ratio": user.waist_hip_ratio,
            "smoke_status": profile.get("smoke_status", "never"),
            "pack_years": round(pack_years, 1),
        },
        "updated_at": _dt.datetime.now(_dt.timezone.utc).isoformat(timespec="minutes"),
        "biomarkers": s.biomarkers,
        "derived": s.derived,
        "categories": s.categories,
        "adjusted": s.adjusted,
        "cvd_score": s.cvd_score, "cvd_category": s.cvd_category,
        "ctr": s.ctr, "ctr_category": s.ctr_category,
        "pathways": s.pathway_risk,
        "cluster": {"label": s.cluster["label"], "confidence": s.cluster["confidence"],
                    "pc1": s.cluster.get("pc1"), "pc2": s.cluster.get("pc2"),
                    "scatter": scatter},
        "trend": twin.trend,
        "baselines": twin.baseline_table(),
        "top_contributions": s.top_contributions,
        "alerts": twin.alerts_raised[-12:],
        "n_alerts": len(twin.alerts_raised),
        "trajectory": trajectory,
        "factors": factors,
        "bmi": user.bmi,
        "scenario": scenario, "days": days,
        # simulated demo stream (skin temperature permanently removed)
        "wearable_status": [
            {"sensor": name, "status": "connected"}
            for name in ("ECG", "PPG", "SpO2", "Blood Pressure", "NIR",
                         "GSR", "Bioimpedance", "IMU")
        ],
    }


# --------------------------------------------------------------------------- #
# Auth routes
# --------------------------------------------------------------------------- #
def _is_public_signup_disabled() -> bool:
    return os.environ.get("CARDIOCORE_DISABLE_PUBLIC_SIGNUP", "").strip().lower() in ("1", "true", "yes", "on")


def _create_patient_account(body: SignupIn) -> Dict[str, Any]:
    email = body.email.strip().lower()
    if not EMAIL_RE.match(email):
        raise HTTPException(422, "Please enter a valid email address")
    salt = secrets.token_hex(16)
    token = secrets.token_urlsafe(32)
    token_hash = clinical_rbac.hash_session_token(token)
    try:
        with db() as conn:
            cur = conn.execute(
                "INSERT INTO users(email, name, pw_hash, salt, created_at, role) VALUES (?,?,?,?,?,?)",
                (email, body.name.strip(), hash_password(body.password, salt), salt, time.time(), "patient"))
            uid = cur.lastrowid
            conn.execute("INSERT INTO tokens VALUES (?,?,?)",
                         (token_hash, uid, time.time() + TOKEN_TTL))
    except DB_INTEGRITY_ERRORS:
        raise HTTPException(409, "An account with this email already exists")
    return {
        "token": token,
        "user_id": int(uid),
        "role": "patient",
        "name": body.name.strip(),
        "email": email,
        "has_profile": False,
    }


@app.post("/api/auth/signup")
def signup(body: SignupIn):
    if _is_public_signup_disabled():
        raise HTTPException(403, "Public registration is disabled in restricted staging.")
    return _create_patient_account(body)


@app.post("/api/admin/patients/provision")
def admin_provision_patient(
    body: SignupIn,
    x_admin_key: Optional[str] = Header(None, alias="X-Admin-Key"),
):
    """Administrator-only synthetic staging patient provisioning when public signup is locked."""
    expected = os.environ.get("CARDIOCORE_ADMIN_PROVISION_KEY", "").strip()
    if len(expected) < 16:
        raise HTTPException(503, "Admin provisioning is disabled (CARDIOCORE_ADMIN_PROVISION_KEY not configured).")
    if not x_admin_key or not hmac.compare_digest(x_admin_key.strip(), expected):
        raise HTTPException(403, "Valid X-Admin-Key required.")
    return _create_patient_account(body)


@app.post("/api/auth/login")
def login(body: LoginIn):
    email = body.email.strip().lower()
    if not AUTH_RATE_LIMITER.check_and_record(f"patient_login:{email}"):
        METRICS.inc("auth_rate_limited_total")
        raise HTTPException(429, "Too many authentication attempts. Please retry shortly.")
    with db() as conn:
        user = conn.execute("SELECT * FROM users WHERE email = ?", (email,)).fetchone()
        if not user or not hmac.compare_digest(hash_password(body.password, user["salt"]), user["pw_hash"]):
            raise HTTPException(401, "Incorrect email or password")
        token = secrets.token_urlsafe(32)
        conn.execute("INSERT INTO tokens VALUES (?,?,?)",
                     (clinical_rbac.hash_session_token(token), user["id"], time.time() + TOKEN_TTL))
        prof = conn.execute("SELECT 1 FROM profiles WHERE user_id = ?", (user["id"],)).fetchone()
        role = user["role"] if "role" in user.keys() and user["role"] else "patient"
        return {
            "token": token,
            "user_id": int(user["id"]),
            "role": role,
            "name": user["name"],
            "email": email,
            "has_profile": bool(prof),
        }


@app.post("/api/auth/logout")
def logout(authorization: Optional[str] = Header(None)):
    if authorization and authorization.startswith("Bearer "):
        raw_token = authorization.split(" ", 1)[1].strip()
        if raw_token:
            with db() as conn:
                conn.execute(
                    "DELETE FROM tokens WHERE token = ? OR token = ?",
                    (clinical_rbac.hash_session_token(raw_token), raw_token),
                )
    return {"ok": True}


@app.get("/api/me")
def me(authorization: Optional[str] = Header(None)):
    user = current_user(authorization)
    role = user["role"] if "role" in user.keys() and user["role"] else "patient"
    with db() as conn:
        prof = conn.execute("SELECT data FROM profiles WHERE user_id = ?",
                            (user["id"],)).fetchone()
        doc_prof = (
            conn.execute("SELECT * FROM doctor_profiles WHERE user_id = ?", (user["id"],)).fetchone()
            if role == "doctor"
            else None
        )
    out = {
        "user_id": int(user["id"]),
        "role": role,
        "name": user["name"],
        "email": user["email"],
        "has_profile": bool(prof),
        "profile": json.loads(prof["data"]) if prof else None,
    }
    if doc_prof:
        out["doctor_profile"] = {
            "full_name": doc_prof["full_name"],
            "specialty": doc_prof["specialty"],
            "medical_council": doc_prof["medical_council"],
            "registration_number": doc_prof["registration_number"],
            "institution": doc_prof["institution"],
            "verification_status": doc_prof["verification_status"],
            "verified_at": doc_prof["verified_at"],
        }
    return out


# --------------------------------------------------------------------------- #
# Profile + twin
# --------------------------------------------------------------------------- #
@app.put("/api/profile")
def save_profile(body: ProfileIn, authorization: Optional[str] = Header(None)):
    user = current_user(authorization)
    data = body.model_dump()
    data["name"] = user["name"]
    with db() as conn:
        conn.execute(
            "INSERT INTO profiles(user_id, data, updated_at) VALUES (?,?,?) "
            "ON CONFLICT(user_id) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at",
            (user["id"], json.dumps(data), time.time()))
    return {"ok": True, "has_profile": True}


@app.post("/api/twin/simulate")
def simulate(body: Dict[str, Any], authorization: Optional[str] = Header(None)):
    user = current_user(authorization)
    with db() as conn:
        prof = conn.execute("SELECT data FROM profiles WHERE user_id = ?",
                            (user["id"],)).fetchone()
    if not prof:
        raise HTTPException(400, "Please complete your health profile first")
    days = int(body.get("days", 60))
    scenario = str(body.get("scenario", "stable"))
    if scenario not in ("stable", "improving", "declining"):
        raise HTTPException(422, "scenario must be stable|improving|declining")
    days = min(max(days, 30), 180)
    seed = int(body.get("seed", 42))
    return run_twin_estimate(json.loads(prof["data"]), days=days, scenario=scenario, seed=seed)


# --------------------------------------------------------------------------- #
# Telemetry ingestion routes (Phase 6A + Phase D)
# --------------------------------------------------------------------------- #
def _extract_motion_mg(motion: Optional[MotionIn]) -> tuple[Optional[str], Optional[float], Optional[int], Optional[int], Optional[int], Optional[int]]:
    if motion is None:
        return None, None, None, None, None, None

    act = motion.activityLevel
    m_idx = motion.motionIndex

    ax_mg = motion.axMg
    ay_mg = motion.ayMg
    az_mg = motion.azMg
    if (ax_mg is None or ay_mg is None or az_mg is None) and motion.acceleration:
        acc = motion.acceleration
        scale = 1.0 if motion.unit == "mg" else 1000.0
        if ax_mg is None and acc.get("x") is not None:
            ax_mg = int(round(float(acc["x"]) * scale))
        if ay_mg is None and acc.get("y") is not None:
            ay_mg = int(round(float(acc["y"]) * scale))
        if az_mg is None and acc.get("z") is not None:
            az_mg = int(round(float(acc["z"]) * scale))

    mag_mg = motion.accelMagnitudeMg
    if mag_mg is None and ax_mg is not None and ay_mg is not None and az_mg is not None:
        mag_mg = int(round(math.sqrt(ax_mg * ax_mg + ay_mg * ay_mg + az_mg * az_mg)))

    if m_idx is None and mag_mg is not None:
        m_idx = round(abs(mag_mg - 1000) / 1000.0, 4)

    return act, m_idx, ax_mg, ay_mg, az_mg, mag_mg


@app.post("/api/telemetry/batch")
def ingest_telemetry_batch(body: TelemetryBatchIn, authorization: Optional[str] = Header(None)):
    user = current_user(authorization)
    now = time.time()

    with db() as conn:
        # Duplicate detection by (user_id, session_id, sequence_number) or batch_id
        existing = conn.execute(
            "SELECT id, batch_id, sequence_number FROM telemetry_batches "
            "WHERE user_id = ? AND ((session_id = ? AND sequence_number = ?) OR batch_id = ?)",
            (user["id"], body.sessionId, body.sequenceNumber, body.batchId),
        ).fetchone()

        if existing:
            return {
                "status": "ACK",
                "batchId": body.batchId,
                "sequenceNumber": body.sequenceNumber,
                "duplicate": True,
                "serverReceivedTimestamp": now,
            }

        max_batches = int(os.environ.get("CARDIOCORE_STAGING_MAX_BATCHES", "0") or 0)
        if max_batches > 0:
            cur_count = int(conn.execute("SELECT COUNT(*) c FROM telemetry_batches").fetchone()["c"])
            if cur_count >= max_batches:
                METRICS.inc("upload_failures_total")
                raise HTTPException(
                    507,
                    f"Staging upload quota reached ({cur_count}/{max_batches} batches); uploads paused without automatic deletion.",
                )

        # Detect device timestamp rollover / ESP32 reboot within session or device
        reboot_detected = bool(body.deviceRebootDetected)
        if not reboot_detected:
            prev = conn.execute(
                """
                SELECT device_timestamp, device_uptime_s
                FROM telemetry_batches
                WHERE user_id = ? AND device_id = ?
                ORDER BY end_timestamp DESC, id DESC
                LIMIT 1
                """,
                (user["id"], body.deviceId),
            ).fetchone()
            if prev:
                prev_uptime = prev["device_uptime_s"]
                prev_dev_ts = prev["device_timestamp"]
                if (
                    body.deviceUptimeSeconds is not None
                    and prev_uptime is not None
                    and body.deviceUptimeSeconds < prev_uptime
                ):
                    reboot_detected = True
                elif (
                    body.deviceTimestamp is not None
                    and prev_dev_ts is not None
                    and body.deviceTimestamp + 5.0 < prev_dev_ts
                ):
                    reboot_detected = True

        ecg_json = json.dumps(body.ecgSamples) if body.ecgSamples else None
        seq_json = json.dumps(body.ecgSequenceNumbers) if body.ecgSequenceNumbers else None
        avail_json = json.dumps(body.sensorAvailability) if body.sensorAvailability is not None else None

        act, m_idx, ax_mg, ay_mg, az_mg, mag_mg = _extract_motion_mg(body.motion)
        eff_sample_count = body.sampleCount if (body.sampleCount and body.sampleCount > 0) else len(body.ecgSamples)
        eff_packet_count = body.packetCount if (body.packetCount and body.packetCount > 0) else 1

        from telemetry.dedup_remediation import inspect_and_deduplicate_ecg_payload

        dedup_res = inspect_and_deduplicate_ecg_payload(
            body.ecgSamples,
            body.ecgSequenceNumbers,
            raw_sample_count=eff_sample_count,
            raw_packet_count=eff_packet_count,
            raw_sequence_gaps=body.ecgSequenceGaps,
            batch_id=body.batchId,
            session_id=body.sessionId,
        )
        remed_meta_json = (
            json.dumps(dedup_res.remediation_metadata)
            if dedup_res.remediation_metadata
            else None
        )

        conn.execute(
            """
            INSERT INTO telemetry_batches(
                batch_id, user_id, device_id, session_id, sequence_number,
                start_timestamp, end_timestamp, device_timestamp,
                mobile_received_timestamp, server_received_timestamp,
                signal_quality, heart_rate, hrv, spo2, temperature, battery,
                motion_activity, motion_index, sample_count, packet_count,
                is_urgent, ecg_samples, created_at,
                schema_version, ecg_unit, ecg_sample_rate, is_lead_off,
                is_saturated, sensor_availability_json,
                motion_ax_mg, motion_ay_mg, motion_az_mg, accel_magnitude_mg,
                device_uptime_s, device_reboot_detected, ecg_sequence_numbers, ecg_sequence_gaps,
                integrity_status, duplicate_packet_count, original_sample_count,
                deduplicated_sample_count, remediation_metadata_json
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
                      ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                body.batchId,
                user["id"],
                body.deviceId,
                body.sessionId,
                body.sequenceNumber,
                body.startTimestamp,
                body.endTimestamp,
                body.deviceTimestamp,
                body.mobileReceivedTimestamp,
                now,
                body.signalQuality,
                body.heartRate,
                body.hrv,
                body.spo2,
                None,  # Skin temperature monitoring permanently removed; keep column nullable for legacy rows
                body.battery,
                act,
                m_idx,
                eff_sample_count,
                eff_packet_count,
                1 if body.isUrgent else 0,
                ecg_json,
                now,
                body.schemaVersion,
                body.ecgUnit,
                body.ecgSampleRate or 250.0,
                1 if body.isLeadOff else 0,
                1 if body.isSaturated else 0,
                avail_json,
                ax_mg,
                ay_mg,
                az_mg,
                mag_mg,
                body.deviceUptimeSeconds,
                1 if reboot_detected else 0,
                seq_json,
                body.ecgSequenceGaps,
                dedup_res.integrity_status,
                dedup_res.duplicate_packet_count,
                dedup_res.original_sample_count,
                dedup_res.deduplicated_sample_count,
                remed_meta_json,
            ),
        )

        # Upsert wearable device registry & recording session metadata atomically
        conn.execute(
            """
            INSERT INTO wearable_devices(
                user_id, device_id, device_name, firmware_version, last_mtu,
                sensor_availability_json, last_seen_at, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(user_id, device_id) DO UPDATE SET
                device_name = COALESCE(excluded.device_name, wearable_devices.device_name),
                firmware_version = COALESCE(excluded.firmware_version, wearable_devices.firmware_version),
                last_mtu = COALESCE(excluded.last_mtu, wearable_devices.last_mtu),
                sensor_availability_json = COALESCE(excluded.sensor_availability_json, wearable_devices.sensor_availability_json),
                last_seen_at = excluded.last_seen_at
            """,
            (
                user["id"],
                body.deviceId,
                body.deviceName or body.deviceId,
                body.firmwareVersion,
                body.negotiatedMtu,
                avail_json,
                now,
                now,
            ),
        )

        conn.execute(
            """
            INSERT INTO recording_sessions(
                user_id, session_id, device_id, started_at, ended_at,
                firmware_version, negotiated_mtu, total_batches, total_samples,
                sequence_gaps, device_reboot_count, status, created_at,
                integrity_status, duplicate_packet_count, original_sample_count,
                deduplicated_sample_count
            ) VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?, ?, ?, 'ACTIVE', ?, ?, ?, ?, ?)
            ON CONFLICT(user_id, session_id) DO UPDATE SET
                started_at = MIN(recording_sessions.started_at, excluded.started_at),
                ended_at = MAX(recording_sessions.ended_at, excluded.ended_at),
                firmware_version = COALESCE(excluded.firmware_version, recording_sessions.firmware_version),
                negotiated_mtu = COALESCE(excluded.negotiated_mtu, recording_sessions.negotiated_mtu),
                total_batches = recording_sessions.total_batches + 1,
                total_samples = recording_sessions.total_samples + excluded.total_samples,
                sequence_gaps = recording_sessions.sequence_gaps + excluded.sequence_gaps,
                device_reboot_count = recording_sessions.device_reboot_count + excluded.device_reboot_count,
                integrity_status = CASE
                    WHEN excluded.duplicate_packet_count > 0 THEN 'DUPLICATE_PACKETS_DETECTED'
                    ELSE recording_sessions.integrity_status
                END,
                duplicate_packet_count = COALESCE(recording_sessions.duplicate_packet_count, 0) + excluded.duplicate_packet_count,
                original_sample_count = COALESCE(recording_sessions.original_sample_count, recording_sessions.total_samples) + excluded.original_sample_count,
                deduplicated_sample_count = COALESCE(recording_sessions.deduplicated_sample_count, recording_sessions.total_samples) + excluded.deduplicated_sample_count
            """,
            (
                user["id"],
                body.sessionId,
                body.deviceId,
                body.startTimestamp,
                body.endTimestamp,
                body.firmwareVersion,
                body.negotiatedMtu,
                eff_sample_count,
                dedup_res.recomputed_sequence_gaps if dedup_res.duplicate_packet_count > 0 else body.ecgSequenceGaps,
                1 if reboot_detected else 0,
                now,
                dedup_res.integrity_status,
                dedup_res.duplicate_packet_count,
                dedup_res.original_sample_count,
                dedup_res.deduplicated_sample_count,
            ),
        )

        prof_row = conn.execute("SELECT data FROM profiles WHERE user_id = ?", (user["id"],)).fetchone()

    # Incremental O(1) assimilation on the single newly ingested batch
    incremental_assimilated = False
    if float(body.endTimestamp) > float(body.startTimestamp):
        try:
            from telemetry.assimilation import DigitalTwinAssimilationService
            from telemetry.models import SignalQuality, TelemetryObservation
            from telemetry.processor import TelemetryProcessor
            from telemetry.state_persistence import StatePersistenceRepository

            obs = TelemetryObservation(
                batch_id=body.batchId,
                user_id=user["id"],
                device_id=body.deviceId,
                session_id=body.sessionId,
                sequence_number=body.sequenceNumber,
                start_timestamp=float(body.startTimestamp),
                end_timestamp=float(body.endTimestamp),
                device_timestamp=float(body.deviceTimestamp) if body.deviceTimestamp is not None else None,
                mobile_received_timestamp=float(body.mobileReceivedTimestamp) if body.mobileReceivedTimestamp is not None else None,
                server_received_timestamp=now,
                signal_quality=SignalQuality.from_str(body.signalQuality),
                heart_rate=float(body.heartRate) if body.heartRate is not None else None,
                hrv=float(body.hrv) if body.hrv is not None else None,
                spo2=float(body.spo2) if body.spo2 is not None else None,
                temperature=None,
                battery=float(body.battery) if body.battery is not None else None,
                motion_activity=act,
                motion_index=float(m_idx) if m_idx is not None else None,
                motion_ax_mg=ax_mg,
                motion_ay_mg=ay_mg,
                motion_az_mg=az_mg,
                accel_magnitude_mg=mag_mg,
                sample_count=dedup_res.deduplicated_sample_count,
                packet_count=dedup_res.deduplicated_packet_count,
                is_urgent=bool(body.isUrgent),
                ecg_samples=list(dedup_res.deduplicated_samples),
                ecg_sample_rate=float(body.ecgSampleRate or 250.0),
                ecg_unit=body.ecgUnit or "normalized",
                is_lead_off=bool(body.isLeadOff),
                is_saturated=bool(body.isSaturated),
                sensor_availability=dict(body.sensorAvailability or {}),
                schema_version=body.schemaVersion or "1.0.0",
                device_uptime_s=body.deviceUptimeSeconds,
                device_reboot_detected=reboot_detected,
                ecg_sequence_gaps=dedup_res.recomputed_sequence_gaps if dedup_res.duplicate_packet_count > 0 else body.ecgSequenceGaps,
            )
            win_span = max(5.0, float(body.endTimestamp) - float(body.startTimestamp))
            windows = TelemetryProcessor().process_observations(
                user_id=user["id"],
                observations=[obs],
                window_size_seconds=win_span,
            )
            profile_dict = profile_to_user_profile(json.loads(prof_row["data"])).to_dict() if prof_row else {}
            svc = DigitalTwinAssimilationService(persistence=StatePersistenceRepository(db_target=db))
            for res in svc.assimilate_windows(user_id=user["id"], windows=windows, profile=profile_dict):
                if res.assimilated or (res.baseline_update and res.baseline_update.updated_features):
                    incremental_assimilated = True
        except Exception:
            incremental_assimilated = False

    derived_batch_summary: Optional[Dict[str, Any]] = None
    if dedup_res.deduplicated_samples:
        try:
            from telemetry.ecg_qrs import analyze_ecg_observations
            from telemetry.ecg_persistence import persist_batch_ecg_derivation

            batch_obs = TelemetryObservation(
                batch_id=body.batchId,
                user_id=user["id"],
                device_id=body.deviceId,
                session_id=body.sessionId,
                sequence_number=body.sequenceNumber,
                start_timestamp=float(body.startTimestamp),
                end_timestamp=float(body.endTimestamp),
                device_timestamp=float(body.deviceTimestamp) if body.deviceTimestamp is not None else None,
                mobile_received_timestamp=float(body.mobileReceivedTimestamp) if body.mobileReceivedTimestamp is not None else None,
                server_received_timestamp=now,
                signal_quality=SignalQuality.from_str(body.signalQuality),
                temperature=None,
                motion_activity=act,
                motion_index=float(m_idx) if m_idx is not None else None,
                sample_count=dedup_res.deduplicated_sample_count,
                packet_count=dedup_res.deduplicated_packet_count,
                ecg_samples=list(dedup_res.deduplicated_samples),
                ecg_sample_rate=float(body.ecgSampleRate or 250.0),
                ecg_unit=body.ecgUnit or "normalized",
                is_lead_off=bool(body.isLeadOff),
                is_saturated=bool(body.isSaturated),
                sensor_availability=dict(body.sensorAvailability or {}),
                schema_version=body.schemaVersion or "1.0.0",
                device_uptime_s=body.deviceUptimeSeconds,
                device_reboot_detected=reboot_detected,
                ecg_sequence_gaps=dedup_res.recomputed_sequence_gaps if dedup_res.duplicate_packet_count > 0 else body.ecgSequenceGaps,
            )
            e_res = analyze_ecg_observations([batch_obs])
            with db() as conn_e:
                persist_batch_ecg_derivation(conn_e, batch_obs, e_res)
            derived_batch_summary = {
                "sqi": e_res.sqi_assessment.sqi.value,
                "sqiScore": e_res.sqi_assessment.score,
                "heartRateBpm": e_res.heart_rate.bpm,
                "rPeakCount": len(e_res.r_peaks),
                "rejectionReason": e_res.heart_rate.rejection_reason or e_res.sqi_assessment.primary_rejection_reason,
                "algorithmVersion": e_res.algorithm_version,
            }
        except Exception:
            derived_batch_summary = None

    return {
        "status": "ACK",
        "batchId": body.batchId,
        "sequenceNumber": body.sequenceNumber,
        "duplicate": False,
        "duplicatePacketsDetected": dedup_res.duplicate_packet_count,
        "integrityStatus": dedup_res.integrity_status,
        "deduplicatedSampleCount": dedup_res.deduplicated_sample_count,
        "serverReceivedTimestamp": now,
        "deviceRebootDetected": reboot_detected,
        "incrementalAssimilated": incremental_assimilated,
        "derivedEcg": derived_batch_summary,
    }


def _serialize_batch_row(r: sqlite3.Row) -> Dict[str, Any]:
    from telemetry.dedup_remediation import apply_deduplicated_projection_to_batch_dict

    d = dict(r)
    for json_col, default_val in (
        ("ecg_samples", []),
        ("ecg_sequence_numbers", []),
        ("sensor_availability_json", {}),
        ("remediation_metadata_json", None),
    ):
        raw = d.get(json_col)
        if raw:
            try:
                parsed = json.loads(raw)
            except Exception:
                parsed = default_val
        else:
            parsed = default_val
        if json_col == "sensor_availability_json":
            d.pop("sensor_availability_json", None)
            d["sensor_availability"] = parsed
        elif json_col == "remediation_metadata_json":
            d.pop("remediation_metadata_json", None)
            if parsed is not None:
                d["remediation_metadata"] = parsed
        else:
            d[json_col] = parsed
    d["is_lead_off"] = bool(d.get("is_lead_off"))
    d["is_saturated"] = bool(d.get("is_saturated"))
    d["device_reboot_detected"] = bool(d.get("device_reboot_detected"))
    return apply_deduplicated_projection_to_batch_dict(d)


@app.get("/api/telemetry/recent")
def get_recent_telemetry(limit: int = 30, authorization: Optional[str] = Header(None)):
    user = current_user(authorization)
    limit = min(max(limit, 1), 100)
    with db() as conn:
        rows = conn.execute(
            """
            SELECT batch_id, device_id, session_id, sequence_number,
                   start_timestamp, end_timestamp, device_timestamp,
                   mobile_received_timestamp, server_received_timestamp,
                   signal_quality, heart_rate, hrv, spo2, temperature, battery,
                   motion_activity, motion_index, sample_count, packet_count,
                   is_urgent, ecg_samples, created_at,
                   schema_version, ecg_unit, ecg_sample_rate, is_lead_off,
                   is_saturated, sensor_availability_json,
                   motion_ax_mg, motion_ay_mg, motion_az_mg, accel_magnitude_mg,
                   device_uptime_s, device_reboot_detected, ecg_sequence_numbers, ecg_sequence_gaps,
                   integrity_status, duplicate_packet_count, original_sample_count,
                   deduplicated_sample_count, remediation_metadata_json
            FROM telemetry_batches
            WHERE user_id = ?
            ORDER BY start_timestamp DESC, id DESC
            LIMIT ?
            """,
            (user["id"], limit),
        ).fetchall()

    batches = [_serialize_batch_row(r) for r in rows]
    return {"ok": True, "count": len(batches), "batches": batches}


@app.get("/api/telemetry/summary")
def get_telemetry_summary(authorization: Optional[str] = Header(None)):
    """Return authenticated user's wearable devices, recording sessions, and ingestion stats."""
    user = current_user(authorization)
    from telemetry.repository import TelemetryRepository

    repo = TelemetryRepository(db_target=db)
    return {
        "ok": True,
        "devices": repo.get_devices(user["id"]),
        "sessions": repo.get_sessions(user["id"], limit=20),
        "stats": repo.get_ingestion_stats(user["id"]),
        "retention_default_days": DEFAULT_RETENTION_DAYS,
    }


@app.get("/api/telemetry/sessions")
def list_my_sessions(
    limit: int = 20,
    offset: int = 0,
    start: Optional[float] = None,
    end: Optional[float] = None,
    authorization: Optional[str] = Header(None),
):
    """Return paginated recording sessions belonging strictly to the authenticated patient."""
    user = current_user(authorization)
    safe_limit = min(max(limit, 1), 50)
    safe_offset = max(offset, 0)

    where_clauses = ["user_id = ?"]
    params: List[Any] = [user["id"]]
    if start is not None:
        where_clauses.append("ended_at >= ?")
        params.append(float(start))
    if end is not None:
        where_clauses.append("started_at <= ?")
        params.append(float(end))
    where_sql = " AND ".join(where_clauses)

    with db() as conn:
        total = int(
            conn.execute(
                f"SELECT COUNT(*) FROM recording_sessions WHERE {where_sql}",
                params,
            ).fetchone()[0]
        )
        rows = conn.execute(
            f"""
            SELECT session_id, device_id, started_at, ended_at,
                   firmware_version, negotiated_mtu, total_batches,
                   total_samples, sequence_gaps, device_reboot_count,
                   status, created_at, integrity_status, duplicate_packet_count,
                   original_sample_count, deduplicated_sample_count,
                   remediation_metadata_json
            FROM recording_sessions
            WHERE {where_sql}
            ORDER BY ended_at DESC, id DESC
            LIMIT ? OFFSET ?
            """,
            [*params, safe_limit, safe_offset],
        ).fetchall()

        session_ids = [r["session_id"] for r in rows]
        quality_by_session: Dict[str, Dict[str, Any]] = {}
        if session_ids:
            placeholders = ",".join("?" for _ in session_ids)
            q_rows = conn.execute(
                f"""
                SELECT session_id,
                       SUM(CASE WHEN COALESCE(is_lead_off, 0) = 1 THEN 1 ELSE 0 END) AS lead_off_batches,
                       SUM(CASE WHEN COALESCE(is_saturated, 0) = 1 THEN 1 ELSE 0 END) AS saturated_batches,
                       SUM(CASE WHEN signal_quality = 'POOR' THEN 1 ELSE 0 END) AS poor_batches,
                       SUM(CASE WHEN end_timestamp > start_timestamp THEN (end_timestamp - start_timestamp) ELSE 0.0 END) AS active_duration_s,
                       SUM(COALESCE(packet_count, 0)) AS total_packets,
                       MAX(CASE WHEN COALESCE(sample_count, 0) > 0 THEN 1 ELSE 0 END) AS has_ecg,
                       MAX(CASE WHEN motion_ax_mg IS NOT NULL OR accel_magnitude_mg IS NOT NULL OR motion_index IS NOT NULL THEN 1 ELSE 0 END) AS has_motion
                FROM telemetry_batches
                WHERE user_id = ? AND session_id IN ({placeholders})
                GROUP BY session_id
                """,
                [user["id"], *session_ids],
            ).fetchall()
            for qr in q_rows:
                sensors: List[str] = []
                if qr["has_ecg"]:
                    sensors.append("AD8232 ECG (250 Hz)")
                if qr["has_motion"]:
                    sensors.append("MPU6050 IMU (50 Hz)")
                quality_by_session[qr["session_id"]] = {
                    "lead_off_batches": int(qr["lead_off_batches"] or 0),
                    "saturated_batches": int(qr["saturated_batches"] or 0),
                    "poor_batches": int(qr["poor_batches"] or 0),
                    "active_duration_s": round(float(qr["active_duration_s"] or 0.0), 3),
                    "total_packets": int(qr["total_packets"] or 0),
                    "available_sensors": sensors,
                }

    from telemetry.dedup_remediation import enrich_session_row_provenance

    sessions_out = []
    with db() as conn_enr:
        for r in rows:
            d = dict(r)
            if d.get("started_at") is not None and d.get("ended_at") is not None:
                d["duration_s"] = max(0.0, float(d["ended_at"]) - float(d["started_at"]))
            else:
                d["duration_s"] = None
            q_info = quality_by_session.get(d["session_id"], {})
            d["lead_off_batches"] = q_info.get("lead_off_batches", 0)
            d["saturated_batches"] = q_info.get("saturated_batches", 0)
            d["poor_batches"] = q_info.get("poor_batches", 0)
            d["active_duration_s"] = q_info.get("active_duration_s")
            d["total_packets"] = q_info.get("total_packets", 0)
            d["available_sensors"] = q_info.get("available_sensors", [])
            enrich_session_row_provenance(conn_enr, user["id"], d)
            eff_samples = int(d.get("total_samples") or 0)
            act_dur = float(d.get("active_duration_s") or 0.0)
            wall_dur = float(d.get("duration_s") or 0.0)
            denom = act_dur if act_dur > 0 else wall_dur
            d["effective_sample_rate_hz"] = (
                round(eff_samples / denom, 2) if (denom > 0 and eff_samples > 0) else None
            )
            sessions_out.append(d)

    return {
        "ok": True,
        "count": len(sessions_out),
        "total": total,
        "limit": safe_limit,
        "offset": safe_offset,
        "has_more": (safe_offset + len(sessions_out)) < total,
        "sessions": sessions_out,
    }


@app.get("/api/telemetry/session/{session_id}")
def get_session_telemetry(
    session_id: str,
    limit: int = 100,
    offset: int = 0,
    start: Optional[float] = None,
    end: Optional[float] = None,
    authorization: Optional[str] = Header(None),
):
    user = current_user(authorization)
    safe_limit = min(max(limit, 1), 500)
    safe_offset = max(offset, 0)

    with db() as conn:
        sess_row = conn.execute(
            """
            SELECT session_id, device_id, started_at, ended_at, firmware_version,
                   negotiated_mtu, total_batches, total_samples, sequence_gaps,
                   device_reboot_count, status, created_at, integrity_status,
                   duplicate_packet_count, original_sample_count, deduplicated_sample_count,
                   remediation_metadata_json
            FROM recording_sessions
            WHERE user_id = ? AND session_id = ?
            """,
            (user["id"], session_id),
        ).fetchone()

        where_clauses = ["user_id = ?", "session_id = ?"]
        params: List[Any] = [user["id"], session_id]
        if start is not None:
            where_clauses.append("end_timestamp >= ?")
            params.append(float(start))
        if end is not None:
            where_clauses.append("start_timestamp <= ?")
            params.append(float(end))
        where_sql = " AND ".join(where_clauses)

        total = int(
            conn.execute(
                f"SELECT COUNT(*) FROM telemetry_batches WHERE {where_sql}",
                params,
            ).fetchone()[0]
        )
        if not sess_row and total == 0:
            raise HTTPException(404, "Recording session not found for this patient")

        rows = conn.execute(
            f"""
            SELECT batch_id, device_id, session_id, sequence_number,
                   start_timestamp, end_timestamp, device_timestamp,
                   mobile_received_timestamp, server_received_timestamp,
                   signal_quality, heart_rate, hrv, spo2, temperature, battery,
                   motion_activity, motion_index, sample_count, packet_count,
                   is_urgent, ecg_samples, created_at,
                   schema_version, ecg_unit, ecg_sample_rate, is_lead_off,
                   is_saturated, sensor_availability_json,
                   motion_ax_mg, motion_ay_mg, motion_az_mg, accel_magnitude_mg,
                   device_uptime_s, device_reboot_detected, ecg_sequence_numbers, ecg_sequence_gaps,
                   integrity_status, duplicate_packet_count, original_sample_count,
                   deduplicated_sample_count, remediation_metadata_json
            FROM telemetry_batches
            WHERE {where_sql}
            ORDER BY start_timestamp ASC, sequence_number ASC, id ASC
            LIMIT ? OFFSET ?
            """,
            [*params, safe_limit, safe_offset],
        ).fetchall()

    batches = [_serialize_batch_row(r) for r in rows]
    sess_dict = dict(sess_row) if sess_row else None
    if sess_dict is not None:
        from telemetry.dedup_remediation import enrich_session_row_provenance
        with db() as conn_enr:
            enrich_session_row_provenance(conn_enr, user["id"], sess_dict)
    return {
        "ok": True,
        "session_id": session_id,
        "session": sess_dict,
        "count": len(batches),
        "total": total,
        "limit": safe_limit,
        "offset": safe_offset,
        "has_more": (safe_offset + len(batches)) < total,
        "batches": batches,
    }


@app.get("/api/telemetry/session/{session_id}/ecg-analysis")
def get_patient_session_ecg_analysis(
    session_id: str,
    notch_hz: Optional[float] = 50.0,
    persist: bool = True,
    max_points: int = 12000,
    start: Optional[float] = None,
    end: Optional[float] = None,
    authorization: Optional[str] = Header(None),
):
    """Run and return authoritative Phase E filtering, SQI, R-peaks, HR, and HRV for a session."""
    from telemetry.ecg_persistence import analyze_and_persist_session

    user = current_user(authorization)
    safe_notch = None if notch_hz is None or notch_hz == 0 else (60.0 if abs(notch_hz - 60.0) < 1.0 else 50.0)
    safe_max = min(max(int(max_points), 500), 30000)

    with db() as conn:
        result = analyze_and_persist_session(
            conn,
            user["id"],
            session_id,
            notch_hz=safe_notch,
            persist=bool(persist),
            max_waveform_points=safe_max,
            start=start,
            end=end,
        )
    if result is None:
        raise HTTPException(404, "Recording session not found for this patient")
    return result


@app.get("/api/telemetry/derived")
def get_patient_derived_ecg(
    session_id: Optional[str] = None,
    measurement_type: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
    authorization: Optional[str] = Header(None),
):
    """Paginated patient-scoped derived ECG SQI, HR, and HRV measurements."""
    from telemetry.ecg_persistence import list_derived_measurements

    user = current_user(authorization)
    with db() as conn:
        data = list_derived_measurements(
            conn,
            user["id"],
            session_id=session_id,
            measurement_type=measurement_type,
            limit=limit,
            offset=offset,
        )
    return {"ok": True, "user_id": user["id"], **data}


@app.post("/api/telemetry/ppg/batch")
def ingest_ppg_batch(
    body: PpgBatchIn,
    authorization: Optional[str] = Header(None),
):
    """Ingest patient-scoped optical PPG Red+IR batch and derive gated Pulse Rate & experimental SpO2."""
    from telemetry.ppg_persistence import ingest_ppg_batch_and_derive

    user = current_user(authorization)
    with db() as conn:
        res = ingest_ppg_batch_and_derive(
            conn,
            user_id=user["id"],
            device_id=body.deviceId,
            session_id=body.sessionId,
            batch_id=body.batchId,
            sequence_number=body.sequenceNumber,
            start_timestamp=body.startTimestamp,
            end_timestamp=body.endTimestamp,
            sample_rate_hz=body.sampleRateHz,
            ppg_unit=body.ppgUnit,
            sensor_model=body.sensorModel,
            red_samples=body.redSamples,
            ir_samples=body.irSamples,
            finger_detected=body.fingerDetected,
            is_saturated=body.isSaturated,
            fifo_overflow=body.fifoOverflow,
            motion_index=body.motionIndex,
            ppg_flags=body.ppgFlags,
            is_synthetic_or_bench=body.isSyntheticOrBench,
        )
    return {"status": "ACK", "batchId": body.batchId, **res}


@app.get("/api/telemetry/ppg/session/{session_id}/analysis")
def get_patient_ppg_session_analysis(
    session_id: str,
    persist: bool = True,
    max_points: int = 4000,
    authorization: Optional[str] = Header(None),
):
    """Run/retrieve Phase F Red+IR PPG analysis, experimental SpO2 R-ratio, and ECG correlation."""
    from telemetry.ppg_persistence import analyze_and_persist_ppg_session

    user = current_user(authorization)
    safe_max = min(max(int(max_points), 200), 12000)
    with db() as conn:
        return analyze_and_persist_ppg_session(
            conn,
            user["id"],
            session_id,
            persist=bool(persist),
            max_points=safe_max,
        )


@app.get("/api/telemetry/ppg/derived")
def get_patient_derived_ppg(
    session_id: Optional[str] = None,
    measurement_type: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
    authorization: Optional[str] = Header(None),
):
    """Paginated patient-scoped derived PPG SQI, pulse rate, and experimental SpO2 records."""
    from telemetry.ppg_persistence import list_derived_ppg_measurements

    user = current_user(authorization)
    with db() as conn:
        data = list_derived_ppg_measurements(
            conn,
            user["id"],
            session_id=session_id,
            measurement_type=measurement_type,
            limit=limit,
            offset=offset,
        )
    return {"ok": True, "user_id": user["id"], **data}


@app.get("/api/telemetry/ecg-ppg-correlation/{session_id}")
def get_patient_ecg_ppg_correlation(
    session_id: str,
    authorization: Optional[str] = Header(None),
):
    """Compare overlapping ECG heart rate and PPG pulse rate for an authenticated patient session."""
    from telemetry.ppg_persistence import analyze_and_persist_ppg_session

    user = current_user(authorization)
    with db() as conn:
        ppg_res = analyze_and_persist_ppg_session(conn, user["id"], session_id, persist=False, max_points=200)
    return {"ok": True, "user_id": user["id"], "session_id": session_id, **ppg_res["correlation"]}


@app.post("/api/telemetry/retention")
def apply_telemetry_retention(
    body: RetentionPolicyIn,
    authorization: Optional[str] = Header(None),
):
    user = current_user(authorization)
    from telemetry.repository import TelemetryRepository

    repo = TelemetryRepository(db_target=db)
    deleted = repo.apply_retention(
        user["id"],
        max_age_days=body.maxAgeDays,
        max_batches=body.maxBatches,
    )
    return {"ok": True, "deleted_batches": deleted}


@app.delete("/api/telemetry/session/{session_id}")
def delete_telemetry_session(
    session_id: str,
    authorization: Optional[str] = Header(None),
):
    user = current_user(authorization)
    from telemetry.repository import TelemetryRepository

    repo = TelemetryRepository(db_target=db)
    deleted = repo.delete_session(user["id"], session_id)
    return {"ok": True, "session_id": session_id, "deleted_batches": deleted}


@app.delete("/api/telemetry/all")
def delete_all_telemetry(authorization: Optional[str] = Header(None)):
    user = current_user(authorization)
    from telemetry.repository import TelemetryRepository

    repo = TelemetryRepository(db_target=db)
    deleted = repo.delete_all_user_telemetry(user["id"])
    return {"ok": True, "deleted_batches": deleted}


@app.get("/api/telemetry/processed")
def get_processed_telemetry(
    start: Optional[float] = None,
    end: Optional[float] = None,
    window: float = 300.0,
    authorization: Optional[str] = Header(None),
):
    """
    Processes the authenticated patient's stored telemetry into quality-filtered,
    windowed descriptive observations without persisting derived features.
    """
    user = current_user(authorization)
    from telemetry.processor import TelemetryProcessor
    from telemetry.repository import TelemetryRepository

    now = time.time()
    start_ts = float(start) if start is not None else (now - 3600.0)
    end_ts = float(end) if end is not None else (now + 60.0)
    win_size = min(max(float(window), 10.0), 86400.0)

    repo = TelemetryRepository(db_target=db)
    processor = TelemetryProcessor(repository=repo)
    processed = processor.process_range(
        user_id=user["id"],
        start_timestamp=start_ts,
        end_timestamp=end_ts,
        window_size_seconds=win_size,
    )

    return {
        "ok": True,
        "count": len(processed),
        "windows": [p.to_dict() for p in processed],
    }


# --------------------------------------------------------------------------- #
# Continuous Twin Assimilation Routes (Phase 6B.2 + Phase D + Phase D2.5)
# --------------------------------------------------------------------------- #
def _build_factor_provenance(
    has_profile: bool,
    has_motion: bool,
    has_hr: bool,
    has_hrv: bool,
    has_spo2: bool,
) -> Dict[str, Any]:
    """Summarize provenance across all 72 registry factors honestly."""
    live_ids = []
    profile_ids = []
    unavailable_ids = []

    for fid in ACTIVE_FACTOR_IDS:
        spec = FACTORS[fid]
        if fid in ("F21", "F22", "F23", "F24", "F25") and has_hrv:
            live_ids.append(fid)
        elif fid in ("F26", "F27", "F28", "F29") and has_spo2:
            live_ids.append(fid)
        elif spec.category in ("Demographic", "History", "Diet", "Smoking") and has_profile:
            profile_ids.append(fid)
        else:
            unavailable_ids.append(fid)

    return {
        "total_factors": len(FACTOR_IDS),
        "active_factors": len(ACTIVE_FACTOR_IDS),
        "retired_factors": len(RETIRED_FACTOR_IDS),
        "retired_ids": list(RETIRED_FACTOR_IDS),
        "live_wearable_count": len(live_ids),
        "live_wearable_ids": live_ids,
        "profile_count": len(profile_ids),
        "unavailable_count": len(unavailable_ids),
        "unavailable_note": "Unavailable factors remain null and are never treated as healthy observations.",
    }


def _build_physiological_and_biomarker_views(
    profile_data: Optional[Dict[str, Any]],
    channels: Dict[str, Dict[str, Any]],
    ingestion_stats: Dict[str, Any],
    twin_state_data: Optional[Dict[str, Any]],
    capable_of_biomarkers: bool,
) -> Tuple[Dict[str, Any], Dict[str, Any]]:
    """Build explicit physiological and gated biomarker twin representations."""
    bmi_val = None
    whr_val = None
    reported_conditions = []
    if profile_data:
        h = profile_data.get("height_cm")
        w = profile_data.get("weight_kg")
        if h and w and float(h) > 0:
            bmi_val = round(float(w) / ((float(h) / 100.0) ** 2), 1)
        if profile_data.get("waist_cm") and profile_data.get("hip_cm") and float(profile_data["hip_cm"]) > 0:
            whr_val = round(float(profile_data["waist_cm"]) / float(profile_data["hip_cm"]), 3)
        for flag, label in (
            ("diabetic", "Diabetes / Pre-diabetes"),
            ("high_chol", "High Cholesterol History"),
            ("hypertension", "Hypertension History"),
            ("clot", "Prior Clot History"),
            ("thyroid", "Thyroid Disorder"),
            ("family_history", "Family CVD History"),
        ):
            if profile_data.get(flag):
                reported_conditions.append(label)

    physiological_twin = {
        "has_profile": bool(profile_data),
        "profile_summary": {
            "age": profile_data.get("age") if profile_data else None,
            "sex": profile_data.get("sex") if profile_data else None,
            "bmi": bmi_val,
            "waist_cm": profile_data.get("waist_cm") if profile_data else None,
            "waist_hip_ratio": whr_val,
            "smoke_status": profile_data.get("smoke_status") if profile_data else None,
            "reported_conditions": reported_conditions,
        },
        "wearable_vitals": {
            "resting_heart_rate": channels["resting_heart_rate"]["mean"],
            "hrv_rmssd": channels["hrv_rmssd"]["mean"],
            "spo2": channels["spo2"]["mean"],
            "blood_pressure_systolic": None,
            "blood_pressure_diastolic": None,
            "skin_temperature": None,
            "skin_temperature_status": "PERMANENTLY_RETIRED",
        },
        "technical_telemetry": {
            "motion_index_mean": channels["motion_index"]["mean"],
            "accel_magnitude_mg_mean": channels["accel_magnitude_mg"]["mean"],
            "ecg_amplitude_range_mean": channels["ecg_amplitude_range"]["mean"],
            "ecg_samples_total": int(ingestion_stats.get("total_samples") or 0),
            "lead_off_batches": int(ingestion_stats.get("lead_off_batches") or 0),
            "saturated_batches": int(ingestion_stats.get("saturated_batches") or 0),
        },
        "status": (
            "PARTIAL_TECHNICAL_AND_PROFILE"
            if (profile_data and int(ingestion_stats.get("total_batches") or 0) > 0)
            else ("PROFILE_ONLY" if profile_data else ("TECHNICAL_ONLY" if int(ingestion_stats.get("total_batches") or 0) > 0 else "INSUFFICIENT_DATA"))
        ),
    }

    biomarker_twin = {
        "inference_permitted": False,
        "clinical_validated": False,
        "experimental_output_present": bool(capable_of_biomarkers and twin_state_data),
        "status": "EXPERIMENTAL_UNVALIDATED" if (capable_of_biomarkers and twin_state_data) else "UNAVAILABLE_GATED",
        "values": (
            dict(twin_state_data.get("biomarkers") or {})
            if (capable_of_biomarkers and twin_state_data)
            else {"TC": None, "HDL": None, "LDL": None, "TG": None, "CRP": None, "DD": None}
        ),
        "cvd_score": twin_state_data.get("cvd_score") if (capable_of_biomarkers and twin_state_data) else None,
        "ctr": twin_state_data.get("ctr") if (capable_of_biomarkers and twin_state_data) else None,
        "reason": (
            "Experimental research output computed only from supplied HR/HRV test channels; not clinically validated laboratory biomarkers."
            if (capable_of_biomarkers and twin_state_data)
            else "Gated: raw AD8232 ADC + MPU6050 cannot measure blood cholesterol/CRP/D-Dimer, and required optical/BP/Phase-E sensors plus clinical validation are absent."
        ),
    }
    return physiological_twin, biomarker_twin


def _build_twin_overview_for_user(user: sqlite3.Row) -> Dict[str, Any]:
    """Build authoritative Phase D2.5 baseline, sufficiency, readiness, and 72-factor provenance overview."""
    from telemetry.baseline_adapter import TelemetryBaselineAdapter
    from telemetry.repository import TelemetryRepository
    from telemetry.state_persistence import StatePersistenceRepository
    from telemetry.twin_catalog import (
        BIOMARKER_MODEL_VERSION,
        TWIN_ALGORITHM_VERSION,
        build_patient_factor_provenance_list,
        evaluate_output_readiness,
        get_model_validation_audit,
        get_weight_redistribution_audit,
    )

    repo = StatePersistenceRepository(db_target=db)
    telemetry_repo = TelemetryRepository(db_target=db)
    baseline_adapter = repo.load_baseline_adapter(user["id"])
    twin_persisted = repo.load_twin_state(user["id"])
    ingestion_stats = telemetry_repo.get_ingestion_stats(user["id"])
    history_page = repo.get_twin_history(user["id"], limit=5, offset=0)

    # Format baseline channel summary distinguishing technical vs physiological channels
    channels: Dict[str, Dict[str, Any]] = {}
    technical_channels: Dict[str, Dict[str, Any]] = {}
    physiological_channels: Dict[str, Dict[str, Any]] = {}
    for feat in (
        "resting_heart_rate",
        "hrv_rmssd",
        "spo2",
        "motion_index",
        "accel_magnitude_mg",
        "ecg_amplitude_range",
    ):
        st = baseline_adapter.tracker.stats.get(feat)
        status = baseline_adapter.get_feature_status(feat)
        n_obs = st.n if st else 0
        group = TelemetryBaselineAdapter.channel_group(feat)
        entry = {
            "mean": round(st.mean, 3) if st and n_obs > 0 else None,
            "std": round(st.std, 3) if st and n_obs >= 2 else None,
            "n": n_obs,
            "status": status.value,
            "progress": round(min(1.0, n_obs / float(baseline_adapter.warmup_samples)), 3),
            "baseline_group": group,
            "total_duration_s": baseline_adapter.get_feature_duration_s(feat),
        }
        channels[feat] = entry
        if group == "technical_hardware":
            technical_channels[feat] = entry
        elif group == "physiological":
            physiological_channels[feat] = entry

    overall_status = baseline_adapter.get_overall_status()

    with db() as conn:
        prof = conn.execute("SELECT data, updated_at FROM profiles WHERE user_id = ?", (user["id"],)).fetchone()
        from telemetry.ecg_persistence import get_latest_derived_ecg_summary
        from telemetry.lab_biomarkers import get_latest_lab_panel
        from telemetry.ppg_persistence import get_latest_derived_ppg_summary
        from telemetry.twin_intelligence import build_twin_intelligence_report
        phase_e_summary = get_latest_derived_ecg_summary(conn, user["id"])
        phase_f_summary = get_latest_derived_ppg_summary(conn, user["id"])
        lab_summary = get_latest_lab_panel(conn, user["id"])

    profile_data: Optional[Dict[str, Any]] = None
    profile_updated_at: Optional[float] = None
    if prof:
        try:
            profile_data = json.loads(prof["data"])
            profile_updated_at = float(prof["updated_at"]) if prof["updated_at"] is not None else None
        except Exception:
            profile_data = None

    twin_state_data = None
    if twin_persisted and "snapshot" in twin_persisted:
        twin_state_data = twin_persisted["snapshot"].get("state")

    latest_ts = ingestion_stats.get("latest_telemetry_ts")
    sufficiency = evaluate_output_readiness(
        has_profile=bool(profile_data),
        ingestion_stats=ingestion_stats,
        channels=channels,
        twin_state_data=twin_state_data,
        latest_telemetry_ts=latest_ts,
        lab_panel_summary=lab_summary,
        phase_e_summary=phase_e_summary,
        phase_f_summary=phase_f_summary,
    )
    full_prov = build_patient_factor_provenance_list(
        user_id=user["id"],
        profile_data=profile_data,
        profile_updated_at=profile_updated_at,
        channels=channels,
        latest_telemetry_ts=latest_ts,
        lab_panel=lab_summary.get("panel"),
    )
    prov_summary = {k: v for k, v in full_prov.items() if k != "factors"}
    physiological_twin, biomarker_twin = _build_physiological_and_biomarker_views(
        profile_data=profile_data,
        channels=channels,
        ingestion_stats=ingestion_stats,
        twin_state_data=twin_state_data,
        capable_of_biomarkers=bool(sufficiency["capable_of_biomarker_inference"]),
    )
    with db() as conn:
        phase_h_intelligence = build_twin_intelligence_report(
            conn,
            user["id"],
            profile_data=profile_data,
            profile_updated_at=profile_updated_at,
            ingestion_stats=ingestion_stats,
            channels=channels,
            phase_e_summary=phase_e_summary,
            phase_f_summary=phase_f_summary,
            twin_state_data=twin_state_data,
            persist_anomalies=True,
        )

    return {
        "ok": True,
        "user_id": user["id"],
        "has_profile": bool(profile_data),
        "algorithm_version": TWIN_ALGORITHM_VERSION,
        "baseline_version": baseline_adapter.baseline_version,
        "model_version": BIOMARKER_MODEL_VERSION,
        "baseline": {
            "overall_status": overall_status.value,
            "baseline_version": baseline_adapter.baseline_version,
            "warmup_samples": baseline_adapter.warmup_samples,
            "min_channel_duration_s": baseline_adapter.min_channel_duration_s,
            "channels": channels,
            "technical_channels": technical_channels,
            "physiological_channels": physiological_channels,
        },
        "twin_state": twin_state_data,
        "physiological_twin": physiological_twin,
        "biomarker_twin": biomarker_twin,
        "sufficiency": sufficiency,
        "factor_provenance": prov_summary,
        "weight_audit": get_weight_redistribution_audit(),
        "model_audit": get_model_validation_audit(),
        "history_summary": {
            "total_versions": history_page["total"],
            "latest_entries": history_page["history"],
        },
        "ingestion_stats": ingestion_stats,
        "phase_e_ecg": phase_e_summary,
        "phase_f_ppg": phase_f_summary,
        "phase_h_intelligence": {
            "schema_version": phase_h_intelligence["schema_version"],
            "hardware_safety_gates": phase_h_intelligence["hardware_safety_gates"],
            "lab_biomarker_panel": phase_h_intelligence["lab_biomarker_panel"],
            "lipid_calculator_analysis": phase_h_intelligence["lipid_calculator_analysis"],
            "medications": phase_h_intelligence["medications"],
            "explainability": phase_h_intelligence["explainability"],
            "model_readiness": phase_h_intelligence["model_readiness"],
            "anomalies": phase_h_intelligence["anomalies"],
            "guidance": phase_h_intelligence["guidance"],
        },
        "last_window_end": twin_persisted.get("last_window_end") if twin_persisted else None,
        "updated_at": twin_persisted.get("updated_at") if twin_persisted else None,
        "disclaimer": "CardioCore provides physiological trend monitoring and research-prototype models. It is NOT a clinically validated diagnostic device.",
    }


@app.get("/api/twin/current")
def get_current_twin_state(authorization: Optional[str] = Header(None)):
    """Retrieve the authenticated patient's continuous personal baseline and Digital Twin state."""
    user = current_user(authorization)
    return _build_twin_overview_for_user(user)


@app.get("/api/twin/factors")
def get_patient_twin_factors(
    limit: int = 72,
    offset: int = 0,
    category: Optional[str] = None,
    factor_class: Optional[str] = None,
    scope: Optional[str] = None,
    authorization: Optional[str] = Header(None),
):
    """Retrieve paginated 72-factor registry & live provenance for the authenticated patient."""
    from telemetry.twin_catalog import get_paginated_factor_provenance

    user = current_user(authorization)
    with db() as conn:
        prof = conn.execute("SELECT data, updated_at FROM profiles WHERE user_id = ?", (user["id"],)).fetchone()
    profile_data = json.loads(prof["data"]) if prof else None
    profile_updated_at = float(prof["updated_at"]) if prof and prof["updated_at"] is not None else None

    result = get_paginated_factor_provenance(
        db_target=db,
        user_id=user["id"],
        profile_data=profile_data,
        profile_updated_at=profile_updated_at,
        limit=limit,
        offset=offset,
        category=category,
        factor_class=factor_class,
        scope=scope,
    )
    return {"ok": True, "user_id": user["id"], **result}


@app.get("/api/twin/history")
def get_patient_twin_history(
    limit: int = 20,
    offset: int = 0,
    authorization: Optional[str] = Header(None),
):
    """Retrieve bounded paginated versioned Digital Twin assimilation history."""
    from telemetry.state_persistence import StatePersistenceRepository

    user = current_user(authorization)
    repo = StatePersistenceRepository(db_target=db)
    page = repo.get_twin_history(user["id"], limit=limit, offset=offset)
    return {"ok": True, "user_id": user["id"], **page}


@app.get("/api/twin/model-audit")
def get_twin_model_audit(authorization: Optional[str] = Header(None)):
    """Return authoritative ML dataset, calibration, and weight validation limitations."""
    from telemetry.twin_catalog import get_model_validation_audit, get_weight_redistribution_audit

    _ = current_user(authorization)
    return {
        "ok": True,
        "model_audit": get_model_validation_audit(),
        "weight_audit": get_weight_redistribution_audit(),
    }


@app.post("/api/twin/baseline/reset")
def reset_personal_baseline(authorization: Optional[str] = Header(None)):
    """Reset the authenticated patient's wearable baseline and continuous twin snapshots."""
    user = current_user(authorization)
    from telemetry.state_persistence import StatePersistenceRepository

    repo = StatePersistenceRepository(db_target=db)
    repo.reset_user_baseline(user["id"], reset_windows=True)
    return {"ok": True, "message": "Personal wearable baseline reset cleanly."}


@app.post("/api/twin/assimilate")
def assimilate_telemetry(
    body: Optional[Dict[str, Any]] = None,
    authorization: Optional[str] = Header(None),
):
    """Trigger continuous assimilation of recent unassimilated telemetry windows."""
    user = current_user(authorization)
    from telemetry.processor import TelemetryProcessor
    from telemetry.repository import TelemetryRepository
    from telemetry.state_persistence import StatePersistenceRepository
    from telemetry.assimilation import DigitalTwinAssimilationService

    with db() as conn:
        prof = conn.execute("SELECT data FROM profiles WHERE user_id = ?", (user["id"],)).fetchone()

    if prof:
        profile_data = json.loads(prof["data"])
        user_prof = profile_to_user_profile(profile_data)
        profile_dict = user_prof.to_dict()
    else:
        profile_dict = {}

    now = time.time()
    b = body or {}
    start_ts = float(b.get("start", now - 3600.0))
    end_ts = float(b.get("end", now + 60.0))
    win_size = min(max(float(b.get("window", 300.0)), 30.0), 86400.0)

    telemetry_repo = TelemetryRepository(db_target=db)
    processor = TelemetryProcessor(repository=telemetry_repo)
    windows = processor.process_range(
        user_id=user["id"],
        start_timestamp=start_ts,
        end_timestamp=end_ts,
        window_size_seconds=win_size,
    )

    state_repo = StatePersistenceRepository(db_target=db)
    service = DigitalTwinAssimilationService(persistence=state_repo)

    assimilated_results = [
        res.to_dict()
        for res in service.assimilate_windows(user_id=user["id"], windows=windows, profile=profile_dict)
    ]

    return {
        "ok": True,
        "processed_windows": len(windows),
        "assimilated_count": sum(1 for r in assimilated_results if r["assimilated"]),
        "results": assimilated_results,
    }


@app.get("/api/twin/intelligence")
def get_patient_twin_intelligence(authorization: Optional[str] = Header(None)):
    """Retrieve complete Phase H Digital Twin intelligence, explainability, model readiness, and unified patient data."""
    from telemetry.baseline_adapter import TelemetryBaselineAdapter
    from telemetry.ecg_persistence import get_latest_derived_ecg_summary
    from telemetry.ppg_persistence import get_latest_derived_ppg_summary
    from telemetry.repository import TelemetryRepository
    from telemetry.state_persistence import StatePersistenceRepository
    from telemetry.twin_intelligence import build_twin_intelligence_report

    user = current_user(authorization)
    repo = StatePersistenceRepository(db_target=db)
    telemetry_repo = TelemetryRepository(db_target=db)
    baseline_adapter = repo.load_baseline_adapter(user["id"])
    twin_persisted = repo.load_twin_state(user["id"])
    ingestion_stats = telemetry_repo.get_ingestion_stats(user["id"])

    channels: Dict[str, Dict[str, Any]] = {}
    for feat in ("resting_heart_rate", "hrv_rmssd", "spo2", "motion_index", "accel_magnitude_mg", "ecg_amplitude_range"):
        st = baseline_adapter.tracker.stats.get(feat)
        n_obs = st.n if st else 0
        channels[feat] = {
            "mean": round(st.mean, 3) if st and n_obs > 0 else None,
            "std": round(st.std, 3) if st and n_obs >= 2 else None,
            "n": n_obs,
            "status": baseline_adapter.get_feature_status(feat).value,
            "baseline_group": TelemetryBaselineAdapter.channel_group(feat),
        }

    with db() as conn:
        prof = conn.execute("SELECT data, updated_at FROM profiles WHERE user_id = ?", (user["id"],)).fetchone()
        profile_data = json.loads(prof["data"]) if prof else None
        profile_updated_at = float(prof["updated_at"]) if prof and prof["updated_at"] is not None else None
        phase_e_summary = get_latest_derived_ecg_summary(conn, user["id"])
        phase_f_summary = get_latest_derived_ppg_summary(conn, user["id"])
        twin_state_data = twin_persisted["snapshot"].get("state") if twin_persisted and "snapshot" in twin_persisted else None
        report = build_twin_intelligence_report(
            conn,
            user["id"],
            profile_data=profile_data,
            profile_updated_at=profile_updated_at,
            ingestion_stats=ingestion_stats,
            channels=channels,
            phase_e_summary=phase_e_summary,
            phase_f_summary=phase_f_summary,
            twin_state_data=twin_state_data,
            persist_anomalies=True,
        )
    return {"ok": True, "user_id": user["id"], **report}


@app.get("/api/twin/labs")
def get_patient_twin_labs(
    biomarker_key: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
    authorization: Optional[str] = Header(None),
):
    """Retrieve structured laboratory biomarker panel and longitudinal entry history."""
    from telemetry.lab_biomarkers import get_latest_lab_panel, list_lab_results

    user = current_user(authorization)
    with db() as conn:
        panel_summary = get_latest_lab_panel(conn, user["id"])
        history = list_lab_results(conn, user["id"], biomarker_key=biomarker_key, limit=limit, offset=offset)
    return {"ok": True, "user_id": user["id"], "latest_panel": panel_summary, "history": history}


@app.post("/api/twin/labs")
def create_patient_twin_lab(
    body: Dict[str, Any],
    authorization: Optional[str] = Header(None),
):
    """Record a validated laboratory biomarker or clinical cuff measurement for the authenticated patient."""
    from telemetry.lab_biomarkers import record_lab_result

    user = current_user(authorization)
    try:
        with db() as conn:
            item = record_lab_result(
                conn,
                user["id"],
                biomarker_key=body.get("biomarker_key", ""),
                value=body.get("value"),
                measured_at=body.get("measured_at"),
                unit=body.get("unit"),
                reference_low=body.get("reference_low"),
                reference_high=body.get("reference_high"),
                reference_text=body.get("reference_text"),
                source_name=str(body.get("source_name") or "patient_entry"),
                validation_status=str(body.get("validation_status") or "PATIENT_REPORTED_LAB"),
                notes=body.get("notes"),
            )
    except ValueError as exc:
        raise HTTPException(400, str(exc))
    return {"ok": True, "user_id": user["id"], "item": item}


@app.get("/api/twin/medications")
def get_patient_medications(active_only: bool = False, authorization: Optional[str] = Header(None)):
    """Retrieve patient-reported cardiovascular medications."""
    from telemetry.lab_biomarkers import list_medications

    user = current_user(authorization)
    with db() as conn:
        meds = list_medications(conn, user["id"], active_only=active_only)
    return {"ok": True, "user_id": user["id"], **meds}


@app.post("/api/twin/medications")
def create_patient_medication(body: Dict[str, Any], authorization: Optional[str] = Header(None)):
    """Record a patient-reported medication entry."""
    from telemetry.lab_biomarkers import record_medication

    user = current_user(authorization)
    try:
        with db() as conn:
            item = record_medication(
                conn,
                user["id"],
                medication_name=str(body.get("medication_name") or ""),
                medication_class=str(body.get("medication_class") or "other"),
                dose=body.get("dose"),
                frequency=body.get("frequency"),
                is_active=bool(body.get("is_active", True)),
                started_at=body.get("started_at"),
                source_name=str(body.get("source_name") or "patient_entry"),
                notes=body.get("notes"),
            )
    except ValueError as exc:
        raise HTTPException(400, str(exc))
    return {"ok": True, "user_id": user["id"], "item": item}


@app.get("/api/twin/anomalies")
def get_patient_twin_anomalies(
    domain: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
    authorization: Optional[str] = Header(None),
):
    """Retrieve explainable technical & gated physiological anomalies for the authenticated patient."""
    from telemetry.anomaly_detection import list_user_anomalies

    user = current_user(authorization)
    with db() as conn:
        res = list_user_anomalies(conn, user["id"], domain=domain, limit=limit, offset=offset)
    return {"ok": True, "user_id": user["id"], **res}


@app.get("/api/twin/unified-data")
def get_patient_unified_data(authorization: Optional[str] = Header(None)):
    """Retrieve source-separated patient dataset across demographics, labs, meds, ECG, PPG, and motion."""
    intel = get_patient_twin_intelligence(authorization)
    return {
        "ok": True,
        "user_id": intel["user_id"],
        "unified_patient_data": intel["unified_patient_data"],
    }


app.include_router(
    clinical_rbac.build_clinical_rbac_router(
        db_fn=db,
        current_user_fn=current_user,
        hash_password_fn=hash_password,
        email_regex=EMAIL_RE,
        token_ttl=TOKEN_TTL,
        serialize_batch_fn=_serialize_batch_row,
        build_twin_overview_fn=_build_twin_overview_for_user,
    )
)

# --------------------------------------------------------------------------- #
# Static frontend
# --------------------------------------------------------------------------- #
static_dir = Path(__file__).parent / "static"
app.mount("/static", StaticFiles(directory=str(static_dir)), name="static")


@app.get("/")
def index():
    return FileResponse(str(static_dir / "index.html"), headers={"Cache-Control": "no-cache, no-store, must-revalidate"})


@app.get("/styles.css")
def root_styles():
    return FileResponse(str(static_dir / "styles.css"), media_type="text/css", headers={"Cache-Control": "no-cache, no-store, must-revalidate"})


@app.get("/app.js")
def root_js():
    return FileResponse(str(static_dir / "app.js"), media_type="application/javascript", headers={"Cache-Control": "no-cache, no-store, must-revalidate"})


init_db()
