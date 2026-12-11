#ifndef CARDIOCORE_ECG_SENSOR_H
#define CARDIOCORE_ECG_SENSOR_H

#include <stddef.h>
#include <stdint.h>

#include "config.h"
#include "device_status.h"
#include "ring_buffer.h"

namespace cardiocore {

class EcgSensor {
public:
  EcgSensor();

  // Configures GPIO 0 (ADC1), GPIO 1 (LO+), GPIO 3 (LO-), starts the dedicated
  // FreeRTOS acquisition task and GPTimer wakeup interrupt @ 250 Hz.
  bool begin();

  bool isInitialized() const { return initialized_; }

  // Consumer-only access to buffered 250 Hz ECG samples.
  size_t availableSamples() const { return buffer_.available(); }
  size_t popPacketBatch(EcgSample* out_samples, size_t count = ECG_SAMPLES_PER_PACKET);

  // Cumulative ring-buffer diagnostics.
  uint32_t overflowCount() const { return buffer_.overflowCount(); }
  uint32_t droppedSampleCount() const { return buffer_.droppedCount(); }
  uint32_t totalAcquiredSamples() const { return buffer_.totalPushed(); }

  // Returns and resets the 1-second diagnostic window stats safely.
  EcgWindowStats takeWindowStats();

  // Returns latest instantaneous lead-off / saturation snapshot without resetting window.
  void getCurrentHealth(bool& active, bool& lead_off, bool& saturated) const;

private:
  static void ecgTaskEntry(void* arg);
  void acquisitionLoop();
  void sampleOnce();

  SpscRingBuffer<EcgSample, ECG_RING_BUFFER_CAPACITY> buffer_;
  bool initialized_;
  uint64_t last_sample_us_;
  bool latest_lead_off_;
  bool latest_saturated_;
  EcgWindowStats window_stats_;
};

} // namespace cardiocore

#endif // CARDIOCORE_ECG_SENSOR_H
