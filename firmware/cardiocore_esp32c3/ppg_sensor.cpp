#include "ppg_sensor.h"

#if CARDIOCORE_ENABLE_PPG
#include <Arduino.h>
#include <Wire.h>
#include <freertos/FreeRTOS.h>
#include <freertos/task.h>
#endif

namespace cardiocore {

#if CARDIOCORE_ENABLE_PPG
namespace {
constexpr uint8_t REG_FIFO_WR_PTR  = 0x04;
constexpr uint8_t REG_OVF_COUNTER  = 0x05;
constexpr uint8_t REG_FIFO_RD_PTR  = 0x06;
constexpr uint8_t REG_FIFO_DATA    = 0x07;
constexpr uint8_t REG_FIFO_CONFIG  = 0x08;
constexpr uint8_t REG_MODE_CONFIG  = 0x09;
constexpr uint8_t REG_SPO2_CONFIG  = 0x0A;
constexpr uint8_t REG_LED1_PA      = 0x0C;
constexpr uint8_t REG_LED2_PA      = 0x0D;
constexpr uint8_t REG_MULTI_LED_1  = 0x11;
constexpr uint8_t REG_PART_ID      = 0xFF;

TaskHandle_t g_ppg_task_handle = nullptr;

bool writeReg(uint8_t reg, uint8_t val) {
  Wire.beginTransmission(PPG_I2C_ADDR);
  Wire.write(reg);
  Wire.write(val);
  return Wire.endTransmission(true) == 0;
}

bool readRegs(uint8_t reg, uint8_t len, uint8_t* out) {
  Wire.beginTransmission(PPG_I2C_ADDR);
  Wire.write(reg);
  if (Wire.endTransmission(false) != 0) {
    return false;
  }
  if (Wire.requestFrom(static_cast<int>(PPG_I2C_ADDR), static_cast<int>(len)) != len) {
    return false;
  }
  for (uint8_t i = 0; i < len; ++i) {
    out[i] = static_cast<uint8_t>(Wire.read());
  }
  return true;
}
} // namespace
#endif

PpgSensor::PpgSensor()
    : initialized_(false),
      healthy_(false),
      consecutive_errors_(0),
      window_stats_{} {}

bool PpgSensor::begin() {
#if !CARDIOCORE_ENABLE_PPG
  // Keep faulty MAX30100 disconnected and 0x57 I2C bus unpolled until hardware approval.
  initialized_ = false;
  healthy_ = false;
  window_stats_.initialized = false;
  window_stats_.healthy = false;
  return false;
#else
  if (!configureDevice()) {
    initialized_ = false;
    healthy_ = false;
    return false;
  }
  initialized_ = true;
  healthy_ = true;
  window_stats_.initialized = true;
  window_stats_.healthy = true;
  // Priority 2 ensures zero preemption of GPTimer 250 Hz ECG (prio 5) or 50 Hz IMU (prio 3).
  BaseType_t ok = xTaskCreate(ppgTaskEntry, "ppg_acq_task", 3072, this, 2, &g_ppg_task_handle);
  return ok == pdPASS;
#endif
}

#if CARDIOCORE_ENABLE_PPG
bool PpgSensor::configureDevice() {
  uint8_t part_id = 0;
  if (!readRegs(REG_PART_ID, 1, &part_id) || part_id != PPG_PART_ID_MAX30102) {
    return false;
  }
  if (!writeReg(REG_MODE_CONFIG, 0x40)) return false; // Reset
  delay(10);
  if (!writeReg(REG_FIFO_WR_PTR, 0x00)) return false;
  if (!writeReg(REG_OVF_COUNTER, 0x00)) return false;
  if (!writeReg(REG_FIFO_RD_PTR, 0x00)) return false;
  // Sample average=2, rollover enable=1, almost full=17
  if (!writeReg(REG_FIFO_CONFIG, 0x3F)) return false;
  // ADC range 16384 nA (0x60), SR=100 Hz averaged/2 -> 50 Hz (0x04), PW=411us 18-bit (0x03)
  if (!writeReg(REG_SPO2_CONFIG, 0x67)) return false;
  if (!writeReg(REG_LED1_PA, 0x24)) return false; // ~7 mA Red (conservative current limit)
  if (!writeReg(REG_LED2_PA, 0x24)) return false; // ~7 mA IR (prevents USB brownout)
  if (!writeReg(REG_MULTI_LED_1, 0x21)) return false;
  return writeReg(REG_MODE_CONFIG, 0x03); // SpO2 mode (Red + IR)
}

bool PpgSensor::pollFifo() {
  uint8_t ptrs[3]{};
  if (!readRegs(REG_FIFO_WR_PTR, 3, ptrs)) {
    consecutive_errors_++;
    window_stats_.i2c_error_count++;
    if (consecutive_errors_ >= 5U) healthy_ = false;
    return false;
  }
  consecutive_errors_ = 0;
  healthy_ = true;
  const bool ovf = ptrs[1] > 0;
  if (ovf) window_stats_.fifo_overflow_count += ptrs[1];

  int available = static_cast<int>(ptrs[0]) - static_cast<int>(ptrs[2]);
  if (available < 0) available += 32;
  if (available == 0) return true;
  if (available > 16) available = 16;

  uint8_t raw[96]{};
  if (!readRegs(REG_FIFO_DATA, static_cast<uint8_t>(available * 6), raw)) {
    consecutive_errors_++;
    window_stats_.i2c_error_count++;
    return false;
  }

  const uint32_t now_ms = millis();
  for (int i = 0; i < available; ++i) {
    const uint8_t* p = &raw[i * 6];
    const uint32_t red = ((static_cast<uint32_t>(p[0]) << 16) |
                          (static_cast<uint32_t>(p[1]) << 8) |
                          static_cast<uint32_t>(p[2])) & 0x3FFFFUL;
    const uint32_t ir = ((static_cast<uint32_t>(p[3]) << 16) |
                         (static_cast<uint32_t>(p[4]) << 8) |
                         static_cast<uint32_t>(p[5])) & 0x3FFFFUL;
    PpgSample s{};
    s.timestamp_ms = now_ms;
    s.red_raw = red;
    s.ir_raw = ir;
    s.valid = true;
    s.finger_present = (ir >= PPG_FINGER_IR_THRESHOLD);
    s.saturated = (red >= PPG_SATURATION_THRESHOLD || ir >= PPG_SATURATION_THRESHOLD);
    s.fifo_overflow = ovf;
    ring_buffer_.push(s);
    window_stats_.samples_in_window++;
  }
  return true;
}

void PpgSensor::ppgTaskEntry(void* arg) {
  static_cast<PpgSensor*>(arg)->taskLoop();
}

void PpgSensor::taskLoop() {
  for (;;) {
    pollFifo();
    vTaskDelay(pdMS_TO_TICKS(40));
  }
}
#endif

size_t PpgSensor::availableSamples() const {
  return ring_buffer_.available();
}

size_t PpgSensor::popPacketBatch(PpgSample* out_samples, size_t max_count) {
  return ring_buffer_.popBatch(out_samples, max_count);
}

void PpgSensor::getHealth(bool& connected, bool& i2c_fault) const {
  connected = initialized_ && healthy_;
  i2c_fault = initialized_ && !healthy_;
}

PpgWindowStats PpgSensor::takeWindowStats() {
  PpgWindowStats out = window_stats_;
  window_stats_.samples_in_window = 0;
  window_stats_.i2c_error_count = 0;
  window_stats_.fifo_overflow_count = 0;
  return out;
}

uint32_t PpgSensor::overflowCount() const {
  return ring_buffer_.overflowCount();
}

} // namespace cardiocore
