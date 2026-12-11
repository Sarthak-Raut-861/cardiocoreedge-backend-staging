#ifndef CARDIOCORE_CONFIG_H
#define CARDIOCORE_CONFIG_H

#include <stdint.h>
#include <stddef.h>

namespace cardiocore {

// =============================================================================
// Firmware Identity & Version (GATT v1.1.0)
// =============================================================================
static constexpr char BLE_DEVICE_NAME[] = "CardioCore-C3";
static constexpr uint8_t FW_VERSION_MAJOR = 1;
static constexpr uint8_t FW_VERSION_MINOR = 1;
static constexpr uint16_t FW_VERSION_CODE =
    (static_cast<uint16_t>(FW_VERSION_MAJOR) << 8) | FW_VERSION_MINOR;

// =============================================================================
// Verified ESP32-C3 SuperMini GPIO Assignments
// =============================================================================
// AD8232 ECG Analog Front-End
static constexpr uint8_t PIN_ECG_OUTPUT = 0; // GPIO 0 (ADC1_CH0)
static constexpr uint8_t PIN_ECG_LO_PLUS = 1; // GPIO 1 (LO+)
static constexpr uint8_t PIN_ECG_LO_MINUS = 3; // GPIO 3 (LO-)

// MPU6050 6-Axis IMU (I2C, AD0 -> GND => 0x68)
static constexpr uint8_t PIN_I2C_SDA = 6; // GPIO 6
static constexpr uint8_t PIN_I2C_SCL = 7; // GPIO 7
static constexpr uint8_t MPU6050_I2C_ADDR = 0x68;
static constexpr uint32_t I2C_CLOCK_HZ = 50000UL; // Verified 50 kHz baseline

// Explicitly disabled / absent hardware (Phase B -> F hardware safety guards)
// Faulty MAX30100 remains physically disconnected and permanently disabled.
// New MAX30102/101 PPG driver compiles modularly but stays disabled until verified breakout is wired.
#ifndef CARDIOCORE_ENABLE_PPG
#define CARDIOCORE_ENABLE_PPG 0
#endif
static constexpr bool HARDWARE_MAX30100_ENABLED = false;
static constexpr bool HARDWARE_PPG_ENABLED = (CARDIOCORE_ENABLE_PPG != 0);
static constexpr uint8_t PPG_I2C_ADDR = 0x57;
static constexpr uint8_t PPG_PART_ID_MAX30102 = 0x15;
static constexpr bool HARDWARE_SKIN_TEMP_ENABLED = false;
static constexpr bool HARDWARE_BATTERY_ADC_ENABLED = false;

// =============================================================================
// Acquisition Timing & Buffering
// =============================================================================
static constexpr uint32_t ECG_SAMPLE_RATE_HZ = 250;
static constexpr uint32_t ECG_SAMPLE_PERIOD_US = 1000000UL / ECG_SAMPLE_RATE_HZ; // 4000 us
static constexpr size_t ECG_SAMPLES_PER_PACKET = 25; // 10 packets/sec @ 250 Hz
static constexpr size_t ECG_RING_BUFFER_CAPACITY = 256; // Power of 2; ~1.02s reserve

static constexpr uint32_t IMU_SAMPLE_RATE_HZ = 50;
static constexpr uint32_t IMU_SAMPLE_PERIOD_MS = 1000UL / IMU_SAMPLE_RATE_HZ; // 20 ms
static constexpr uint32_t PPG_SAMPLE_RATE_HZ = 50;
static constexpr size_t PPG_SAMPLES_PER_PACKET = 10; // 5 packets/sec @ 50 Hz
static constexpr size_t PPG_RING_BUFFER_CAPACITY = 64;
static constexpr uint32_t MOTION_NOTIFY_PERIOD_MS = 200UL; // 5 Hz BLE notification
static constexpr uint32_t HEARTBEAT_NOTIFY_PERIOD_MS = 1000UL; // 1 Hz BLE notification
static constexpr uint32_t UNIFIED_NOTIFY_PERIOD_MS = 1000UL; // 1 Hz BLE notification
static constexpr uint32_t SERIAL_DIAG_PERIOD_MS = 1000UL; // 1 Hz Serial diagnostic summary

// MAX30102 18-bit optical ADC thresholds (experimental; requires calibration)
static constexpr uint32_t PPG_ADC_MAX_18BIT = 262143UL;
static constexpr uint32_t PPG_FINGER_IR_THRESHOLD = 15000UL;
static constexpr uint32_t PPG_SATURATION_THRESHOLD = 250000UL;
static constexpr uint32_t SENTINEL_PPG_UNAVAILABLE = 0xFFFFFFFFUL;

// =============================================================================
// ADC & Signal Scaling / Diagnostic Thresholds
// =============================================================================
static constexpr uint8_t ECG_ADC_BITS = 12;
static constexpr uint16_t ECG_ADC_MIN_RAW = 0;
static constexpr uint16_t ECG_ADC_MAX_RAW = 4095;
// Nominal digital midpoint for signed packet centering ONLY (not an analog baseline claim).
static constexpr int16_t ECG_ADC_CENTER_OFFSET = 2048;
static constexpr uint16_t ECG_ADC_NEAR_RAIL_LOW = 40;
static constexpr uint16_t ECG_ADC_NEAR_RAIL_HIGH = 4055;

// =============================================================================
// BLE GATT v1.1.0 UUIDs & Protocol Constants
// =============================================================================
static constexpr char UUID_SERVICE_CARDIOCORE[] = "19B10000-E8F2-537E-4F6C-D104768A1214";
static constexpr char UUID_CHAR_HEARTBEAT[]     = "19B10001-E8F2-537E-4F6C-D104768A1214";
static constexpr char UUID_CHAR_ECG[]           = "19B10004-E8F2-537E-4F6C-D104768A1214";
static constexpr char UUID_CHAR_PPG_SPO2[]      = "19B10005-E8F2-537E-4F6C-D104768A1214";
static constexpr char UUID_CHAR_MOTION[]        = "19B10007-E8F2-537E-4F6C-D104768A1214";
static constexpr char UUID_CHAR_UNIFIED[]       = "19B10008-E8F2-537E-4F6C-D104768A1214";

static constexpr size_t PACKET_SIZE_HEARTBEAT = 12;
static constexpr size_t PACKET_SIZE_ECG       = 56;
static constexpr size_t PACKET_SIZE_PPG_RAW   = 88; // 8B hdr + 10*(uint32 red, uint32 ir)
static constexpr size_t PACKET_SIZE_MOTION    = 11;
static constexpr size_t PACKET_SIZE_UNIFIED   = 19;

// 3-byte ATT notification overhead + 56-byte ECG value requires MTU >= 59; 88-byte PPG requires MTU >= 91.
static constexpr uint16_t BLE_MIN_ECG_MTU = 59;
static constexpr uint16_t BLE_MIN_PPG_MTU = 91;
static constexpr uint16_t BLE_PREFERRED_MTU = 185;

// PPG packet flags (offset 5 of 19B10005 raw dual-wavelength batch packet)
static constexpr uint8_t PPG_FLAG_SQI_MASK         = 0x03;
static constexpr uint8_t PPG_FLAG_FINGER_PRESENT   = 0x04;
static constexpr uint8_t PPG_FLAG_SATURATED        = 0x08;
static constexpr uint8_t PPG_FLAG_FIFO_OVERFLOW    = 0x10;
static constexpr uint8_t PPG_FLAG_CALIBRATED       = 0x20; // Always 0 until sensor-specific calibration
static constexpr uint8_t PPG_FLAG_SENSOR_CONNECTED = 0x40;
static constexpr uint8_t PPG_FLAG_I2C_FAULT        = 0x80;

// Unavailable sentinels defined in GATTSpecification.md v1.1.0
static constexpr uint8_t SENTINEL_BATTERY_UNAVAILABLE = 0xFF;
static constexpr int16_t SENTINEL_INT16_RESERVED      = 0x7FFF;

// Heartbeat status_flags (offset 10 of 19B10001)
static constexpr uint8_t HB_FLAG_ECG_ACTIVE       = 0x01;
static constexpr uint8_t HB_FLAG_ECG_LEAD_OFF     = 0x02;
static constexpr uint8_t HB_FLAG_ECG_SATURATED    = 0x04;
static constexpr uint8_t HB_FLAG_IMU_ACTIVE       = 0x08;
static constexpr uint8_t HB_FLAG_SPO2_ACTIVE      = 0x10; // Always 0 in Phase B
static constexpr uint8_t HB_FLAG_BATTERY_ACTIVE   = 0x20; // Always 0 in Phase B

// ECG sqi_flags (offset 5 of 19B10004) & Unified sqi (offset 16 of 19B10008)
// Bits 0..1 encode conservative quality only in Phase B (never GOOD).
static constexpr uint8_t ECG_SQI_UNKNOWN          = 0x00;
static constexpr uint8_t ECG_SQI_POOR             = 0x01;
static constexpr uint8_t ECG_SQI_FLAG_LEAD_OFF    = 0x04; // Bit 2
static constexpr uint8_t ECG_SQI_FLAG_SATURATED   = 0x08; // Bit 3
static constexpr uint8_t ECG_SQI_FLAG_CENTERED_ADC = 0x10; // Bit 4: raw_adc - 2048

// Unified telemetry validity_flags (offsets 17..18 of 19B10008)
static constexpr uint16_t VALID_FLAG_ECG_CHANNEL     = 0x0001;
static constexpr uint16_t VALID_FLAG_HR_COMPUTED     = 0x0002; // 0 in Phase B
static constexpr uint16_t VALID_FLAG_HRV_COMPUTED    = 0x0004; // 0 in Phase B
static constexpr uint16_t VALID_FLAG_SPO2_CHANNEL    = 0x0008; // 0 in Phase B
static constexpr uint16_t VALID_FLAG_MOTION_CHANNEL  = 0x0010;
static constexpr uint16_t VALID_FLAG_BATTERY_CHANNEL = 0x0020; // 0 in Phase B
static constexpr uint16_t VALID_FLAG_ECG_LEAD_OFF    = 0x0040;
static constexpr uint16_t VALID_FLAG_ECG_SATURATED   = 0x0080;

// Experimental IMU motion activity codes (unvalidated threshold heuristic)
static constexpr uint8_t ACTIVITY_REST    = 0;
static constexpr uint8_t ACTIVITY_WALKING = 1;
static constexpr uint8_t ACTIVITY_ACTIVE  = 2;

} // namespace cardiocore

#endif // CARDIOCORE_CONFIG_H
