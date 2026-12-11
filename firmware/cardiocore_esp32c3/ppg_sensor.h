#ifndef CARDIOCORE_PPG_SENSOR_H
#define CARDIOCORE_PPG_SENSOR_H

#include <stddef.h>
#include <stdint.h>

#include "config.h"
#include "device_status.h"
#include "ring_buffer.h"

namespace cardiocore {

/**
 * Modular non-blocking MAX30102/101 dual-wavelength PPG acquisition driver.
 * Disabled by default (HARDWARE_PPG_ENABLED = false) until a verified
 * 3.3V-compatible breakout replaces the faulty MAX30100 module.
 */
class PpgSensor {
public:
  PpgSensor();

  bool begin();
  size_t availableSamples() const;
  size_t popPacketBatch(PpgSample* out_samples, size_t max_count);
  void getHealth(bool& connected, bool& i2c_fault) const;
  PpgWindowStats takeWindowStats();
  uint32_t overflowCount() const;

private:
  static void ppgTaskEntry(void* arg);
  void taskLoop();
  bool configureDevice();
  bool pollFifo();

  bool initialized_;
  bool healthy_;
  uint32_t consecutive_errors_;
  SpscRingBuffer<PpgSample, PPG_RING_BUFFER_CAPACITY> ring_buffer_;
  PpgWindowStats window_stats_;
};

} // namespace cardiocore

#endif // CARDIOCORE_PPG_SENSOR_H
