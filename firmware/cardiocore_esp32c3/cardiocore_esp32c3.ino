#include <Arduino.h>

#include "ble_service.h"
#include "config.h"
#include "device_status.h"
#include "ecg_sensor.h"
#include "imu_sensor.h"
#include "ppg_sensor.h"

namespace {

cardiocore::EcgSensor g_ecg_sensor;
cardiocore::ImuSensor g_imu_sensor;
cardiocore::PpgSensor g_ppg_sensor;
cardiocore::CardioCoreBleService g_ble_service;

uint8_t g_ecg_seq = 0;
uint8_t g_ppg_seq = 0;
uint32_t g_last_motion_ms = 0;
uint32_t g_last_diag_ms = 0;
uint32_t g_uptime_s = 0;

void printDiagnosticSummary(
    const cardiocore::BleDiagnostics& ble,
    const cardiocore::EcgWindowStats& ecg,
    const cardiocore::ImuWindowStats& imu,
    uint32_t overflow_count,
    uint32_t dropped_samples,
    const cardiocore::ImuSample& latest_imu) {
  Serial.printf(
      "[DIAG t=%lus] BLE=%s mtu=%u(%s) | ECG=%luHz raw=[%u..%u] LO=%s sat=%lu ovf=%lu drop=%lu jit=%luus(avg=%lu) | IMU=%luHz err=%lu ok=%s mag=%umg | PKT ecg=%lu mot=%lu hb=%lu uni=%lu mtuDrop=%lu\n",
      static_cast<unsigned long>(g_uptime_s),
      ble.connected ? "CONN" : "ADV",
      ble.negotiated_mtu,
      ble.mtu_sufficient_for_ecg ? "OK" : "LOW",
      static_cast<unsigned long>(ecg.samples_in_window),
      ecg.raw_min,
      ecg.raw_max,
      ecg.any_lead_off ? "ON" : "OFF",
      static_cast<unsigned long>(ecg.saturation_count),
      static_cast<unsigned long>(overflow_count),
      static_cast<unsigned long>(dropped_samples),
      static_cast<unsigned long>(ecg.jitter_span_us),
      static_cast<unsigned long>(ecg.avg_period_us),
      static_cast<unsigned long>(imu.samples_in_window),
      static_cast<unsigned long>(imu.i2c_error_count),
      imu.healthy ? "Y" : "N",
      latest_imu.valid ? latest_imu.magnitude_mg : 0,
      static_cast<unsigned long>(ble.tx_ecg_packets),
      static_cast<unsigned long>(ble.tx_motion_packets),
      static_cast<unsigned long>(ble.tx_heartbeat_packets),
      static_cast<unsigned long>(ble.tx_unified_packets),
      static_cast<unsigned long>(ble.dropped_ecg_packets_mtu));
}

} // namespace

void setup() {
  Serial.begin(115200);
  const uint32_t serial_wait_start = millis();
  while (!Serial && (millis() - serial_wait_start) < 1500UL) {
    delay(10);
  }

  Serial.println();
  Serial.println("=== CardioCoreEdge ESP32-C3 Firmware v1.1 (Phase B) ===");
  Serial.printf("Target BLE Name: %s | Service: %s\n",
                cardiocore::BLE_DEVICE_NAME,
                cardiocore::UUID_SERVICE_CARDIOCORE);
  Serial.println("Hardware: ESP32-C3 SuperMini + AD8232 (GPIO0/1/3) + MPU6050 (GPIO6/7 @ 50kHz)");
  Serial.println("Disabled: MAX30100=OFF | SkinTemp=REMOVED | Battery=UNAVAILABLE");
  Serial.println("SAFETY NOTICE: USB-powered ECG testing is BENCH-ONLY (no human electrode contact).");

  const bool imu_ok = g_imu_sensor.begin();
  Serial.printf("[INIT] MPU6050 (0x%02X @ %lu Hz): %s\n",
                cardiocore::MPU6050_I2C_ADDR,
                static_cast<unsigned long>(cardiocore::I2C_CLOCK_HZ),
                imu_ok ? "OK" : "FAILED (task will retry I2C recovery)");

  const bool ecg_ok = g_ecg_sensor.begin();
  Serial.printf("[INIT] AD8232 ECG (250 Hz task + GPTimer): %s\n",
                ecg_ok ? "OK" : "FAILED");

  if (cardiocore::HARDWARE_PPG_ENABLED) {
    const bool ppg_ok = g_ppg_sensor.begin();
    Serial.printf("[INIT] Optical PPG MAX30102 (0x%02X @ %lu Hz): %s\n",
                  cardiocore::PPG_I2C_ADDR,
                  static_cast<unsigned long>(cardiocore::PPG_SAMPLE_RATE_HZ),
                  ppg_ok ? "OK" : "FAILED (disabled until hardware verified)");
  } else {
    Serial.println("[INIT] Optical PPG: DISABLED BY DEFAULT (MAX30100 fault guard)");
  }

  const bool ble_ok = g_ble_service.begin();
  Serial.printf("[INIT] NimBLE GATT v1.1.0 server: %s\n",
                ble_ok ? "ADVERTISING" : "FAILED");

  const uint32_t now_ms = millis();
  g_last_motion_ms = now_ms;
  g_last_diag_ms = now_ms;
}

void loop() {
  const uint32_t now_ms = millis();

  // 1. Drain 25-sample ECG batches (100 ms / 10 Hz) regardless of BLE state so
  //    acquisition and ring-buffer health operate independently of BLE clients.
  cardiocore::EcgSample batch[cardiocore::ECG_SAMPLES_PER_PACKET]{};
  while (g_ecg_sensor.availableSamples() >= cardiocore::ECG_SAMPLES_PER_PACKET) {
    if (g_ecg_sensor.popPacketBatch(batch, cardiocore::ECG_SAMPLES_PER_PACKET) ==
        cardiocore::ECG_SAMPLES_PER_PACKET) {
      g_ble_service.sendEcgBatch(
          batch[0].timestamp_ms,
          g_ecg_seq++,
          batch,
          cardiocore::ECG_SAMPLES_PER_PACKET);
    } else {
      break;
    }
  }

  // 2. Drain optional PPG optical batches when HARDWARE_PPG_ENABLED is explicitly compiled in.
  if (cardiocore::HARDWARE_PPG_ENABLED) {
    cardiocore::PpgSample ppg_batch[cardiocore::PPG_SAMPLES_PER_PACKET]{};
    while (g_ppg_sensor.availableSamples() >= cardiocore::PPG_SAMPLES_PER_PACKET) {
      if (g_ppg_sensor.popPacketBatch(ppg_batch, cardiocore::PPG_SAMPLES_PER_PACKET) ==
          cardiocore::PPG_SAMPLES_PER_PACKET) {
        bool ppg_conn = false;
        bool ppg_err = false;
        g_ppg_sensor.getHealth(ppg_conn, ppg_err);
        g_ble_service.sendPpgBatch(
            ppg_batch[0].timestamp_ms,
            g_ppg_seq++,
            ppg_batch,
            cardiocore::PPG_SAMPLES_PER_PACKET,
            ppg_conn,
            ppg_err);
      } else {
        break;
      }
    }
  }

  // 3. Dispatch Motion notifications at 5 Hz (every 200 ms).
  if ((now_ms - g_last_motion_ms) >= cardiocore::MOTION_NOTIFY_PERIOD_MS) {
    g_last_motion_ms += cardiocore::MOTION_NOTIFY_PERIOD_MS;
    if ((now_ms - g_last_motion_ms) >= cardiocore::MOTION_NOTIFY_PERIOD_MS) {
      g_last_motion_ms = now_ms; // Resync if loop lagged
    }
    const cardiocore::ImuSample imu = g_imu_sensor.getLatestSample();
    (void)g_ble_service.sendMotion(now_ms, imu);
  }

  // 3. Dispatch 1 Hz Heartbeat, Unified Telemetry, advertising check, and Serial diag.
  if ((now_ms - g_last_diag_ms) >= cardiocore::SERIAL_DIAG_PERIOD_MS) {
    g_last_diag_ms += cardiocore::SERIAL_DIAG_PERIOD_MS;
    if ((now_ms - g_last_diag_ms) >= cardiocore::SERIAL_DIAG_PERIOD_MS) {
      g_last_diag_ms = now_ms;
    }
    g_uptime_s += 1U;

    g_ble_service.ensureAdvertising();

    bool ecg_active = false;
    bool ecg_lo = false;
    bool ecg_sat = false;
    g_ecg_sensor.getCurrentHealth(ecg_active, ecg_lo, ecg_sat);
    const cardiocore::ImuSample imu = g_imu_sensor.getLatestSample();

    (void)g_ble_service.sendHeartbeat(
        now_ms,
        g_uptime_s,
        ecg_active,
        ecg_lo,
        ecg_sat,
        imu.valid);

    (void)g_ble_service.sendUnified(
        now_ms,
        ecg_active,
        ecg_lo,
        ecg_sat,
        imu);

    const cardiocore::EcgWindowStats ecg_stats = g_ecg_sensor.takeWindowStats();
    const cardiocore::ImuWindowStats imu_stats = g_imu_sensor.takeWindowStats();
    const cardiocore::BleDiagnostics ble_diag = g_ble_service.getDiagnostics();

    printDiagnosticSummary(
        ble_diag,
        ecg_stats,
        imu_stats,
        g_ecg_sensor.overflowCount(),
        g_ecg_sensor.droppedSampleCount(),
        imu);
  }

  delay(2);
}
