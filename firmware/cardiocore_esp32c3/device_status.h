#ifndef CARDIOCORE_DEVICE_STATUS_H
#define CARDIOCORE_DEVICE_STATUS_H

#include <stdint.h>

namespace cardiocore {

struct EcgSample {
  uint32_t timestamp_ms;
  uint16_t raw_adc;       // 0..4095 (12-bit unsigned)
  int16_t centered_adc;   // raw_adc - 2048 (-2048..2047)
  bool lead_off_plus;     // GPIO 1 (LO+)
  bool lead_off_minus;    // GPIO 3 (LO-)
  bool lead_off_any;      // LO+ || LO-
  bool saturated;         // raw_adc <= 0 || raw_adc >= 4095
  bool near_rail;         // raw_adc <= 40 || raw_adc >= 4055
};

struct ImuSample {
  uint32_t timestamp_ms;
  bool valid;
  int16_t raw_ax;
  int16_t raw_ay;
  int16_t raw_az;
  int16_t raw_gx;
  int16_t raw_gy;
  int16_t raw_gz;
  int16_t ax_mg;
  int16_t ay_mg;
  int16_t az_mg;
  float gx_dps;
  float gy_dps;
  float gz_dps;
  uint16_t magnitude_mg;
  uint16_t motion_intensity_mg;
  uint8_t activity_code; // Experimental threshold classification only
};

struct PpgSample {
  uint32_t timestamp_ms;
  uint32_t red_raw;       // 18-bit unsigned (0..262143) or 0xFFFFFFFF sentinel
  uint32_t ir_raw;        // 18-bit unsigned (0..262143) or 0xFFFFFFFF sentinel
  bool valid;
  bool finger_present;
  bool saturated;
  bool fifo_overflow;
};

struct PpgWindowStats {
  uint32_t samples_in_window;
  uint32_t i2c_error_count;
  uint32_t fifo_overflow_count;
  bool initialized;
  bool healthy;
};

struct EcgWindowStats {
  uint32_t samples_in_window;
  uint16_t raw_min;
  uint16_t raw_max;
  bool any_lead_off;
  uint32_t lead_off_samples;
  uint32_t saturation_count;
  uint32_t near_rail_count;
  uint32_t min_period_us;
  uint32_t max_period_us;
  uint32_t avg_period_us;
  uint32_t jitter_span_us;
  uint32_t timer_missed_ticks;
};

struct ImuWindowStats {
  uint32_t samples_in_window;
  uint32_t i2c_error_count;
  uint32_t recovery_count;
  bool initialized;
  bool healthy;
};

struct BleDiagnostics {
  bool connected;
  uint16_t negotiated_mtu;
  bool mtu_sufficient_for_ecg;
  bool sub_heartbeat;
  bool sub_ecg;
  bool sub_ppg;
  bool sub_motion;
  bool sub_unified;
  uint32_t tx_heartbeat_packets;
  uint32_t tx_ecg_packets;
  uint32_t tx_ppg_packets;
  uint32_t tx_motion_packets;
  uint32_t tx_unified_packets;
  uint32_t dropped_ecg_packets_mtu;
  uint32_t dropped_ppg_packets_mtu;
  uint32_t failed_notify_count;
};

} // namespace cardiocore

#endif // CARDIOCORE_DEVICE_STATUS_H
