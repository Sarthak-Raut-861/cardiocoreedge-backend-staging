#include "imu_sensor.h"

#include <Arduino.h>
#include <Wire.h>
#include <freertos/FreeRTOS.h>
#include <freertos/task.h>
#include <math.h>

namespace cardiocore {

namespace {
// MPU6050 register map
constexpr uint8_t REG_SMPLRT_DIV   = 0x19;
constexpr uint8_t REG_CONFIG       = 0x1A;
constexpr uint8_t REG_GYRO_CONFIG  = 0x1B;
constexpr uint8_t REG_ACCEL_CONFIG = 0x1C;
constexpr uint8_t REG_ACCEL_XOUT_H = 0x3B; // 6 bytes: AX, AY, AZ
// Intentionally skip 0x41..0x42 (TEMP_OUT_H/L): internal die temp is never read.
constexpr uint8_t REG_GYRO_XOUT_H  = 0x43; // 6 bytes: GX, GY, GZ
constexpr uint8_t REG_PWR_MGMT_1   = 0x6B;
constexpr uint8_t REG_WHO_AM_I     = 0x75;

constexpr float ACCEL_LSB_PER_G    = 16384.0f; // +/-2g range
constexpr float GYRO_LSB_PER_DPS   = 131.0f;   // +/-250 deg/s range
constexpr uint8_t ERROR_RECOVERY_THRESHOLD = 5;

TaskHandle_t g_imu_task_handle = nullptr;
portMUX_TYPE g_imu_mux = portMUX_INITIALIZER_UNLOCKED;

int16_t toInt16BE(uint8_t msb, uint8_t lsb) {
  return static_cast<int16_t>((static_cast<uint16_t>(msb) << 8) | lsb);
}

int16_t clampMgAvoidingSentinel(float val_mg) {
  long rounded = lroundf(val_mg);
  if (rounded >= SENTINEL_INT16_RESERVED) {
    rounded = SENTINEL_INT16_RESERVED - 1;
  } else if (rounded <= INT16_MIN) {
    rounded = INT16_MIN + 1;
  }
  return static_cast<int16_t>(rounded);
}

uint8_t classifyExperimentalActivity(uint16_t motion_intensity_mg) {
  // Experimental threshold heuristic ONLY (not clinically validated).
  if (motion_intensity_mg < 80U) {
    return ACTIVITY_REST;
  }
  if (motion_intensity_mg < 350U) {
    return ACTIVITY_WALKING;
  }
  return ACTIVITY_ACTIVE;
}
} // namespace

ImuSensor::ImuSensor()
    : initialized_(false),
      consecutive_errors_(0),
      latest_sample_{},
      window_stats_{} {
  latest_sample_.valid = false;
  latest_sample_.ax_mg = SENTINEL_INT16_RESERVED;
  latest_sample_.ay_mg = SENTINEL_INT16_RESERVED;
  latest_sample_.az_mg = SENTINEL_INT16_RESERVED;
}

bool ImuSensor::begin() {
  Wire.begin(PIN_I2C_SDA, PIN_I2C_SCL);
  Wire.setClock(I2C_CLOCK_HZ);
  Wire.setTimeOut(20);

  const bool configured = configureDevice();
  initialized_ = configured;
  window_stats_.initialized = configured;
  window_stats_.healthy = configured;

  BaseType_t task_ok = xTaskCreate(
      imuTaskEntry,
      "imu_acq_task",
      3072,
      this,
      3,
      &g_imu_task_handle);
  return task_ok == pdPASS && configured;
}

bool ImuSensor::configureDevice() {
  uint8_t who_am_i = 0;
  if (!readRegisters(REG_WHO_AM_I, 1, &who_am_i)) {
    return false;
  }
  if (who_am_i == 0x00 || who_am_i == 0xFF) {
    return false;
  }

  // Wake device and select PLL with X-axis gyro reference.
  if (!writeRegister(REG_PWR_MGMT_1, 0x01)) {
    return false;
  }
  delay(10);

  // DLPF config ~44 Hz accel / ~42 Hz gyro -> 1 kHz internal base rate.
  if (!writeRegister(REG_CONFIG, 0x03)) {
    return false;
  }
  // Sample rate divider: 1000 / (1 + 19) = 50 Hz.
  if (!writeRegister(REG_SMPLRT_DIV, 19)) {
    return false;
  }
  // Gyroscope full-scale range: +/-250 deg/s (FS_SEL = 0).
  if (!writeRegister(REG_GYRO_CONFIG, 0x00)) {
    return false;
  }
  // Accelerometer full-scale range: +/-2g (AFS_SEL = 0).
  if (!writeRegister(REG_ACCEL_CONFIG, 0x00)) {
    return false;
  }

  consecutive_errors_ = 0;
  return true;
}

void ImuSensor::imuTaskEntry(void* arg) {
  auto* self = static_cast<ImuSensor*>(arg);
  if (self != nullptr) {
    self->acquisitionLoop();
  }
  vTaskDelete(nullptr);
}

void ImuSensor::acquisitionLoop() {
  TickType_t last_wake = xTaskGetTickCount();
  const TickType_t period_ticks = pdMS_TO_TICKS(IMU_SAMPLE_PERIOD_MS);

  for (;;) {
    vTaskDelayUntil(&last_wake, (period_ticks > 0) ? period_ticks : 1);

    ImuSample sample{};
    const bool ok = readAccelAndGyro(sample);
    if (ok) {
      consecutive_errors_ = 0;
      portENTER_CRITICAL(&g_imu_mux);
      latest_sample_ = sample;
      window_stats_.samples_in_window += 1U;
      window_stats_.healthy = true;
      window_stats_.initialized = initialized_;
      portEXIT_CRITICAL(&g_imu_mux);
    } else {
      consecutive_errors_ += 1U;
      bool recovered = false;
      if (consecutive_errors_ >= ERROR_RECOVERY_THRESHOLD) {
        Wire.begin(PIN_I2C_SDA, PIN_I2C_SCL);
        Wire.setClock(I2C_CLOCK_HZ);
        Wire.setTimeOut(20);
        recovered = configureDevice();
        if (recovered) {
          initialized_ = true;
        }
      }

      portENTER_CRITICAL(&g_imu_mux);
      window_stats_.i2c_error_count += 1U;
      window_stats_.healthy = false;
      if (recovered) {
        window_stats_.recovery_count += 1U;
      }
      if (consecutive_errors_ >= ERROR_RECOVERY_THRESHOLD && !recovered) {
        latest_sample_.valid = false;
        latest_sample_.ax_mg = SENTINEL_INT16_RESERVED;
        latest_sample_.ay_mg = SENTINEL_INT16_RESERVED;
        latest_sample_.az_mg = SENTINEL_INT16_RESERVED;
      }
      portEXIT_CRITICAL(&g_imu_mux);
    }
  }
}

bool ImuSensor::readAccelAndGyro(ImuSample& out_sample) {
  uint8_t accel_raw[6]{};
  uint8_t gyro_raw[6]{};

  // Two separate reads explicitly skip TEMP_OUT_H/L (0x41..0x42).
  if (!readRegisters(REG_ACCEL_XOUT_H, 6, accel_raw)) {
    return false;
  }
  if (!readRegisters(REG_GYRO_XOUT_H, 6, gyro_raw)) {
    return false;
  }

  out_sample.timestamp_ms = millis();
  out_sample.valid = true;

  out_sample.raw_ax = toInt16BE(accel_raw[0], accel_raw[1]);
  out_sample.raw_ay = toInt16BE(accel_raw[2], accel_raw[3]);
  out_sample.raw_az = toInt16BE(accel_raw[4], accel_raw[5]);

  out_sample.raw_gx = toInt16BE(gyro_raw[0], gyro_raw[1]);
  out_sample.raw_gy = toInt16BE(gyro_raw[2], gyro_raw[3]);
  out_sample.raw_gz = toInt16BE(gyro_raw[4], gyro_raw[5]);

  const float ax_mg_f = (static_cast<float>(out_sample.raw_ax) * 1000.0f) / ACCEL_LSB_PER_G;
  const float ay_mg_f = (static_cast<float>(out_sample.raw_ay) * 1000.0f) / ACCEL_LSB_PER_G;
  const float az_mg_f = (static_cast<float>(out_sample.raw_az) * 1000.0f) / ACCEL_LSB_PER_G;

  out_sample.ax_mg = clampMgAvoidingSentinel(ax_mg_f);
  out_sample.ay_mg = clampMgAvoidingSentinel(ay_mg_f);
  out_sample.az_mg = clampMgAvoidingSentinel(az_mg_f);

  out_sample.gx_dps = static_cast<float>(out_sample.raw_gx) / GYRO_LSB_PER_DPS;
  out_sample.gy_dps = static_cast<float>(out_sample.raw_gy) / GYRO_LSB_PER_DPS;
  out_sample.gz_dps = static_cast<float>(out_sample.raw_gz) / GYRO_LSB_PER_DPS;

  const float mag_f = sqrtf(ax_mg_f * ax_mg_f + ay_mg_f * ay_mg_f + az_mg_f * az_mg_f);
  const float intensity_f = fabsf(mag_f - 1000.0f);
  out_sample.magnitude_mg = static_cast<uint16_t>(lroundf(mag_f));
  out_sample.motion_intensity_mg = static_cast<uint16_t>(lroundf(intensity_f));
  out_sample.activity_code = classifyExperimentalActivity(out_sample.motion_intensity_mg);

  return true;
}

bool ImuSensor::writeRegister(uint8_t reg, uint8_t value) {
  Wire.beginTransmission(MPU6050_I2C_ADDR);
  Wire.write(reg);
  Wire.write(value);
  return Wire.endTransmission(true) == 0;
}

bool ImuSensor::readRegisters(uint8_t start_reg, uint8_t count, uint8_t* dest) {
  if (dest == nullptr || count == 0) {
    return false;
  }
  Wire.beginTransmission(MPU6050_I2C_ADDR);
  Wire.write(start_reg);
  if (Wire.endTransmission(false) != 0) {
    return false;
  }
  const size_t received = Wire.requestFrom(static_cast<uint8_t>(MPU6050_I2C_ADDR),
                                           static_cast<size_t>(count),
                                           true);
  if (received != count) {
    while (Wire.available() > 0) {
      (void)Wire.read();
    }
    return false;
  }
  for (uint8_t i = 0; i < count; ++i) {
    dest[i] = static_cast<uint8_t>(Wire.read());
  }
  return true;
}

ImuSample ImuSensor::getLatestSample() const {
  ImuSample copy{};
  portENTER_CRITICAL(&g_imu_mux);
  copy = latest_sample_;
  portEXIT_CRITICAL(&g_imu_mux);
  return copy;
}

ImuWindowStats ImuSensor::takeWindowStats() {
  ImuWindowStats snapshot{};
  portENTER_CRITICAL(&g_imu_mux);
  snapshot = window_stats_;
  window_stats_.samples_in_window = 0;
  window_stats_.i2c_error_count = 0;
  window_stats_.recovery_count = 0;
  portEXIT_CRITICAL(&g_imu_mux);
  return snapshot;
}

} // namespace cardiocore
