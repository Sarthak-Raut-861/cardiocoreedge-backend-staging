#include "ecg_sensor.h"

#include <Arduino.h>
#include <esp_timer.h>
#include <freertos/FreeRTOS.h>
#include <freertos/task.h>

namespace cardiocore {

namespace {
TaskHandle_t g_ecg_task_handle = nullptr;
hw_timer_t* g_ecg_timer = nullptr;
portMUX_TYPE g_ecg_stats_mux = portMUX_INITIALIZER_UNLOCKED;

void ARDUINO_ISR_ATTR onEcgSampleTimer() {
  BaseType_t higher_priority_task_woken = pdFALSE;
  if (g_ecg_task_handle != nullptr) {
    vTaskNotifyGiveFromISR(g_ecg_task_handle, &higher_priority_task_woken);
  }
  if (higher_priority_task_woken == pdTRUE) {
    portYIELD_FROM_ISR();
  }
}

EcgWindowStats makeEmptyWindowStats() {
  EcgWindowStats s{};
  s.raw_min = ECG_ADC_MAX_RAW;
  s.raw_max = ECG_ADC_MIN_RAW;
  s.min_period_us = UINT32_MAX;
  return s;
}
} // namespace

EcgSensor::EcgSensor()
    : initialized_(false),
      last_sample_us_(0),
      latest_lead_off_(false),
      latest_saturated_(false),
      window_stats_(makeEmptyWindowStats()) {}

bool EcgSensor::begin() {
  if (initialized_) {
    return true;
  }

  buffer_.reset();
  last_sample_us_ = 0;
  latest_lead_off_ = false;
  latest_saturated_ = false;
  window_stats_ = makeEmptyWindowStats();

  // Configure verified AD8232 GPIOs.
  pinMode(PIN_ECG_LO_PLUS, INPUT);
  pinMode(PIN_ECG_LO_MINUS, INPUT);

  // Configure 12-bit ADC attenuation for 0..3.3V ESP32-C3 input range.
  analogReadResolution(ECG_ADC_BITS);
  analogSetPinAttenuation(PIN_ECG_OUTPUT, ADC_11db);

  // Dedicated FreeRTOS acquisition task (single-core ESP32-C3: priority 4 sits
  // cleanly above Arduino loop priority 1 without starving NimBLE controller).
  BaseType_t task_ok = xTaskCreate(
      ecgTaskEntry,
      "ecg_acq_task",
      3072,
      this,
      4,
      &g_ecg_task_handle);
  if (task_ok != pdPASS || g_ecg_task_handle == nullptr) {
    return false;
  }

  // Arduino-ESP32 v3 GPTimer API: 1 MHz tick -> 4000 ticks = 250 Hz.
  g_ecg_timer = timerBegin(1000000UL);
  if (g_ecg_timer == nullptr) {
    vTaskDelete(g_ecg_task_handle);
    g_ecg_task_handle = nullptr;
    return false;
  }

  timerAttachInterrupt(g_ecg_timer, &onEcgSampleTimer);
  timerAlarm(g_ecg_timer, ECG_SAMPLE_PERIOD_US, true, 0);

  initialized_ = true;
  return true;
}

void EcgSensor::ecgTaskEntry(void* arg) {
  auto* self = static_cast<EcgSensor*>(arg);
  if (self != nullptr) {
    self->acquisitionLoop();
  }
  vTaskDelete(nullptr);
}

void EcgSensor::acquisitionLoop() {
  for (;;) {
    // Block until hardware timer notification arrives (no polling loop, no ADC inside ISR).
    const uint32_t pending_ticks = ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(100));
    if (pending_ticks == 0) {
      continue;
    }
    if (pending_ticks > 1) {
      portENTER_CRITICAL(&g_ecg_stats_mux);
      window_stats_.timer_missed_ticks += (pending_ticks - 1U);
      portEXIT_CRITICAL(&g_ecg_stats_mux);
    }
    sampleOnce();
  }
}

void EcgSensor::sampleOnce() {
  const uint64_t now_us = static_cast<uint64_t>(esp_timer_get_time());
  const uint32_t ts_ms = millis();

  // Perform ADC and GPIO reads strictly in task context.
  int raw_read = analogRead(PIN_ECG_OUTPUT);
  if (raw_read < 0) {
    raw_read = 0;
  } else if (raw_read > ECG_ADC_MAX_RAW) {
    raw_read = ECG_ADC_MAX_RAW;
  }

  const uint16_t raw_adc = static_cast<uint16_t>(raw_read);
  const int16_t centered =
      static_cast<int16_t>(static_cast<int32_t>(raw_adc) - ECG_ADC_CENTER_OFFSET);

  const bool lo_plus = (digitalRead(PIN_ECG_LO_PLUS) == HIGH);
  const bool lo_minus = (digitalRead(PIN_ECG_LO_MINUS) == HIGH);
  const bool lo_any = lo_plus || lo_minus;
  const bool saturated = (raw_adc <= ECG_ADC_MIN_RAW) || (raw_adc >= ECG_ADC_MAX_RAW);
  const bool near_rail =
      (raw_adc <= ECG_ADC_NEAR_RAIL_LOW) || (raw_adc >= ECG_ADC_NEAR_RAIL_HIGH);

  EcgSample sample{};
  sample.timestamp_ms = ts_ms;
  sample.raw_adc = raw_adc;
  sample.centered_adc = centered;
  sample.lead_off_plus = lo_plus;
  sample.lead_off_minus = lo_minus;
  sample.lead_off_any = lo_any;
  sample.saturated = saturated;
  sample.near_rail = near_rail;

  // Preserve raw sample even if lead-off or saturated; do NOT overwrite with zeros.
  (void)buffer_.push(sample);

  uint32_t dt_us = 0;
  if (last_sample_us_ > 0 && now_us >= last_sample_us_) {
    const uint64_t diff = now_us - last_sample_us_;
    dt_us = (diff > UINT32_MAX) ? UINT32_MAX : static_cast<uint32_t>(diff);
  }
  last_sample_us_ = now_us;

  portENTER_CRITICAL(&g_ecg_stats_mux);
  latest_lead_off_ = lo_any;
  latest_saturated_ = saturated;

  window_stats_.samples_in_window += 1U;
  if (raw_adc < window_stats_.raw_min) {
    window_stats_.raw_min = raw_adc;
  }
  if (raw_adc > window_stats_.raw_max) {
    window_stats_.raw_max = raw_adc;
  }
  if (lo_any) {
    window_stats_.any_lead_off = true;
    window_stats_.lead_off_samples += 1U;
  }
  if (saturated) {
    window_stats_.saturation_count += 1U;
  }
  if (near_rail) {
    window_stats_.near_rail_count += 1U;
  }
  if (dt_us > 0) {
    if (dt_us < window_stats_.min_period_us) {
      window_stats_.min_period_us = dt_us;
    }
    if (dt_us > window_stats_.max_period_us) {
      window_stats_.max_period_us = dt_us;
    }
    window_stats_.avg_period_us += dt_us; // Divided when window is read
  }
  portEXIT_CRITICAL(&g_ecg_stats_mux);
}

size_t EcgSensor::popPacketBatch(EcgSample* out_samples, size_t count) {
  return buffer_.popBatch(out_samples, count);
}

EcgWindowStats EcgSensor::takeWindowStats() {
  EcgWindowStats snapshot{};
  portENTER_CRITICAL(&g_ecg_stats_mux);
  snapshot = window_stats_;
  window_stats_ = makeEmptyWindowStats();
  portEXIT_CRITICAL(&g_ecg_stats_mux);

  if (snapshot.samples_in_window == 0) {
    snapshot.raw_min = 0;
    snapshot.raw_max = 0;
    snapshot.min_period_us = 0;
    snapshot.max_period_us = 0;
    snapshot.avg_period_us = 0;
    snapshot.jitter_span_us = 0;
  } else {
    const uint32_t intervals =
        (snapshot.samples_in_window > 1) ? (snapshot.samples_in_window - 1U) : 1U;
    snapshot.avg_period_us = snapshot.avg_period_us / intervals;
    if (snapshot.min_period_us == UINT32_MAX || snapshot.max_period_us < snapshot.min_period_us) {
      snapshot.min_period_us = 0;
      snapshot.jitter_span_us = 0;
    } else {
      snapshot.jitter_span_us = snapshot.max_period_us - snapshot.min_period_us;
    }
  }
  return snapshot;
}

void EcgSensor::getCurrentHealth(bool& active, bool& lead_off, bool& saturated) const {
  portENTER_CRITICAL(&g_ecg_stats_mux);
  active = initialized_;
  lead_off = latest_lead_off_;
  saturated = latest_saturated_;
  portEXIT_CRITICAL(&g_ecg_stats_mux);
}

} // namespace cardiocore
