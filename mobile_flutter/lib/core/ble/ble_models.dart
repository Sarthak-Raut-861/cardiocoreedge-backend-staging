import 'dart:math' as math;

/// BLE Connection State lifecycle
enum BleConnectionStatus {
  disconnected,
  scanning,
  connecting,
  connected,
  streaming,
  reconnecting,
  error,
}

/// Signal Quality Index (SQI) according to GATT Specification v1.1.0 Section 3
enum BleSignalQuality {
  unknown,
  poor,
  fair,
  good;

  static BleSignalQuality fromCode(int code) {
    switch (code & 0x03) {
      case 0x01:
        return BleSignalQuality.poor;
      case 0x02:
        return BleSignalQuality.fair;
      case 0x03:
        return BleSignalQuality.good;
      case 0x00:
      default:
        return BleSignalQuality.unknown;
    }
  }

  static BleSignalQuality fromString(String? text) {
    if (text == null) return BleSignalQuality.unknown;
    final upper = text.toUpperCase();
    if (upper == 'EXCELLENT' || upper == 'GOOD' || upper == 'HIGH') {
      return BleSignalQuality.good;
    }
    if (upper == 'FAIR' || upper == 'MODERATE') {
      return BleSignalQuality.fair;
    }
    if (upper == 'POOR' || upper == 'LOW') {
      return BleSignalQuality.poor;
    }
    return BleSignalQuality.unknown;
  }
}

/// Units for decoded ECG sample values.
/// Uncalibrated AD8232 12-bit ADC samples MUST use [adcCounts], never millivolts.
enum BleEcgUnit {
  adcCounts,
  normalized,
}

/// Discovered BLE Peripheral advertisement
class BleScanResult {
  final String id;
  final String name;
  final int rssi;
  final bool isConnectable;

  const BleScanResult({
    required this.id,
    required this.name,
    required this.rssi,
    this.isConnectable = true,
  });

  @override
  String toString() => 'BleScanResult(id: $id, name: $name, rssi: $rssi dBm)';
}

/// 12-byte Heartbeat / Ping payload (`19B10001`)
class BleHeartbeat {
  final int timestampMs;
  final int uptimeSeconds;
  final String firmwareVersion;
  final int statusFlags;
  final int? batteryPct; // null when 0xFF (battery hardware unavailable)

  const BleHeartbeat({
    required this.timestampMs,
    required this.uptimeSeconds,
    required this.firmwareVersion,
    required this.statusFlags,
    this.batteryPct,
  });

  bool get isEcgActive => (statusFlags & 0x01) != 0;
  bool get isLeadOff => (statusFlags & 0x02) != 0;
  bool get isAdcSaturated => (statusFlags & 0x04) != 0;
  bool get isImuActive => (statusFlags & 0x08) != 0;
  bool get isSpo2Active => (statusFlags & 0x10) != 0;
  bool get isBatteryActive => (statusFlags & 0x20) != 0;
}

/// Battery Level & Power State (`0x2A19` or `19B10002`)
class BleBattery {
  final int level; // 0 - 100%
  final int? voltageMv;
  final bool isCharging;
  final DateTime timestamp;

  const BleBattery({
    required this.level,
    this.voltageMv,
    this.isCharging = false,
    required this.timestamp,
  });
}

/// Heart Rate & Optional HRV Sample (SIG `0x2A37` or Vendor `19B10003`)
class BleHeartRate {
  final int bpm;
  final int? rrIntervalMs; // Single beat-to-beat interval from SIG 0x2A37 (NOT RMSSD)
  final int? hrvRmssd; // True RMSSD in milliseconds (computed over >=2 RRs or from vendor packet)
  final BleSignalQuality signalQuality;
  final DateTime timestamp;
  final String source;

  const BleHeartRate({
    required this.bpm,
    this.rrIntervalMs,
    this.hrvRmssd,
    this.signalQuality = BleSignalQuality.good,
    required this.timestamp,
    this.source = 'BLE_HR',
  });
}

/// Single-Lead ECG Batched Samples (`19B10004`, 250 Hz Lead-I)
class BleEcgBatch {
  final DateTime timestamp;
  final int? deviceTimestampMs;
  final int sampleRate; // Target 250 Hz
  final String lead; // 'Lead I'
  final BleSignalQuality signalQuality;
  final List<double> samples;
  final BleEcgUnit unit;
  final bool isLeadOff;
  final bool isSaturated;
  final int sequenceNumber;

  const BleEcgBatch({
    required this.timestamp,
    this.deviceTimestampMs,
    this.sampleRate = 250,
    this.lead = 'Lead I',
    this.signalQuality = BleSignalQuality.good,
    required this.samples,
    this.unit = BleEcgUnit.adcCounts,
    this.isLeadOff = false,
    this.isSaturated = false,
    this.sequenceNumber = 0,
  });

  int get count => samples.length;
  bool get isValid => !isLeadOff && !isSaturated && signalQuality != BleSignalQuality.unknown;
}

/// SpO2 & Pulse Oximeter Sample (`19B10005` — optional / temporarily disabled)
class BleSpo2 {
  final int spo2; // 70 - 100%
  final int? pulseRate; // bpm
  final int? rawIrAc;
  final BleSignalQuality signalQuality;
  final DateTime timestamp;

  const BleSpo2({
    required this.spo2,
    this.pulseRate,
    this.rawIrAc,
    this.signalQuality = BleSignalQuality.good,
    required this.timestamp,
  });
}

/// Raw Dual-Wavelength Optical PPG Batch (`19B10005`, 88-byte GATT Phase F frame)
class BlePpgBatch {
  final DateTime timestamp;
  final int? deviceTimestampMs;
  final int sequenceNumber;
  final int ppgFlags;
  final int sampleRateHz;
  final List<double> redSamples;
  final List<double> irSamples;
  final bool fingerPresent;
  final bool isSaturated;
  final bool fifoOverflow;
  final bool isCalibrated;
  final bool sensorConnected;
  final bool i2cFault;
  final BleSignalQuality signalQuality;

  const BlePpgBatch({
    required this.timestamp,
    this.deviceTimestampMs,
    this.sequenceNumber = 0,
    this.ppgFlags = 0,
    this.sampleRateHz = 50,
    required this.redSamples,
    required this.irSamples,
    this.fingerPresent = false,
    this.isSaturated = false,
    this.fifoOverflow = false,
    this.isCalibrated = false,
    this.sensorConnected = false,
    this.i2cFault = false,
    this.signalQuality = BleSignalQuality.unknown,
  });
}

/// MPU6050 Motion & Activity Index (`19B10007`)
class BleMotion {
  final String activityLevel; // 'Rest', 'Walking', 'Active'
  final double motionIndex; // 0.0 - 1.0 (gravity-compensated dynamic acceleration magnitude in g)
  final double ax; // In g
  final double ay;
  final double az;
  final int? deviceTimestampMs;
  final DateTime timestamp;

  const BleMotion({
    required this.activityLevel,
    required this.motionIndex,
    required this.ax,
    required this.ay,
    required this.az,
    this.deviceTimestampMs,
    required this.timestamp,
  });

  int get axMg => (ax * 1000.0).round();
  int get ayMg => (ay * 1000.0).round();
  int get azMg => (az * 1000.0).round();
  double get magnitudeG => math.sqrt(ax * ax + ay * ay + az * az);
  int get magnitudeMg => (magnitudeG * 1000.0).round();
  int get motionIntensityMg => (motionIndex * 1000.0).round();
}

/// Unified Telemetry Packet (`19B10008`, skin temperature permanently removed)
class BleTelemetryPacket {
  final DateTime timestamp;
  final int? deviceTimestampMs;
  final String deviceId;
  final int? packetIndex;
  final BleSignalQuality signalQuality;
  final int? heartRate;
  final int? hrvRmssd;
  final int? spo2;
  final int? battery;
  final BleMotion? motion;
  final List<double>? ecgSamples;
  final int validityFlags;
  final bool isLeadOff;
  final bool isSaturated;

  const BleTelemetryPacket({
    required this.timestamp,
    this.deviceTimestampMs,
    required this.deviceId,
    this.packetIndex,
    this.signalQuality = BleSignalQuality.unknown,
    this.heartRate,
    this.hrvRmssd,
    this.spo2,
    this.battery,
    this.motion,
    this.ecgSamples,
    this.validityFlags = 0,
    this.isLeadOff = false,
    this.isSaturated = false,
  });
}

/// Phone-measured BLE telemetry diagnostics & sensor availability state.
/// All packet/sample rates and sequence gap metrics are measured independently on
/// the mobile receiver rather than trusting remote firmware transmission counters.
class WearableDiagnostics {
  final BleConnectionStatus connectionStatus;
  final int? negotiatedMtu;
  final int ecgPacketsPerSec;
  final int ecgSamplesPerSec;
  final int motionPacketsPerSec;
  final int heartbeatPacketsPerSec;
  final int unifiedPacketsPerSec;
  final int totalEcgPackets;
  final int totalEcgSamples;
  final int totalMotionPackets;
  final int totalHeartbeatPackets;
  final int totalUnifiedPackets;
  final int? lastEcgSequence;
  final int ecgSequenceGaps;
  final int ecgMissedPackets;
  final int duplicateEcgPacketsIgnored;
  final int outOfOrderEcgPackets;
  final DateTime? lastPacketAt;
  final int? lastDeviceTimestampMs;
  final int? deviceUptimeSeconds;
  final int connectionUptimeSeconds;
  final int reconnectAttempts;
  final int ecgBufferLength;
  final double? lastEcgMin;
  final double? lastEcgMax;
  final bool isLeadOff;
  final bool isSaturated;
  final BleSignalQuality signalQuality;
  final int? axMg;
  final int? ayMg;
  final int? azMg;
  final int? accelMagnitudeMg;
  final int? motionIntensityMg;
  final String? activityLevel;
  final bool hasEcg;
  final bool hasMotion;
  final bool hasHeartRate;
  final bool hasHrv;
  final bool hasSpo2;
  final bool hasBattery;

  const WearableDiagnostics({
    this.connectionStatus = BleConnectionStatus.disconnected,
    this.negotiatedMtu,
    this.ecgPacketsPerSec = 0,
    this.ecgSamplesPerSec = 0,
    this.motionPacketsPerSec = 0,
    this.heartbeatPacketsPerSec = 0,
    this.unifiedPacketsPerSec = 0,
    this.totalEcgPackets = 0,
    this.totalEcgSamples = 0,
    this.totalMotionPackets = 0,
    this.totalHeartbeatPackets = 0,
    this.totalUnifiedPackets = 0,
    this.lastEcgSequence,
    this.ecgSequenceGaps = 0,
    this.ecgMissedPackets = 0,
    this.duplicateEcgPacketsIgnored = 0,
    this.outOfOrderEcgPackets = 0,
    this.lastPacketAt,
    this.lastDeviceTimestampMs,
    this.deviceUptimeSeconds,
    this.connectionUptimeSeconds = 0,
    this.reconnectAttempts = 0,
    this.ecgBufferLength = 0,
    this.lastEcgMin,
    this.lastEcgMax,
    this.isLeadOff = false,
    this.isSaturated = false,
    this.signalQuality = BleSignalQuality.unknown,
    this.axMg,
    this.ayMg,
    this.azMg,
    this.accelMagnitudeMg,
    this.motionIntensityMg,
    this.activityLevel,
    this.hasEcg = false,
    this.hasMotion = false,
    this.hasHeartRate = false,
    this.hasHrv = false,
    this.hasSpo2 = false,
    this.hasBattery = false,
  });

  WearableDiagnostics copyWith({
    BleConnectionStatus? connectionStatus,
    int? negotiatedMtu,
    bool clearMtu = false,
    int? ecgPacketsPerSec,
    int? ecgSamplesPerSec,
    int? motionPacketsPerSec,
    int? heartbeatPacketsPerSec,
    int? unifiedPacketsPerSec,
    int? totalEcgPackets,
    int? totalEcgSamples,
    int? totalMotionPackets,
    int? totalHeartbeatPackets,
    int? totalUnifiedPackets,
    int? lastEcgSequence,
    bool clearLastEcgSequence = false,
    int? ecgSequenceGaps,
    int? ecgMissedPackets,
    int? duplicateEcgPacketsIgnored,
    int? outOfOrderEcgPackets,
    DateTime? lastPacketAt,
    int? lastDeviceTimestampMs,
    int? deviceUptimeSeconds,
    int? connectionUptimeSeconds,
    int? reconnectAttempts,
    int? ecgBufferLength,
    double? lastEcgMin,
    double? lastEcgMax,
    bool? isLeadOff,
    bool? isSaturated,
    BleSignalQuality? signalQuality,
    int? axMg,
    int? ayMg,
    int? azMg,
    int? accelMagnitudeMg,
    int? motionIntensityMg,
    String? activityLevel,
    bool? hasEcg,
    bool? hasMotion,
    bool? hasHeartRate,
    bool? hasHrv,
    bool? hasSpo2,
    bool? hasBattery,
  }) {
    return WearableDiagnostics(
      connectionStatus: connectionStatus ?? this.connectionStatus,
      negotiatedMtu: clearMtu ? null : (negotiatedMtu ?? this.negotiatedMtu),
      ecgPacketsPerSec: ecgPacketsPerSec ?? this.ecgPacketsPerSec,
      ecgSamplesPerSec: ecgSamplesPerSec ?? this.ecgSamplesPerSec,
      motionPacketsPerSec: motionPacketsPerSec ?? this.motionPacketsPerSec,
      heartbeatPacketsPerSec: heartbeatPacketsPerSec ?? this.heartbeatPacketsPerSec,
      unifiedPacketsPerSec: unifiedPacketsPerSec ?? this.unifiedPacketsPerSec,
      totalEcgPackets: totalEcgPackets ?? this.totalEcgPackets,
      totalEcgSamples: totalEcgSamples ?? this.totalEcgSamples,
      totalMotionPackets: totalMotionPackets ?? this.totalMotionPackets,
      totalHeartbeatPackets: totalHeartbeatPackets ?? this.totalHeartbeatPackets,
      totalUnifiedPackets: totalUnifiedPackets ?? this.totalUnifiedPackets,
      lastEcgSequence: clearLastEcgSequence ? null : (lastEcgSequence ?? this.lastEcgSequence),
      ecgSequenceGaps: ecgSequenceGaps ?? this.ecgSequenceGaps,
      ecgMissedPackets: ecgMissedPackets ?? this.ecgMissedPackets,
      duplicateEcgPacketsIgnored: duplicateEcgPacketsIgnored ?? this.duplicateEcgPacketsIgnored,
      outOfOrderEcgPackets: outOfOrderEcgPackets ?? this.outOfOrderEcgPackets,
      lastPacketAt: lastPacketAt ?? this.lastPacketAt,
      lastDeviceTimestampMs: lastDeviceTimestampMs ?? this.lastDeviceTimestampMs,
      deviceUptimeSeconds: deviceUptimeSeconds ?? this.deviceUptimeSeconds,
      connectionUptimeSeconds: connectionUptimeSeconds ?? this.connectionUptimeSeconds,
      reconnectAttempts: reconnectAttempts ?? this.reconnectAttempts,
      ecgBufferLength: ecgBufferLength ?? this.ecgBufferLength,
      lastEcgMin: lastEcgMin ?? this.lastEcgMin,
      lastEcgMax: lastEcgMax ?? this.lastEcgMax,
      isLeadOff: isLeadOff ?? this.isLeadOff,
      isSaturated: isSaturated ?? this.isSaturated,
      signalQuality: signalQuality ?? this.signalQuality,
      axMg: axMg ?? this.axMg,
      ayMg: ayMg ?? this.ayMg,
      azMg: azMg ?? this.azMg,
      accelMagnitudeMg: accelMagnitudeMg ?? this.accelMagnitudeMg,
      motionIntensityMg: motionIntensityMg ?? this.motionIntensityMg,
      activityLevel: activityLevel ?? this.activityLevel,
      hasEcg: hasEcg ?? this.hasEcg,
      hasMotion: hasMotion ?? this.hasMotion,
      hasHeartRate: hasHeartRate ?? this.hasHeartRate,
      hasHrv: hasHrv ?? this.hasHrv,
      hasSpo2: hasSpo2 ?? this.hasSpo2,
      hasBattery: hasBattery ?? this.hasBattery,
    );
  }
}
