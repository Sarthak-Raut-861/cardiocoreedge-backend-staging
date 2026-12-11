"""
CardioCore - Phase 6C.2 Pipeline Integration & Latency Measurement
Tests the complete end-to-end software telemetry pipeline from simulated ESP32-S3
packets through FastAPI endpoint handlers, SQLite persistence, windowing, Welford assimilation,
replay protection, and Digital Twin current state query.
"""

import sys
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))
WEB = ROOT / "web"
if str(WEB) not in sys.path:
    sys.path.insert(0, str(WEB))

import server
from telemetry.processor import TelemetryProcessor
from telemetry.repository import TelemetryRepository


def run_pipeline_validation():
    print("=" * 70)
    print("CARDIOCORE PHASE 6C.2 END-TO-END PIPELINE VALIDATION & BENCHMARK")
    print("=" * 70)

    # 1. Setup authenticated session and patient profile
    test_email = f"hw_patient_{uuid.uuid4().hex[:8]}@cardiocore.io"
    user_res = server.signup(server.SignupIn(
        name="Hardware Validation Patient",
        email=test_email,
        password="Password123!"
    ))
    auth = f"Bearer {user_res['token']}"
    user = server.current_user(auth)
    user_id = user["id"]
    print(f"[PASS] Authenticated user session established: User ID {user_id} ({test_email})")

    # Save baseline clinical questionnaire profile
    profile_in = server.ProfileIn(
        age=48, sex="male", height_cm=176.0, weight_kg=76.5,
        waist_cm=86.0, hip_cm=101.0, ethnicity="other",
        diabetic=False, high_chol=False, hypertension=False,
        clot=False, thyroid=False, family_history=False,
    )
    server.save_profile(profile_in, authorization=auth)
    print("[PASS] Clinical profile saved (Age 48, Male, BMI 24.7, Non-diabetic)")

    # 2. Prepare realistic simulated ESP32-S3 wearable telemetry batch
    # 250 Hz MAX30003 ECG + MAX30102 HR/SpO2 + MAX30205 Temp + MPU6050 Motion
    now = time.time()
    batch1 = server.TelemetryBatchIn(
        batchId=f"batch-s3-{uuid.uuid4().hex[:8]}",
        deviceId="CardioCore Edge-S3-HW01",
        sessionId="sess-hw-001",
        sequenceNumber=1,
        startTimestamp=now - 2.0,
        endTimestamp=now - 1.0,
        signalQuality="GOOD",
        heartRate=73.5,
        hrv=48.2,
        spo2=98.5,
        temperature=36.65,
        sampleCount=250,
        packetCount=10,
    )
    batch2 = server.TelemetryBatchIn(
        batchId=f"batch-s3-{uuid.uuid4().hex[:8]}",
        deviceId="CardioCore Edge-S3-HW01",
        sessionId="sess-hw-001",
        sequenceNumber=2,
        startTimestamp=now - 1.0,
        endTimestamp=now,
        signalQuality="GOOD",
        heartRate=74.2,
        hrv=47.8,
        spo2=98.4,
        temperature=36.68,
        sampleCount=250,
        packetCount=10,
    )

    # 3. Telemetry Ingestion Benchmark
    t0 = time.perf_counter()
    res1 = server.ingest_telemetry_batch(batch1, authorization=auth)
    res2 = server.ingest_telemetry_batch(batch2, authorization=auth)
    t_ingest = (time.perf_counter() - t0) * 1000
    assert res1["status"] == "ACK" and res1["sequenceNumber"] == 1
    assert res2["status"] == "ACK" and res2["sequenceNumber"] == 2
    assert res1["duplicate"] is False and res2["duplicate"] is False
    print(f"[PASS] Ingestion Handler: 2 batches (500 samples @ 250Hz) accepted in {t_ingest:.2f} ms ({t_ingest/2:.2f} ms/batch)")

    # 4. Duplicate Ingestion Protection
    t_dup0 = time.perf_counter()
    res_dup = server.ingest_telemetry_batch(batch1, authorization=auth)
    t_dup = (time.perf_counter() - t_dup0) * 1000
    assert res_dup["status"] == "ACK"
    assert res_dup["duplicate"] is True
    print(f"[PASS] Ingestion Duplicate Protection: Re-submitted batch identified as duplicate in {t_dup:.2f} ms")

    # 5. Telemetry Processing & Feature Extraction Benchmark
    with server.db() as conn:
        processor = TelemetryProcessor(TelemetryRepository(conn))
        t1 = time.perf_counter()
        windows = processor.process_range(user_id=user_id, start_timestamp=now - 300, end_timestamp=now + 10, window_size_seconds=300)
        t_proc = (time.perf_counter() - t1) * 1000
        assert len(windows) >= 1
        w = windows[0]
        assert w.total_observation_count >= 2
        assert w.heart_rate is not None and 70 < w.heart_rate.mean < 80
        assert w.temperature is None
        print(f"[PASS] Telemetry Processor: Window features extracted ({w.total_observation_count} obs, HR={w.heart_rate.mean:.1f} bpm) in {t_proc:.2f} ms")

    # 6. Baseline Assimilation Benchmark
    t2 = time.perf_counter()
    assim_res = server.assimilate_telemetry(body={"window": 300}, authorization=auth)
    t_assimilate = (time.perf_counter() - t2) * 1000
    assert assim_res["ok"] is True
    assert assim_res["processed_windows"] >= 1
    assert assim_res["assimilated_count"] >= 1
    print(f"[PASS] Baseline Assimilation: {assim_res['processed_windows']} window processed ({assim_res['assimilated_count']} newly assimilated) in {t_assimilate:.2f} ms")

    # 7. Assimilation Replay Protection Test
    t3 = time.perf_counter()
    assim_dup = server.assimilate_telemetry(body={"window": 300}, authorization=auth)
    t_dup_assim = (time.perf_counter() - t3) * 1000
    assert assim_dup["ok"] is True
    assert assim_dup["assimilated_count"] == 0
    assert assim_dup["results"][0]["assimilated"] is False
    assert assim_dup["results"][0]["already_assimilated"] is True
    print(f"[PASS] Assimilation Replay Protection: Re-assimilate resulted in 0 newly assimilated windows in {t_dup_assim:.2f} ms (already_assimilated=True)")

    # 8. GET /api/twin/current Query Benchmark
    t4 = time.perf_counter()
    cur_twin = server.get_current_twin_state(authorization=auth)
    t_query = (time.perf_counter() - t4) * 1000
    assert cur_twin["ok"] is True
    assert cur_twin["twin_state"] is not None
    assert cur_twin["baseline"] is not None
    updated_at = cur_twin.get("updated_at")
    assert updated_at is not None
    time_diff_sec = time.time() - updated_at
    freshness = "LIVE" if time_diff_sec < 60 else "RECENT" if time_diff_sec < 300 else "STALE"
    print(f"[PASS] Authoritative Twin State Query: Fetched in {t_query:.2f} ms")
    print(f"  - Derived Mobile Freshness: {freshness} (updated {time_diff_sec:.2f}s ago)")
    print(f"  - Phenotype Cluster: {cur_twin['twin_state'].get('cluster', 'N/A')}")
    print(f"  - CVD Adaptation Score: {cur_twin['twin_state'].get('cvd_score', 'N/A'):.2f}")
    print(f"  - Thrombosis Risk Index (CTR): {cur_twin['twin_state'].get('ctr', 'N/A')}")
    print(f"  - Medical Boundary: \"{cur_twin.get('disclaimer', '')}\"")

    # Latency Breakdown
    total_pipeline_ms = t_ingest + t_proc + t_assimilate + t_query
    print("\n" + "=" * 70)
    print("MEASURED END-TO-END SOFTWARE PIPELINE LATENCIES:")
    print(f"  * Batch Ingestion Handler (POST /api/telemetry/batch): {t_ingest:.2f} ms")
    print(f"  * Window Processing & Feature Extraction:             {t_proc:.2f} ms")
    print(f"  * Digital Twin Assimilation (POST /api/twin/assimilate):{t_assimilate:.2f} ms")
    print(f"  * Authoritative Twin State (GET /api/twin/current):     {t_query:.2f} ms")
    print(f"  -----------------------------------------------------------------")
    print(f"  * Total End-to-End Pipeline Execution Time:            {total_pipeline_ms:.2f} ms")
    print("=" * 70)


if __name__ == "__main__":
    run_pipeline_validation()
