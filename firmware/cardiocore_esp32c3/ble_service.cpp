#include "ble_service.h"

#include <Arduino.h>
#include <NimBLEDevice.h>
#include <freertos/FreeRTOS.h>

#include "packet_encoder.h"

namespace cardiocore {

namespace {
portMUX_TYPE g_ble_mux = portMUX_INITIALIZER_UNLOCKED;
} // namespace

class ServerCallbacks : public NimBLEServerCallbacks {
public:
  explicit ServerCallbacks(CardioCoreBleService* owner) : owner_(owner) {}

  void onConnect(NimBLEServer* /*pServer*/, NimBLEConnInfo& connInfo) override {
    if (owner_ != nullptr) {
      owner_->onPeerConnect(connInfo.getConnHandle(), connInfo.getMTU());
    }
  }

  void onDisconnect(NimBLEServer* /*pServer*/, NimBLEConnInfo& /*connInfo*/, int /*reason*/) override {
    if (owner_ != nullptr) {
      owner_->onPeerDisconnect();
    }
  }

  void onMTUChange(uint16_t MTU, NimBLEConnInfo& /*connInfo*/) override {
    if (owner_ != nullptr) {
      owner_->onMtuUpdate(MTU);
    }
  }

private:
  CardioCoreBleService* owner_;
};

class CharCallbacks : public NimBLECharacteristicCallbacks {
public:
  explicit CharCallbacks(CardioCoreBleService* owner) : owner_(owner) {}

  void onSubscribe(NimBLECharacteristic* pCharacteristic,
                   NimBLEConnInfo& /*connInfo*/,
                   uint16_t subValue) override {
    if (owner_ != nullptr) {
      owner_->onCharSubscribe(pCharacteristic, subValue);
    }
  }

private:
  CardioCoreBleService* owner_;
};

CardioCoreBleService::CardioCoreBleService()
    : server_(nullptr),
      service_(nullptr),
      char_heartbeat_(nullptr),
      char_ecg_(nullptr),
      char_ppg_(nullptr),
      char_motion_(nullptr),
      char_unified_(nullptr),
      diag_{},
      conn_handle_(BLE_HS_CONN_HANDLE_NONE) {
  diag_.negotiated_mtu = 23;
}

bool CardioCoreBleService::begin() {
  if (!NimBLEDevice::init(BLE_DEVICE_NAME)) {
    return false;
  }

  NimBLEDevice::setMTU(BLE_PREFERRED_MTU);

  server_ = NimBLEDevice::createServer();
  if (server_ == nullptr) {
    return false;
  }

  server_->setCallbacks(new ServerCallbacks(this), true);
  server_->advertiseOnDisconnect(true);

  service_ = server_->createService(UUID_SERVICE_CARDIOCORE);
  if (service_ == nullptr) {
    return false;
  }

  auto* char_cb = new CharCallbacks(this);

  char_heartbeat_ = service_->createCharacteristic(
      UUID_CHAR_HEARTBEAT,
      NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::NOTIFY,
      PACKET_SIZE_HEARTBEAT);
  char_heartbeat_->setCallbacks(char_cb);

  char_ecg_ = service_->createCharacteristic(
      UUID_CHAR_ECG,
      NIMBLE_PROPERTY::NOTIFY,
      PACKET_SIZE_ECG);
  char_ecg_->setCallbacks(char_cb);

  char_motion_ = service_->createCharacteristic(
      UUID_CHAR_MOTION,
      NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::NOTIFY,
      PACKET_SIZE_MOTION);
  char_motion_->setCallbacks(char_cb);

  char_unified_ = service_->createCharacteristic(
      UUID_CHAR_UNIFIED,
      NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::NOTIFY,
      PACKET_SIZE_UNIFIED);
  char_unified_->setCallbacks(char_cb);

  if (HARDWARE_PPG_ENABLED) {
    char_ppg_ = service_->createCharacteristic(
        UUID_CHAR_PPG_SPO2,
        NIMBLE_PROPERTY::NOTIFY,
        PACKET_SIZE_PPG_RAW);
    char_ppg_->setCallbacks(char_cb);
  }

  // Initialize readable attributes with deterministic non-fabricated baseline bytes.
  ImuSample invalid_imu{};
  invalid_imu.valid = false;
  uint8_t init_hb[PACKET_SIZE_HEARTBEAT]{};
  encodeHeartbeatPacket(init_hb, sizeof(init_hb), 0, 0, FW_VERSION_CODE, false, false, false, false);
  char_heartbeat_->setValue(init_hb, PACKET_SIZE_HEARTBEAT);

  uint8_t init_motion[PACKET_SIZE_MOTION]{};
  encodeMotionPacket(init_motion, sizeof(init_motion), 0, invalid_imu);
  char_motion_->setValue(init_motion, PACKET_SIZE_MOTION);

  uint8_t init_unified[PACKET_SIZE_UNIFIED]{};
  encodeUnifiedPacket(init_unified, sizeof(init_unified), 0, false, false, false, invalid_imu);
  char_unified_->setValue(init_unified, PACKET_SIZE_UNIFIED);

  if (!server_->start()) {
    return false;
  }

  NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
  if (adv != nullptr) {
    adv->setName(BLE_DEVICE_NAME);
    adv->addServiceUUID(UUID_SERVICE_CARDIOCORE);
    adv->enableScanResponse(true);
    adv->start();
  }

  return true;
}

void CardioCoreBleService::ensureAdvertising() {
  bool is_connected = false;
  portENTER_CRITICAL(&g_ble_mux);
  is_connected = diag_.connected;
  portEXIT_CRITICAL(&g_ble_mux);

  if (!is_connected) {
    NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
    if (adv != nullptr && !adv->isAdvertising()) {
      adv->start();
    }
  }
}

void CardioCoreBleService::onPeerConnect(uint16_t conn_handle, uint16_t mtu) {
  portENTER_CRITICAL(&g_ble_mux);
  conn_handle_ = conn_handle;
  diag_.connected = true;
  diag_.negotiated_mtu = mtu;
  diag_.mtu_sufficient_for_ecg = (mtu >= BLE_MIN_ECG_MTU);
  diag_.sub_heartbeat = false;
  diag_.sub_ecg = false;
  diag_.sub_ppg = false;
  diag_.sub_motion = false;
  diag_.sub_unified = false;
  portEXIT_CRITICAL(&g_ble_mux);
}

void CardioCoreBleService::onPeerDisconnect() {
  portENTER_CRITICAL(&g_ble_mux);
  conn_handle_ = BLE_HS_CONN_HANDLE_NONE;
  diag_.connected = false;
  diag_.negotiated_mtu = 23;
  diag_.mtu_sufficient_for_ecg = false;
  diag_.sub_heartbeat = false;
  diag_.sub_ecg = false;
  diag_.sub_ppg = false;
  diag_.sub_motion = false;
  diag_.sub_unified = false;
  portEXIT_CRITICAL(&g_ble_mux);
}

void CardioCoreBleService::onMtuUpdate(uint16_t mtu) {
  portENTER_CRITICAL(&g_ble_mux);
  diag_.negotiated_mtu = mtu;
  diag_.mtu_sufficient_for_ecg = (mtu >= BLE_MIN_ECG_MTU);
  portEXIT_CRITICAL(&g_ble_mux);
}

void CardioCoreBleService::onCharSubscribe(NimBLECharacteristic* chr, uint16_t sub_value) {
  const bool enabled = (sub_value & 0x0001U) != 0U;
  portENTER_CRITICAL(&g_ble_mux);
  if (chr == char_heartbeat_) {
    diag_.sub_heartbeat = enabled;
  } else if (chr == char_ecg_) {
    diag_.sub_ecg = enabled;
  } else if (chr == char_ppg_) {
    diag_.sub_ppg = enabled;
  } else if (chr == char_motion_) {
    diag_.sub_motion = enabled;
  } else if (chr == char_unified_) {
    diag_.sub_unified = enabled;
  }
  portEXIT_CRITICAL(&g_ble_mux);
}

bool CardioCoreBleService::sendHeartbeat(
    uint32_t timestamp_ms,
    uint32_t uptime_s,
    bool ecg_active,
    bool ecg_lead_off,
    bool ecg_saturated,
    bool imu_active) {
  if (char_heartbeat_ == nullptr) {
    return false;
  }

  uint8_t buf[PACKET_SIZE_HEARTBEAT]{};
  const size_t len = encodeHeartbeatPacket(
      buf,
      sizeof(buf),
      timestamp_ms,
      uptime_s,
      FW_VERSION_CODE,
      ecg_active,
      ecg_lead_off,
      ecg_saturated,
      imu_active);
  if (len != PACKET_SIZE_HEARTBEAT) {
    return false;
  }

  char_heartbeat_->setValue(buf, len);

  bool should_notify = false;
  uint16_t handle = BLE_HS_CONN_HANDLE_NONE;
  portENTER_CRITICAL(&g_ble_mux);
  should_notify = diag_.connected && diag_.sub_heartbeat;
  handle = conn_handle_;
  portEXIT_CRITICAL(&g_ble_mux);

  if (!should_notify || handle == BLE_HS_CONN_HANDLE_NONE) {
    return false;
  }

  const bool sent = char_heartbeat_->notify(buf, len, handle);
  portENTER_CRITICAL(&g_ble_mux);
  if (sent) {
    diag_.tx_heartbeat_packets += 1U;
  } else {
    diag_.failed_notify_count += 1U;
  }
  portEXIT_CRITICAL(&g_ble_mux);
  return sent;
}

bool CardioCoreBleService::sendEcgBatch(
    uint32_t timestamp_ms,
    uint8_t sequence,
    const EcgSample* samples,
    size_t sample_count) {
  if (char_ecg_ == nullptr) {
    return false;
  }

  bool connected = false;
  bool subscribed = false;
  uint16_t mtu = 23;
  uint16_t handle = BLE_HS_CONN_HANDLE_NONE;
  portENTER_CRITICAL(&g_ble_mux);
  connected = diag_.connected;
  subscribed = diag_.sub_ecg;
  mtu = diag_.negotiated_mtu;
  handle = conn_handle_;
  portEXIT_CRITICAL(&g_ble_mux);

  if (!connected || !subscribed || handle == BLE_HS_CONN_HANDLE_NONE) {
    return false;
  }

  // Enforce ATT MTU >= 59 bytes; never send silently truncated 56-byte ECG packets.
  if (mtu < BLE_MIN_ECG_MTU) {
    portENTER_CRITICAL(&g_ble_mux);
    diag_.dropped_ecg_packets_mtu += 1U;
    portEXIT_CRITICAL(&g_ble_mux);
    return false;
  }

  uint8_t buf[PACKET_SIZE_ECG]{};
  const size_t len =
      encodeEcgPacket(buf, sizeof(buf), timestamp_ms, sequence, samples, sample_count);
  if (len != PACKET_SIZE_ECG) {
    return false;
  }

  const bool sent = char_ecg_->notify(buf, len, handle);
  portENTER_CRITICAL(&g_ble_mux);
  if (sent) {
    diag_.tx_ecg_packets += 1U;
  } else {
    diag_.failed_notify_count += 1U;
  }
  portEXIT_CRITICAL(&g_ble_mux);
  return sent;
}

bool CardioCoreBleService::sendMotion(uint32_t timestamp_ms, const ImuSample& imu_sample) {
  if (char_motion_ == nullptr) {
    return false;
  }

  uint8_t buf[PACKET_SIZE_MOTION]{};
  const size_t len = encodeMotionPacket(buf, sizeof(buf), timestamp_ms, imu_sample);
  if (len != PACKET_SIZE_MOTION) {
    return false;
  }

  char_motion_->setValue(buf, len);

  bool should_notify = false;
  uint16_t handle = BLE_HS_CONN_HANDLE_NONE;
  portENTER_CRITICAL(&g_ble_mux);
  should_notify = diag_.connected && diag_.sub_motion;
  handle = conn_handle_;
  portEXIT_CRITICAL(&g_ble_mux);

  if (!should_notify || handle == BLE_HS_CONN_HANDLE_NONE) {
    return false;
  }

  const bool sent = char_motion_->notify(buf, len, handle);
  portENTER_CRITICAL(&g_ble_mux);
  if (sent) {
    diag_.tx_motion_packets += 1U;
  } else {
    diag_.failed_notify_count += 1U;
  }
  portEXIT_CRITICAL(&g_ble_mux);
  return sent;
}

bool CardioCoreBleService::sendUnified(
    uint32_t timestamp_ms,
    bool ecg_active,
    bool ecg_lead_off,
    bool ecg_saturated,
    const ImuSample& imu_sample) {
  if (char_unified_ == nullptr) {
    return false;
  }

  uint8_t buf[PACKET_SIZE_UNIFIED]{};
  const size_t len = encodeUnifiedPacket(
      buf,
      sizeof(buf),
      timestamp_ms,
      ecg_active,
      ecg_lead_off,
      ecg_saturated,
      imu_sample);
  if (len != PACKET_SIZE_UNIFIED) {
    return false;
  }

  char_unified_->setValue(buf, len);

  bool should_notify = false;
  uint16_t handle = BLE_HS_CONN_HANDLE_NONE;
  portENTER_CRITICAL(&g_ble_mux);
  should_notify = diag_.connected && diag_.sub_unified;
  handle = conn_handle_;
  portEXIT_CRITICAL(&g_ble_mux);

  if (!should_notify || handle == BLE_HS_CONN_HANDLE_NONE) {
    return false;
  }

  const bool sent = char_unified_->notify(buf, len, handle);
  portENTER_CRITICAL(&g_ble_mux);
  if (sent) {
    diag_.tx_unified_packets += 1U;
  } else {
    diag_.failed_notify_count += 1U;
  }
  portEXIT_CRITICAL(&g_ble_mux);
  return sent;
}

bool CardioCoreBleService::sendPpgBatch(
    uint32_t timestamp_ms,
    uint8_t sequence,
    const PpgSample* samples,
    size_t sample_count,
    bool sensor_connected,
    bool i2c_fault) {
  if (!HARDWARE_PPG_ENABLED || char_ppg_ == nullptr) {
    return false;
  }

  bool connected = false;
  bool subscribed = false;
  uint16_t mtu = 23;
  uint16_t handle = BLE_HS_CONN_HANDLE_NONE;
  portENTER_CRITICAL(&g_ble_mux);
  connected = diag_.connected;
  subscribed = diag_.sub_ppg;
  mtu = diag_.negotiated_mtu;
  handle = conn_handle_;
  portEXIT_CRITICAL(&g_ble_mux);

  if (!connected || !subscribed || handle == BLE_HS_CONN_HANDLE_NONE) {
    return false;
  }
  if (mtu < BLE_MIN_PPG_MTU) {
    portENTER_CRITICAL(&g_ble_mux);
    diag_.dropped_ppg_packets_mtu += 1U;
    portEXIT_CRITICAL(&g_ble_mux);
    return false;
  }

  uint8_t buf[PACKET_SIZE_PPG_RAW]{};
  const size_t len = encodePpgRawBatchPacket(
      buf,
      sizeof(buf),
      timestamp_ms,
      sequence,
      static_cast<uint8_t>(PPG_SAMPLE_RATE_HZ),
      samples,
      sample_count,
      sensor_connected,
      i2c_fault);
  if (len != PACKET_SIZE_PPG_RAW) {
    return false;
  }

  const bool sent = char_ppg_->notify(buf, len, handle);
  portENTER_CRITICAL(&g_ble_mux);
  if (sent) {
    diag_.tx_ppg_packets += 1U;
  } else {
    diag_.failed_notify_count += 1U;
  }
  portEXIT_CRITICAL(&g_ble_mux);
  return sent;
}

BleDiagnostics CardioCoreBleService::getDiagnostics() const {
  BleDiagnostics copy{};
  portENTER_CRITICAL(&g_ble_mux);
  copy = diag_;
  portEXIT_CRITICAL(&g_ble_mux);
  return copy;
}

} // namespace cardiocore
