#ifndef CARDIOCORE_IMU_SENSOR_H
#define CARDIOCORE_IMU_SENSOR_H

#include <stdint.h>

#include "config.h"
#include "device_status.h"

namespace cardiocore {

class ImuSensor {
public:
  ImuSensor();

  // Initializes Wire on GPIO 6 (SDA) / GPIO 7 (SCL) at 50 kHz, configures
  // MPU6050 at 0x68 (+/-2g, +/-250 deg/s), and starts a 50 Hz FreeRTOS task.
  bool begin();

  bool isInitialized() const { return initialized_; }

  // Returns latest cached MPU6050 reading (accel in mg + preserved gyro in deg/s).
  // Temperature registers (0x41..0x42) are NEVER read or transmitted.
  ImuSample getLatestSample() const;

  ImuWindowStats takeWindowStats();

private:
  static void imuTaskEntry(void* arg);
  void acquisitionLoop();
  bool configureDevice();
  bool readAccelAndGyro(ImuSample& out_sample);
  bool writeRegister(uint8_t reg, uint8_t value);
  bool readRegisters(uint8_t start_reg, uint8_t count, uint8_t* dest);

  bool initialized_;
  uint8_t consecutive_errors_;
  ImuSample latest_sample_;
  ImuWindowStats window_stats_;
};

} // namespace cardiocore

#endif // CARDIOCORE_IMU_SENSOR_H
