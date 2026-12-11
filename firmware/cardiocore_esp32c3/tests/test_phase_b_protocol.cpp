#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <vector>

#include "../config.h"
#include "../device_status.h"
#include "../packet_encoder.h"
#include "../ring_buffer.h"

namespace {

using namespace cardiocore;

uint16_t readUint16LE(const uint8_t* p) {
  return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8);
}

int16_t readInt16LE(const uint8_t* p) {
  return static_cast<int16_t>(readUint16LE(p));
}

uint32_t readUint32LE(const uint8_t* p) {
  return static_cast<uint32_t>(p[0]) |
         (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) |
         (static_cast<uint32_t>(p[3]) << 24);
}

void testHeartbeatPacket() {
  uint8_t buf[PACKET_SIZE_HEARTBEAT]{};
  const size_t n = encodeHeartbeatPacket(
      buf, sizeof(buf),
      0x12345678UL,
      3601UL,
      FW_VERSION_CODE,
      true,   // ecg_active
      true,   // lead_off
      false,  // saturated
      true);  // imu_active
  assert(n == 12);
  assert(readUint32LE(&buf[0]) == 0x12345678UL);
  assert(readUint32LE(&buf[4]) == 3601UL);
  assert(readUint16LE(&buf[8]) == 0x0101U);
  assert(buf[10] == (HB_FLAG_ECG_ACTIVE | HB_FLAG_ECG_LEAD_OFF | HB_FLAG_IMU_ACTIVE));
  assert((buf[10] & (HB_FLAG_SPO2_ACTIVE | HB_FLAG_BATTERY_ACTIVE)) == 0);
  assert(buf[11] == 0xFF);
  std::printf("[PASS] Heartbeat packet (12B LE, v1.1 flags, 0xFF battery sentinel)\n");
}

void testEcgPacketCenteredAndFlags() {
  EcgSample samples[ECG_SAMPLES_PER_PACKET]{};
  for (size_t i = 0; i < ECG_SAMPLES_PER_PACKET; ++i) {
    const uint16_t raw = (i == 0) ? 0 : (i == 24 ? 4095 : static_cast<uint16_t>(1000 + i * 50));
    samples[i].timestamp_ms = static_cast<uint32_t>(1000 + i * 4);
    samples[i].raw_adc = raw;
    samples[i].centered_adc = static_cast<int16_t>(static_cast<int32_t>(raw) - 2048);
    samples[i].lead_off_any = (i == 5);
    samples[i].saturated = (raw == 0 || raw == 4095);
  }

  uint8_t buf[PACKET_SIZE_ECG]{};
  const uint8_t seq = 255;
  const size_t n = encodeEcgPacket(buf, sizeof(buf), 0xAABBCCDDUL, seq, samples, ECG_SAMPLES_PER_PACKET);
  assert(n == 56);
  assert(readUint32LE(&buf[0]) == 0xAABBCCDDUL);
  assert(buf[4] == 255);
  // Saturated -> POOR (0x01) + lead-off (0x04) + saturated (0x08) + centered ADC (0x10) = 0x1D
  assert(buf[5] == 0x1D);
  // Conservative rule: never sets GOOD (0x02 or 0x03)
  assert((buf[5] & 0x03U) == ECG_SQI_POOR);
  // Preserves invalid/saturated samples verbatim (raw 0 -> -2048, raw 4095 -> +2047)
  assert(readInt16LE(&buf[6]) == -2048);
  assert(readInt16LE(&buf[6 + 24 * 2]) == 2047);
  // Sample 5 during lead-off preserved verbatim (1250 - 2048 = -798)
  assert(readInt16LE(&buf[6 + 5 * 2]) == -798);

  // Clean sample batch still stays UNKNOWN (0x00), never GOOD
  EcgSample clean[ECG_SAMPLES_PER_PACKET]{};
  for (size_t i = 0; i < ECG_SAMPLES_PER_PACKET; ++i) {
    clean[i].raw_adc = 2048;
    clean[i].centered_adc = 0;
  }
  assert(encodeEcgPacket(buf, sizeof(buf), 100, static_cast<uint8_t>(seq + 1), clean, ECG_SAMPLES_PER_PACKET) == 56);
  assert(buf[4] == 0); // uint8 sequence rollover 255 -> 0
  assert(buf[5] == ECG_SQI_FLAG_CENTERED_ADC); // 0x10 = UNKNOWN + centered_adc bit

  std::printf("[PASS] ECG packet (56B LE, signed centered ADC, flags, preservation, rollover)\n");
}

void testMotionPacketValidAndInvalid() {
  ImuSample valid{};
  valid.valid = true;
  valid.ax_mg = -125;
  valid.ay_mg = 42;
  valid.az_mg = 998;
  valid.activity_code = ACTIVITY_WALKING;

  uint8_t buf[PACKET_SIZE_MOTION]{};
  assert(encodeMotionPacket(buf, sizeof(buf), 5000UL, valid) == 11);
  assert(readUint32LE(&buf[0]) == 5000UL);
  assert(readInt16LE(&buf[4]) == -125);
  assert(readInt16LE(&buf[6]) == 42);
  assert(readInt16LE(&buf[8]) == 998);
  assert(buf[10] == ACTIVITY_WALKING);

  ImuSample invalid{};
  invalid.valid = false;
  assert(encodeMotionPacket(buf, sizeof(buf), 5200UL, invalid) == 11);
  assert(readInt16LE(&buf[4]) == 0x7FFF);
  assert(readInt16LE(&buf[6]) == 0x7FFF);
  assert(readInt16LE(&buf[8]) == 0x7FFF);
  assert(buf[10] == ACTIVITY_REST);

  std::printf("[PASS] Motion packet (11B LE, valid mg & 0x7FFF unavailable sentinels)\n");
}

void testUnifiedPacketMissingSensors() {
  ImuSample imu{};
  imu.valid = true;
  imu.ax_mg = -500;
  imu.ay_mg = 100;
  imu.az_mg = 850;

  uint8_t buf[PACKET_SIZE_UNIFIED]{};
  assert(encodeUnifiedPacket(buf, sizeof(buf), 9999UL, true, false, false, imu) == 19);
  assert(readUint32LE(&buf[0]) == 9999UL);
  assert(buf[4] == 0); // HR unavailable
  assert(buf[5] == 0); // HRV unavailable
  assert(buf[6] == 0); // SpO2 disabled
  assert(readInt16LE(&buf[7]) == 0x7FFF); // Deprecated skin temp reserved
  assert(readInt16LE(&buf[9]) == -500);
  assert(readInt16LE(&buf[11]) == 100);
  assert(readInt16LE(&buf[13]) == 850);
  assert(buf[15] == 0xFF); // Battery unavailable
  assert(buf[16] == ECG_SQI_UNKNOWN);
  const uint16_t flags = readUint16LE(&buf[17]);
  assert(flags == (VALID_FLAG_ECG_CHANNEL | VALID_FLAG_MOTION_CHANNEL));
  assert((flags & (VALID_FLAG_HR_COMPUTED | VALID_FLAG_HRV_COMPUTED |
                   VALID_FLAG_SPO2_CHANNEL | VALID_FLAG_BATTERY_CHANNEL)) == 0);

  // When lead-off + IMU unavailable, ECG valid bit clears and lead-off bit sets.
  imu.valid = false;
  assert(encodeUnifiedPacket(buf, sizeof(buf), 10000UL, true, true, true, imu) == 19);
  const uint16_t fault_flags = readUint16LE(&buf[17]);
  assert(fault_flags == (VALID_FLAG_ECG_LEAD_OFF | VALID_FLAG_ECG_SATURATED));
  assert(readInt16LE(&buf[9]) == 0x7FFF);
  assert(buf[16] == ECG_SQI_POOR);

  std::printf("[PASS] Unified packet (19B LE, 0x7FFF reserved temp, strict validity flags)\n");
}

void testRingBufferOverflowAndMtuContract() {
  SpscRingBuffer<EcgSample, 8> rb; // Usable capacity = 7
  assert(rb.capacity() == 7);
  for (int i = 0; i < 10; ++i) {
    EcgSample s{};
    s.raw_adc = static_cast<uint16_t>(100 + i);
    const bool pushed = rb.push(s);
    if (i < 7) {
      assert(pushed);
    } else {
      assert(!pushed);
    }
  }
  assert(rb.available() == 7);
  assert(rb.overflowCount() == 3);
  assert(rb.droppedCount() == 3);

  EcgSample out[5]{};
  assert(rb.popBatch(out, 5) == 5);
  assert(out[0].raw_adc == 100);
  assert(out[4].raw_adc == 104);
  assert(rb.available() == 2);

  // MTU enforcement contract
  assert(BLE_MIN_ECG_MTU == PACKET_SIZE_ECG + 3U);
  assert(BLE_MIN_ECG_MTU == 59U);

  // Emit exact hex bytes for cross-checking against Flutter BlePacketParser
  uint8_t hb_vec[PACKET_SIZE_HEARTBEAT]{};
  assert(encodeHeartbeatPacket(hb_vec, sizeof(hb_vec), 1000UL, 1UL, FW_VERSION_CODE, true, false, false, true) == 12);

  EcgSample cross[ECG_SAMPLES_PER_PACKET]{};
  for (size_t i = 0; i < ECG_SAMPLES_PER_PACKET; ++i) {
    cross[i].centered_adc = static_cast<int16_t>((static_cast<int>(i) - 12) * 100);
    cross[i].lead_off_any = false;
    cross[i].saturated = false;
  }
  uint8_t ecg_pkt[PACKET_SIZE_ECG]{};
  assert(encodeEcgPacket(ecg_pkt, sizeof(ecg_pkt), 0x00001000UL, 7, cross, ECG_SAMPLES_PER_PACKET) == 56);

  ImuSample imu_vec{};
  imu_vec.valid = true;
  imu_vec.ax_mg = -125;
  imu_vec.ay_mg = 42;
  imu_vec.az_mg = 998;
  imu_vec.activity_code = ACTIVITY_WALKING;
  uint8_t mot_vec[PACKET_SIZE_MOTION]{};
  assert(encodeMotionPacket(mot_vec, sizeof(mot_vec), 2000UL, imu_vec) == 11);

  uint8_t uni_vec[PACKET_SIZE_UNIFIED]{};
  assert(encodeUnifiedPacket(uni_vec, sizeof(uni_vec), 3000UL, true, false, false, imu_vec) == 19);

  auto printHex = [](const char* label, const uint8_t* data, size_t len) {
    std::printf("%s:", label);
    for (size_t i = 0; i < len; ++i) {
      std::printf(" %02X", data[i]);
    }
    std::printf("\n");
  };
  printHex("VEC_HB", hb_vec, PACKET_SIZE_HEARTBEAT);
  printHex("VEC_ECG", ecg_pkt, PACKET_SIZE_ECG);
  printHex("VEC_MOT", mot_vec, PACKET_SIZE_MOTION);
  printHex("VEC_UNI", uni_vec, PACKET_SIZE_UNIFIED);

  std::printf("[PASS] SPSC ring buffer overflow/drop tracking and MTU >= 59 invariant\n");
}

void testPpgRawBatchPacketContract() {
  PpgSample ppg[PPG_SAMPLES_PER_PACKET]{};
  for (size_t i = 0; i < PPG_SAMPLES_PER_PACKET; ++i) {
    ppg[i].valid = (i != 9);
    ppg[i].red_raw = 81000UL + static_cast<uint32_t>(i * 120U);
    ppg[i].ir_raw = 104500UL + static_cast<uint32_t>(i * 150U);
    ppg[i].finger_present = true;
    ppg[i].saturated = false;
    ppg[i].fifo_overflow = false;
  }

  uint8_t pkt[PACKET_SIZE_PPG_RAW]{};
  const size_t n = encodePpgRawBatchPacket(
      pkt, sizeof(pkt), 0x00012345UL, 42, PPG_SAMPLE_RATE_HZ, ppg, PPG_SAMPLES_PER_PACKET, true, false);
  assert(n == 88);
  assert(BLE_MIN_PPG_MTU == PACKET_SIZE_PPG_RAW + 3U);
  assert(readUint32LE(&pkt[0]) == 0x00012345UL);
  assert(pkt[4] == 42);
  assert((pkt[5] & PPG_FLAG_FINGER_PRESENT) != 0);
  assert((pkt[5] & PPG_FLAG_SENSOR_CONNECTED) != 0);
  assert((pkt[5] & PPG_FLAG_CALIBRATED) == 0);
  assert(pkt[6] == 50);
  assert(pkt[7] == 10);
  assert(readUint32LE(&pkt[8]) == 81000UL);
  assert(readUint32LE(&pkt[12]) == 104500UL);
  assert(readUint32LE(&pkt[8 + 9 * 8]) == SENTINEL_PPG_UNAVAILABLE);
  std::printf("[PASS] Phase F PPG raw batch packet (88B LE, Red+IR 18-bit ADC, uncalibrated flag)\n");
}

} // namespace

int main() {
  testHeartbeatPacket();
  testEcgPacketCenteredAndFlags();
  testMotionPacketValidAndInvalid();
  testUnifiedPacketMissingSensors();
  testRingBufferOverflowAndMtuContract();
  testPpgRawBatchPacketContract();
  std::printf("ALL PHASE B PROTOCOL TESTS PASSED.\n");
  return 0;
}
