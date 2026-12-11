"""
repository.py — Telemetry Data Access & Storage Layer (Phase 6B.1 + Phase D)
==========================================================================
Provides patient-isolated, bounded querying of raw telemetry batches,
wearable devices, recording sessions, and data retention controls.
"""

from __future__ import annotations

import json
import sqlite3
import time
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Union

from .models import SignalQuality, TelemetryObservation

ConnectionProvider = Union[sqlite3.Connection, Path, str, Callable[[], sqlite3.Connection]]


class TelemetryRepository:
    """
    Patient-isolated data repository for stored telemetry batches.
    Guarantees that all queries are scoped strictly to the authenticated user_id.
    """

    def __init__(self, db_target: Optional[ConnectionProvider] = None) -> None:
        self._target = db_target

    def _get_connection(self) -> sqlite3.Connection:
        if self._target is None:
            from web.server import db
            return db()

        if isinstance(self._target, sqlite3.Connection):
            return self._target

        if callable(self._target):
            return self._target()

        if isinstance(self._target, (str, Path)):
            conn = sqlite3.connect(self._target)
            conn.row_factory = sqlite3.Row
            return conn

        raise TypeError(f"Unsupported db_target type: {type(self._target)}")

    def _row_to_observation(self, r: sqlite3.Row) -> TelemetryObservation:
        keys = set(r.keys())
        ecg_raw = r["ecg_samples"]
        ecg_list: List[float] = []
        if ecg_raw:
            try:
                ecg_list = json.loads(ecg_raw)
            except Exception:
                ecg_list = []

        avail_dict: Dict[str, bool] = {}
        if "sensor_availability_json" in keys and r["sensor_availability_json"]:
            try:
                avail_dict = {
                    str(k): bool(v)
                    for k, v in json.loads(r["sensor_availability_json"]).items()
                }
            except Exception:
                avail_dict = {}

        return TelemetryObservation(
            batch_id=r["batch_id"],
            user_id=r["user_id"],
            device_id=r["device_id"],
            session_id=r["session_id"],
            sequence_number=r["sequence_number"],
            start_timestamp=float(r["start_timestamp"]),
            end_timestamp=float(r["end_timestamp"]),
            device_timestamp=float(r["device_timestamp"]) if r["device_timestamp"] is not None else None,
            mobile_received_timestamp=float(r["mobile_received_timestamp"]) if r["mobile_received_timestamp"] is not None else None,
            server_received_timestamp=float(r["server_received_timestamp"]),
            signal_quality=SignalQuality.from_str(r["signal_quality"]),
            heart_rate=float(r["heart_rate"]) if r["heart_rate"] is not None else None,
            hrv=float(r["hrv"]) if r["hrv"] is not None else None,
            spo2=float(r["spo2"]) if r["spo2"] is not None else None,
            temperature=float(r["temperature"]) if r["temperature"] is not None else None,
            battery=float(r["battery"]) if r["battery"] is not None else None,
            motion_activity=r["motion_activity"],
            motion_index=float(r["motion_index"]) if r["motion_index"] is not None else None,
            motion_ax_mg=int(r["motion_ax_mg"]) if "motion_ax_mg" in keys and r["motion_ax_mg"] is not None else None,
            motion_ay_mg=int(r["motion_ay_mg"]) if "motion_ay_mg" in keys and r["motion_ay_mg"] is not None else None,
            motion_az_mg=int(r["motion_az_mg"]) if "motion_az_mg" in keys and r["motion_az_mg"] is not None else None,
            accel_magnitude_mg=int(r["accel_magnitude_mg"]) if "accel_magnitude_mg" in keys and r["accel_magnitude_mg"] is not None else None,
            sample_count=int(r["sample_count"] or 0),
            packet_count=int(r["packet_count"] or 0),
            is_urgent=bool(r["is_urgent"]),
            ecg_samples=ecg_list,
            ecg_sample_rate=float(r["ecg_sample_rate"]) if "ecg_sample_rate" in keys and r["ecg_sample_rate"] is not None else 250.0,
            ecg_unit=str(r["ecg_unit"]) if "ecg_unit" in keys and r["ecg_unit"] else "normalized",
            is_lead_off=bool(r["is_lead_off"]) if "is_lead_off" in keys and r["is_lead_off"] is not None else False,
            is_saturated=bool(r["is_saturated"]) if "is_saturated" in keys and r["is_saturated"] is not None else False,
            sensor_availability=avail_dict,
            schema_version=str(r["schema_version"]) if "schema_version" in keys and r["schema_version"] else "1.0.0",
            device_uptime_s=int(r["device_uptime_s"]) if "device_uptime_s" in keys and r["device_uptime_s"] is not None else None,
            device_reboot_detected=bool(r["device_reboot_detected"]) if "device_reboot_detected" in keys and r["device_reboot_detected"] is not None else False,
            ecg_sequence_gaps=int(r["ecg_sequence_gaps"]) if "ecg_sequence_gaps" in keys and r["ecg_sequence_gaps"] is not None else 0,
        )

    def get_recent_batches(
        self,
        user_id: int,
        limit: int = 30,
        chronological: bool = True,
    ) -> List[TelemetryObservation]:
        if not isinstance(user_id, int):
            raise ValueError(f"user_id must be an integer, got {type(user_id)}")

        safe_limit = min(max(int(limit), 1), 1000)
        conn = self._get_connection()
        try:
            rows = conn.execute(
                """
                SELECT * FROM telemetry_batches
                WHERE user_id = ?
                ORDER BY start_timestamp DESC, id DESC
                LIMIT ?
                """,
                (user_id, safe_limit),
            ).fetchall()

            obs = [self._row_to_observation(r) for r in rows]
            if chronological:
                obs.reverse()
            return obs
        finally:
            if not isinstance(self._target, sqlite3.Connection):
                conn.close()

    def get_batches_between(
        self,
        user_id: int,
        start_timestamp: float,
        end_timestamp: float,
        limit: int = 1000,
    ) -> List[TelemetryObservation]:
        if not isinstance(user_id, int):
            raise ValueError(f"user_id must be an integer, got {type(user_id)}")

        safe_limit = min(max(int(limit), 1), 5000)
        conn = self._get_connection()
        try:
            rows = conn.execute(
                """
                SELECT * FROM telemetry_batches
                WHERE user_id = ?
                  AND start_timestamp >= ?
                  AND start_timestamp <= ?
                ORDER BY start_timestamp ASC, id ASC
                LIMIT ?
                """,
                (user_id, float(start_timestamp), float(end_timestamp), safe_limit),
            ).fetchall()

            return [self._row_to_observation(r) for r in rows]
        finally:
            if not isinstance(self._target, sqlite3.Connection):
                conn.close()

    def get_session_batches(
        self,
        user_id: int,
        session_id: str,
        limit: int = 1000,
    ) -> List[TelemetryObservation]:
        if not isinstance(user_id, int):
            raise ValueError(f"user_id must be an integer, got {type(user_id)}")

        safe_limit = min(max(int(limit), 1), 5000)
        conn = self._get_connection()
        try:
            rows = conn.execute(
                """
                SELECT * FROM telemetry_batches
                WHERE user_id = ? AND session_id = ?
                ORDER BY sequence_number ASC, id ASC
                LIMIT ?
                """,
                (user_id, str(session_id), safe_limit),
            ).fetchall()

            return [self._row_to_observation(r) for r in rows]
        finally:
            if not isinstance(self._target, sqlite3.Connection):
                conn.close()

    def get_devices(self, user_id: int) -> List[Dict[str, Any]]:
        conn = self._get_connection()
        try:
            rows = conn.execute(
                """
                SELECT device_id, device_name, firmware_version, last_mtu,
                       sensor_availability_json, last_seen_at, created_at
                FROM wearable_devices
                WHERE user_id = ?
                ORDER BY last_seen_at DESC
                """,
                (user_id,),
            ).fetchall()
            out = []
            for r in rows:
                d = dict(r)
                try:
                    d["sensor_availability"] = (
                        json.loads(d.pop("sensor_availability_json"))
                        if d.get("sensor_availability_json")
                        else {}
                    )
                except Exception:
                    d.pop("sensor_availability_json", None)
                    d["sensor_availability"] = {}
                out.append(d)
            return out
        finally:
            if not isinstance(self._target, sqlite3.Connection):
                conn.close()

    def get_sessions(self, user_id: int, limit: int = 20) -> List[Dict[str, Any]]:
        safe_limit = min(max(int(limit), 1), 200)
        conn = self._get_connection()
        try:
            rows = conn.execute(
                """
                SELECT session_id, device_id, started_at, ended_at,
                       firmware_version, negotiated_mtu, total_batches,
                       COALESCE(deduplicated_sample_count, total_samples) AS total_samples,
                       total_samples AS raw_total_samples,
                       sequence_gaps AS raw_sequence_gaps,
                       sequence_gaps, device_reboot_count,
                       status, created_at,
                       COALESCE(integrity_status, 'CLEAN') AS integrity_status,
                       COALESCE(duplicate_packet_count, 0) AS duplicate_packet_count,
                       remediation_metadata_json
                FROM recording_sessions
                WHERE user_id = ?
                ORDER BY ended_at DESC
                LIMIT ?
                """,
                (user_id, safe_limit),
            ).fetchall()
            out = []
            for r in rows:
                d = dict(r)
                raw_meta = d.pop("remediation_metadata_json", None)
                if raw_meta and d.get("integrity_status") == "DUPLICATE_PACKETS_DETECTED":
                    try:
                        parsed = json.loads(raw_meta)
                        if "recomputed_gaps" in parsed:
                            d["sequence_gaps"] = int(parsed["recomputed_gaps"])
                    except Exception:
                        pass
                elif d.get("integrity_status") == "DUPLICATE_PACKETS_DETECTED":
                    d["sequence_gaps"] = max(0, int(d.get("sequence_gaps") or 0) - int(d.get("duplicate_packet_count") or 0))
                d["duplicate_telemetry_detected"] = d.get("integrity_status") == "DUPLICATE_PACKETS_DETECTED"
                out.append(d)
            return out
        finally:
            if not isinstance(self._target, sqlite3.Connection):
                conn.close()

    def get_ingestion_stats(self, user_id: int) -> Dict[str, Any]:
        conn = self._get_connection()
        try:
            row = conn.execute(
                """
                SELECT
                    COUNT(*) AS total_batches,
                    COALESCE(SUM(COALESCE(deduplicated_sample_count, sample_count)), 0) AS total_samples,
                    COALESCE(SUM(sample_count), 0) AS raw_total_samples,
                    COALESCE(SUM(packet_count), 0) AS total_packets,
                    COALESCE(SUM(COALESCE(duplicate_packet_count, 0)), 0) AS duplicate_packet_count,
                    COALESCE(SUM(CASE WHEN is_lead_off = 1 THEN 1 ELSE 0 END), 0) AS lead_off_batches,
                    COALESCE(SUM(CASE WHEN is_saturated = 1 THEN 1 ELSE 0 END), 0) AS saturated_batches,
                    COALESCE(SUM(MAX(0, COALESCE(ecg_sequence_gaps, 0) - COALESCE(duplicate_packet_count, 0))), 0) AS total_sequence_gaps,
                    COALESCE(SUM(COALESCE(ecg_sequence_gaps, 0)), 0) AS raw_total_sequence_gaps,
                    MAX(server_received_timestamp) AS latest_server_ts,
                    MAX(end_timestamp) AS latest_telemetry_ts
                FROM telemetry_batches
                WHERE user_id = ?
                """,
                (user_id,),
            ).fetchone()
            sq_rows = conn.execute(
                """
                SELECT signal_quality, COUNT(*) AS c
                FROM telemetry_batches
                WHERE user_id = ?
                GROUP BY signal_quality
                """,
                (user_id,),
            ).fetchall()
            quality_counts = {r["signal_quality"]: int(r["c"]) for r in sq_rows}
            d = dict(row) if row else {}
            d["quality_breakdown"] = quality_counts
            return d
        finally:
            if not isinstance(self._target, sqlite3.Connection):
                conn.close()

    def apply_retention(
        self,
        user_id: int,
        max_age_days: Optional[float] = None,
        max_batches: Optional[int] = None,
    ) -> int:
        """Delete raw telemetry batches outside retention policy for user_id."""
        deleted = 0
        conn = self._get_connection()
        try:
            with conn:
                if max_age_days is not None and max_age_days >= 0:
                    cutoff = time.time() - (float(max_age_days) * 86400.0)
                    cur = conn.execute(
                        "DELETE FROM telemetry_batches WHERE user_id = ? AND server_received_timestamp < ?",
                        (user_id, cutoff),
                    )
                    deleted += int(cur.rowcount)

                if max_batches is not None and max_batches >= 0:
                    cur = conn.execute(
                        """
                        DELETE FROM telemetry_batches
                        WHERE user_id = ?
                          AND id NOT IN (
                              SELECT id FROM telemetry_batches
                              WHERE user_id = ?
                              ORDER BY start_timestamp DESC, id DESC
                              LIMIT ?
                          )
                        """,
                        (user_id, user_id, int(max_batches)),
                    )
                    deleted += int(cur.rowcount)
            return deleted
        finally:
            if not isinstance(self._target, sqlite3.Connection):
                conn.close()

    def delete_session(self, user_id: int, session_id: str) -> int:
        conn = self._get_connection()
        try:
            with conn:
                cur = conn.execute(
                    "DELETE FROM telemetry_batches WHERE user_id = ? AND session_id = ?",
                    (user_id, session_id),
                )
                conn.execute(
                    "DELETE FROM recording_sessions WHERE user_id = ? AND session_id = ?",
                    (user_id, session_id),
                )
                return int(cur.rowcount)
        finally:
            if not isinstance(self._target, sqlite3.Connection):
                conn.close()

    def delete_all_user_telemetry(self, user_id: int) -> int:
        conn = self._get_connection()
        try:
            with conn:
                cur = conn.execute(
                    "DELETE FROM telemetry_batches WHERE user_id = ?", (user_id,)
                )
                conn.execute(
                    "DELETE FROM recording_sessions WHERE user_id = ?", (user_id,)
                )
                conn.execute(
                    "DELETE FROM wearable_devices WHERE user_id = ?", (user_id,)
                )
                return int(cur.rowcount)
        finally:
            if not isinstance(self._target, sqlite3.Connection):
                conn.close()
