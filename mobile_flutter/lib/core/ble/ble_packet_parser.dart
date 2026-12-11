import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'ble_constants.dart';
import 'ble_models.dart';

/// Parser for ESP32-C3 (GATT v1.1.0) BLE characteristic byte payloads and JSON fallbacks.
class BlePacketParser {
  BlePacketParser._();

  /// Compute gravity-compensated dynamic acceleration magnitude in g, clamped to [0.0, 1.0].
  /// Shared identically between [parseMotion] and [parseUnifiedTelemetry].
  static double computeMotionIndex(double ax, double ay, double az) {
    final totalG = math.sqrt(ax * ax + ay * ay + az * az);
    final dynamicG = (totalG - 1.0).abs().clamp(0.0, 1.0);
    return double.parse(dynamicG.toStringAsFixed(3));
  }

  /// Compute true RMSSD (ms) from >= 2 consecutive valid R-R intervals (ms).
  /// Returns null when fewer than 2 intervals are available.
  static int? computeRmssdFromRr(List<int> rrIntervalsMs) {
    if (rrIntervalsMs.length < 2) return null;
    double sumSqDiff = 0.0;
    int validPairs = 0;
    for (int i = 1; i < rrIntervalsMs.length; i++) {
      final prev = rrIntervalsMs[i - 1];
      final curr = rrIntervalsMs[i];
      if (prev >= 250 && prev <= 2500 && curr >= 250 && curr <= 2500) {
        final diff = (curr - prev).toDouble();
        sumSqDiff += diff * diff;
        validPairs++;
      }
    }
    if (validPairs == 0) return null;
    return math.sqrt(sumSqDiff / validPairs).round();
  }

  /// Parse Heartbeat characteristic payload (`19B10001`)
  static BleHeartbeat? parseHeartbeat(List<int> bytes) {
    if (bytes.isEmpty) return null;

    // 12-byte binary format: [uint32 ts, uint32 uptime, uint16 fw, uint8 flags, uint8 batt]
    if (bytes.length >= 12 && bytes[0] != 123 /* '{' */) {
      final bd = ByteData.sublistView(Uint8List.fromList(bytes));
      final ts = bd.getUint32(0, Endian.little);
      final uptime = bd.getUint32(4, Endian.little);
      final fwRaw = bd.getUint16(8, Endian.little);
      final flags = bd.getUint8(10);
      final batt = bd.getUint8(11);
      final fwMajor = (fwRaw >> 8) & 0xFF;
      final fwMinor = fwRaw & 0xFF;

      return BleHeartbeat(
        timestampMs: ts,
        uptimeSeconds: uptime,
        firmwareVersion: 'v$fwMajor.$fwMinor',
        statusFlags: flags,
        batteryPct: batt <= 100 ? batt : null,
      );
    }

    // JSON fallback
    try {
      final text = utf8.decode(bytes);
      final json = jsonDecode(text);
      if (json is Map<String, dynamic>) {
        final batt = (json['battery'] as num?)?.toInt();
        return BleHeartbeat(
          timestampMs: json['timestamp'] as int? ?? DateTime.now().millisecondsSinceEpoch,
          uptimeSeconds: json['uptime'] as int? ?? 0,
          firmwareVersion: json['firmwareVersion'] as String? ?? json['fw'] as String? ?? 'v1.1.0',
          statusFlags: json['flags'] as int? ?? 0,
          batteryPct: (batt != null && batt >= 0 && batt <= 100) ? batt : null,
        );
      }
    } catch (_) {
      // Not JSON
    }

    return null;
  }

  /// Parse Battery characteristic (Standard 1-byte SIG, 2-byte, 4-byte vendor, or JSON).
  /// Returns null when unavailable sentinel (> 100, e.g. 0xFF) is received.
  static BleBattery? parseBattery(List<int> bytes) {
    if (bytes.isEmpty) return null;

    // Standard 1-byte Bluetooth SIG
    if (bytes.length == 1) {
      final level = bytes[0];
      if (level > 100) return null;
      return BleBattery(level: level, timestamp: DateTime.now());
    }

    // 2-byte format (level + charging boolean)
    if (bytes.length == 2 && bytes[0] != 123) {
      final level = bytes[0];
      if (level > 100) return null;
      final isCharging = bytes[1] == 1;
      return BleBattery(
        level: level,
        isCharging: isCharging,
        timestamp: DateTime.now(),
      );
    }

    // 4-byte vendor binary: [uint8 level, uint16 voltage_mv, uint8 is_charging]
    if (bytes.length == 4 && bytes[0] != 123) {
      final bd = ByteData.sublistView(Uint8List.fromList(bytes));
      final level = bd.getUint8(0);
      if (level > 100) return null;
      final voltage = bd.getUint16(1, Endian.little);
      final isCharging = bd.getUint8(3) == 1;
      return BleBattery(
        level: level,
        voltageMv: voltage > 0 ? voltage : null,
        isCharging: isCharging,
        timestamp: DateTime.now(),
      );
    }

    // JSON format
    try {
      final text = utf8.decode(bytes);
      final json = jsonDecode(text);
      if (json is Map<String, dynamic>) {
        final rawLvl = (json['battery'] ?? json['level']) as num?;
        if (rawLvl != null && rawLvl >= 0 && rawLvl <= 100) {
          return BleBattery(
            level: rawLvl.toInt(),
            voltageMv: (json['voltage'] as num?)?.toInt(),
            isCharging: json['charging'] == true || json['isCharging'] == true,
            timestamp: DateTime.now(),
          );
        }
      }
    } catch (_) {}

    return null;
  }

  /// Parse Heart Rate characteristic (SIG `0x2A37`, 6-byte vendor `19B10003`, or JSON).
  /// Pass [isVendorFormat] explicitly when routing by characteristic UUID to avoid
  /// 6-byte vendor timestamp bytes being misread as SIG `0x2A37` flags.
  static BleHeartRate? parseHeartRate(List<int> bytes, {bool? isVendorFormat}) {
    if (bytes.isEmpty) return null;

    if (bytes[0] != 123 /* '{' */) {
      // Explicit or unambiguous 6-byte vendor binary: [uint32 ts, uint8 bpm, uint8 hrv_rmssd]
      if (isVendorFormat == true || (isVendorFormat == null && bytes.length == 6 && (bytes[0] & 0x08) == 0)) {
        if (bytes.length >= 6) {
          final bd = ByteData.sublistView(Uint8List.fromList(bytes));
          final bpm = bd.getUint8(4);
          final hrv = bd.getUint8(5);
          if (bpm >= 30 && bpm <= 240) {
            return BleHeartRate(
              bpm: bpm,
              hrvRmssd: hrv > 0 ? hrv : null,
              signalQuality: BleSignalQuality.good,
              timestamp: DateTime.now(),
              source: 'VENDOR_HR',
            );
          }
        }
        if (isVendorFormat == true) return null;
      }

      // Standard Bluetooth SIG Heart Rate Measurement (UUID 0x2A37)
      if (bytes.length >= 2) {
        final flags = bytes[0];
        final isUint16 = (flags & 0x01) != 0;
        int bpm = 0;
        int offset = 1;

        if (isUint16 && bytes.length >= 3) {
          bpm = bytes[1] | (bytes[2] << 8);
          offset = 3;
        } else {
          bpm = bytes[1];
          offset = 2;
        }

        // Energy Expended present (bit 3) consumes 2 bytes before RR-intervals
        if ((flags & 0x08) != 0) {
          offset += 2;
        }

        // RR-interval present (bit 4) -> 1/1024s resolution converted to ms (NOT RMSSD!)
        int? rrIntervalMs;
        if ((flags & 0x10) != 0 && bytes.length >= offset + 2) {
          final rrRaw = bytes[offset] | (bytes[offset + 1] << 8);
          if (rrRaw > 0) {
            rrIntervalMs = (rrRaw * 1000) ~/ 1024;
          }
        }

        if (bpm >= 30 && bpm <= 240) {
          return BleHeartRate(
            bpm: bpm,
            rrIntervalMs: rrIntervalMs,
            hrvRmssd: null, // Must be computed over >= 2 consecutive RR intervals
            signalQuality: BleSignalQuality.good,
            timestamp: DateTime.now(),
            source: 'SIG_0x2A37',
          );
        }
      }
    }

    // JSON format
    try {
      final text = utf8.decode(bytes);
      final json = jsonDecode(text);
      if (json is Map<String, dynamic>) {
        final bpmVal = (json['bpm'] ?? json['heartRate'] ?? json['hr']) as num?;
        if (bpmVal != null && bpmVal >= 30 && bpmVal <= 240) {
          return BleHeartRate(
            bpm: bpmVal.toInt(),
            rrIntervalMs: (json['rr'] as num?)?.toInt(),
            hrvRmssd: (json['hrv'] ?? json['rmssd']) as int?,
            signalQuality: BleSignalQuality.fromString(json['quality'] as String?),
            timestamp: DateTime.now(),
            source: 'JSON_HR',
          );
        }
      }
    } catch (_) {}

    return null;
  }

  /// Parse Single-Lead ECG Batched Waveform (`19B10004`, 250 Hz Lead-I).
  /// Preserves raw signed centered ADC counts when `sqi_flags & 0x10 != 0`.
  static BleEcgBatch? parseEcg(List<int> bytes) {
    if (bytes.isEmpty) return null;

    // JSON batch format
    if (bytes[0] == 123) {
      try {
        final text = utf8.decode(bytes);
        final json = jsonDecode(text);
        if (json is Map<String, dynamic> && json['samples'] is List) {
          final rawList = json['samples'] as List;
          final samples = rawList.map((e) => (e as num).toDouble()).toList();
          final unitStr = (json['unit'] as String?)?.toLowerCase();
          final unit = unitStr == 'adccounts' || unitStr == 'adc_counts'
              ? BleEcgUnit.adcCounts
              : BleEcgUnit.normalized;
          return BleEcgBatch(
            timestamp: DateTime.now(),
            deviceTimestampMs: (json['timestamp'] as num?)?.toInt(),
            sampleRate: json['sampleRate'] as int? ?? BleConstants.ecgSampleRateHz,
            lead: json['lead'] as String? ?? 'Lead I',
            signalQuality: BleSignalQuality.fromString(json['quality'] as String?),
            samples: samples,
            unit: unit,
            isLeadOff: json['leadOff'] == true,
            isSaturated: json['saturated'] == true,
          );
        }
      } catch (_) {}
    }

    // 1) Standardized 56-byte format:
    //    [uint32 ts_ms, uint8 seq, uint8 sqi_flags, 25 x int16 LE samples]
    if (bytes.length == 56) {
      try {
        final bd = ByteData.sublistView(Uint8List.fromList(bytes));
        final tsMs = bd.getUint32(0, Endian.little);
        final seq = bd.getUint8(4);
        final sqiFlags = bd.getUint8(5);
        final sqi = BleSignalQuality.fromCode(sqiFlags);
        final isLeadOff = (sqiFlags & 0x04) != 0;
        final isSaturated = (sqiFlags & 0x08) != 0;
        final isAdcCounts = (sqiFlags & 0x10) != 0;
        const sampleCount = 25;

        final samples = List<double>.generate(sampleCount, (i) {
          final rawInt16 = bd.getInt16(6 + (i * 2), Endian.little);
          if (isAdcCounts) {
            return rawInt16.toDouble();
          }
          return double.parse((rawInt16 / BleConstants.ecgLegacyScaleDivisor).toStringAsFixed(4));
        });

        return BleEcgBatch(
          timestamp: DateTime.now(),
          deviceTimestampMs: tsMs,
          sampleRate: BleConstants.ecgSampleRateHz,
          lead: 'Lead I',
          signalQuality: isLeadOff ? BleSignalQuality.unknown : sqi,
          samples: samples,
          unit: isAdcCounts ? BleEcgUnit.adcCounts : BleEcgUnit.normalized,
          isLeadOff: isLeadOff,
          isSaturated: isSaturated,
          sequenceNumber: seq,
        );
      } catch (_) {}
    }

    // 2) Legacy headerless Int16 LE stream (e.g. 50 bytes = 25 samples)
    if (bytes.length >= 4 && bytes.length % 2 == 0) {
      try {
        final bd = ByteData.sublistView(Uint8List.fromList(bytes));
        final sampleCount = bytes.length ~/ 2;
        final samples = List<double>.generate(sampleCount, (i) {
          final rawInt16 = bd.getInt16(i * 2, Endian.little);
          return double.parse((rawInt16 / BleConstants.ecgLegacyScaleDivisor).toStringAsFixed(4));
        });

        return BleEcgBatch(
          timestamp: DateTime.now(),
          sampleRate: BleConstants.ecgSampleRateHz,
          lead: 'Lead I',
          signalQuality: BleSignalQuality.good,
          samples: samples,
          unit: BleEcgUnit.normalized,
        );
      } catch (_) {}
    }

    return null;
  }

  /// Parse SpO2 & Pulse Oximeter stream (`19B10005` — optional / disabled for MAX30100).
  /// Returns null when unavailable sentinel (0 or 0xFF) is received.
  static BleSpo2? parseSpo2(List<int> bytes) {
    if (bytes.isEmpty) return null;

    // 8-byte binary format: [uint32 ts, uint8 spo2, uint8 pulse, uint16 raw_ir]
    if (bytes.length >= 8 && bytes[0] != 123) {
      final bd = ByteData.sublistView(Uint8List.fromList(bytes));
      final spo2 = bd.getUint8(4);
      final pulse = bd.getUint8(5);
      final rawIr = bd.getUint16(6, Endian.little);

      if (spo2 >= 70 && spo2 <= 100) {
        return BleSpo2(
          spo2: spo2,
          pulseRate: (pulse >= 30 && pulse <= 240) ? pulse : null,
          rawIrAc: rawIr,
          signalQuality: BleSignalQuality.good,
          timestamp: DateTime.now(),
        );
      }
      return null;
    }

    // 2-byte simple binary: [uint8 spo2, uint8 pulse]
    if (bytes.length >= 2 && bytes[0] != 123) {
      final spo2 = bytes[0];
      final pulse = bytes[1];
      if (spo2 >= 70 && spo2 <= 100) {
        return BleSpo2(
          spo2: spo2,
          pulseRate: (pulse >= 30 && pulse <= 240) ? pulse : null,
          signalQuality: BleSignalQuality.good,
          timestamp: DateTime.now(),
        );
      }
      return null;
    }

    // JSON format
    try {
      final text = utf8.decode(bytes);
      final json = jsonDecode(text);
      if (json is Map<String, dynamic> && json['spo2'] != null) {
        final spo2 = (json['spo2'] as num).toInt();
        if (spo2 < 70 || spo2 > 100) return null;
        final pulse = (json['pulseRate'] ?? json['hr']) as num?;
        return BleSpo2(
          spo2: spo2,
          pulseRate: (pulse != null && pulse >= 30 && pulse <= 240) ? pulse.toInt() : null,
          rawIrAc: json['ppg'] as int?,
          signalQuality: BleSignalQuality.fromString(json['quality'] as String?),
          timestamp: DateTime.now(),
        );
      }
    } catch (_) {}

    return null;
  }

  /// Parse 88-byte Dual-Wavelength Raw PPG Batch (`19B10005` Phase F frame) or JSON.
  static BlePpgBatch? parsePpgBatch(List<int> bytes) {
    if (bytes.isEmpty) return null;

    if (bytes[0] == 123) {
      try {
        final json = jsonDecode(utf8.decode(bytes));
        if (json is Map<String, dynamic> && json['red'] is List && json['ir'] is List) {
          return BlePpgBatch(
            timestamp: DateTime.now(),
            deviceTimestampMs: (json['timestamp'] as num?)?.toInt(),
            sequenceNumber: (json['seq'] as num?)?.toInt() ?? 0,
            sampleRateHz: (json['sampleRateHz'] as num?)?.toInt() ?? 50,
            redSamples: (json['red'] as List).map((e) => (e as num).toDouble()).toList(),
            irSamples: (json['ir'] as List).map((e) => (e as num).toDouble()).toList(),
            fingerPresent: json['fingerPresent'] == true,
            isSaturated: json['saturated'] == true,
            fifoOverflow: json['fifoOverflow'] == true,
            isCalibrated: json['calibrated'] == true,
            sensorConnected: json['sensorConnected'] != false,
            signalQuality: BleSignalQuality.fromString(json['quality'] as String?),
          );
        }
      } catch (_) {}
      return null;
    }

    if (bytes.length == 88) {
      final bd = ByteData.sublistView(Uint8List.fromList(bytes));
      final tsMs = bd.getUint32(0, Endian.little);
      final seq = bd.getUint8(4);
      final flags = bd.getUint8(5);
      final sr = bd.getUint8(6);
      final count = bd.getUint8(7).clamp(0, 10);
      final red = <double>[];
      final ir = <double>[];
      for (int i = 0; i < count; i++) {
        final rVal = bd.getUint32(8 + i * 8, Endian.little);
        final iVal = bd.getUint32(8 + i * 8 + 4, Endian.little);
        red.add(rVal == BleConstants.ppgUnavailableSentinel ? -1.0 : rVal.toDouble());
        ir.add(iVal == BleConstants.ppgUnavailableSentinel ? -1.0 : iVal.toDouble());
      }
      return BlePpgBatch(
        timestamp: DateTime.now(),
        deviceTimestampMs: tsMs,
        sequenceNumber: seq,
        ppgFlags: flags,
        sampleRateHz: sr > 0 ? sr : 50,
        redSamples: red,
        irSamples: ir,
        fingerPresent: (flags & 0x04) != 0,
        isSaturated: (flags & 0x08) != 0,
        fifoOverflow: (flags & 0x10) != 0,
        isCalibrated: (flags & 0x20) != 0,
        sensorConnected: (flags & 0x40) != 0,
        i2cFault: (flags & 0x80) != 0,
        signalQuality: BleSignalQuality.fromCode(flags),
      );
    }

    return null;
  }

  /// Parse MPU6050 Motion / Accelerometer (`19B10007`).
  static BleMotion? parseMotion(List<int> bytes) {
    if (bytes.isEmpty) return null;

    // 11-byte binary format: [uint32 ts, int16 ax_mg, int16 ay_mg, int16 az_mg, uint8 act_code]
    if (bytes.length >= 11 && bytes[0] != 123) {
      final bd = ByteData.sublistView(Uint8List.fromList(bytes));
      final tsMs = bd.getUint32(0, Endian.little);
      final rawAx = bd.getInt16(4, Endian.little);
      final rawAy = bd.getInt16(6, Endian.little);
      final rawAz = bd.getInt16(8, Endian.little);
      if (rawAx == 0x7FFF || rawAy == 0x7FFF || rawAz == 0x7FFF) return null;

      final ax = rawAx / 1000.0;
      final ay = rawAy / 1000.0;
      final az = rawAz / 1000.0;
      final actCode = bd.getUint8(10);

      String activity = 'Rest';
      if (actCode == 1) activity = 'Walking';
      if (actCode == 2) activity = 'Active';

      return BleMotion(
        activityLevel: activity,
        motionIndex: computeMotionIndex(ax, ay, az),
        ax: double.parse(ax.toStringAsFixed(3)),
        ay: double.parse(ay.toStringAsFixed(3)),
        az: double.parse(az.toStringAsFixed(3)),
        deviceTimestampMs: tsMs,
        timestamp: DateTime.now(),
      );
    }

    // JSON format
    try {
      final text = utf8.decode(bytes);
      final json = jsonDecode(text);
      if (json is Map<String, dynamic>) {
        final ax = ((json['ax'] ?? json['x'] ?? 0.0) as num).toDouble();
        final ay = ((json['ay'] ?? json['y'] ?? 0.0) as num).toDouble();
        final az = ((json['az'] ?? json['z'] ?? 1.0) as num).toDouble();
        final act = json['activity'] as String? ?? json['activityLevel'] as String? ?? 'Rest';
        final idx = (json['motionIndex'] as num?)?.toDouble() ?? computeMotionIndex(ax, ay, az);

        return BleMotion(
          activityLevel: act,
          motionIndex: idx,
          ax: ax,
          ay: ay,
          az: az,
          timestamp: DateTime.now(),
        );
      }
    } catch (_) {}

    return null;
  }

  /// Parse Unified Composite Telemetry Packet (`19B10008`: 19-byte v1.1.0, 17-byte legacy, or JSON).
  /// Bytes 7-8 are permanently deprecated (reserved 0x7FFF) and NEVER decoded as skin temperature.
  static BleTelemetryPacket? parseUnifiedTelemetry(
    List<int> bytes, {
    String deviceId = BleConstants.defaultDeviceName,
  }) {
    if (bytes.isEmpty) return null;

    // 17-19 byte composite binary format:
    // [uint32 ts (0..3), uint8 hr (4), uint8 hrv (5), uint8 spo2 (6), int16 reserved (7..8),
    //  int16 ax (9..10), int16 ay (11..12), int16 az (13..14), uint8 batt (15), uint8 sqi (16),
    //  optional uint16 validity_flags (17..18)]
    if (bytes.length >= 17 && bytes[0] != 123) {
      final bd = ByteData.sublistView(Uint8List.fromList(bytes));
      final tsMs = bd.getUint32(0, Endian.little);
      final hr = bd.getUint8(4);
      final hrv = bd.getUint8(5);
      final spo2 = bd.getUint8(6);
      // Bytes 7..8 intentionally ignored (skin temperature permanently deprecated)
      final rawAx = bd.getInt16(9, Endian.little);
      final rawAy = bd.getInt16(11, Endian.little);
      final rawAz = bd.getInt16(13, Endian.little);
      final batt = bytes.length >= 18 ? bd.getUint8(15) : bd.getUint8(15);
      final sqi = bd.getUint8(16);
      final validityFlags = bytes.length >= 19 ? bd.getUint16(17, Endian.little) : 0;

      final hasExplicitFlags = validityFlags != 0;
      final hrValid = hasExplicitFlags ? ((validityFlags & 0x0002) != 0) : (hr >= 30 && hr <= 240);
      final hrvValid = hasExplicitFlags ? ((validityFlags & 0x0004) != 0) : (hrv > 0);
      final spo2Valid = hasExplicitFlags
          ? ((validityFlags & 0x0008) != 0 && spo2 >= 70 && spo2 <= 100)
          : (spo2 >= 70 && spo2 <= 100);
      final motionSentinelOk = rawAx != 0x7FFF && rawAy != 0x7FFF && rawAz != 0x7FFF;
      final motionValid = hasExplicitFlags ? ((validityFlags & 0x0010) != 0 && motionSentinelOk) : motionSentinelOk;
      final battValid = hasExplicitFlags ? ((validityFlags & 0x0020) != 0 && batt <= 100) : (batt <= 100);
      final isLeadOff = (validityFlags & 0x0040) != 0;
      final isSaturated = (validityFlags & 0x0080) != 0;

      BleMotion? motion;
      if (motionValid) {
        final ax = rawAx / 1000.0;
        final ay = rawAy / 1000.0;
        final az = rawAz / 1000.0;
        final motionIdx = computeMotionIndex(ax, ay, az);
        final activity = motionIdx > 0.35
            ? 'Active'
            : (motionIdx > 0.12 ? 'Walking' : 'Rest');
        motion = BleMotion(
          activityLevel: activity,
          motionIndex: motionIdx,
          ax: double.parse(ax.toStringAsFixed(3)),
          ay: double.parse(ay.toStringAsFixed(3)),
          az: double.parse(az.toStringAsFixed(3)),
          deviceTimestampMs: tsMs,
          timestamp: DateTime.now(),
        );
      }

      return BleTelemetryPacket(
        timestamp: DateTime.now(),
        deviceTimestampMs: tsMs,
        deviceId: deviceId,
        signalQuality: isLeadOff ? BleSignalQuality.unknown : BleSignalQuality.fromCode(sqi),
        heartRate: hrValid ? hr : null,
        hrvRmssd: hrvValid ? hrv : null,
        spo2: spo2Valid ? spo2 : null,
        battery: battValid ? batt : null,
        motion: motion,
        validityFlags: validityFlags,
        isLeadOff: isLeadOff,
        isSaturated: isSaturated,
      );
    }

    // JSON format (skin temperature fields ignored)
    try {
      final text = utf8.decode(bytes);
      final json = jsonDecode(text);
      if (json is Map<String, dynamic>) {
        BleMotion? motion;
        if (json['motion'] is Map<String, dynamic>) {
          final m = json['motion'] as Map<String, dynamic>;
          final ax = ((m['ax'] ?? 0.0) as num).toDouble();
          final ay = ((m['ay'] ?? 0.0) as num).toDouble();
          final az = ((m['az'] ?? 1.0) as num).toDouble();
          motion = BleMotion(
            activityLevel: m['activity'] as String? ?? 'Rest',
            motionIndex: (m['motionIndex'] as num?)?.toDouble() ?? computeMotionIndex(ax, ay, az),
            ax: ax,
            ay: ay,
            az: az,
            timestamp: DateTime.now(),
          );
        }

        List<double>? ecg;
        if (json['ecg'] is List) {
          ecg = (json['ecg'] as List).map((s) => (s as num).toDouble()).toList();
        }

        final rawSpo2 = json['spo2'] as int?;
        final rawBatt = (json['battery'] ?? json['bat']) as int?;

        return BleTelemetryPacket(
          timestamp: DateTime.now(),
          deviceTimestampMs: (json['timestamp'] as num?)?.toInt(),
          deviceId: json['deviceId'] as String? ?? deviceId,
          packetIndex: json['seq'] as int? ?? json['packetIndex'] as int?,
          signalQuality: BleSignalQuality.fromString(json['quality'] as String?),
          heartRate: (json['hr'] ?? json['heartRate']) as int?,
          hrvRmssd: (json['hrv'] ?? json['rmssd']) as int?,
          spo2: (rawSpo2 != null && rawSpo2 >= 70 && rawSpo2 <= 100) ? rawSpo2 : null,
          battery: (rawBatt != null && rawBatt >= 0 && rawBatt <= 100) ? rawBatt : null,
          motion: motion,
          ecgSamples: ecg,
          isLeadOff: json['leadOff'] == true,
          isSaturated: json['saturated'] == true,
        );
      }
    } catch (_) {}

    return null;
  }
}
