#ifndef CARDIOCORE_BLE_SERVICE_H
#define CARDIOCORE_BLE_SERVICE_H

#include <stddef.h>
#include <stdint.h>

#include "config.h"
#include "device_status.h"

class NimBLEServer;
class NimBLEService;
class NimBLECharacteristic;
class NimBLEConnInfo;

namespace cardiocore {

class CardioCoreBleService {
public:
  CardioCoreBleService();

  // Starts NimBLE server as "CardioCore-C3" with GATT v1.1.0 characteristics.
  bool begin();

  // Ensures BLE advertising resumes if disconnected and not actively advertising.
  void ensureAdvertising();

  // Sends 19B10001 (12B LE). Always updates readable attribute value.
  bool sendHeartbeat(
      uint32_t timestamp_ms,
      uint32_t uptime_s,
      bool ecg_active,
      bool ecg_lead_off,
      bool ecg_saturated,
      bool imu_active);

  // Sends 19B10004 (56B LE). Drops & counts if subscribed peer MTU < 59 bytes.
  bool sendEcgBatch(
      uint32_t timestamp_ms,
      uint8_t sequence,
      const EcgSample* samples,
      size_t sample_count);

  // Sends 19B10007 (11B LE). Always updates readable attribute value.
  bool sendMotion(uint32_t timestamp_ms, const ImuSample& imu_sample);

  // Sends 19B10008 (19B LE). Always updates readable attribute value.
  bool sendUnified(
      uint32_t timestamp_ms,
      bool ecg_active,
      bool ecg_lead_off,
      bool ecg_saturated,
      const ImuSample& imu_sample);

  // Sends 19B10005 (88B LE). Drops & counts if peer MTU < 91 bytes or PPG disabled.
  bool sendPpgBatch(
      uint32_t timestamp_ms,
      uint8_t sequence,
      const PpgSample* samples,
      size_t sample_count,
      bool sensor_connected,
      bool i2c_fault);

  BleDiagnostics getDiagnostics() const;

private:
  friend class ServerCallbacks;
  friend class CharCallbacks;

  void onPeerConnect(uint16_t conn_handle, uint16_t mtu);
  void onPeerDisconnect();
  void onMtuUpdate(uint16_t mtu);
  void onCharSubscribe(NimBLECharacteristic* chr, uint16_t sub_value);

  NimBLEServer* server_;
  NimBLEService* service_;
  NimBLECharacteristic* char_heartbeat_;
  NimBLECharacteristic* char_ecg_;
  NimBLECharacteristic* char_ppg_;
  NimBLECharacteristic* char_motion_;
  NimBLECharacteristic* char_unified_;

  BleDiagnostics diag_;
  uint16_t conn_handle_;
};

} // namespace cardiocore

#endif // CARDIOCORE_BLE_SERVICE_H
