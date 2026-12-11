/// CardioCore Edge ESP32-C3 BLE GATT Specification (v1.1.0) & Configuration Constants
/// Matches GATTSpecification.md v1.1.0 and ESP32-C3 SuperMini firmware parameters.
class BleConstants {
  BleConstants._();

  // Device Advertising Filter Prefixes
  static const List<String> deviceNamePrefixes = [
    'CardioCore-C3',
    'CardioCore',
    'CardioCore Edge',
    'CCE-',
    'ESP32-C3',
  ];
  static const String defaultDeviceName = 'CardioCore-C3';

  // Timing & Connection Parameters
  static const Duration scanTimeout = Duration(seconds: 12);
  static const Duration connectTimeout = Duration(seconds: 10);
  static const int reconnectMaxAttempts = 5;
  static const Duration reconnectInitialDelay = Duration(milliseconds: 1500);
  static const Duration reconnectMaxDelay = Duration(seconds: 10);
  static const Duration rssiPollInterval = Duration(seconds: 3);
  static const Duration telemetryThrottle = Duration(milliseconds: 100);

  // Target ECG Parameters (AD8232 + ESP32-C3 12-bit SAR ADC)
  static const int ecgSampleRateHz = 250;
  static const int ecgAdcMidpoint = 2048; // Centered 12-bit midpoint (0..4095 -> -2048..+2047)
  static const int ecgAdcMinRaw = 0;
  static const int ecgAdcMaxRaw = 4095;
  static const double ecgLegacyScaleDivisor = 4096.0;
  static const int ecgDefaultBatchSize = 25; // 25 samples per packet = 10 pkts/s (250 Hz)

  // ATT MTU constraints: 3-byte ATT notification header + 56-byte ECG payload = 59 bytes
  static const int minRequiredEcgMtu = 59;
  static const int minRequiredPpgMtu = 91; // 3B ATT + 88B PPG dual-wavelength batch
  static const int minNegotiatedMtu = 64;
  static const int preferredMtu = 185;

  // PPG (MAX30102/101) target acquisition constants (hardware disabled by default)
  static const int ppgSampleRateHz = 50;
  static const int ppgSamplesPerPacket = 10;
  static const int ppgUnavailableSentinel = 0xFFFFFFFF;

  // -------------------------------------------------------------
  // GATT 128-bit & 16-bit Service & Characteristic UUIDs
  // -------------------------------------------------------------

  // Primary CardioCore Telemetry Service
  static const String primaryServiceUuid = '19b10000-e8f2-537e-4f6c-d104768a1214';

  // Heartbeat / Ping (Read, Notify)
  static const String heartbeatCharUuid = '19b10001-e8f2-537e-4f6c-d104768a1214';

  // Battery Service (Bluetooth SIG standard + Vendor fallback, optional until battery HW wired)
  static const String batteryServiceSigUuid = '0000180f-0000-1000-8000-00805f9b34fb';
  static const String batteryCharSigUuid = '00002a19-0000-1000-8000-00805f9b34fb';
  static const String devBatteryCharUuid = '19b10002-e8f2-537e-4f6c-d104768a1214';

  // Heart Rate & HRV (Bluetooth SIG standard + Vendor fallback)
  static const String heartRateServiceSigUuid = '0000180d-0000-1000-8000-00805f9b34fb';
  static const String heartRateCharSigUuid = '00002a37-0000-1000-8000-00805f9b34fb';
  static const String devHeartRateCharUuid = '19b10003-e8f2-537e-4f6c-d104768a1214';

  // AD8232 Single-Lead ECG Waveform Stream (Batched 250 Hz, Lead-I)
  static const String ecgStreamCharUuid = '19b10004-e8f2-537e-4f6c-d104768a1214';

  // MAX30100 SpO2 & PPG Stream (Optional / Temporarily Disabled due to power issue)
  static const String spo2StreamCharUuid = '19b10005-e8f2-537e-4f6c-d104768a1214';

  // 19B10006 (Skin Temperature) permanently deprecated & removed in GATT v1.1.0

  // MPU6050 6-Axis Motion & Activity Index
  static const String motionCharUuid = '19b10007-e8f2-537e-4f6c-d104768a1214';

  // Unified Composite Telemetry Packet (19-byte v1.1.0 / 17-byte legacy)
  static const String unifiedTelemetryCharUuid = '19b10008-e8f2-537e-4f6c-d104768a1214';
}
