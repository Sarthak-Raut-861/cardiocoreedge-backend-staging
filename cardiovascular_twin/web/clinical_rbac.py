"""Phase D2.1: Backend Authentication Hardening, Clinician RBAC, Patient Consent,
and Clinical Audit Logging for CardioCore.

This module extends the authoritative SQLite schema (`app.db`) additively without
altering Flutter patient contracts or resetting existing telemetry tables.
"""

from __future__ import annotations

import hashlib
import hmac
import json
import os
import secrets
import sqlite3
import time
from typing import Any, Callable, Dict, List, Optional

from fastapi import APIRouter, Header, HTTPException
from pydantic import BaseModel, ConfigDict, Field

from telemetry.db_compat import DB_INTEGRITY_ERRORS
from telemetry.ops import AUTH_RATE_LIMITER, METRICS

from src.factors72 import ACTIVE_FACTOR_IDS, FACTORS, FACTOR_IDS, RETIRED_FACTOR_IDS

DEFAULT_CONSENT_SCOPE = "telemetry_and_twin"
VALID_CONSENT_SCOPES = ("telemetry_only", "telemetry_and_twin")
VALID_VERIFICATION_STATUSES = ("PENDING", "VERIFIED", "SUSPENDED")


def hash_session_token(raw_token: str) -> str:
    """Return deterministic SHA-256 hex digest for storing Bearer tokens at rest."""
    return hashlib.sha256(raw_token.encode("utf-8")).hexdigest()


class DoctorSignupIn(BaseModel):
    email: str
    name: str = Field(min_length=2, max_length=80)
    password: str = Field(min_length=8, max_length=128)
    specialty: str = Field(default="Cardiology", min_length=2, max_length=80)
    medical_council: str = Field(min_length=2, max_length=120)
    registration_number: str = Field(min_length=3, max_length=64)
    institution: str = Field(min_length=2, max_length=120)


class DoctorAdminProvisionIn(DoctorSignupIn):
    """Strict admin clinician provisioning payload; rejects role/verification escalation fields."""

    model_config = ConfigDict(extra="forbid")


class DoctorVerifyIn(BaseModel):
    verification_status: str = Field(default="VERIFIED", pattern="^(VERIFIED|PENDING|SUSPENDED)$")
    notes: Optional[str] = Field(default=None, max_length=240)


class ConsentGrantIn(BaseModel):
    doctor_id: Optional[int] = Field(default=None, ge=1)
    doctor_email: Optional[str] = Field(default=None, max_length=160)
    scope: str = Field(default=DEFAULT_CONSENT_SCOPE, pattern="^(telemetry_only|telemetry_and_twin)$")
    notes: Optional[str] = Field(default=None, max_length=240)


class ConsentRevokeIn(BaseModel):
    doctor_id: Optional[int] = Field(default=None, ge=1)
    doctor_email: Optional[str] = Field(default=None, max_length=160)


def log_audit_event(
    conn: sqlite3.Connection,
    *,
    actor_user_id: Optional[int],
    actor_role: Optional[str],
    action: str,
    outcome: str,
    target_patient_id: Optional[int] = None,
    resource: Optional[str] = None,
    detail: Optional[str] = None,
) -> None:
    """Persist structured access/security audit entry without secrets or raw waveforms."""
    conn.execute(
        """
        INSERT INTO access_audit_logs(
            actor_user_id, actor_role, action, target_patient_id,
            resource, outcome, detail, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (
            actor_user_id,
            actor_role,
            action,
            target_patient_id,
            resource,
            outcome,
            detail[:240] if detail else None,
            time.time(),
        ),
    )
    if outcome == "DENIED":
        conn.commit()


def _format_doctor_profile(row: Optional[sqlite3.Row]) -> Optional[Dict[str, Any]]:
    if not row:
        return None
    return {
        "user_id": int(row["user_id"]),
        "full_name": row["full_name"],
        "specialty": row["specialty"],
        "medical_council": row["medical_council"],
        "registration_number": row["registration_number"],
        "institution": row["institution"],
        "verification_status": row["verification_status"],
        "verified_at": row["verified_at"],
        "verified_by": row["verified_by"],
        "created_at": row["created_at"],
    }


def _factor_catalog_note() -> Dict[str, Any]:
    return {
        "total_factors": len(FACTOR_IDS),
        "active_factors": len(ACTIVE_FACTOR_IDS),
        "retired_factors": len(RETIRED_FACTOR_IDS),
        "retired_ids": list(RETIRED_FACTOR_IDS),
        "note": (
            "70 active definitions and 2 retired temperature definitions (F34, F35) are preserved. "
            "Active definitions indicate schema support only, never measured availability."
        ),
    }


def build_clinical_rbac_router(
    *,
    db_fn: Callable[[], sqlite3.Connection],
    current_user_fn: Callable[[Optional[str]], sqlite3.Row],
    hash_password_fn: Callable[[str, str], str],
    email_regex: Any,
    token_ttl: int,
    serialize_batch_fn: Callable[[sqlite3.Row], Dict[str, Any]],
    build_twin_overview_fn: Callable[[sqlite3.Row], Dict[str, Any]],
) -> APIRouter:
    """Create APIRouter for D2.1 clinician auth, verification, consent, and doctor telemetry APIs."""
    router = APIRouter(tags=["Clinician RBAC & Patient Consent"])

    def _require_verified_doctor(
        authorization: Optional[str],
        *,
        action: str,
        target_patient_id: Optional[int] = None,
        resource: Optional[str] = None,
    ) -> tuple[sqlite3.Row, sqlite3.Row]:
        user = current_user_fn(authorization)
        role = user["role"] if "role" in user.keys() and user["role"] else "patient"
        with db_fn() as conn:
            if role != "doctor":
                log_audit_event(
                    conn,
                    actor_user_id=user["id"],
                    actor_role=role,
                    action=action,
                    outcome="DENIED",
                    target_patient_id=target_patient_id,
                    resource=resource,
                    detail="Doctor role required",
                )
                raise HTTPException(403, "Clinician role required for this endpoint")

            doc_prof = conn.execute(
                "SELECT * FROM doctor_profiles WHERE user_id = ?",
                (user["id"],),
            ).fetchone()
            if not doc_prof or doc_prof["verification_status"] != "VERIFIED":
                status_val = doc_prof["verification_status"] if doc_prof else "MISSING_PROFILE"
                log_audit_event(
                    conn,
                    actor_user_id=user["id"],
                    actor_role="doctor",
                    action=action,
                    outcome="DENIED",
                    target_patient_id=target_patient_id,
                    resource=resource,
                    detail=f"Clinician verification_status={status_val}",
                )
                raise HTTPException(
                    403,
                    f"Clinician account is not verified (status: {status_val}). Explicit verification required.",
                )
            return user, doc_prof

    def _require_active_consent(
        conn: sqlite3.Connection,
        *,
        doctor_user_id: int,
        patient_id: int,
        action: str,
        resource: str,
    ) -> sqlite3.Row:
        assignment = conn.execute(
            """
            SELECT * FROM doctor_patient_assignments
            WHERE doctor_user_id = ? AND patient_user_id = ? AND status = 'ACTIVE'
            """,
            (doctor_user_id, patient_id),
        ).fetchone()
        if not assignment:
            log_audit_event(
                conn,
                actor_user_id=doctor_user_id,
                actor_role="doctor",
                action=action,
                outcome="DENIED",
                target_patient_id=patient_id,
                resource=resource,
                detail="Missing or revoked patient consent",
            )
            raise HTTPException(403, "No active patient consent for this patient record")
        return assignment

    def _resolve_doctor(conn: sqlite3.Connection, doctor_id: Optional[int], doctor_email: Optional[str]) -> tuple[sqlite3.Row, sqlite3.Row]:
        doc_user = None
        if doctor_id is not None:
            doc_user = conn.execute("SELECT * FROM users WHERE id = ?", (doctor_id,)).fetchone()
        elif doctor_email and doctor_email.strip():
            doc_user = conn.execute(
                "SELECT * FROM users WHERE email = ?",
                (doctor_email.strip().lower(),),
            ).fetchone()
        else:
            raise HTTPException(422, "Provide either doctor_id or doctor_email")

        if not doc_user or (doc_user["role"] or "patient") != "doctor":
            raise HTTPException(404, "Target clinician account not found")
        doc_prof = conn.execute(
            "SELECT * FROM doctor_profiles WHERE user_id = ?",
            (doc_user["id"],),
        ).fetchone()
        if not doc_prof:
            raise HTTPException(404, "Target clinician profile not found")
        return doc_user, doc_prof

    # ------------------------------------------------------------------ #
    # Clinician Authentication & Explicit Verification
    # ------------------------------------------------------------------ #
    def _require_admin_provision_key(
        x_admin_key: Optional[str],
        *,
        action: str,
        resource: str,
        min_length: int = 1,
    ) -> None:
        if not AUTH_RATE_LIMITER.check_and_record(f"admin:{action}", max_requests=int(os.environ.get("CARDIOCORE_ADMIN_RATE_LIMIT", "30") or 30)):
            METRICS.inc("auth_rate_limited_total")
            raise HTTPException(429, "Too many administrative requests. Please retry shortly.")
        expected = os.environ.get("CARDIOCORE_ADMIN_PROVISION_KEY", "").strip()
        if len(expected) < min_length:
            raise HTTPException(
                503,
                "Doctor provisioning is disabled (CARDIOCORE_ADMIN_PROVISION_KEY is not configured).",
            )
        if not x_admin_key or not hmac.compare_digest(x_admin_key.strip(), expected):
            with db_fn() as conn:
                log_audit_event(
                    conn,
                    actor_user_id=None,
                    actor_role="admin",
                    action=action,
                    outcome="DENIED",
                    resource=resource,
                    detail="Invalid X-Admin-Key",
                )
            raise HTTPException(403, "Invalid provisioning key")

    def _create_doctor_account(
        body: DoctorSignupIn,
        *,
        actor_role: str,
        action: str,
        resource: str,
        detail: str,
        issue_token: bool,
    ) -> Dict[str, Any]:
        email = body.email.strip().lower()
        if not email_regex.match(email):
            raise HTTPException(422, "Please enter a valid work email address")

        clean_name = body.name.strip()
        clean_specialty = body.specialty.strip()
        clean_council = body.medical_council.strip()
        reg_num = body.registration_number.strip()
        clean_institution = body.institution.strip()
        if (
            len(clean_name) < 2
            or len(clean_specialty) < 2
            or len(clean_council) < 2
            or len(reg_num) < 3
            or len(clean_institution) < 2
        ):
            raise HTTPException(422, "Clinician profile fields must not be blank.")

        salt = secrets.token_hex(16)
        raw_token = secrets.token_urlsafe(32) if issue_token else None
        token_hash = hash_session_token(raw_token) if raw_token else None
        now = time.time()

        try:
            with db_fn() as conn:
                existing_user = conn.execute(
                    "SELECT id, role FROM users WHERE email = ?",
                    (email,),
                ).fetchone()
                if existing_user is not None:
                    existing_role = (existing_user["role"] or "patient").strip().lower()
                    if existing_role != "doctor":
                        raise HTTPException(409, "An account with this email already exists with a different role")
                    raise HTTPException(409, "Doctor email or medical registration number already exists")

                existing_reg = conn.execute(
                    "SELECT user_id FROM doctor_profiles WHERE registration_number = ?",
                    (reg_num,),
                ).fetchone()
                if existing_reg is not None:
                    raise HTTPException(409, "Doctor email or medical registration number already exists")

                cur = conn.execute(
                    "INSERT INTO users(email, name, pw_hash, salt, created_at, role) VALUES (?,?,?,?,?,?)",
                    (email, clean_name, hash_password_fn(body.password, salt), salt, now, "doctor"),
                )
                uid = int(cur.lastrowid)
                conn.execute(
                    """
                    INSERT INTO doctor_profiles(
                        user_id, full_name, specialty, medical_council,
                        registration_number, institution, verification_status, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, 'PENDING', ?)
                    """,
                    (
                        uid,
                        clean_name,
                        clean_specialty,
                        clean_council,
                        reg_num,
                        clean_institution,
                        now,
                    ),
                )
                if token_hash is not None:
                    conn.execute("INSERT INTO tokens VALUES (?, ?, ?)", (token_hash, uid, now + token_ttl))
                log_audit_event(
                    conn,
                    actor_user_id=uid,
                    actor_role=actor_role,
                    action=action,
                    outcome="SUCCESS",
                    resource=resource,
                    detail=detail,
                )
                doc_prof = conn.execute("SELECT * FROM doctor_profiles WHERE user_id = ?", (uid,)).fetchone()
        except HTTPException:
            raise
        except DB_INTEGRITY_ERRORS:
            raise HTTPException(409, "Doctor email or medical registration number already exists")

        out: Dict[str, Any] = {
            "user_id": uid,
            "role": "doctor",
            "name": clean_name,
            "email": email,
            "verification_status": "PENDING",
            "doctor_profile": _format_doctor_profile(doc_prof),
        }
        if raw_token is not None:
            out["token"] = raw_token
        return out

    @router.post("/api/auth/doctor/signup")
    def doctor_signup(body: DoctorSignupIn):
        if os.environ.get("CARDIOCORE_DISABLE_PUBLIC_SIGNUP", "").strip().lower() in ("1", "true", "yes", "on"):
            raise HTTPException(403, "Public clinician registration is disabled in restricted staging.")
        return _create_doctor_account(
            body,
            actor_role="doctor",
            action="DOCTOR_SIGNUP",
            resource="/api/auth/doctor/signup",
            detail="Created with verification_status=PENDING",
            issue_token=True,
        )

    @router.post("/api/admin/doctors/provision")
    def admin_provision_doctor(
        body: DoctorAdminProvisionIn,
        x_admin_key: Optional[str] = Header(None, alias="X-Admin-Key"),
    ):
        """Administrator-only synthetic staging clinician provisioning (always starts PENDING)."""
        _require_admin_provision_key(
            x_admin_key,
            action="ADMIN_DOCTOR_PROVISION",
            resource="/api/admin/doctors/provision",
            min_length=16,
        )
        res = _create_doctor_account(
            body,
            actor_role="admin",
            action="ADMIN_DOCTOR_PROVISION",
            resource="/api/admin/doctors/provision",
            detail="Admin-provisioned with verification_status=PENDING",
            issue_token=False,
        )
        return {"ok": True, **res}

    @router.post("/api/auth/doctor/login")
    def doctor_login(body: Dict[str, Any]):
        email = str(body.get("email", "")).strip().lower()
        password = str(body.get("password", ""))
        if not email or not password:
            raise HTTPException(422, "Email and password are required")
        if not AUTH_RATE_LIMITER.check_and_record(f"doctor_login:{email}"):
            METRICS.inc("auth_rate_limited_total")
            raise HTTPException(429, "Too many authentication attempts. Please retry shortly.")

        with db_fn() as conn:
            user = conn.execute("SELECT * FROM users WHERE email = ?", (email,)).fetchone()
            if not user or not hmac.compare_digest(hash_password_fn(password, user["salt"]), user["pw_hash"]):
                raise HTTPException(401, "Incorrect email or password")

            role = user["role"] if "role" in user.keys() and user["role"] else "patient"
            if role != "doctor":
                log_audit_event(
                    conn,
                    actor_user_id=user["id"],
                    actor_role=role,
                    action="DOCTOR_LOGIN",
                    outcome="DENIED",
                    resource="/api/auth/doctor/login",
                    detail="Non-doctor account rejected",
                )
                raise HTTPException(403, "Patient accounts cannot sign in via the clinician portal")

            raw_token = secrets.token_urlsafe(32)
            conn.execute(
                "INSERT INTO tokens VALUES (?, ?, ?)",
                (hash_session_token(raw_token), user["id"], time.time() + token_ttl),
            )
            doc_prof = conn.execute(
                "SELECT * FROM doctor_profiles WHERE user_id = ?",
                (user["id"],),
            ).fetchone()
            status_val = doc_prof["verification_status"] if doc_prof else "PENDING"
            log_audit_event(
                conn,
                actor_user_id=user["id"],
                actor_role="doctor",
                action="DOCTOR_LOGIN",
                outcome="SUCCESS",
                resource="/api/auth/doctor/login",
                detail=f"verification_status={status_val}",
            )
            return {
                "token": raw_token,
                "user_id": int(user["id"]),
                "role": "doctor",
                "name": user["name"],
                "email": email,
                "verification_status": status_val,
                "doctor_profile": _format_doctor_profile(doc_prof),
            }

    @router.post("/api/admin/doctors/{doctor_user_id}/verify")
    def admin_verify_doctor(
        doctor_user_id: int,
        body: DoctorVerifyIn,
        x_admin_key: Optional[str] = Header(None, alias="X-Admin-Key"),
    ):
        """Explicit administrator/provisioning endpoint requiring CARDIOCORE_ADMIN_PROVISION_KEY env var."""
        _require_admin_provision_key(
            x_admin_key,
            action="DOCTOR_VERIFY",
            resource=f"/api/admin/doctors/{doctor_user_id}/verify",
            min_length=1,
        )

        with db_fn() as conn:
            doc_user = conn.execute("SELECT * FROM users WHERE id = ?", (doctor_user_id,)).fetchone()
            if not doc_user or (doc_user["role"] or "patient") != "doctor":
                raise HTTPException(404, "Doctor account not found")
            doc_prof = conn.execute(
                "SELECT * FROM doctor_profiles WHERE user_id = ?",
                (doctor_user_id,),
            ).fetchone()
            if not doc_prof:
                raise HTTPException(404, "Doctor profile not found")

            now = time.time()
            verified_at = now if body.verification_status == "VERIFIED" else None
            verified_by = "admin_provision" if body.verification_status == "VERIFIED" else None
            conn.execute(
                """
                UPDATE doctor_profiles
                SET verification_status = ?, verified_at = ?, verified_by = ?
                WHERE user_id = ?
                """,
                (body.verification_status, verified_at, verified_by, doctor_user_id),
            )
            log_audit_event(
                conn,
                actor_user_id=doctor_user_id,
                actor_role="admin",
                action="DOCTOR_VERIFY",
                outcome="SUCCESS",
                resource=f"/api/admin/doctors/{doctor_user_id}/verify",
                detail=f"status={body.verification_status}",
            )
            updated = conn.execute(
                "SELECT * FROM doctor_profiles WHERE user_id = ?",
                (doctor_user_id,),
            ).fetchone()
            return {"ok": True, "doctor_profile": _format_doctor_profile(updated)}

    # ------------------------------------------------------------------ #
    # Patient Consent & Assignment Management
    # ------------------------------------------------------------------ #
    @router.post("/api/consents/grant")
    def grant_consent(body: ConsentGrantIn, authorization: Optional[str] = Header(None)):
        user = current_user_fn(authorization)
        role = user["role"] if "role" in user.keys() and user["role"] else "patient"
        if role != "patient":
            raise HTTPException(403, "Only patient accounts may grant telemetry consent")

        with db_fn() as conn:
            doc_user, doc_prof = _resolve_doctor(conn, body.doctor_id, body.doctor_email)
            if doc_prof["verification_status"] != "VERIFIED":
                log_audit_event(
                    conn,
                    actor_user_id=user["id"],
                    actor_role="patient",
                    action="CONSENT_GRANT",
                    outcome="DENIED",
                    target_patient_id=user["id"],
                    resource="/api/consents/grant",
                    detail=f"Doctor {doc_user['id']} not verified ({doc_prof['verification_status']})",
                )
                raise HTTPException(403, "Consent can only be granted to a verified clinician")

            now = time.time()
            conn.execute(
                """
                INSERT INTO doctor_patient_assignments(
                    patient_user_id, doctor_user_id, scope, status, granted_at, revoked_at, notes
                ) VALUES (?, ?, ?, 'ACTIVE', ?, NULL, ?)
                ON CONFLICT(patient_user_id, doctor_user_id) DO UPDATE SET
                    scope = excluded.scope,
                    status = 'ACTIVE',
                    granted_at = excluded.granted_at,
                    revoked_at = NULL,
                    notes = COALESCE(excluded.notes, doctor_patient_assignments.notes)
                """,
                (user["id"], doc_user["id"], body.scope, now, body.notes),
            )
            row = conn.execute(
                """
                SELECT * FROM doctor_patient_assignments
                WHERE patient_user_id = ? AND doctor_user_id = ?
                """,
                (user["id"], doc_user["id"]),
            ).fetchone()
            log_audit_event(
                conn,
                actor_user_id=user["id"],
                actor_role="patient",
                action="CONSENT_GRANT",
                outcome="SUCCESS",
                target_patient_id=user["id"],
                resource="/api/consents/grant",
                detail=f"doctor_id={doc_user['id']} scope={body.scope}",
            )

        return {
            "ok": True,
            "consent": {
                "id": int(row["id"]),
                "patient_user_id": int(row["patient_user_id"]),
                "doctor_user_id": int(row["doctor_user_id"]),
                "doctor_name": doc_prof["full_name"],
                "doctor_email": doc_user["email"],
                "institution": doc_prof["institution"],
                "scope": row["scope"],
                "status": row["status"],
                "granted_at": row["granted_at"],
            },
        }

    @router.post("/api/consents/revoke")
    def revoke_consent(body: ConsentRevokeIn, authorization: Optional[str] = Header(None)):
        user = current_user_fn(authorization)
        role = user["role"] if "role" in user.keys() and user["role"] else "patient"
        if role != "patient":
            raise HTTPException(403, "Only patient accounts may revoke consent")

        with db_fn() as conn:
            doc_user, _ = _resolve_doctor(conn, body.doctor_id, body.doctor_email)
            existing = conn.execute(
                """
                SELECT * FROM doctor_patient_assignments
                WHERE patient_user_id = ? AND doctor_user_id = ?
                """,
                (user["id"], doc_user["id"]),
            ).fetchone()
            if not existing:
                raise HTTPException(404, "No consent assignment exists for that clinician")

            now = time.time()
            conn.execute(
                """
                UPDATE doctor_patient_assignments
                SET status = 'REVOKED', revoked_at = ?
                WHERE patient_user_id = ? AND doctor_user_id = ?
                """,
                (now, user["id"], doc_user["id"]),
            )
            log_audit_event(
                conn,
                actor_user_id=user["id"],
                actor_role="patient",
                action="CONSENT_REVOKE",
                outcome="SUCCESS",
                target_patient_id=user["id"],
                resource="/api/consents/revoke",
                detail=f"doctor_id={doc_user['id']}",
            )

        return {
            "ok": True,
            "status": "REVOKED",
            "doctor_user_id": int(doc_user["id"]),
            "revoked_at": now,
        }

    @router.get("/api/consents")
    def list_my_consents(authorization: Optional[str] = Header(None)):
        user = current_user_fn(authorization)
        role = user["role"] if "role" in user.keys() and user["role"] else "patient"
        if role != "patient":
            raise HTTPException(403, "Use /api/doctor/patients for clinician assignments")

        with db_fn() as conn:
            rows = conn.execute(
                """
                SELECT a.*, u.email AS doctor_email,
                       d.full_name AS doctor_name, d.specialty, d.medical_council,
                       d.registration_number, d.institution, d.verification_status
                FROM doctor_patient_assignments a
                JOIN users u ON u.id = a.doctor_user_id
                LEFT JOIN doctor_profiles d ON d.user_id = a.doctor_user_id
                WHERE a.patient_user_id = ?
                ORDER BY a.granted_at DESC, a.id DESC
                """,
                (user["id"],),
            ).fetchall()

        return {
            "ok": True,
            "consents": [
                {
                    "id": int(r["id"]),
                    "doctor_user_id": int(r["doctor_user_id"]),
                    "doctor_name": r["doctor_name"],
                    "doctor_email": r["doctor_email"],
                    "specialty": r["specialty"],
                    "medical_council": r["medical_council"],
                    "registration_number": r["registration_number"],
                    "institution": r["institution"],
                    "verification_status": r["verification_status"],
                    "scope": r["scope"],
                    "status": r["status"],
                    "granted_at": r["granted_at"],
                    "revoked_at": r["revoked_at"],
                }
                for r in rows
            ],
        }

    @router.get("/api/doctors/verified")
    def list_verified_doctors_for_consent(
        search: Optional[str] = None,
        limit: int = 25,
        authorization: Optional[str] = Header(None),
    ):
        """
        Narrowly scoped verified clinician directory for authenticated patients granting consent.
        Omits clinician email, medical registration number, and never exposes patient records.
        """
        user = current_user_fn(authorization)
        role = user["role"] if "role" in user.keys() and user["role"] else "patient"
        if role != "patient":
            raise HTTPException(403, "Only patient accounts may browse verified clinicians for consent")

        safe_limit = min(max(limit, 1), 50)
        clean_search = (search or "").strip().lower()
        where_clauses = ["d.verification_status = 'VERIFIED'", "u.role = 'doctor'"]
        params: List[Any] = []
        if clean_search:
            like_pat = f"%{clean_search}%"
            where_clauses.append(
                "(LOWER(d.full_name) LIKE ? OR LOWER(d.specialty) LIKE ? OR LOWER(d.institution) LIKE ?)"
            )
            params.extend([like_pat, like_pat, like_pat])
        where_sql = " AND ".join(where_clauses)

        with db_fn() as conn:
            rows = conn.execute(
                f"""
                SELECT u.id AS doctor_user_id, d.full_name, d.specialty,
                       d.medical_council, d.institution
                FROM doctor_profiles d
                JOIN users u ON u.id = d.user_id
                WHERE {where_sql}
                ORDER BY d.full_name ASC, u.id ASC
                LIMIT ?
                """,
                [*params, safe_limit],
            ).fetchall()

        return {
            "ok": True,
            "doctors": [
                {
                    "doctor_user_id": int(r["doctor_user_id"]),
                    "full_name": r["full_name"],
                    "specialty": r["specialty"],
                    "medical_council": r["medical_council"],
                    "institution": r["institution"],
                }
                for r in rows
            ],
        }

    # ------------------------------------------------------------------ #
    # Doctor-Scoped Patient Telemetry & Twin Endpoints
    # ------------------------------------------------------------------ #
    @router.get("/api/doctor/patients")
    def doctor_list_patients(
        limit: int = 25,
        offset: int = 0,
        search: Optional[str] = None,
        consent_scope: Optional[str] = None,
        authorization: Optional[str] = Header(None),
    ):
        doctor_user, doc_prof = _require_verified_doctor(
            authorization,
            action="DOCTOR_LIST_PATIENTS",
            resource="/api/doctor/patients",
        )
        safe_limit = min(max(limit, 1), 100)
        safe_offset = max(offset, 0)
        clean_search = (search or "").strip().lower()
        clean_scope = (consent_scope or "").strip()

        from telemetry.repository import TelemetryRepository

        telemetry_repo = TelemetryRepository(db_target=db_fn)

        where_clauses = ["a.doctor_user_id = ?", "a.status = 'ACTIVE'"]
        params: List[Any] = [doctor_user["id"]]
        if clean_scope in VALID_CONSENT_SCOPES:
            where_clauses.append("a.scope = ?")
            params.append(clean_scope)
        if clean_search:
            where_clauses.append("(LOWER(u.name) LIKE ? OR LOWER(u.email) LIKE ?)")
            like_pat = f"%{clean_search}%"
            params.extend([like_pat, like_pat])
        where_sql = " AND ".join(where_clauses)

        with db_fn() as conn:
            total = int(
                conn.execute(
                    f"""
                    SELECT COUNT(*)
                    FROM doctor_patient_assignments a
                    JOIN users u ON u.id = a.patient_user_id
                    WHERE {where_sql}
                    """,
                    params,
                ).fetchone()[0]
            )
            rows = conn.execute(
                f"""
                SELECT a.patient_user_id, a.scope, a.granted_at,
                       u.id AS id, u.name, u.email, u.role
                FROM doctor_patient_assignments a
                JOIN users u ON u.id = a.patient_user_id
                WHERE {where_sql}
                ORDER BY a.granted_at DESC, a.id DESC
                LIMIT ? OFFSET ?
                """,
                [*params, safe_limit, safe_offset],
            ).fetchall()

            patients_out: List[Dict[str, Any]] = []
            for r in rows:
                pid = int(r["patient_user_id"])
                prof_row = conn.execute("SELECT data FROM profiles WHERE user_id = ?", (pid,)).fetchone()
                sess_count = int(
                    conn.execute(
                        "SELECT COUNT(*) FROM recording_sessions WHERE user_id = ?",
                        (pid,),
                    ).fetchone()[0]
                )
                stats = telemetry_repo.get_ingestion_stats(pid)
                devices = telemetry_repo.get_devices(pid)
                recent_sessions = telemetry_repo.get_sessions(pid, limit=5)
                allow_twin = r["scope"] == "telemetry_and_twin"
                overview = build_twin_overview_fn(r) if allow_twin else None
                patients_out.append(
                    {
                        "patient_id": pid,
                        "name": r["name"],
                        "email": r["email"],
                        "consent": {"scope": r["scope"], "status": "ACTIVE", "granted_at": r["granted_at"]},
                        "twin_access_permitted": allow_twin,
                        "has_profile": bool(prof_row) if allow_twin else None,
                        "latest_telemetry_ts": stats.get("latest_telemetry_ts"),
                        "stats": stats,
                        "devices": devices,
                        "session_count": sess_count,
                        "sessions": recent_sessions,
                        "sufficiency": overview["sufficiency"] if overview else None,
                    }
                )

            log_audit_event(
                conn,
                actor_user_id=doctor_user["id"],
                actor_role="doctor",
                action="DOCTOR_LIST_PATIENTS",
                outcome="SUCCESS",
                resource="/api/doctor/patients",
                detail=f"returned={len(patients_out)} total={total}",
            )

        return {
            "ok": True,
            "doctor": _format_doctor_profile(doc_prof),
            "count": len(patients_out),
            "total": total,
            "limit": safe_limit,
            "offset": safe_offset,
            "has_more": (safe_offset + len(patients_out)) < total,
            "patients": patients_out,
        }

    @router.get("/api/doctor/patients/{patient_id}/overview")
    def doctor_patient_overview(
        patient_id: int,
        authorization: Optional[str] = Header(None),
    ):
        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_PATIENT_OVERVIEW",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/overview",
        )
        from telemetry.repository import TelemetryRepository

        telemetry_repo = TelemetryRepository(db_target=db_fn)

        with db_fn() as conn:
            assignment = _require_active_consent(
                conn,
                doctor_user_id=doctor_user["id"],
                patient_id=patient_id,
                action="DOCTOR_VIEW_PATIENT_OVERVIEW",
                resource=f"/api/doctor/patients/{patient_id}/overview",
            )
            pat_user = conn.execute("SELECT * FROM users WHERE id = ?", (patient_id,)).fetchone()
            if not pat_user:
                raise HTTPException(404, "Patient account not found")
            prof_row = conn.execute("SELECT data FROM profiles WHERE user_id = ?", (patient_id,)).fetchone()
            log_audit_event(
                conn,
                actor_user_id=doctor_user["id"],
                actor_role="doctor",
                action="DOCTOR_VIEW_PATIENT_OVERVIEW",
                outcome="SUCCESS",
                target_patient_id=patient_id,
                resource=f"/api/doctor/patients/{patient_id}/overview",
            )

        allow_twin = assignment["scope"] == "telemetry_and_twin"
        ingestion_stats = telemetry_repo.get_ingestion_stats(patient_id)
        devices = telemetry_repo.get_devices(patient_id)
        sessions = telemetry_repo.get_sessions(patient_id, limit=20)
        overview = build_twin_overview_fn(pat_user) if allow_twin else None
        sensor_availability = {
            "ecg": any((d.get("sensor_availability") or {}).get("ecg") for d in devices)
            or ingestion_stats["total_samples"] > 0,
            "motion": any((d.get("sensor_availability") or {}).get("motion") for d in devices)
            or ingestion_stats["total_batches"] > 0,
            "hr": bool(overview and overview["baseline"]["channels"]["resting_heart_rate"]["n"] > 0),
            "hrv": bool(overview and overview["baseline"]["channels"]["hrv_rmssd"]["n"] > 0),
            "spo2": False,
            "battery": False,
            "skin_temp": False,
        }

        return {
            "ok": True,
            "patient": {
                "patient_id": int(pat_user["id"]),
                "name": pat_user["name"],
                "email": pat_user["email"],
                "has_profile": bool(prof_row) if allow_twin else None,
                "profile": json.loads(prof_row["data"]) if (allow_twin and prof_row) else None,
            },
            "consent": {
                "scope": assignment["scope"],
                "status": assignment["status"],
                "granted_at": assignment["granted_at"],
            },
            "twin_access_permitted": allow_twin,
            "devices": devices,
            "sessions": sessions,
            "latest_telemetry_ts": ingestion_stats.get("latest_telemetry_ts"),
            "ingestion_stats": ingestion_stats,
            "sensor_availability": sensor_availability,
            "unavailable_metrics": {
                "heart_rate": None,
                "hrv": None,
                "spo2": None,
                "battery": None,
                "skin_temperature": None,
                "skin_temperature_status": "REMOVED",
            },
            "baseline": overview["baseline"] if overview else None,
            "twin_state": overview["twin_state"] if overview else None,
            "physiological_twin": overview.get("physiological_twin") if overview else None,
            "biomarker_twin": overview.get("biomarker_twin") if overview else None,
            "algorithm_version": overview.get("algorithm_version") if overview else None,
            "baseline_version": overview.get("baseline_version") if overview else None,
            "model_version": overview.get("model_version") if overview else None,
            "history_summary": overview.get("history_summary") if overview else None,
            "model_audit": overview.get("model_audit") if overview else None,
            "phase_h_intelligence": overview.get("phase_h_intelligence") if overview else None,
            "sufficiency": (
                overview["sufficiency"]
                if overview
                else {
                    "status": "SCOPE_RESTRICTED",
                    "capable_of_biomarker_inference": False,
                    "measured_channels": [],
                    "unavailable_channels": [],
                    "reason": "Patient consent scope is telemetry_only; digital twin state and biomarker inference are withheld.",
                }
            ),
            "factor_provenance": (
                {
                    **overview["factor_provenance"],
                    "registry_summary": _factor_catalog_note(),
                }
                if overview
                else None
            ),
        }

    def _require_twin_consent(
        doctor_user_id: int,
        patient_id: int,
        action: str,
        resource: str,
    ):
        with db_fn() as conn:
            assignment = _require_active_consent(
                conn,
                doctor_user_id=doctor_user_id,
                patient_id=patient_id,
                action=action,
                resource=resource,
            )
            if assignment["scope"] != "telemetry_and_twin":
                log_audit_event(
                    conn,
                    actor_user_id=doctor_user_id,
                    actor_role="doctor",
                    action=action,
                    outcome="DENIED",
                    target_patient_id=patient_id,
                    resource=resource,
                    detail=f"Insufficient consent scope={assignment['scope']}",
                )
                raise HTTPException(403, "Patient consent scope 'telemetry_only' does not permit digital twin access")
            pat_user = conn.execute("SELECT * FROM users WHERE id = ?", (patient_id,)).fetchone()
            if not pat_user:
                raise HTTPException(404, "Patient account not found")
            prof_row = conn.execute("SELECT data, updated_at FROM profiles WHERE user_id = ?", (patient_id,)).fetchone()
            log_audit_event(
                conn,
                actor_user_id=doctor_user_id,
                actor_role="doctor",
                action=action,
                outcome="SUCCESS",
                target_patient_id=patient_id,
                resource=resource,
            )
        return assignment, pat_user, prof_row

    @router.get("/api/doctor/patients/{patient_id}/twin")
    def doctor_patient_twin(
        patient_id: int,
        authorization: Optional[str] = Header(None),
    ):
        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_TWIN",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/twin",
        )
        assignment, pat_user, _ = _require_twin_consent(
            doctor_user["id"],
            patient_id,
            "DOCTOR_VIEW_TWIN",
            f"/api/doctor/patients/{patient_id}/twin",
        )
        overview = build_twin_overview_fn(pat_user)
        return {
            "ok": True,
            "patient_id": patient_id,
            "consent_scope": assignment["scope"],
            "algorithm_version": overview.get("algorithm_version"),
            "baseline_version": overview.get("baseline_version"),
            "model_version": overview.get("model_version"),
            "baseline": overview["baseline"],
            "twin_state": overview["twin_state"],
            "physiological_twin": overview.get("physiological_twin"),
            "biomarker_twin": overview.get("biomarker_twin"),
            "sufficiency": overview["sufficiency"],
            "phase_e_ecg": overview.get("phase_e_ecg"),
            "phase_f_ppg": overview.get("phase_f_ppg"),
            "phase_h_intelligence": overview.get("phase_h_intelligence"),
            "history_summary": overview.get("history_summary"),
            "model_audit": overview.get("model_audit"),
            "factor_provenance": {
                **overview["factor_provenance"],
                "registry_summary": _factor_catalog_note(),
            },
        }

    @router.get("/api/doctor/patients/{patient_id}/twin/factors")
    def doctor_patient_twin_factors(
        patient_id: int,
        limit: int = 72,
        offset: int = 0,
        category: Optional[str] = None,
        factor_class: Optional[str] = None,
        scope: Optional[str] = None,
        authorization: Optional[str] = Header(None),
    ):
        from telemetry.twin_catalog import get_paginated_factor_provenance

        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_TWIN_FACTORS",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/twin/factors",
        )
        _, _, prof_row = _require_twin_consent(
            doctor_user["id"],
            patient_id,
            "DOCTOR_VIEW_TWIN_FACTORS",
            f"/api/doctor/patients/{patient_id}/twin/factors",
        )
        profile_data = json.loads(prof_row["data"]) if prof_row else None
        profile_updated_at = float(prof_row["updated_at"]) if prof_row and prof_row["updated_at"] is not None else None

        result = get_paginated_factor_provenance(
            db_target=db_fn,
            user_id=patient_id,
            profile_data=profile_data,
            profile_updated_at=profile_updated_at,
            limit=limit,
            offset=offset,
            category=category,
            factor_class=factor_class,
            scope=scope,
        )
        return {"ok": True, "patient_id": patient_id, **result}

    @router.get("/api/doctor/patients/{patient_id}/twin/history")
    def doctor_patient_twin_history(
        patient_id: int,
        limit: int = 20,
        offset: int = 0,
        authorization: Optional[str] = Header(None),
    ):
        from telemetry.state_persistence import StatePersistenceRepository

        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_TWIN_HISTORY",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/twin/history",
        )
        _require_twin_consent(
            doctor_user["id"],
            patient_id,
            "DOCTOR_VIEW_TWIN_HISTORY",
            f"/api/doctor/patients/{patient_id}/twin/history",
        )
        repo = StatePersistenceRepository(db_target=db_fn)
        page = repo.get_twin_history(patient_id, limit=limit, offset=offset)
        return {"ok": True, "patient_id": patient_id, **page}

    @router.get("/api/doctor/patients/{patient_id}/twin/intelligence")
    def doctor_patient_twin_intelligence(
        patient_id: int,
        authorization: Optional[str] = Header(None),
    ):
        """Verified clinician access to Phase H Digital Twin Intelligence (requires telemetry_and_twin)."""
        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_TWIN_INTELLIGENCE",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/twin/intelligence",
        )
        assignment, pat_user, _ = _require_twin_consent(
            doctor_user["id"],
            patient_id,
            "DOCTOR_VIEW_TWIN_INTELLIGENCE",
            f"/api/doctor/patients/{patient_id}/twin/intelligence",
        )
        overview = build_twin_overview_fn(pat_user)
        return {
            "ok": True,
            "patient_id": patient_id,
            "consent_scope": assignment["scope"],
            "phase_h_intelligence": overview.get("phase_h_intelligence"),
            "sufficiency": overview.get("sufficiency"),
            "baseline": overview.get("baseline"),
            "physiological_twin": overview.get("physiological_twin"),
            "biomarker_twin": overview.get("biomarker_twin"),
        }

    @router.get("/api/doctor/patients/{patient_id}/twin/labs")
    def doctor_patient_twin_labs(
        patient_id: int,
        biomarker_key: Optional[str] = None,
        limit: int = 50,
        offset: int = 0,
        authorization: Optional[str] = Header(None),
    ):
        """Verified clinician read access to patient laboratory biomarker panel (requires telemetry_and_twin)."""
        from telemetry.lab_biomarkers import get_latest_lab_panel, list_lab_results

        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_TWIN_LABS",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/twin/labs",
        )
        _require_twin_consent(
            doctor_user["id"],
            patient_id,
            "DOCTOR_VIEW_TWIN_LABS",
            f"/api/doctor/patients/{patient_id}/twin/labs",
        )
        with db_fn() as conn:
            panel_summary = get_latest_lab_panel(conn, patient_id)
            history = list_lab_results(conn, patient_id, biomarker_key=biomarker_key, limit=limit, offset=offset)
        return {"ok": True, "patient_id": patient_id, "latest_panel": panel_summary, "history": history}

    @router.get("/api/doctor/patients/{patient_id}/twin/anomalies")
    def doctor_patient_twin_anomalies(
        patient_id: int,
        domain: Optional[str] = None,
        limit: int = 50,
        offset: int = 0,
        authorization: Optional[str] = Header(None),
    ):
        """Verified clinician access to explainable technical/physiological anomalies (requires telemetry_and_twin)."""
        from telemetry.anomaly_detection import list_user_anomalies

        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_TWIN_ANOMALIES",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/twin/anomalies",
        )
        _require_twin_consent(
            doctor_user["id"],
            patient_id,
            "DOCTOR_VIEW_TWIN_ANOMALIES",
            f"/api/doctor/patients/{patient_id}/twin/anomalies",
        )
        with db_fn() as conn:
            res = list_user_anomalies(conn, patient_id, domain=domain, limit=limit, offset=offset)
        return {"ok": True, "patient_id": patient_id, **res}

    @router.get("/api/doctor/patients/{patient_id}/sessions")
    def doctor_patient_sessions(
        patient_id: int,
        limit: int = 20,
        offset: int = 0,
        start: Optional[float] = None,
        end: Optional[float] = None,
        authorization: Optional[str] = Header(None),
    ):
        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_SESSIONS",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/sessions",
        )
        safe_limit = min(max(limit, 1), 50)
        safe_offset = max(offset, 0)

        with db_fn() as conn:
            _require_active_consent(
                conn,
                doctor_user_id=doctor_user["id"],
                patient_id=patient_id,
                action="DOCTOR_VIEW_SESSIONS",
                resource=f"/api/doctor/patients/{patient_id}/sessions",
            )
            where_clauses = ["user_id = ?"]
            params: List[Any] = [patient_id]
            if start is not None:
                where_clauses.append("ended_at >= ?")
                params.append(float(start))
            if end is not None:
                where_clauses.append("started_at <= ?")
                params.append(float(end))
            where_sql = " AND ".join(where_clauses)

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

            log_audit_event(
                conn,
                actor_user_id=doctor_user["id"],
                actor_role="doctor",
                action="DOCTOR_VIEW_SESSIONS",
                outcome="SUCCESS",
                target_patient_id=patient_id,
                resource=f"/api/doctor/patients/{patient_id}/sessions",
                detail=f"sessions={len(rows)} total={total}",
            )

            from telemetry.dedup_remediation import enrich_session_row_provenance

            sessions_out = []
            for r in rows:
                d = dict(r)
                if d.get("started_at") is not None and d.get("ended_at") is not None:
                    d["duration_s"] = max(0.0, float(d["ended_at"]) - float(d["started_at"]))
                else:
                    d["duration_s"] = None
                enrich_session_row_provenance(conn, patient_id, d)
                sessions_out.append(d)

        return {
            "ok": True,
            "patient_id": patient_id,
            "count": len(sessions_out),
            "total": total,
            "limit": safe_limit,
            "offset": safe_offset,
            "has_more": (safe_offset + len(sessions_out)) < total,
            "sessions": sessions_out,
        }

    @router.get("/api/doctor/patients/{patient_id}/telemetry/recent")
    def doctor_patient_recent_telemetry(
        patient_id: int,
        limit: int = 20,
        offset: int = 0,
        start: Optional[float] = None,
        end: Optional[float] = None,
        authorization: Optional[str] = Header(None),
    ):
        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_TELEMETRY",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/telemetry/recent",
        )
        safe_limit = min(max(limit, 1), 50)
        safe_offset = max(offset, 0)

        with db_fn() as conn:
            _require_active_consent(
                conn,
                doctor_user_id=doctor_user["id"],
                patient_id=patient_id,
                action="DOCTOR_VIEW_TELEMETRY",
                resource=f"/api/doctor/patients/{patient_id}/telemetry/recent",
            )
            where_clauses = ["user_id = ?"]
            params: List[Any] = [patient_id]
            if start is not None:
                where_clauses.append("end_timestamp >= ?")
                params.append(float(start))
            if end is not None:
                where_clauses.append("start_timestamp <= ?")
                params.append(float(end))
            where_sql = " AND ".join(where_clauses)

            total = conn.execute(
                f"SELECT COUNT(*) FROM telemetry_batches WHERE {where_sql}",
                params,
            ).fetchone()[0]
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
                ORDER BY start_timestamp DESC, id DESC
                LIMIT ? OFFSET ?
                """,
                [*params, safe_limit, safe_offset],
            ).fetchall()

            log_audit_event(
                conn,
                actor_user_id=doctor_user["id"],
                actor_role="doctor",
                action="DOCTOR_VIEW_TELEMETRY",
                outcome="SUCCESS",
                target_patient_id=patient_id,
                resource=f"/api/doctor/patients/{patient_id}/telemetry/recent",
                detail=f"batches={len(rows)} limit={safe_limit} offset={safe_offset}",
            )

        batches = [serialize_batch_fn(r) for r in rows]
        return {
            "ok": True,
            "patient_id": patient_id,
            "count": len(batches),
            "total": int(total),
            "limit": safe_limit,
            "offset": safe_offset,
            "has_more": (safe_offset + len(batches)) < int(total),
            "batches": batches,
        }

    @router.get("/api/doctor/patients/{patient_id}/telemetry/session/{session_id}")
    def doctor_patient_session_telemetry(
        patient_id: int,
        session_id: str,
        limit: int = 25,
        offset: int = 0,
        start: Optional[float] = None,
        end: Optional[float] = None,
        authorization: Optional[str] = Header(None),
    ):
        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_SESSION",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/telemetry/session/{session_id}",
        )
        safe_limit = min(max(limit, 1), 50)
        safe_offset = max(offset, 0)

        with db_fn() as conn:
            _require_active_consent(
                conn,
                doctor_user_id=doctor_user["id"],
                patient_id=patient_id,
                action="DOCTOR_VIEW_SESSION",
                resource=f"/api/doctor/patients/{patient_id}/telemetry/session/{session_id}",
            )
            sess_row = conn.execute(
                """
                SELECT session_id, device_id, started_at, ended_at,
                       firmware_version, negotiated_mtu, total_batches,
                       total_samples, sequence_gaps, device_reboot_count, status,
                       integrity_status, duplicate_packet_count,
                       original_sample_count, deduplicated_sample_count,
                       remediation_metadata_json
                FROM recording_sessions
                WHERE user_id = ? AND session_id = ?
                """,
                (patient_id, session_id),
            ).fetchone()

            where_clauses = ["user_id = ?", "session_id = ?"]
            params: List[Any] = [patient_id, session_id]
            if start is not None:
                where_clauses.append("end_timestamp >= ?")
                params.append(float(start))
            if end is not None:
                where_clauses.append("start_timestamp <= ?")
                params.append(float(end))
            where_sql = " AND ".join(where_clauses)

            total = conn.execute(
                f"SELECT COUNT(*) FROM telemetry_batches WHERE {where_sql}",
                params,
            ).fetchone()[0]
            if not sess_row and int(total) == 0:
                log_audit_event(
                    conn,
                    actor_user_id=doctor_user["id"],
                    actor_role="doctor",
                    action="DOCTOR_VIEW_SESSION",
                    outcome="DENIED",
                    target_patient_id=patient_id,
                    resource=f"/api/doctor/patients/{patient_id}/telemetry/session/{session_id}",
                    detail="Session not found for this patient",
                )
                raise HTTPException(404, "Recording session not found for this consented patient")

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

            log_audit_event(
                conn,
                actor_user_id=doctor_user["id"],
                actor_role="doctor",
                action="DOCTOR_VIEW_SESSION",
                outcome="SUCCESS",
                target_patient_id=patient_id,
                resource=f"/api/doctor/patients/{patient_id}/telemetry/session/{session_id}",
                detail=f"batches={len(rows)}",
            )

        batches = [serialize_batch_fn(r) for r in rows]
        sess_dict = dict(sess_row) if sess_row else None
        if sess_dict is not None:
            from telemetry.dedup_remediation import enrich_session_row_provenance
            with db_fn() as conn_enr:
                enrich_session_row_provenance(conn_enr, patient_id, sess_dict)
        return {
            "ok": True,
            "patient_id": patient_id,
            "session_id": session_id,
            "session": sess_dict,
            "count": len(batches),
            "total": int(total),
            "limit": safe_limit,
            "offset": safe_offset,
            "has_more": (safe_offset + len(batches)) < int(total),
            "batches": batches,
        }

    @router.get("/api/doctor/patients/{patient_id}/telemetry/session/{session_id}/ecg-analysis")
    def doctor_patient_session_ecg_analysis(
        patient_id: int,
        session_id: str,
        notch_hz: Optional[float] = 50.0,
        max_points: int = 12000,
        start: Optional[float] = None,
        end: Optional[float] = None,
        authorization: Optional[str] = Header(None),
    ):
        """Verified clinician access to Phase E ECG filtering, SQI, R-peaks, HR, and HRV (requires active consent)."""
        from telemetry.ecg_persistence import analyze_and_persist_session

        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_ECG_ANALYSIS",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/telemetry/session/{session_id}/ecg-analysis",
        )
        safe_notch = None if notch_hz is None or notch_hz == 0 else (60.0 if abs(notch_hz - 60.0) < 1.0 else 50.0)
        safe_max = min(max(int(max_points), 500), 30000)

        with db_fn() as conn:
            _require_active_consent(
                conn,
                doctor_user_id=doctor_user["id"],
                patient_id=patient_id,
                action="DOCTOR_VIEW_ECG_ANALYSIS",
                resource=f"/api/doctor/patients/{patient_id}/telemetry/session/{session_id}/ecg-analysis",
            )
            result = analyze_and_persist_session(
                conn,
                patient_id,
                session_id,
                notch_hz=safe_notch,
                persist=True,
                max_waveform_points=safe_max,
                start=start,
                end=end,
            )
            if result is None:
                log_audit_event(
                    conn,
                    actor_user_id=doctor_user["id"],
                    actor_role="doctor",
                    action="DOCTOR_VIEW_ECG_ANALYSIS",
                    outcome="DENIED",
                    target_patient_id=patient_id,
                    resource=f"/api/doctor/patients/{patient_id}/telemetry/session/{session_id}/ecg-analysis",
                    detail="Session not found",
                )
                raise HTTPException(404, "Recording session not found for this consented patient")
            log_audit_event(
                conn,
                actor_user_id=doctor_user["id"],
                actor_role="doctor",
                action="DOCTOR_VIEW_ECG_ANALYSIS",
                outcome="SUCCESS",
                target_patient_id=patient_id,
                resource=f"/api/doctor/patients/{patient_id}/telemetry/session/{session_id}/ecg-analysis",
                detail=f"sqi={result.get('sqi', {}).get('sqi')} r_peaks={result.get('r_peak_count')}",
            )
        result["patient_id"] = patient_id
        return result

    @router.get("/api/doctor/patients/{patient_id}/telemetry/derived")
    def doctor_patient_derived_ecg(
        patient_id: int,
        session_id: Optional[str] = None,
        measurement_type: Optional[str] = None,
        limit: int = 50,
        offset: int = 0,
        authorization: Optional[str] = Header(None),
    ):
        """Verified clinician paginated access to derived ECG measurements (requires active consent)."""
        from telemetry.ecg_persistence import list_derived_measurements

        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_DERIVED_ECG",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/telemetry/derived",
        )
        with db_fn() as conn:
            _require_active_consent(
                conn,
                doctor_user_id=doctor_user["id"],
                patient_id=patient_id,
                action="DOCTOR_VIEW_DERIVED_ECG",
                resource=f"/api/doctor/patients/{patient_id}/telemetry/derived",
            )
            data = list_derived_measurements(
                conn,
                patient_id,
                session_id=session_id,
                measurement_type=measurement_type,
                limit=limit,
                offset=offset,
            )
            log_audit_event(
                conn,
                actor_user_id=doctor_user["id"],
                actor_role="doctor",
                action="DOCTOR_VIEW_DERIVED_ECG",
                outcome="SUCCESS",
                target_patient_id=patient_id,
                resource=f"/api/doctor/patients/{patient_id}/telemetry/derived",
                detail=f"count={data['count']}",
            )
        return {"ok": True, "patient_id": patient_id, **data}

    @router.get("/api/doctor/patients/{patient_id}/telemetry/ppg/session/{session_id}/analysis")
    def doctor_patient_ppg_session_analysis(
        patient_id: int,
        session_id: str,
        max_points: int = 4000,
        authorization: Optional[str] = Header(None),
    ):
        """Verified clinician access to Phase F PPG Red+IR waveforms, PR, experimental SpO2, and ECG correlation."""
        from telemetry.ppg_persistence import analyze_and_persist_ppg_session

        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_PPG_ANALYSIS",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/telemetry/ppg/session/{session_id}/analysis",
        )
        safe_max = min(max(int(max_points), 200), 12000)
        with db_fn() as conn:
            _require_active_consent(
                conn,
                doctor_user_id=doctor_user["id"],
                patient_id=patient_id,
                action="DOCTOR_VIEW_PPG_ANALYSIS",
                resource=f"/api/doctor/patients/{patient_id}/telemetry/ppg/session/{session_id}/analysis",
            )
            result = analyze_and_persist_ppg_session(
                conn,
                patient_id,
                session_id,
                persist=True,
                max_points=safe_max,
            )
            log_audit_event(
                conn,
                actor_user_id=doctor_user["id"],
                actor_role="doctor",
                action="DOCTOR_VIEW_PPG_ANALYSIS",
                outcome="SUCCESS",
                target_patient_id=patient_id,
                resource=f"/api/doctor/patients/{patient_id}/telemetry/ppg/session/{session_id}/analysis",
                detail=f"connected={result.get('sensor_connected')} pr={result.get('pulse_rate', {}).get('bpm')}",
            )
        result["patient_id"] = patient_id
        return result

    @router.get("/api/doctor/patients/{patient_id}/telemetry/ppg/derived")
    def doctor_patient_derived_ppg(
        patient_id: int,
        session_id: Optional[str] = None,
        measurement_type: Optional[str] = None,
        limit: int = 50,
        offset: int = 0,
        authorization: Optional[str] = Header(None),
    ):
        """Verified clinician paginated access to derived PPG/SpO2 records (requires active consent)."""
        from telemetry.ppg_persistence import list_derived_ppg_measurements

        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_DERIVED_PPG",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/telemetry/ppg/derived",
        )
        with db_fn() as conn:
            _require_active_consent(
                conn,
                doctor_user_id=doctor_user["id"],
                patient_id=patient_id,
                action="DOCTOR_VIEW_DERIVED_PPG",
                resource=f"/api/doctor/patients/{patient_id}/telemetry/ppg/derived",
            )
            data = list_derived_ppg_measurements(
                conn,
                patient_id,
                session_id=session_id,
                measurement_type=measurement_type,
                limit=limit,
                offset=offset,
            )
            log_audit_event(
                conn,
                actor_user_id=doctor_user["id"],
                actor_role="doctor",
                action="DOCTOR_VIEW_DERIVED_PPG",
                outcome="SUCCESS",
                target_patient_id=patient_id,
                resource=f"/api/doctor/patients/{patient_id}/telemetry/ppg/derived",
                detail=f"count={data['count']}",
            )
        return {"ok": True, "patient_id": patient_id, **data}

    @router.get("/api/doctor/patients/{patient_id}/telemetry/ecg-ppg-correlation/{session_id}")
    def doctor_patient_ecg_ppg_correlation(
        patient_id: int,
        session_id: str,
        authorization: Optional[str] = Header(None),
    ):
        """Verified clinician access to synchronized ECG vs PPG consistency analysis."""
        from telemetry.ppg_persistence import analyze_and_persist_ppg_session

        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_ECG_PPG_CORR",
            target_patient_id=patient_id,
            resource=f"/api/doctor/patients/{patient_id}/telemetry/ecg-ppg-correlation/{session_id}",
        )
        with db_fn() as conn:
            _require_active_consent(
                conn,
                doctor_user_id=doctor_user["id"],
                patient_id=patient_id,
                action="DOCTOR_VIEW_ECG_PPG_CORR",
                resource=f"/api/doctor/patients/{patient_id}/telemetry/ecg-ppg-correlation/{session_id}",
            )
            ppg_res = analyze_and_persist_ppg_session(conn, patient_id, session_id, persist=False, max_points=200)
            log_audit_event(
                conn,
                actor_user_id=doctor_user["id"],
                actor_role="doctor",
                action="DOCTOR_VIEW_ECG_PPG_CORR",
                outcome="SUCCESS",
                target_patient_id=patient_id,
                resource=f"/api/doctor/patients/{patient_id}/telemetry/ecg-ppg-correlation/{session_id}",
                detail=f"status={ppg_res['correlation']['agreement_status']}",
            )
        return {"ok": True, "patient_id": patient_id, "session_id": session_id, **ppg_res["correlation"]}

    @router.get("/api/doctor/audit-logs")
    def get_doctor_audit_logs(limit: int = 50, authorization: Optional[str] = Header(None)):
        doctor_user, _ = _require_verified_doctor(
            authorization,
            action="DOCTOR_VIEW_AUDIT_LOGS",
            resource="/api/doctor/audit-logs",
        )
        safe_limit = min(max(limit, 1), 200)
        with db_fn() as conn:
            rows = conn.execute(
                """
                SELECT id, actor_user_id, actor_role, action, target_patient_id,
                       resource, outcome, detail, created_at
                FROM access_audit_logs
                WHERE actor_user_id = ?
                ORDER BY created_at DESC, id DESC
                LIMIT ?
                """,
                (doctor_user["id"], safe_limit),
            ).fetchall()
        return {"ok": True, "logs": [dict(r) for r in rows]}

    return router
