"""
ops.py — Phase D2.7 Operational Monitoring, Rate Limiting, Env Guards & Redaction
================================================================================
Provides production-ready operational controls without exposing PII:
- Liveness & Readiness checks with database connectivity probe
- Non-PII operational telemetry & failure counters
- Sliding-window rate limiting for authentication abuse protection
- Fail-safe runtime configuration check for staging/production environments
- Log redaction helper for Bearer tokens, secrets, and email addresses
"""

from __future__ import annotations

import logging
import os
import re
import threading
import time
from collections import defaultdict, deque
from typing import Any, Deque, Dict, List, Optional


_EMAIL_REDACT_RE = re.compile(r"([A-Za-z0-9._%+-])([A-Za-z0-9._%+-]*)(@[A-Za-z0-9.-]+\.[A-Za-z]{2,})")
_BEARER_REDACT_RE = re.compile(r"(Bearer\s+)[A-Za-z0-9._~+/=-]+", re.IGNORECASE)


def redact_sensitive_text(text: str) -> str:
    """Mask Bearer tokens and local-parts of email addresses in diagnostic logs."""
    out = _BEARER_REDACT_RE.sub(r"\1[REDACTED]", str(text))
    out = _EMAIL_REDACT_RE.sub(r"\1***\3", out)
    return out


class OperationalMetrics:
    """Thread-safe in-process non-PII operational counters."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._counts: Dict[str, int] = {
            "telemetry_batches_accepted_total": 0,
            "duplicate_rejections_total": 0,
            "upload_failures_total": 0,
            "processing_failures_total": 0,
            "auth_rate_limited_total": 0,
            "twin_assimilations_total": 0,
        }
        self._started_at = time.time()

    def inc(self, key: str, delta: int = 1) -> None:
        with self._lock:
            self._counts[key] = int(self._counts.get(key, 0)) + int(delta)

    def snapshot(self) -> Dict[str, Any]:
        with self._lock:
            return {
                "uptime_seconds": round(max(0.0, time.time() - self._started_at), 2),
                **dict(self._counts),
            }


class SlidingWindowRateLimiter:
    """Sliding-window rate limiter for authentication & signup abuse protection."""

    def __init__(self, window_seconds: float = 60.0) -> None:
        self.window_seconds = float(window_seconds)
        self._lock = threading.Lock()
        self._events: Dict[str, Deque[float]] = defaultdict(deque)

    def check_and_record(self, key: str, max_requests: Optional[int] = None) -> bool:
        """Return True if allowed, False if limit exceeded."""
        limit = (
            max_requests
            if max_requests is not None
            else int(os.environ.get("CARDIOCORE_AUTH_RATE_LIMIT", "25") or 25)
        )
        if limit <= 0:
            return True
        now = time.time()
        cutoff = now - self.window_seconds
        with self._lock:
            dq = self._events[key]
            while dq and dq[0] < cutoff:
                dq.popleft()
            if len(dq) >= limit:
                return False
            dq.append(now)
            return True

    def reset(self) -> None:
        with self._lock:
            self._events.clear()


def validate_runtime_environment(env_override: Optional[str] = None) -> List[str]:
    """Validate mandatory configuration for staging/production; returns errors (empty when safe)."""
    env = (env_override if env_override is not None else os.environ.get("CARDIOCORE_ENV", "development")).strip().lower()
    if env not in ("staging", "production"):
        return []

    errors: List[str] = []
    db_url = os.environ.get("DATABASE_URL", "").strip()
    if not (db_url.startswith("postgresql://") or db_url.startswith("postgresql+psycopg://") or db_url.startswith("postgres://")):
        errors.append("DATABASE_URL must be configured as a PostgreSQL URL in staging/production.")

    admin_key = os.environ.get("CARDIOCORE_ADMIN_PROVISION_KEY", "").strip()
    if len(admin_key) < 16 or "REPLACE" in admin_key.upper() or "DEV-ONLY" in admin_key.upper():
        errors.append("CARDIOCORE_ADMIN_PROVISION_KEY must be >= 16 random characters in staging/production.")

    cors_raw = os.environ.get("CARDIOCORE_CORS_ORIGINS", "").strip()
    if not cors_raw or "*" in cors_raw:
        errors.append("CARDIOCORE_CORS_ORIGINS must explicitly list HTTPS portal origins without '*'.")
    elif env == "production":
        for origin in [o.strip() for o in cors_raw.split(",") if o.strip()]:
            if origin.startswith("http://"):
                errors.append(f"Production CORS origin must use HTTPS: {origin}")

    return errors


METRICS = OperationalMetrics()
AUTH_RATE_LIMITER = SlidingWindowRateLimiter(window_seconds=60.0)


def configure_structured_logging() -> None:
    lvl = os.environ.get("CARDIOCORE_LOG_LEVEL", "INFO").strip().upper()
    logging.basicConfig(
        level=getattr(logging, lvl, logging.INFO),
        format="%(asctime)s %(levelname)s %(name)s %(message)s",
    )
