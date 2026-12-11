#ifndef CARDIOCORE_PACKET_ENCODER_H
#define CARDIOCORE_PACKET_ENCODER_H

#include <stddef.h>
#include <stdint.h>

#include "config.h"
#include "device_status.h"

namespace cardiocore {

/**
 * Pure little-endian GATT v1.1.0 serializers.
 * Free of Arduino/NimBLE dependencies so host C++ unit tests verify the exact
 * production serialization logic.
 */
void writeUint16LE(uint8_t* dst, uint16_t val);
void writeInt16LE(uint8_t* dst, int16_t val);
void writeUint32LE(uint8_t* dst, uint32_t val);

// 19B10001 Heartbeat (12 bytes LE)
size_t encodeHeartbeatPacket(
    uint8_t* out_buf,
    size_t out_capacity,
    uint32_t timestamp_ms,
    uint32_t uptime_s,
    uint16_t fw_version,
    bool ecg_active,
    bool ecg_lead_off,
    bool ecg_saturated,
    bool imu_active);

// 19B10004 ECG Waveform (56 bytes LE: 6B header + 25 x int16 centered ADC counts)
size_t encodeEcgPacket(
    uint8_t* out_buf,
    size_t out_capacity,
    uint32_t timestamp_ms,
    uint8_t sequence,
    const EcgSample* samples,
    size_t sample_count);

// 19B10007 Motion (11 bytes LE)
size_t encodeMotionPacket(
    uint8_t* out_buf,
    size_t out_capacity,
    uint32_t timestamp_ms,
    const ImuSample& imu_sample);

// 19B10008 Unified Telemetry (19 bytes LE, GATT v1.1.0 validity flags + sentinels)
size_t encodeUnifiedPacket(
    uint8_t* out_buf,
    size_t out_capacity,
    uint32_t timestamp_ms,
    bool ecg_active,
    bool ecg_lead_off,
    bool ecg_saturated,
    const ImuSample& imu_sample);

// 19B10005 Dual-Wavelength Raw PPG Batch (88 bytes LE: 8B header + 10 x (uint32 red, uint32 ir))
size_t encodePpgRawBatchPacket(
    uint8_t* out_buf,
    size_t out_capacity,
    uint32_t timestamp_ms,
    uint8_t sequence,
    uint8_t sample_rate_hz,
    const PpgSample* samples,
    size_t sample_count,
    bool sensor_connected,
    bool i2c_fault);

} // namespace cardiocore

#endif // CARDIOCORE_PACKET_ENCODER_H
