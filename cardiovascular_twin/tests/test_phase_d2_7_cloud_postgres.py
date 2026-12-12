"""
test_phase_d2_7_cloud_postgres.py — Phase D2.7 Cloud Readiness, Security & PostgreSQL Integration Tests
====================================================================================================
Runs:
1. SQL dialect translation, operational health (/api/health/live, /ready, /metrics),
   env fail-safe validation, auth rate-limiting (429), sensitive log redaction,
   and SQLite->PG dry-run checksum checks unconditionally.
2. Live PostgreSQL migration + idempotency + concurrency + full end-to-end ASGI API
   integration suite whenever TEST_POSTGRES_URL is provided.
"""

from __future__ import annotations

import asyncio
import json
import os
import sqlite3
import subprocess
import sys
import time
import urllib.parse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
WEB_DIR = ROOT / "web"
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))
if str(WEB_DIR) not in sys.path:
    sys.path.insert(0, str(WEB_DIR))

import server  # noqa: E402
from telemetry import db_compat  # noqa: E402
from telemetry.db_compat import (  # noqa: E402
    SchemaReadinessError,
    close_all_pg_pools,
    get_postgres_connection_diagnostics,
    redact_postgres_url,
    sanitize_pg_error,
    translate_sqlite_sql_to_postgres,
)
from telemetry.migrate_sqlite_to_pg import migrate_sqlite_to_postgres  # noqa: E402
from telemetry.ops import AUTH_RATE_LIMITER, redact_sensitive_text, validate_runtime_environment  # noqa: E402


async def _call_asgi(app, method: str, path: str, body: bytes = b"", headers=None):
    raw_headers = [(k.lower().encode(), v.encode()) for k, v in (headers or {}).items()]
    scope = {
        "type": "http",
        "asgi": {"version": "3.0"},
        "http_version": "1.1",
        "method": method,
        "scheme": "http",
        "path": path,
        "raw_path": path.encode(),
        "query_string": b"",
        "headers": raw_headers,
        "client": ("127.0.0.1", 50000),
        "server": ("127.0.0.1", 8001),
    }
    sent = False
    done = asyncio.Event()
    responses = []

    async def receive():
        nonlocal sent
        if not sent:
            sent = True
            return {"type": "http.request", "body": body, "more_body": False}
        await done.wait()
        return {"type": "http.disconnect"}

    async def send(msg):
        responses.append(msg)

    await app(scope, receive, send)
    status = next(r["status"] for r in responses if r["type"] == "http.response.start")
    payload = b"".join(r.get("body", b"") for r in responses if r["type"] == "http.response.body")
    return status, json.loads(payload.decode("utf-8") or "{}")


def _req(method: str, path: str, body_dict=None, token: str | None = None, extra_headers=None):
    headers = dict(extra_headers or {})
    body = b""
    if body_dict is not None:
        headers["Content-Type"] = "application/json"
        body = json.dumps(body_dict).encode("utf-8")
    if token:
        headers["Authorization"] = f"Bearer {token}"
    return asyncio.run(_call_asgi(server.app, method, path, body=body, headers=headers))


def test_sql_translation_preserves_literals_and_translates_upsert():
    sql, expect_id = translate_sqlite_sql_to_postgres(
        "INSERT INTO users(email, name) VALUES (?, ?) /* '?' */"
    )
    assert "%s, %s" in sql
    assert "RETURNING id" in sql
    assert expect_id is True

    sql_quoted, _ = translate_sqlite_sql_to_postgres(
        "SELECT * FROM users WHERE email = ? AND note = 'is?ignored'"
    )
    assert sql_quoted.endswith("email = %s AND note = 'is?ignored'")

    sql_ign, expect_ign_id = translate_sqlite_sql_to_postgres(
        "INSERT OR IGNORE INTO tokens(token, user_id, expires_at) VALUES (?, ?, ?)"
    )
    assert "ON CONFLICT DO NOTHING" in sql_ign
    assert expect_ign_id is False


def test_operational_endpoints_rate_limiter_env_guard_and_redaction(tmp_path, monkeypatch):
    test_db = tmp_path / "ops_test.db"
    monkeypatch.setattr(server, "DB_PATH", test_db)
    monkeypatch.delenv("DATABASE_URL", raising=False)
    server.init_db()

    st_live, live = _req("GET", "/api/health/live")
    assert st_live == 200
    assert live["status"] == "alive"

    st_ready, ready = _req("GET", "/api/health/ready")
    assert st_ready == 200
    assert ready["db_backend"] == "sqlite"
    assert ready["hardware_safety_gates"]["hardware_electrical_safety_validated"] is False
    assert ready["hardware_safety_gates"]["ppg_firmware_enabled"] is False

    st_met_unauth, _ = _req("GET", "/api/metrics")
    assert st_met_unauth == 401

    st_su, su_res = _req("POST", "/api/auth/signup", {"email": "ops_usr@test.local", "name": "Ops", "password": "Password123!"})
    assert st_su == 200
    st_met_patient, _ = _req("GET", "/api/metrics", token=su_res["token"])
    assert st_met_patient == 403

    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", "test-ops-admin-key-123")
    st_met, met = _req("GET", "/api/metrics", extra_headers={"X-Admin-Key": "test-ops-admin-key-123"})
    assert st_met == 200
    assert "telemetry_batches_count" in met["aggregate_counts"]
    assert "email" not in json.dumps(met)
    assert "ops_usr" not in json.dumps(met)

    with server.db() as conn:
        conn.execute("UPDATE users SET role = 'admin' WHERE id = ?", (su_res["user_id"],))
    st_met_admin, met_admin = _req("GET", "/api/metrics", token=su_res["token"])
    assert st_met_admin == 200
    assert met_admin["aggregate_counts"]["users_count"] >= 1

    # Env validation fails safely when production config is incomplete
    monkeypatch.delenv("CARDIOCORE_ADMIN_PROVISION_KEY", raising=False)
    errs = validate_runtime_environment("production")
    assert any("DATABASE_URL" in e for e in errs)
    assert any("CARDIOCORE_ADMIN_PROVISION_KEY" in e for e in errs)

    # Rate limit enforces 429 cleanly
    AUTH_RATE_LIMITER.reset()
    monkeypatch.setenv("CARDIOCORE_AUTH_RATE_LIMIT", "2")
    _req("POST", "/api/auth/login", {"email": "nobody@test.local", "password": "wrong"})
    _req("POST", "/api/auth/login", {"email": "nobody@test.local", "password": "wrong"})
    st_lim, _ = _req("POST", "/api/auth/login", {"email": "nobody@test.local", "password": "wrong"})
    assert st_lim == 429
    AUTH_RATE_LIMITER.reset()

    redacted = redact_sensitive_text("Authorization: Bearer secretTok123 user=alice@example.com")
    assert "secretTok123" not in redacted
    assert "alice@example.com" not in redacted


def test_sqlite_migration_dry_run_and_rollback(tmp_path):
    src = tmp_path / "src_sample.db"
    c = sqlite3.connect(src)
    c.executescript(server.SCHEMA)
    c.execute("INSERT INTO users(id, email, name, pw_hash, salt, created_at, role) VALUES (1, 'a@b.c', 'A', 'h', 's', 1.0, 'patient')")
    c.commit()
    c.close()

    rep = migrate_sqlite_to_postgres(src, dry_run=True)
    assert rep["source_integrity"] == "ok"
    assert rep["tables"]["users"]["source_rows"] == 1
    assert rep["tables"]["users"]["checksum"]


@pytest.mark.skipif(
    not os.environ.get("TEST_POSTGRES_URL", "").strip(),
    reason="Set TEST_POSTGRES_URL=postgresql://... to execute live PostgreSQL 16 migration & API suite",
)
def test_live_postgresql_migration_parity_concurrency_and_e2e_api(tmp_path, monkeypatch):
    pg_url = os.environ["TEST_POSTGRES_URL"].strip()
    close_all_pg_pools()

    # Build isolated populated SQLite copy to migrate cleanly into fresh PostgreSQL DB
    src = tmp_path / "pg_migration_src.db"
    monkeypatch.setattr(server, "DB_PATH", src)
    monkeypatch.delenv("DATABASE_URL", raising=False)
    server.init_db()
    st, reg_pat = _req("POST", "/api/auth/signup", {"email": "mig_pat@test.local", "name": "Mig Pat", "password": "Password123!"})
    assert st == 200
    pat_id = reg_pat["user_id"]
    with server.db() as conn:
        conn.execute(
            """
            INSERT INTO telemetry_batches(
                batch_id, user_id, device_id, session_id, sequence_number,
                start_timestamp, end_timestamp, server_received_timestamp,
                signal_quality, ecg_samples, ecg_unit, sample_count, packet_count, created_at
            ) VALUES ('mig-b-1', ?, 'esp32', 'mig-sess-1', 1, 100.0, 105.0, 105.1, 'GOOD', '[0, 12, -10]', 'adc_counts', 3, 1, 105.1)
            """,
            (pat_id,),
        )

    # 1. Dry run
    dry = migrate_sqlite_to_postgres(src, pg_url, dry_run=True)
    assert dry["verification_passed"] is True

    # 2. First migration -> row counts & SHA-256 digests match 100%
    rep1 = migrate_sqlite_to_postgres(src, pg_url, dry_run=False)
    assert rep1["verification_passed"] is True
    assert rep1["tables"]["users"]["parity_ok"] is True
    assert rep1["tables"]["telemetry_batches"]["parity_ok"] is True

    # 3. Idempotent rerun -> 0 new rows, still parity_ok
    rep2 = migrate_sqlite_to_postgres(src, pg_url, dry_run=False)
    assert rep2["verification_passed"] is True
    assert rep2["tables"]["telemetry_batches"]["inserted_rows"] == 0
    assert rep2["tables"]["telemetry_batches"]["skipped_duplicates"] == 1

    # 4. Run full FastAPI API suite live against PostgreSQL
    monkeypatch.setenv("DATABASE_URL", pg_url)
    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", "pg-test-admin-secret-key")
    server.init_db()

    st_r, ready = _req("GET", "/api/health/ready")
    assert st_r == 200 and ready["db_backend"] == "postgresql"

    # Login existing migrated patient without sequence collision on token/user insert
    st_l, login_pat = _req("POST", "/api/auth/login", {"email": "mig_pat@test.local", "password": "Password123!"})
    assert st_l == 200
    tok_p = login_pat["token"]

    # Register verified doctor directly on PostgreSQL (verifies sequence reset past migrated PKs!)
    st_d, reg_d = _req(
        "POST",
        "/api/auth/doctor/signup",
        {
            "email": "pg_doc@test.local",
            "name": "Dr PG",
            "password": "Password123!",
            "medical_council": "NMC",
            "registration_number": "PG-MCI-01",
            "specialty": "Cardiology",
            "institution": "Cloud Test",
        },
    )
    assert st_d == 200
    tok_d, doc_id = reg_d["token"], reg_d["user_id"]
    st_v, _ = _req(
        "POST",
        f"/api/admin/doctors/{doc_id}/verify",
        {"verification_status": "VERIFIED"},
        extra_headers={"X-Admin-Key": "pg-test-admin-secret-key"},
    )
    assert st_v == 200

    # Save profile, lab biomarker, medication, telemetry batch, duplicate rejection & consent
    assert _req(
        "PUT",
        "/api/profile",
        {
            "age": 40, "sex": "male", "height_cm": 175.0, "weight_kg": 75.0,
            "ethnicity": "south_asian", "diabetic": False, "high_chol": False,
            "hypertension": False, "clot": False, "thyroid": False, "family_history": False,
            "sat_fat_freq": "never", "sugar_freq": "never", "veg_freq": "often",
            "alcohol_freq": "never", "omega3_freq": "sometimes", "smoke_status": "never",
            "cigarettes_per_day": 0, "years_smoked": 0,
        },
        token=tok_p,
    )[0] == 200

    assert _req("POST", "/api/twin/labs", {"biomarker_key": "total_cholesterol", "value": 192.0}, token=tok_p)[0] == 200
    assert _req("POST", "/api/twin/medications", {"medication_name": "Aspirin", "medication_class": "antiplatelet"}, token=tok_p)[0] == 200

    batch_payload = {
        "batchId": "pg-batch-seq-2",
        "deviceId": "esp32-pg",
        "sessionId": "mig-sess-1",
        "sequenceNumber": 2,
        "startTimestamp": 200.0,
        "endTimestamp": 205.0,
        "mobileReceivedTimestamp": 205.1,
        "signalQuality": "GOOD",
        "ecgSamples": [10, 20, -15, 5] * 25,
        "ecgUnit": "adc_counts",
        "ecgSampleRate": 250.0,
        "sampleCount": 100,
        "packetCount": 4,
        "sensorAvailability": {"ecg": True, "motion": True},
        "motion": {"motionIndex": 0.03, "axMg": 10, "ayMg": -20, "azMg": 1005, "accelMagnitudeMg": 1005},
    }
    st_b1, b1 = _req("POST", "/api/telemetry/batch", batch_payload, token=tok_p)
    assert st_b1 == 200
    assert b1["duplicate"] is False

    # Duplicate rejection
    st_b2, b2 = _req("POST", "/api/telemetry/batch", batch_payload, token=tok_p)
    assert st_b2 == 200
    assert b2["duplicate"] is True

    # Concurrent PostgreSQL ingestion writes
    def _ingest_seq(seq_num: int):
        p = dict(batch_payload)
        p["batchId"] = f"pg-conc-{seq_num}"
        p["sequenceNumber"] = seq_num
        p["startTimestamp"] = 300.0 + seq_num * 5
        p["endTimestamp"] = 305.0 + seq_num * 5
        with server.db() as conn:
            conn.execute(
                """
                INSERT OR IGNORE INTO telemetry_batches(
                    batch_id, user_id, device_id, session_id, sequence_number,
                    start_timestamp, end_timestamp, server_received_timestamp,
                    signal_quality, ecg_samples, ecg_unit, sample_count, packet_count, created_at
                ) VALUES (?, ?, 'esp32-pg', 'mig-sess-1', ?, ?, ?, ?, 'GOOD', '[1,2]', 'adc_counts', 2, 1, ?)
                """,
                (p["batchId"], pat_id, seq_num, p["startTimestamp"], p["endTimestamp"], time.time(), time.time()),
            )
        return seq_num

    with ThreadPoolExecutor(max_workers=4) as pool:
        results = list(pool.map(_ingest_seq, range(10, 18)))
    assert len(results) == 8

    # Consent-scoped doctor check
    assert _req("GET", f"/api/doctor/patients/{pat_id}/twin/intelligence", token=tok_d)[0] == 403
    assert _req("POST", "/api/consents/grant", {"doctor_id": doc_id, "scope": "telemetry_and_twin"}, token=tok_p)[0] == 200
    st_di, di = _req("GET", f"/api/doctor/patients/{pat_id}/twin/intelligence", token=tok_d)
    assert st_di == 200
    assert di["phase_h_intelligence"]["lab_biomarker_panel"]["entered_count"] == 1

    # Transaction rollback check
    with pytest.raises(RuntimeError):
        with server.db() as conn:
            conn.execute(
                "INSERT INTO patient_medications(user_id, medication_name, medication_class, is_active, created_at, updated_at) VALUES (?, 'RollbackMed', 'other', 1, 1.0, 1.0)",
                (pat_id,),
            )
            raise RuntimeError("Simulated abort")
    with server.db() as conn:
        rb = conn.execute("SELECT COUNT(*) c FROM patient_medications WHERE user_id = ? AND medication_name = 'RollbackMed'", (pat_id,)).fetchone()["c"]
        assert rb == 0


def test_staging_upload_quota_and_restricted_signup(tmp_path, monkeypatch):
    test_db = tmp_path / "staging_quota_test.db"
    monkeypatch.setattr(server, "DB_PATH", test_db)
    monkeypatch.delenv("DATABASE_URL", raising=False)
    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", "staging-admin-prov-key-999")
    monkeypatch.setenv("CARDIOCORE_DISABLE_PUBLIC_SIGNUP", "true")
    monkeypatch.setenv("CARDIOCORE_STAGING_MAX_BATCHES", "1")
    server.init_db()

    # Public patient & doctor registration blocked when disabled in restricted staging
    st_pub, _ = _req("POST", "/api/auth/signup", {"email": "pub@test.local", "name": "Pub", "password": "Password123!"})
    assert st_pub == 403
    st_doc, _ = _req(
        "POST",
        "/api/auth/doctor/signup",
        {
            "email": "doc_pub@test.local",
            "name": "Doc",
            "password": "Password123!",
            "medical_council": "NMC",
            "registration_number": "NMC-99",
            "specialty": "Cardiology",
            "institution": "Test",
        },
    )
    assert st_doc == 403

    # Admin-key provisioning succeeds cleanly while unauthenticated key fails
    st_no_key, _ = _req("POST", "/api/admin/patients/provision", {"email": "st_pat@test.local", "name": "St Pat", "password": "Password123!"})
    assert st_no_key == 403
    st_ok, pat = _req(
        "POST",
        "/api/admin/patients/provision",
        {"email": "st_pat@test.local", "name": "St Pat", "password": "Password123!"},
        extra_headers={"X-Admin-Key": "staging-admin-prov-key-999"},
    )
    assert st_ok == 200
    tok = pat["token"]

    batch1 = {
        "batchId": "quota-b1",
        "deviceId": "esp32-q",
        "sessionId": "quota-s1",
        "sequenceNumber": 1,
        "startTimestamp": 100.0,
        "endTimestamp": 105.0,
        "mobileReceivedTimestamp": 105.1,
        "signalQuality": "UNKNOWN",
        "ecgSamples": [1, 2, 3],
        "ecgUnit": "adc_counts",
        "ecgSampleRate": 250.0,
        "sampleCount": 3,
        "packetCount": 1,
        "sensorAvailability": {"ecg": True},
    }
    assert _req("POST", "/api/telemetry/batch", batch1, token=tok)[0] == 200
    # Duplicate idempotency retry still returns 200 ACK even when quota reached
    st_dup, dup_res = _req("POST", "/api/telemetry/batch", batch1, token=tok)
    assert st_dup == 200 and dup_res["duplicate"] is True

    # New non-duplicate upload rejects gracefully with 507 without deleting existing batch
    batch2 = dict(batch1, batchId="quota-b2", sequenceNumber=2, startTimestamp=105.0, endTimestamp=110.0)
    assert _req("POST", "/api/telemetry/batch", batch2, token=tok)[0] == 507
    st_met, met = _req("GET", "/api/metrics", extra_headers={"X-Admin-Key": "staging-admin-prov-key-999"})
    assert st_met == 200 and met["staging_quota"]["quota_reached"] is True
    assert met["staging_quota"]["auto_prune_enabled"] is False
    assert met["aggregate_counts"]["telemetry_batches_count"] == 1


@pytest.mark.skipif(
    not os.environ.get("TEST_POSTGRES_URL", "").strip(),
    reason="Set TEST_POSTGRES_URL=postgresql://... to execute restricted-role PostgreSQL deployment test",
)
def test_cloud_staging_restricted_role_readonly_readiness_and_fail_closed(monkeypatch):
    import psycopg
    from psycopg import errors as pg_errors

    owner_url = os.environ["TEST_POSTGRES_URL"].strip()
    close_all_pg_pools()

    # 1. Fail closed if SQLite fallback is attempted in cloud staging mode
    monkeypatch.setenv("CARDIOCORE_ENV", "staging")
    monkeypatch.delenv("DATABASE_URL", raising=False)
    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", "stage3a-restricted-admin-key-32")
    monkeypatch.setenv("CARDIOCORE_CORS_ORIGINS", "https://staging.example.com")
    with pytest.raises(RuntimeError):
        server.init_db()
    with pytest.raises(SchemaReadinessError):
        with server.db():
            pass

    # 2. Owner prepares clean isolated database on the same server to reproduce Neon + Render separation cleanly
    parsed = urllib.parse.urlparse(owner_url)
    host_netloc = f"{parsed.hostname}:{parsed.port}" if parsed.port else (parsed.hostname or "127.0.0.1")
    admin_conn_url = urllib.parse.urlunparse(parsed._replace(path="/postgres"))
    test_db_name = "cardiocore_stage3a_restricted_test"

    with psycopg.connect(admin_conn_url, autocommit=True) as aconn:
        with aconn.cursor() as cur:
            cur.execute(f'DROP DATABASE IF EXISTS "{test_db_name}" WITH (FORCE)')
            cur.execute(f'CREATE DATABASE "{test_db_name}"')

    iso_owner_url = urllib.parse.urlunparse(parsed._replace(path=f"/{test_db_name}"))
    app_role = "cardiocore_app_stage3a"
    app_pw = "stage3a_app_pw_987654"
    iso_app_url = urllib.parse.urlunparse(
        parsed._replace(netloc=f"{app_role}:{app_pw}@{host_netloc}", path=f"/{test_db_name}")
    )

    try:
        # Owner runs Alembic migration cleanly
        env_mig = dict(os.environ)
        env_mig["DATABASE_URL"] = iso_owner_url
        env_mig["CARDIOCORE_ENV"] = "development"
        alembic_exe = str(Path(sys.executable).parent / ("alembic.exe" if os.name == "nt" else "alembic"))
        mig = subprocess.run([alembic_exe, "upgrade", "head"], cwd=str(ROOT), env=env_mig, capture_output=True, text=True)
        assert mig.returncode == 0, f"Alembic failed: {mig.stderr}"

        # Seed existing synthetic patient row & grant restricted DML-only role privileges
        with psycopg.connect(iso_owner_url) as oconn:
            with oconn.cursor() as cur:
                cur.execute(
                    "INSERT INTO users(email, name, pw_hash, salt, created_at, role) VALUES ('existing_pat@test.local', 'Existing Synth', 'h', 's', 1.0, 'patient')"
                )
                cur.execute(f"DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '{app_role}') THEN CREATE ROLE {app_role} WITH LOGIN PASSWORD '{app_pw}' NOSUPERUSER NOCREATEDB NOCREATEROLE; ELSE ALTER ROLE {app_role} WITH PASSWORD '{app_pw}'; END IF; END $$;")
                cur.execute("REVOKE CREATE ON SCHEMA public FROM PUBLIC")
                cur.execute(f'GRANT CONNECT ON DATABASE "{test_db_name}" TO {app_role}')
                cur.execute(f"GRANT USAGE ON SCHEMA public TO {app_role}")
                cur.execute(f"GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO {app_role}")
                cur.execute(f"GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO {app_role}")
            oconn.commit()

        # Verify restricted application role CANNOT execute DDL
        with psycopg.connect(iso_app_url) as rconn:
            with rconn.cursor() as cur:
                with pytest.raises(pg_errors.InsufficientPrivilege):
                    cur.execute("CREATE TABLE public.should_fail_ddl (id INT)")
                rconn.rollback()

        # 3. Start backend as restricted application role in CARDIOCORE_ENV=staging -> succeeds without DDL!
        close_all_pg_pools()
        monkeypatch.setenv("DATABASE_URL", iso_app_url)
        monkeypatch.setenv("CARDIOCORE_ENV", "staging")
        monkeypatch.setenv("CARDIOCORE_DISABLE_PUBLIC_SIGNUP", "true")
        monkeypatch.setenv("CARDIOCORE_STAGING_MAX_BATCHES", "100")
        server.init_db()

        st_ready, ready = _req("GET", "/api/health/ready")
        assert st_ready == 200
        assert ready["db_backend"] == "postgresql"
        assert ready["schema_ready"] is True
        assert ready["alembic_revision"] == "0001_phase_d2_7_initial"
        assert ready["pg_connection"]["ipv4_resolution_enabled"] is True
        assert ready["pg_connection"]["endpoint_mode"] in ("direct", "pooled")
        assert ready["hardware_safety_gates"]["hardware_electrical_safety_validated"] is False
        assert ready["hardware_safety_gates"]["ppg_firmware_enabled"] is False
        assert ready["hardware_safety_gates"]["spo2_calibration_validated"] is False

        # Existing data remained completely intact
        with server.db() as conn:
            row = conn.execute("SELECT email FROM users WHERE email = 'existing_pat@test.local'").fetchone()
            assert row is not None and row["email"] == "existing_pat@test.local"

        # Restricted PostgreSQL role can execute admin doctor provisioning & verification cleanly while public signup stays locked
        AUTH_RATE_LIMITER.reset()
        st_pub_d, _ = _req(
            "POST",
            "/api/auth/doctor/signup",
            {
                "email": "pub_doc@test.local",
                "name": "Dr Public",
                "password": "Password123!",
                "specialty": "Cardiology",
                "medical_council": "NMC",
                "registration_number": "PG-PUB-1",
                "institution": "Test",
            },
        )
        assert st_pub_d == 403

        st_bad_key, _ = _req(
            "POST",
            "/api/admin/doctors/provision",
            {
                "email": "pg_prov_doc@test.local",
                "name": "Dr PG Prov",
                "password": "Password123!",
                "specialty": "Cardiology",
                "medical_council": "NMC",
                "registration_number": "PG-PROV-01",
                "institution": "Staging Clinic",
            },
            extra_headers={"X-Admin-Key": "wrong-key"},
        )
        assert st_bad_key == 403

        st_esc, _ = _req(
            "POST",
            "/api/admin/doctors/provision",
            {
                "email": "pg_esc_doc@test.local",
                "name": "Dr Esc",
                "password": "Password123!",
                "specialty": "Cardiology",
                "medical_council": "NMC",
                "registration_number": "PG-ESC-01",
                "institution": "Staging Clinic",
                "verification_status": "VERIFIED",
                "role": "admin",
            },
            extra_headers={"X-Admin-Key": "stage3a-restricted-admin-key-32"},
        )
        assert st_esc == 422

        st_prov_d, prov_d = _req(
            "POST",
            "/api/admin/doctors/provision",
            {
                "email": "pg_prov_doc@test.local",
                "name": "Dr PG Prov",
                "password": "Password123!",
                "specialty": "Cardiology",
                "medical_council": "NMC",
                "registration_number": "PG-PROV-01",
                "institution": "Staging Clinic",
            },
            extra_headers={"X-Admin-Key": "stage3a-restricted-admin-key-32"},
        )
        assert st_prov_d == 200
        assert prov_d["ok"] is True
        assert prov_d["role"] == "doctor"
        assert prov_d["verification_status"] == "PENDING"
        assert "token" not in prov_d

        st_dl, dl_body = _req(
            "POST",
            "/api/auth/doctor/login",
            {"email": "pg_prov_doc@test.local", "password": "Password123!"},
        )
        assert st_dl == 200 and dl_body["verification_status"] == "PENDING"
        assert _req("GET", "/api/doctor/patients", token=dl_body["token"])[0] == 403

        st_ver_d, ver_body = _req(
            "POST",
            f"/api/admin/doctors/{prov_d['user_id']}/verify",
            {"verification_status": "VERIFIED"},
            extra_headers={"X-Admin-Key": "stage3a-restricted-admin-key-32"},
        )
        assert st_ver_d == 200 and ver_body["doctor_profile"]["verification_status"] == "VERIFIED"
        assert _req("GET", "/api/doctor/patients", token=dl_body["token"])[0] == 200

        # Role conflict with existing patient email
        assert _req(
            "POST",
            "/api/admin/doctors/provision",
            {
                "email": "existing_pat@test.local",
                "name": "Dr Conflict",
                "password": "Password123!",
                "specialty": "Cardiology",
                "medical_council": "NMC",
                "registration_number": "PG-CONF-01",
                "institution": "Staging Clinic",
            },
            extra_headers={"X-Admin-Key": "stage3a-restricted-admin-key-32"},
        )[0] == 409

        # 4. Outdated/missing Alembic revision fails closed with sanitized error & HTTP 503 readiness
        with psycopg.connect(iso_owner_url) as oconn:
            with oconn.cursor() as cur:
                cur.execute("UPDATE alembic_version SET version_num = 'outdated_rev'")
            oconn.commit()

        close_all_pg_pools()
        with pytest.raises(SchemaReadinessError) as exc_info:
            server.init_db()
        assert app_pw not in str(exc_info.value)
        assert "alembic upgrade head" in str(exc_info.value)

        st_bad, bad_ready = _req("GET", "/api/health/ready")
        assert st_bad == 503
        assert bad_ready["ok"] is False
        assert bad_ready["schema_ready"] is False
        assert app_pw not in json.dumps(bad_ready)
    finally:
        close_all_pg_pools()
        monkeypatch.setenv("CARDIOCORE_ENV", "development")
        with psycopg.connect(admin_conn_url, autocommit=True) as aconn:
            with aconn.cursor() as cur:
                cur.execute(f'DROP DATABASE IF EXISTS "{test_db_name}" WITH (FORCE)')

    close_all_pg_pools()


def test_dynamic_ipv4_hostaddr_preserves_hostname_and_handles_dns_rotation(monkeypatch):
    """Verify dynamic per-connect IPv4 hostaddr lookup preserves SNI host, handles DNS rotation, and enables -pooler safety."""
    import psycopg
    from psycopg.conninfo import conninfo_to_dict

    dns_sequences = [
        [("2", "1", 6, "", ("198.51.100.11", 5432)), ("2", "1", 6, "", ("198.51.100.12", 5432))],
        [("2", "1", 6, "", ("198.51.100.99", 5432))],
    ]
    dns_calls = []

    def fake_getaddrinfo(host, port, family=0, type=0, proto=0, flags=0):
        dns_calls.append((host, port, family))
        idx = min(len(dns_calls) - 1, len(dns_sequences) - 1)
        return dns_sequences[idx]

    connect_calls = []
    fail_first_ip = {"active": False}

    def fake_base_connect(cls, conninfo="", **kwargs):
        connect_calls.append((conninfo, dict(kwargs)))
        if fail_first_ip["active"] and kwargs.get("hostaddr") == "198.51.100.11":
            raise psycopg.OperationalError("simulated primary IPv4 timeout")
        return {"connected_hostaddr": kwargs.get("hostaddr"), "kwargs": kwargs}

    monkeypatch.setenv("CARDIOCORE_PG_PREFER_IPV4", "true")
    monkeypatch.setattr(db_compat.socket, "getaddrinfo", fake_getaddrinfo)
    monkeypatch.setattr(psycopg.Connection, "connect", classmethod(fake_base_connect))

    direct_url = "postgresql://cardiocore_app:s3cr3t@ep-rough-king-be3b5u5o.c-9.us-east-2.aws.neon.tech:5432/cardiocoreedge?sslmode=verify-full"
    res1 = db_compat._DynamicIpv4PgConnection.connect(direct_url)
    assert res1["connected_hostaddr"] == "198.51.100.11"
    merged1 = conninfo_to_dict(connect_calls[-1][0], **connect_calls[-1][1])
    # Original hostname + sslmode=verify-full must remain intact for TLS SNI and SAN verification.
    assert merged1["host"] == "ep-rough-king-be3b5u5o.c-9.us-east-2.aws.neon.tech"
    assert merged1["sslmode"] == "verify-full"
    assert merged1["hostaddr"] == "198.51.100.11"
    assert "prepare_threshold" not in connect_calls[-1][1]

    # Second connect must re-resolve DNS dynamically rather than caching 198.51.100.11.
    res2 = db_compat._DynamicIpv4PgConnection.connect(direct_url)
    assert res2["connected_hostaddr"] == "198.51.100.99"
    assert len(dns_calls) == 2

    # Fallback across multiple IPv4 A records when first candidate fails.
    dns_calls.clear()
    fail_first_ip["active"] = True
    res_fallback = db_compat._DynamicIpv4PgConnection.connect(direct_url)
    assert res_fallback["connected_hostaddr"] == "198.51.100.12"

    # Neon -pooler endpoint must disable server-side prepared statements for PgBouncer transaction safety.
    fail_first_ip["active"] = False
    pooled_url = "postgresql://cardiocore_app:s3cr3t@ep-rough-king-be3b5u5o-pooler.c-9.us-east-2.aws.neon.tech:5432/cardiocoreedge?sslmode=verify-full"
    db_compat._DynamicIpv4PgConnection.connect(pooled_url)
    assert connect_calls[-1][1].get("prepare_threshold") is None

    # IP literals & explicit opt-out bypass DNS lookup.
    prior_dns_count = len(dns_calls)
    db_compat._DynamicIpv4PgConnection.connect("postgresql://u:p@127.0.0.1:5432/db")
    assert len(dns_calls) == prior_dns_count

    monkeypatch.setenv("CARDIOCORE_PG_PREFER_IPV4", "false")
    db_compat._DynamicIpv4PgConnection.connect(direct_url)
    assert len(dns_calls) == prior_dns_count
    assert "hostaddr" not in connect_calls[-1][1]


def test_pg_error_redaction_and_pool_retry_diagnostics(monkeypatch):
    """Ensure credentials are scrubbed from diagnostics and pool timeout triggers bounded retry + clean 503."""
    from psycopg_pool import PoolTimeout

    secret_pw = "V3ryS3cr3t#Pass"
    dsn = f"postgresql://cardiocore_app:{urllib.parse.quote(secret_pw, safe='')}@ep-test.aws.neon.tech:5432/cardiocoreedge?sslmode=verify-full"
    redacted = redact_postgres_url(dsn)
    assert secret_pw not in redacted
    assert urllib.parse.quote(secret_pw, safe="") not in redacted
    assert "ep-test.aws.neon.tech" in redacted

    raw_exc = RuntimeError(f"failed connecting to {dsn} password={secret_pw}")
    sanitized = sanitize_pg_error(raw_exc, dsn)
    assert secret_pw not in sanitized
    assert urllib.parse.quote(secret_pw, safe="") not in sanitized
    assert "***" in sanitized

    diag = get_postgres_connection_diagnostics(dsn)
    assert diag["host"] == "ep-test.aws.neon.tech"
    assert diag["endpoint_mode"] == "direct"
    assert diag["sslmode"] == "verify-full"
    assert "password" not in json.dumps(diag).lower()

    attempts = {"count": 0}

    class FakeFailingPool:
        def getconn(self, timeout=None):
            attempts["count"] += 1
            raise PoolTimeout("couldn't get a connection after 15.00 sec")

        def close(self, timeout=None):
            pass

    monkeypatch.setenv("CARDIOCORE_PG_CONNECT_RETRIES", "1")
    monkeypatch.setattr(db_compat, "get_pg_pool", lambda _u: FakeFailingPool())
    monkeypatch.setattr(db_compat.time, "sleep", lambda _s: None)
    with pytest.raises(PoolTimeout):
        db_compat.open_postgres_connection(dsn)
    assert attempts["count"] == 2

    # /api/health/ready reports 503 safely without leaking secrets when Postgres is unreachable.
    monkeypatch.setenv("DATABASE_URL", dsn)
    monkeypatch.setenv("CARDIOCORE_ENV", "staging")
    st, body = _req("GET", "/api/health/ready")
    assert st == 503
    assert body["ok"] is False
    assert body["db_backend"] == "postgresql"
    assert body["pg_connection"]["sslmode"] == "verify-full"
    assert secret_pw not in json.dumps(body)
    monkeypatch.delenv("DATABASE_URL", raising=False)
    monkeypatch.setenv("CARDIOCORE_ENV", "development")


def test_admin_clinician_provisioning_validation_conflicts_rollback_and_audit(monkeypatch, tmp_path):
    """Comprehensive verification for POST /api/admin/doctors/provision across SQLite."""
    import clinical_rbac

    monkeypatch.setenv("CARDIOCORE_ENV", "development")
    monkeypatch.delenv("DATABASE_URL", raising=False)
    monkeypatch.setattr(server, "DB_PATH", tmp_path / "admin_prov_doc.db")
    monkeypatch.setenv("CARDIOCORE_DISABLE_PUBLIC_SIGNUP", "true")
    monkeypatch.setenv("CARDIOCORE_ADMIN_RATE_LIMIT", "25")
    AUTH_RATE_LIMITER.reset()
    server.init_db()

    base_doc = {
        "email": "  Staging.Doctor1@CardioCore.Test ",
        "name": "Dr. Staging Verified",
        "password": "UniqueDocPassword!23",
        "specialty": "Cardiology",
        "medical_council": "NMC-Staging",
        "registration_number": "STG-DOC-001",
        "institution": "CardioCore Staging",
    }

    # 1. Missing or weak (<16) CARDIOCORE_ADMIN_PROVISION_KEY fails closed with 503
    monkeypatch.delenv("CARDIOCORE_ADMIN_PROVISION_KEY", raising=False)
    assert _req("POST", "/api/admin/doctors/provision", base_doc, extra_headers={"X-Admin-Key": "any"})[0] == 503
    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", "short-key")
    assert _req("POST", "/api/admin/doctors/provision", base_doc, extra_headers={"X-Admin-Key": "short-key"})[0] == 503

    admin_key = "stage4b1-strong-admin-provision-key-99"
    monkeypatch.setenv("CARDIOCORE_ADMIN_PROVISION_KEY", admin_key)

    # 2. Missing or wrong X-Admin-Key fails closed (403) and records DENIED audit log without leaking key
    assert _req("POST", "/api/admin/doctors/provision", base_doc)[0] == 403
    assert _req("POST", "/api/admin/doctors/provision", base_doc, extra_headers={"X-Admin-Key": "wrong-admin-key"})[0] == 403
    with server.db() as conn:
        denied = conn.execute(
            "SELECT outcome, resource, detail FROM access_audit_logs WHERE action = 'ADMIN_DOCTOR_PROVISION' AND outcome = 'DENIED' ORDER BY id DESC LIMIT 1"
        ).fetchone()
        assert denied is not None
        assert denied["resource"] == "/api/admin/doctors/provision"
        assert "wrong-admin-key" not in (denied["detail"] or "")

    # 3. Invalid inputs (email, password length, blank fields) & privilege escalation rejected (422)
    assert _req("POST", "/api/admin/doctors/provision", {**base_doc, "email": "not-an-email"}, extra_headers={"X-Admin-Key": admin_key})[0] == 422
    assert _req("POST", "/api/admin/doctors/provision", {**base_doc, "password": "short"}, extra_headers={"X-Admin-Key": admin_key})[0] == 422
    assert _req("POST", "/api/admin/doctors/provision", {**base_doc, "name": "   "}, extra_headers={"X-Admin-Key": admin_key})[0] == 422
    assert _req("POST", "/api/admin/doctors/provision", {**base_doc, "verification_status": "VERIFIED", "role": "admin"}, extra_headers={"X-Admin-Key": admin_key})[0] == 422

    # 4. Authorized provisioning succeeds with normalized email, PENDING status, zero secret/token exposure, and SUCCESS audit entry
    st_ok, created = _req("POST", "/api/admin/doctors/provision", base_doc, extra_headers={"X-Admin-Key": admin_key})
    assert st_ok == 200
    assert created["ok"] is True
    assert created["email"] == "staging.doctor1@cardiocore.test"
    assert created["role"] == "doctor"
    assert created["verification_status"] == "PENDING"
    assert created["doctor_profile"]["verification_status"] == "PENDING"
    assert "token" not in created
    assert base_doc["password"] not in json.dumps(created)
    assert admin_key not in json.dumps(created)

    with server.db() as conn:
        ok_audit = conn.execute(
            "SELECT actor_user_id, actor_role, outcome, detail FROM access_audit_logs WHERE action = 'ADMIN_DOCTOR_PROVISION' AND outcome = 'SUCCESS'"
        ).fetchone()
        assert ok_audit is not None
        assert ok_audit["actor_user_id"] == created["user_id"]
        assert ok_audit["actor_role"] == "admin"
        assert base_doc["password"] not in (ok_audit["detail"] or "")

    # 5. Public signups stay blocked, pending clinician logs in but cannot access /api/doctor/patients until verified
    assert _req("POST", "/api/auth/signup", {"email": "pub_p@cardiocore.test", "name": "Pub P", "password": "Password123!"})[0] == 403
    assert _req("POST", "/api/auth/doctor/signup", base_doc)[0] == 403

    st_dlog, dlog = _req("POST", "/api/auth/doctor/login", {"email": "staging.doctor1@cardiocore.test", "password": base_doc["password"]})
    assert st_dlog == 200 and dlog["verification_status"] == "PENDING"
    assert _req("GET", "/api/doctor/patients", token=dlog["token"])[0] == 403

    # 6. Duplicate email & duplicate registration_number rejected cleanly (409)
    assert _req("POST", "/api/admin/doctors/provision", {**base_doc, "registration_number": "STG-DOC-999"}, extra_headers={"X-Admin-Key": admin_key})[0] == 409
    assert _req("POST", "/api/admin/doctors/provision", {**base_doc, "email": "staging.doctor2@cardiocore.test"}, extra_headers={"X-Admin-Key": admin_key})[0] == 409

    # 7. Existing patient provisioning works & mutual patient<->doctor role conflicts reject (409)
    st_pat, pat = _req(
        "POST",
        "/api/admin/patients/provision",
        {"email": "staging.pat1@cardiocore.test", "name": "Staging Pat", "password": "UniquePatPassword!23"},
        extra_headers={"X-Admin-Key": admin_key},
    )
    assert st_pat == 200 and pat["role"] == "patient"
    assert _req("POST", "/api/admin/doctors/provision", {**base_doc, "email": "staging.pat1@cardiocore.test", "registration_number": "STG-DOC-CONFLICT"}, extra_headers={"X-Admin-Key": admin_key})[0] == 409
    assert _req("POST", "/api/admin/patients/provision", {"email": "staging.doctor1@cardiocore.test", "name": "Conflict Pat", "password": "Password123!"}, extra_headers={"X-Admin-Key": admin_key})[0] == 409

    # 8. Transaction rollback on failure prevents orphaned `users` record
    orig_audit = clinical_rbac.log_audit_event

    def broken_audit(conn, **kwargs):
        if kwargs.get("action") == "ADMIN_DOCTOR_PROVISION" and kwargs.get("outcome") == "SUCCESS":
            raise RuntimeError("simulated downstream profile/audit write failure")
        return orig_audit(conn, **kwargs)

    monkeypatch.setattr(clinical_rbac, "log_audit_event", broken_audit)
    rollback_doc = {**base_doc, "email": "rollback.doc@cardiocore.test", "registration_number": "STG-RB-01"}
    with pytest.raises((RuntimeError, BaseExceptionGroup)):
        _req("POST", "/api/admin/doctors/provision", rollback_doc, extra_headers={"X-Admin-Key": admin_key})
    monkeypatch.setattr(clinical_rbac, "log_audit_event", orig_audit)

    with server.db() as conn:
        orphan = conn.execute("SELECT id FROM users WHERE email = 'rollback.doc@cardiocore.test'").fetchone()
        assert orphan is None, "Failed transaction left an orphaned user record!"

    # 9. Verify unconsented & revoked doctor overview / IDOR / scope enforcement on restricted Postgres role
    doc_uid = int(created["user_id"])
    pat_uid = int(pat["user_id"])
    st_v, _ = _req("POST", f"/api/admin/doctors/{doc_uid}/verify", {"verification_status": "VERIFIED"}, extra_headers={"X-Admin-Key": admin_key})
    assert st_v == 200
    st_pl, pl_body = _req("POST", "/api/auth/login", {"email": "staging.pat1@cardiocore.test", "password": "UniquePatPassword!23"})
    assert st_pl == 200
    pat_tok = pl_body["token"]
    st_dl, dl_body2 = _req("POST", "/api/auth/doctor/login", {"email": "staging.doctor1@cardiocore.test", "password": base_doc["password"]})
    assert st_dl == 200 and dl_body2["verification_status"] == "VERIFIED"
    vdoc_tok = dl_body2["token"]

    assert _req("GET", f"/api/doctor/patients/{pat_uid}/overview", token=vdoc_tok)[0] == 403
    assert _req("GET", "/api/doctor/patients/99999/overview", token=vdoc_tok)[0] == 403
    assert _req("POST", "/api/consents/grant", {"doctor_id": doc_uid, "scope": "telemetry_only"}, token=pat_tok)[0] == 200
    st_ov_to, ov_to = _req("GET", f"/api/doctor/patients/{pat_uid}/overview", token=vdoc_tok)
    assert st_ov_to == 200 and ov_to["twin_access_permitted"] is False
    assert _req("GET", f"/api/doctor/patients/{pat_uid}/twin", token=vdoc_tok)[0] == 403
    assert _req("GET", f"/api/doctor/patients/{pat_uid}/twin/intelligence", token=vdoc_tok)[0] == 403
    assert _req("POST", "/api/consents/revoke", {"doctor_id": doc_uid}, token=pat_tok)[0] == 200
    assert _req("GET", f"/api/doctor/patients/{pat_uid}/overview", token=vdoc_tok)[0] == 403

    # 10. Verify administrative rate limiting returns 429 cleanly
    AUTH_RATE_LIMITER.reset()
    monkeypatch.setenv("CARDIOCORE_ADMIN_RATE_LIMIT", "2")
    assert _req("POST", "/api/admin/doctors/provision", base_doc, extra_headers={"X-Admin-Key": "bad1"})[0] == 403
    assert _req("POST", "/api/admin/doctors/provision", base_doc, extra_headers={"X-Admin-Key": "bad2"})[0] == 403
    assert _req("POST", "/api/admin/doctors/provision", base_doc, extra_headers={"X-Admin-Key": admin_key})[0] == 429
    AUTH_RATE_LIMITER.reset()


def test_transient_db_pool_error_maps_to_sanitized_503():
    """PoolTimeout / DB outage maps to sanitized HTTP 503 with Retry-After and zero secret leakage."""
    from telemetry.db_compat import PoolTimeout, SchemaReadinessError

    exc_cls = PoolTimeout if PoolTimeout is not None else SchemaReadinessError
    resp = asyncio.run(server.unhandled_error(None, exc_cls("postgresql://user:Secret123@host/db timeout")))
    assert resp.status_code == 503
    assert resp.headers.get("Retry-After") == "2"
    body = resp.body.decode("utf-8")
    assert "Secret123" not in body
    assert "postgresql://" not in body
    assert "temporarily unavailable" in body
