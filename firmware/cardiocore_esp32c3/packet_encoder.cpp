#include "packet_encoder.h"

namespace cardiocore {

void writeUint16LE(uint8_t* dst, uint16_t val) {
  dst[0] = static_cast<uint8_t>(val & 0xFFU);
  dst[1] = static_cast<uint8_t>((val >> 8) & 0xFFU);
}

void writeInt16LE(uint8_t* dst, int16_t val) {
  writeUint16LE(dst, static_cast<uint16_t>(val));
}

void writeUint32LE(uint8_t* dst, uint32_t val) {
  dst[0] = static_cast<uint8_t>(val & 0xFFUL);
  dst[1] = static_cast<uint8_t>((val >> 8) & 0xFFUL);
  dst[2] = static_cast<uint8_t>((val >> 16) & 0xFFUL);
  dst[3] = static_cast<uint8_t>((val >> 24) & 0xFFUL);
}

size_t encodeHeartbeatPacket(
    uint8_t* out_buf,
    size_t out_capacity,
    uint32_t timestamp_ms,
    uint32_t uptime_s,
    uint16_t fw_version,
    bool ecg_active,
    bool ecg_lead_off,
    bool ecg_saturated,
    bool imu_active) {
  if (out_buf == nullptr || out_capacity < PACKET_SIZE_HEARTBEAT) {
    return 0;
  }

  uint8_t status_flags = 0;
  if (ecg_active) {
    status_flags |= HB_FLAG_ECG_ACTIVE;
  }
  if (ecg_lead_off) {
    status_flags |= HB_FLAG_ECG_LEAD_OFF;
  }
  if (ecg_saturated) {
    status_flags |= HB_FLAG_ECG_SATURATED;
  }
  if (imu_active) {
    status_flags |= HB_FLAG_IMU_ACTIVE;
  }
  // SpO2 (0x10) and Battery (0x20) bits remain 0 in Phase B.

  writeUint32LE(&out_buf[0], timestamp_ms);
  writeUint32LE(&out_buf[4], uptime_s);
  writeUint16LE(&out_buf[8], fw_version);
  out_buf[10] = status_flags;
  out_buf[11] = SENTINEL_BATTERY_UNAVAILABLE; // 0xFF: no battery measurement hardware

  return PACKET_SIZE_HEARTBEAT;
}

size_t encodeEcgPacket(
    uint8_t* out_buf,
    size_t out_capacity,
    uint32_t timestamp_ms,
    uint8_t sequence,
    const EcgSample* samples,
    size_t sample_count) {
  if (out_buf == nullptr || samples == nullptr ||
      out_capacity < PACKET_SIZE_ECG ||
      sample_count != ECG_SAMPLES_PER_PACKET) {
    return 0;
  }

  bool any_lead_off = false;
  bool any_saturated = false;
  for (size_t i = 0; i < sample_count; ++i) {
    if (samples[i].lead_off_any) {
      any_lead_off = true;
    }
    if (samples[i].saturated) {
      any_saturated = true;
    }
  }

  // Conservative Phase B quality: POOR on saturation, else UNKNOWN (never GOOD).
  uint8_t sqi_flags = any_saturated ? ECG_SQI_POOR : ECG_SQI_UNKNOWN;
  sqi_flags |= ECG_SQI_FLAG_CENTERED_ADC; // Bit 4: int16 centered ADC counts
  if (any_lead_off) {
    sqi_flags |= ECG_SQI_FLAG_LEAD_OFF; // Bit 2
  }
  if (any_saturated) {
    sqi_flags |= ECG_SQI_FLAG_SATURATED; // Bit 3
  }

  writeUint32LE(&out_buf[0], timestamp_ms);
  out_buf[4] = sequence;
  out_buf[5] = sqi_flags;

  for (size_t i = 0; i < sample_count; ++i) {
    // Preserve raw/centered values verbatim even when lead-off or saturated.
    writeInt16LE(&out_buf[6 + i * 2U], samples[i].centered_adc);
  }

  return PACKET_SIZE_ECG;
}

size_t encodeMotionPacket(
    uint8_t* out_buf,
    size_t out_capacity,
    uint32_t timestamp_ms,
    const ImuSample& imu_sample) {
  if (out_buf == nullptr || out_capacity < PACKET_SIZE_MOTION) {
    return 0;
  }

  writeUint32LE(&out_buf[0], timestamp_ms);
  if (imu_sample.valid) {
    writeInt16LE(&out_buf[4], imu_sample.ax_mg);
    writeInt16LE(&out_buf[6], imu_sample.ay_mg);
    writeInt16LE(&out_buf[8], imu_sample.az_mg);
    out_buf[10] = imu_sample.activity_code;
  } else {
    writeInt16LE(&out_buf[4], SENTINEL_INT16_RESERVED);
    writeInt16LE(&out_buf[6], SENTINEL_INT16_RESERVED);
    writeInt16LE(&out_buf[8], SENTINEL_INT16_RESERVED);
    out_buf[10] = ACTIVITY_REST;
  }

  return PACKET_SIZE_MOTION;
}

size_t encodeUnifiedPacket(
    uint8_t* out_buf,
    size_t out_capacity,
    uint32_t timestamp_ms,
    bool ecg_active,
    bool ecg_lead_off,
    bool ecg_saturated,
    const ImuSample& imu_sample) {
  if (out_buf == nullptr || out_capacity < PACKET_SIZE_UNIFIED) {
    return 0;
  }

  uint16_t validity_flags = 0;
  if (ecg_active && !ecg_lead_off) {
    validity_flags |= VALID_FLAG_ECG_CHANNEL;
  }
  if (imu_sample.valid) {
    validity_flags |= VALID_FLAG_MOTION_CHANNEL;
  }
  if (ecg_lead_off) {
    validity_flags |= VALID_FLAG_ECG_LEAD_OFF;
  }
  if (ecg_saturated) {
    validity_flags |= VALID_FLAG_ECG_SATURATED;
  }
  // HR (0x0002), HRV (0x0004), SpO2 (0x0008), Battery (0x0020) stay 0 in Phase B.

  const uint8_t sqi = ecg_saturated ? ECG_SQI_POOR : ECG_SQI_UNKNOWN;

  writeUint32LE(&out_buf[0], timestamp_ms);
  out_buf[4] = 0; // HR unavailable in Phase B
  out_buf[5] = 0; // HRV unavailable in Phase B
  out_buf[6] = 0; // SpO2 disabled (MAX30100 disconnected)
  writeInt16LE(&out_buf[7], SENTINEL_INT16_RESERVED); // Deprecated temp reserved (0x7FFF)

  if (imu_sample.valid) {
    writeInt16LE(&out_buf[9], imu_sample.ax_mg);
    writeInt16LE(&out_buf[11], imu_sample.ay_mg);
    writeInt16LE(&out_buf[13], imu_sample.az_mg);
  } else {
    writeInt16LE(&out_buf[9], SENTINEL_INT16_RESERVED);
    writeInt16LE(&out_buf[11], SENTINEL_INT16_RESERVED);
    writeInt16LE(&out_buf[13], SENTINEL_INT16_RESERVED);
  }

  out_buf[15] = SENTINEL_BATTERY_UNAVAILABLE; // 0xFF: no battery ADC
  out_buf[16] = sqi;
  writeUint16LE(&out_buf[17], validity_flags);

  return PACKET_SIZE_UNIFIED;
}

size_t encodePpgRawBatchPacket(
    uint8_t* out_buf,
    size_t out_capacity,
    uint32_t timestamp_ms,
    uint8_t sequence,
    uint8_t sample_rate_hz,
    const PpgSample* samples,
    size_t sample_count,
    bool sensor_connected,
    bool i2c_fault) {
  if (out_buf == nullptr || samples == nullptr ||
      out_capacity < PACKET_SIZE_PPG_RAW ||
      sample_count != PPG_SAMPLES_PER_PACKET) {
    return 0;
  }

  bool any_finger = false;
  bool any_sat = false;
  bool any_ovf = false;
  for (size_t i = 0; i < sample_count; ++i) {
    if (samples[i].finger_present) any_finger = true;
    if (samples[i].saturated) any_sat = true;
    if (samples[i].fifo_overflow) any_ovf = true;
  }

  uint8_t ppg_flags = any_sat ? ECG_SQI_POOR : ECG_SQI_UNKNOWN;
  if (any_finger) ppg_flags |= PPG_FLAG_FINGER_PRESENT;
  if (any_sat) ppg_flags |= PPG_FLAG_SATURATED;
  if (any_ovf) ppg_flags |= PPG_FLAG_FIFO_OVERFLOW;
  if (sensor_connected) ppg_flags |= PPG_FLAG_SENSOR_CONNECTED;
  if (i2c_fault) ppg_flags |= PPG_FLAG_I2C_FAULT;
  // PPG_FLAG_CALIBRATED (0x20) always remains 0 until validated hardware calibration.

  writeUint32LE(&out_buf[0], timestamp_ms);
  out_buf[4] = sequence;
  out_buf[5] = ppg_flags;
  out_buf[6] = sample_rate_hz;
  out_buf[7] = static_cast<uint8_t>(sample_count);

  for (size_t i = 0; i < sample_count; ++i) {
    const uint32_t red_val = samples[i].valid ? samples[i].red_raw : SENTINEL_PPG_UNAVAILABLE;
    const uint32_t ir_val = samples[i].valid ? samples[i].ir_raw : SENTINEL_PPG_UNAVAILABLE;
    writeUint32LE(&out_buf[8 + i * 8U], red_val);
    writeUint32LE(&out_buf[8 + i * 8U + 4U], ir_val);
  }

  return PACKET_SIZE_PPG_RAW;
}

} // namespace cardiocore
