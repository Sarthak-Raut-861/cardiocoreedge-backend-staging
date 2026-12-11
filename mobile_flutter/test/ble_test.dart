import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_flutter/core/ble/ble_constants.dart';
import 'package:mobile_flutter/core/ble/ble_models.dart';
import 'package:mobile_flutter/core/ble/ble_packet_parser.dart';
import 'package:mobile_flutter/core/ble/ble_service.dart';
import 'package:mobile_flutter/core/ble/ecg_sequence_tracker.dart';
import 'package:mobile_flutter/core/ble/wearable_repository.dart';
import 'package:mobile_flutter/core/network/backend_api_client.dart';
import 'package:mobile_flutter/core/state/app_mode_provider.dart';
import 'package:mobile_flutter/core/state/backend_sync_provider.dart';
import 'package:mobile_flutter/core/state/ble_provider.dart';
import 'package:mobile_flutter/core/state/digital_twin_provider.dart';
import 'package:mobile_flutter/core/state/health_provider.dart';
import 'package:mobile_flutter/core/state/wearable_provider.dart';
import 'package:mobile_flutter/core/sync/offline_telemetry_queue.dart';
import 'package:mobile_flutter/core/sync/telemetry_sync_service.dart';
import 'package:mobile_flutter/core/widgets/ecg_chart.dart';

class _MockHttpTransport implements HttpTransport {
  final Future<HttpResponseData> Function(
    String method,
    Uri uri,
    Map<String, String> headers,
    String? body,
  ) handler;

  int callCount = 0;

  _MockHttpTransport(this.handler);

  @override
  Future<HttpResponseData> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    String? body,
    required Duration connectTimeout,
    required Duration requestTimeout,
  }) {
    callCount += 1;
    return handler(method, uri, headers, body);
  }

  @override
  void close() {}
}

void main() {
  group('Phase A - GATT v1.1.0 & Packet Parser Tests', () {
    test('GATT Specification v1.1.0 UUIDs and constants match ESP32-C3 contract', () {
      expect(BleConstants.primaryServiceUuid, '19b10000-e8f2-537e-4f6c-d104768a1214');
      expect(BleConstants.heartbeatCharUuid, '19b10001-e8f2-537e-4f6c-d104768a1214');
      expect(BleConstants.batteryCharSigUuid, '00002a19-0000-1000-8000-00805f9b34fb');
      expect(BleConstants.heartRateCharSigUuid, '00002a37-0000-1000-8000-00805f9b34fb');
      expect(BleConstants.devHeartRateCharUuid, '19b10003-e8f2-537e-4f6c-d104768a1214');
      expect(BleConstants.ecgStreamCharUuid, '19b10004-e8f2-537e-4f6c-d104768a1214');
      expect(BleConstants.spo2StreamCharUuid, '19b10005-e8f2-537e-4f6c-d104768a1214');
      expect(BleConstants.motionCharUuid, '19b10007-e8f2-537e-4f6c-d104768a1214');
      expect(BleConstants.unifiedTelemetryCharUuid, '19b10008-e8f2-537e-4f6c-d104768a1214');
      expect(BleConstants.ecgSampleRateHz, 250);
      expect(BleConstants.ecgAdcMidpoint, 2048);
      expect(BleConstants.minRequiredEcgMtu, 59);
    });

    test('BlePacketParser decodes 12-byte binary heartbeat with flags and 0xFF battery sentinel', () {
      final bd = ByteData(12);
      bd.setUint32(0, 1700000000, Endian.little); // timestamp
      bd.setUint32(4, 3600, Endian.little);       // uptime: 3600s
      bd.setUint16(8, (1 << 8) | 1, Endian.little); // fw: v1.1
      bd.setUint8(10, 0x0B);                      // flags: ECG active (0x01) + LeadOff (0x02) + IMU active (0x08)
      bd.setUint8(11, 0xFF);                      // battery unavailable sentinel

      final hb = BlePacketParser.parseHeartbeat(bd.buffer.asUint8List());
      expect(hb, isNotNull);
      expect(hb!.uptimeSeconds, 3600);
      expect(hb.firmwareVersion, 'v1.1');
      expect(hb.batteryPct, isNull);
      expect(hb.isEcgActive, isTrue);
      expect(hb.isLeadOff, isTrue);
      expect(hb.isAdcSaturated, isFalse);
      expect(hb.isImuActive, isTrue);
      expect(hb.isSpo2Active, isFalse);
    });

    test('BlePacketParser decodes Battery and rejects 0xFF unavailable sentinel', () {
      final bat1 = BlePacketParser.parseBattery([85]);
      expect(bat1, isNotNull);
      expect(bat1!.level, 85);
      expect(bat1.isCharging, false);

      final bat2 = BlePacketParser.parseBattery([95, 1]);
      expect(bat2, isNotNull);
      expect(bat2!.level, 95);
      expect(bat2.isCharging, true);

      expect(BlePacketParser.parseBattery([0xFF]), isNull);
      expect(BlePacketParser.parseBattery([0xFF, 0]), isNull);
    });

    test('BlePacketParser SIG 0x2A37 extracts rrIntervalMs without equating it to RMSSD', () {
      final bd = ByteData(4);
      bd.setUint8(0, 0x10); // Flags: UINT8 BPM + RR-Interval present
      bd.setUint8(1, 72);
      bd.setUint16(2, 870, Endian.little);

      final hr = BlePacketParser.parseHeartRate(bd.buffer.asUint8List(), isVendorFormat: false);
      expect(hr, isNotNull);
      expect(hr!.bpm, 72);
      expect(hr.rrIntervalMs, equals((870 * 1000) ~/ 1024));
      expect(hr.hrvRmssd, isNull);
      expect(hr.source, 'SIG_0x2A37');

      expect(BlePacketParser.computeRmssdFromRr([800]), isNull);
      expect(BlePacketParser.computeRmssdFromRr([800, 840, 810]), isNotNull);
    });

    test('BlePacketParser routes 6-byte vendor 19B10003 HR/HRV without SIG shadowing', () {
      // Timestamp low byte is even (0x20) and byte 1 is 100 — previously shadowed by SIG 0x2A37!
      final bd = ByteData(6);
      bd.setUint32(0, 0x01026420, Endian.little);
      bd.setUint8(4, 76); // bpm
      bd.setUint8(5, 44); // true hrv_rmssd

      final hr = BlePacketParser.parseHeartRate(bd.buffer.asUint8List(), isVendorFormat: true);
      expect(hr, isNotNull);
      expect(hr!.bpm, 76);
      expect(hr.hrvRmssd, 44);
      expect(hr.source, 'VENDOR_HR');
    });

    test('BlePacketParser decodes AD8232 56-byte centered ADC counts preserving invalid samples', () {
      final bd = ByteData(56);
      bd.setUint32(0, 50000, Endian.little); // ts
      bd.setUint8(4, 17);                    // seq
      // sqi=GOOD(0x03) | leadOff(0x04) | saturated(0x08) | adcCounts(0x10) -> 0x1F
      bd.setUint8(5, 0x1F);
      for (int i = 0; i < 25; i++) {
        bd.setInt16(6 + (i * 2), i == 0 ? 2047 : -512, Endian.little);
      }

      final ecg = BlePacketParser.parseEcg(bd.buffer.asUint8List());
      expect(ecg, isNotNull);
      expect(ecg!.count, 25);
      expect(ecg.sequenceNumber, 17);
      expect(ecg.unit, BleEcgUnit.adcCounts);
      expect(ecg.isLeadOff, isTrue);
      expect(ecg.isSaturated, isTrue);
      expect(ecg.signalQuality, BleSignalQuality.unknown); // lead-off forces unknown SQI
      // Invalid samples MUST be preserved, never silently overwritten with 0
      expect(ecg.samples[0], 2047.0);
      expect(ecg.samples[1], -512.0);
    });

    test('BlePacketParser remains backward-compatible with legacy 56-byte and 50-byte normalized ECG', () {
      final bd56 = ByteData(56);
      bd56.setUint32(0, 123456, Endian.little);
      bd56.setUint8(4, 42);
      bd56.setUint8(5, 0x03); // Legacy GOOD (bit 4 == 0)
      for (int i = 0; i < 25; i++) {
        bd56.setInt16(6 + (i * 2), 2048, Endian.little);
      }
      final ecg56 = BlePacketParser.parseEcg(bd56.buffer.asUint8List());
      expect(ecg56, isNotNull);
      expect(ecg56!.unit, BleEcgUnit.normalized);
      expect(ecg56.samples.first, closeTo(0.5, 0.001));

      final bd50 = ByteData(50);
      for (int i = 0; i < 25; i++) {
        bd50.setInt16(i * 2, 4096, Endian.little);
      }
      final ecg50 = BlePacketParser.parseEcg(bd50.buffer.asUint8List());
      expect(ecg50, isNotNull);
      expect(ecg50!.unit, BleEcgUnit.normalized);
      expect(ecg50.samples.first, closeTo(1.0, 0.001));
    });

    test('BlePacketParser SpO2 handles valid packets and rejects disabled 0/0xFF sentinels', () {
      final bd = ByteData(8);
      bd.setUint32(0, 1000, Endian.little);
      bd.setUint8(4, 99);
      bd.setUint8(5, 75);
      bd.setUint16(6, 42000, Endian.little);

      final spo2 = BlePacketParser.parseSpo2(bd.buffer.asUint8List());
      expect(spo2, isNotNull);
      expect(spo2!.spo2, 99);
      expect(spo2.pulseRate, 75);

      bd.setUint8(4, 0); // MAX30100 disabled sentinel
      expect(BlePacketParser.parseSpo2(bd.buffer.asUint8List()), isNull);
      bd.setUint8(4, 0xFF);
      expect(BlePacketParser.parseSpo2(bd.buffer.asUint8List()), isNull);
    });

    test('BlePacketParser Motion & Unified Telemetry compute identical motionIndex', () {
      final bdMotion = ByteData(11);
      bdMotion.setUint32(0, 1000, Endian.little);
      bdMotion.setInt16(4, 400, Endian.little);
      bdMotion.setInt16(6, -200, Endian.little);
      bdMotion.setInt16(8, 980, Endian.little);
      bdMotion.setUint8(10, 1); // Walking

      final motion = BlePacketParser.parseMotion(bdMotion.buffer.asUint8List());
      expect(motion, isNotNull);
      expect(motion!.activityLevel, 'Walking');

      final bdUnified = ByteData(19);
      bdUnified.setUint32(0, 1000, Endian.little);
      bdUnified.setUint8(4, 0);            // hr unavailable
      bdUnified.setUint8(5, 0);            // hrv unavailable
      bdUnified.setUint8(6, 0);            // spo2 disabled
      bdUnified.setInt16(7, 0x7FFF, Endian.little); // deprecated temp sentinel
      bdUnified.setInt16(9, 400, Endian.little);
      bdUnified.setInt16(11, -200, Endian.little);
      bdUnified.setInt16(13, 980, Endian.little);
      bdUnified.setUint8(15, 0xFF);        // battery unavailable
      bdUnified.setUint8(16, 3);           // SQI GOOD
      bdUnified.setUint16(17, 0x0011, Endian.little); // ECG + Motion valid only

      final packet = BlePacketParser.parseUnifiedTelemetry(bdUnified.buffer.asUint8List());
      expect(packet, isNotNull);
      expect(packet!.heartRate, isNull);
      expect(packet.hrvRmssd, isNull);
      expect(packet.spo2, isNull);
      expect(packet.battery, isNull);
      expect(packet.motion, isNotNull);
      expect(packet.motion!.motionIndex, equals(motion.motionIndex));
    });

    test('BlePacketParser supports JSON fallback telemetry packets without fabricating removed fields', () {
      final jsonStr = jsonEncode({
        'hr': 78,
        'temp': 36.65, // Must be ignored (skin temperature removed)
        'activity': 'Rest',
        'ecg': [0.1, 0.2, 0.9, -0.3, 0.1],
      });

      final packet = BlePacketParser.parseUnifiedTelemetry(utf8.encode(jsonStr));
      expect(packet, isNotNull);
      expect(packet!.heartRate, 78);
      expect(packet.spo2, isNull);
      expect(packet.battery, isNull);
      expect(packet.ecgSamples?.length, 5);
    });
  });

  group('Phase A - Wearable vs Demo Separation & Repository Tests', () {
    test('WearableRepository starts empty with null sensors and never fabricates missing channels', () async {
      final mock = MockBleService();
      final repo = WearableRepository(mock);

      expect(repo.currentMetrics.heartRate, isNull);
      expect(repo.currentMetrics.hrv, isNull);
      expect(repo.currentMetrics.spo2, isNull);
      expect(repo.currentEcgBuffer.isEmpty, isTrue);

      // Inject an ECG batch with lead-off flag
      mock.injectEcgBatch(BleEcgBatch(
        timestamp: DateTime.now(),
        sampleRate: 250,
        lead: 'Lead I',
        unit: BleEcgUnit.adcCounts,
        isLeadOff: true,
        signalQuality: BleSignalQuality.unknown,
        samples: List.filled(25, 2047.0),
      ));

      await Future.delayed(const Duration(milliseconds: 50));
      expect(repo.currentEcgBuffer.length, 25);
      expect(repo.currentMetrics.isLeadOff, isTrue);
      expect(repo.currentMetrics.spo2, isNull);
      expect(repo.currentMetrics.heartRate, isNull);

      repo.dispose();
      mock.dispose();
    });

    test('WearableNotifier in Wearable Mode never returns fake fallback devices on empty scan', () async {
      final mock = MockBleService();
      final repo = WearableRepository(mock);
      final container = ProviderContainer(
        overrides: [
          appModeProvider.overrideWith((ref) => AppMode.wearable),
          bleServiceProvider.overrideWithValue(mock),
          wearableRepositoryProvider.overrideWithValue(repo),
        ],
      );

      // Even if a service emits nothing, WearableNotifier with isDemo=false keeps real list only
      final notifier = WearableNotifier(null, false);
      await notifier.scanDevices();
      expect(notifier.state.availableDevices, isEmpty);
      expect(notifier.state.error, isNotNull);

      notifier.dispose();
      container.dispose();
      repo.dispose();
      mock.dispose();
    });

    test('Riverpod HealthNotifier in Wearable Mode initializes empty and updates on real BLE telemetry', () async {
      final mock = MockBleService();
      final repo = WearableRepository(mock);
      final container = ProviderContainer(
        overrides: [
          appModeProvider.overrideWith((ref) => AppMode.wearable),
          bleServiceProvider.overrideWithValue(mock),
          wearableRepositoryProvider.overrideWithValue(repo),
        ],
      );

      final initialMetrics = container.read(healthProvider).metrics;
      expect(initialMetrics.heartRate, isNull);
      expect(initialMetrics.spo2, isNull);

      mock.injectHeartRate(BleHeartRate(
        bpm: 88,
        hrvRmssd: 55,
        signalQuality: BleSignalQuality.good,
        timestamp: DateTime.now(),
      ));

      await Future.delayed(const Duration(milliseconds: 50));

      final updatedMetrics = container.read(healthProvider).metrics;
      expect(updatedMetrics.heartRate, 88);
      expect(updatedMetrics.hrv, 55);
      expect(updatedMetrics.spo2, isNull);

      container.dispose();
      repo.dispose();
      mock.dispose();
    });

    test('Riverpod wearableProvider in Demo Mode pairs and disconnects cleanly', () async {
      final mock = MockBleService();
      final repo = WearableRepository(mock);
      final container = ProviderContainer(
        overrides: [
          appModeProvider.overrideWith((ref) => AppMode.demo),
          bleServiceProvider.overrideWithValue(mock),
          wearableRepositoryProvider.overrideWithValue(repo),
        ],
      );

      final notifier = container.read(wearableProvider.notifier);
      await notifier.scanDevices();
      expect(container.read(wearableProvider).availableDevices.isNotEmpty, isTrue);

      final firstId = container.read(wearableProvider).availableDevices.first.id;
      final paired = await notifier.pairDevice(firstId);
      expect(paired, isTrue);
      expect(container.read(wearableProvider).isConnected, isTrue);

      await notifier.disconnectDevice();
      expect(container.read(wearableProvider).isConnected, isFalse);

      container.dispose();
      repo.dispose();
      mock.dispose();
    });
  });

  group('Phase B - ESP32-C3 C++ Encoder Binary Compatibility', () {
    test('Flutter BlePacketParser decodes exact C++ packet_encoder.cpp vectors', () {
      // Exact bytes emitted by firmware/cardiocore_esp32c3/tests/test_phase_b_protocol.cpp
      const hbBytes = <int>[
        0xE8, 0x03, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x01, 0x09, 0xFF,
      ];
      final hb = BlePacketParser.parseHeartbeat(hbBytes);
      expect(hb, isNotNull);
      expect(hb!.uptimeSeconds, 1);
      expect(hb.firmwareVersion, 'v1.1');
      expect(hb.isEcgActive, isTrue);
      expect(hb.isImuActive, isTrue);
      expect(hb.isLeadOff, isFalse);
      expect(hb.batteryPct, isNull);

      const ecgBytes = <int>[
        0x00, 0x10, 0x00, 0x00, 0x07, 0x10,
        0x50, 0xFB, 0xB4, 0xFB, 0x18, 0xFC, 0x7C, 0xFC, 0xE0, 0xFC,
        0x44, 0xFD, 0xA8, 0xFD, 0x0C, 0xFE, 0x70, 0xFE, 0xD4, 0xFE,
        0x38, 0xFF, 0x9C, 0xFF, 0x00, 0x00, 0x64, 0x00, 0xC8, 0x00,
        0x2C, 0x01, 0x90, 0x01, 0xF4, 0x01, 0x58, 0x02, 0xBC, 0x02,
        0x20, 0x03, 0x84, 0x03, 0xE8, 0x03, 0x4C, 0x04, 0xB0, 0x04,
      ];
      final ecg = BlePacketParser.parseEcg(ecgBytes);
      expect(ecg, isNotNull);
      expect(ecg!.count, 25);
      expect(ecg.sequenceNumber, 7);
      expect(ecg.unit, BleEcgUnit.adcCounts);
      expect(ecg.signalQuality, BleSignalQuality.unknown);
      expect(ecg.isLeadOff, isFalse);
      expect(ecg.isSaturated, isFalse);
      expect(ecg.samples.first, -1200.0);
      expect(ecg.samples[12], 0.0);
      expect(ecg.samples.last, 1200.0);

      const motBytes = <int>[
        0xD0, 0x07, 0x00, 0x00, 0x83, 0xFF, 0x2A, 0x00, 0xE6, 0x03, 0x01,
      ];
      final mot = BlePacketParser.parseMotion(motBytes);
      expect(mot, isNotNull);
      expect(mot!.ax, closeTo(-0.125, 0.0005));
      expect(mot.ay, closeTo(0.042, 0.0005));
      expect(mot.az, closeTo(0.998, 0.0005));
      expect(mot.activityLevel, 'Walking');

      const uniBytes = <int>[
        0xB8, 0x0B, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0x7F,
        0x83, 0xFF, 0x2A, 0x00, 0xE6, 0x03, 0xFF, 0x00, 0x11, 0x00,
      ];
      final uni = BlePacketParser.parseUnifiedTelemetry(uniBytes);
      expect(uni, isNotNull);
      expect(uni!.heartRate, isNull);
      expect(uni.hrvRmssd, isNull);
      expect(uni.spo2, isNull);
      expect(uni.battery, isNull);
      expect(uni.motion, isNotNull);
      expect(uni.motion!.ax, closeTo(-0.125, 0.0005));
      expect(uni.motion!.az, closeTo(0.998, 0.0005));
    });
  });

  group('Phase C - ECG Buffering, Rollover, Diagnostics & Isolation Tests', () {
    test('BleConstants.preferredMtu matches 185 and BleMotion computes mg and magnitude', () {
      expect(BleConstants.preferredMtu, 185);
      final motion = BleMotion(
        activityLevel: 'Rest',
        motionIndex: 0.012,
        ax: 0.0,
        ay: 0.0,
        az: 1.008,
        timestamp: DateTime.now(),
      );
      expect(motion.axMg, 0);
      expect(motion.azMg, 1008);
      expect(motion.magnitudeMg, 1008);
      expect(motion.motionIntensityMg, 12);
    });

    test('WearableRepository maintains rolling 250-sample ECG buffer FIFO', () async {
      final mock = MockBleService();
      final repo = WearableRepository(mock);
      await repo.connectDevice('CC-01', deviceName: 'CardioCore-C3');

      for (int batchIdx = 0; batchIdx < 12; batchIdx++) {
        mock.injectEcgBatch(BleEcgBatch(
          timestamp: DateTime.now(),
          sampleRate: 250,
          signalQuality: BleSignalQuality.unknown,
          unit: BleEcgUnit.adcCounts,
          sequenceNumber: batchIdx,
          samples: List<double>.generate(
            25,
            (i) => (batchIdx * 25 + i).toDouble(),
          ),
        ));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(repo.currentEcgBuffer.length, WearableRepository.maxEcgBufferSize);
      expect(repo.currentEcgBuffer.first, 50.0);
      expect(repo.currentEcgBuffer.last, 299.0);

      repo.dispose();
      mock.dispose();
    });

    test('WearableRepository detects sequence gaps without false trigger on uint8 rollover', () async {
      final mock = MockBleService();
      final repo = WearableRepository(mock);
      await repo.connectDevice('CC-01', deviceName: 'CardioCore-C3');

      for (final seq in [254, 255, 0, 1]) {
        mock.injectEcgBatch(BleEcgBatch(
          timestamp: DateTime.now(),
          sampleRate: 250,
          signalQuality: BleSignalQuality.unknown,
          unit: BleEcgUnit.adcCounts,
          sequenceNumber: seq,
          samples: List<double>.filled(25, 0.0),
        ));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(repo.currentDiagnostics.lastEcgSequence, 1);
      expect(repo.currentDiagnostics.ecgSequenceGaps, 0);
      expect(repo.currentDiagnostics.ecgMissedPackets, 0);

      // Now skip sequences 2 and 3 (jump 1 -> 4): 1 gap, 2 missed packets
      mock.injectEcgBatch(BleEcgBatch(
        timestamp: DateTime.now(),
        sampleRate: 250,
        signalQuality: BleSignalQuality.unknown,
        unit: BleEcgUnit.adcCounts,
        sequenceNumber: 4,
        samples: List<double>.filled(25, 0.0),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(repo.currentDiagnostics.ecgSequenceGaps, 1);
      expect(repo.currentDiagnostics.ecgMissedPackets, 2);

      repo.dispose();
      mock.dispose();
    });

    test('WearableRepository tracks phone-side packet rates and unavailable sensors honestly', () async {
      final mock = MockBleService();
      final repo = WearableRepository(mock);

      mock.injectHeartbeat(const BleHeartbeat(
        timestampMs: 1000,
        uptimeSeconds: 12,
        firmwareVersion: 'v1.1',
        statusFlags: 0x0B, // ECG active + Lead-off + IMU active; SpO2=0, Battery=0
        batteryPct: null,
      ));
      mock.injectMotion(BleMotion(
        activityLevel: 'Rest',
        motionIndex: 0.005,
        ax: -0.01,
        ay: 0.02,
        az: 1.005,
        deviceTimestampMs: 1050,
        timestamp: DateTime.now(),
      ));
      mock.injectEcgBatch(BleEcgBatch(
        timestamp: DateTime.now(),
        deviceTimestampMs: 1100,
        sampleRate: 250,
        signalQuality: BleSignalQuality.unknown,
        unit: BleEcgUnit.adcCounts,
        isLeadOff: true,
        sequenceNumber: 10,
        samples: List<double>.filled(25, -120.0),
      ));

      await Future<void>.delayed(const Duration(milliseconds: 1100));

      final diag = repo.currentDiagnostics;
      expect(diag.heartbeatPacketsPerSec, greaterThanOrEqualTo(1));
      expect(diag.motionPacketsPerSec, greaterThanOrEqualTo(1));
      expect(diag.ecgPacketsPerSec, greaterThanOrEqualTo(1));
      expect(diag.ecgSamplesPerSec, greaterThanOrEqualTo(25));
      expect(diag.hasEcg, isTrue);
      expect(diag.hasMotion, isTrue);
      expect(diag.hasHeartRate, isFalse);
      expect(diag.hasHrv, isFalse);
      expect(diag.hasSpo2, isFalse);
      expect(diag.hasBattery, isFalse);
      expect(diag.isLeadOff, isTrue);
      expect(diag.axMg, -10);
      expect(diag.azMg, 1005);

      repo.dispose();
      mock.dispose();
    });

    test('Wearable Mode isolates Demo state and preserves empty state across disconnect', () async {
      final mock = MockBleService();
      final repo = WearableRepository(mock);
      final container = ProviderContainer(
        overrides: [
          appModeProvider.overrideWith((ref) => AppMode.wearable),
          bleServiceProvider.overrideWithValue(mock),
          wearableRepositoryProvider.overrideWithValue(repo),
        ],
      );

      final initialWearable = container.read(wearableProvider);
      final initialHealth = container.read(healthProvider);
      expect(initialWearable.device, isNull);
      expect(initialWearable.isConnected, isFalse);
      expect(initialWearable.connectionStatus, BleConnectionStatus.disconnected);
      expect(initialHealth.metrics.heartRate, isNull);
      expect(initialHealth.metrics.hrv, isNull);
      expect(initialHealth.metrics.spo2, isNull);

      await container.read(wearableProvider.notifier).pairDevice('AA:BB:CC:DD:EE:FF');
      expect(container.read(wearableProvider).isConnected, isTrue);

      await container.read(wearableProvider.notifier).disconnectDevice();
      expect(container.read(wearableProvider).isConnected, isFalse);
      expect(repo.currentEcgBuffer, isEmpty);
      expect(container.read(healthProvider).metrics.heartRate, isNull);

      container.dispose();
      repo.dispose();
      mock.dispose();
    });

    testWidgets('ECGChart in live mode with empty buffer does not draw fake waveform template',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ECGChart(
              samples: [],
              isLive: true,
              isAdcCounts: true,
              isLeadOff: true,
              signalQuality: 'UNKNOWN',
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Awaiting live 250 Hz ECG samples...'), findsOneWidget);
      expect(find.text('LEAD OFF — SAMPLES INVALID FOR PHYSIOLOGY'), findsOneWidget);
      expect(find.text('-- bpm'), findsOneWidget);
    });
  });

  group('Phase D - Backend Client, Offline Queue & Sync Pipeline Tests', () {
    test('BackendApiClient validates private LAN HTTP vs public HTTPS rules', () {
      expect(
        BackendApiClient.normalizeAndValidateUrl('http://192.168.1.42:8000/'),
        'http://192.168.1.42:8000',
      );
      expect(
        BackendApiClient.normalizeAndValidateUrl('http://10.0.0.5:8000'),
        'http://10.0.0.5:8000',
      );
      expect(
        BackendApiClient.normalizeAndValidateUrl('https://twin.cardiocore.ai/'),
        'https://twin.cardiocore.ai',
      );
      expect(
        () => BackendApiClient.normalizeAndValidateUrl('http://api.cardiocore.ai:8000'),
        throwsA(isA<ApiException>()),
      );
      expect(
        () => BackendApiClient.normalizeAndValidateUrl('ftp://192.168.1.5'),
        throwsA(isA<ApiException>()),
      );
    });

    test('BackendApiClient retries transient 503 then succeeds and fast-fails on 422', () async {
      int attempt = 0;
      final transport = _MockHttpTransport((method, uri, headers, body) async {
        attempt += 1;
        if (attempt < 3) {
          return const HttpResponseData(statusCode: 503, body: '{"detail":"busy"}');
        }
        return const HttpResponseData(
          statusCode: 200,
          body: '{"status":"ACK","batchId":"b1","duplicate":false}',
        );
      });

      final client = BackendApiClient(
        config: const BackendConfig(baseUrl: 'http://192.168.1.25:8000'),
        transport: transport,
        retryBaseDelay: const Duration(milliseconds: 5),
      )..setToken('tok-123');

      final ack = await client.uploadTelemetryBatch({'batchId': 'b1'});
      expect(ack['status'], 'ACK');
      expect(transport.callCount, 3);

      // 422 validation error must NOT retry
      final failTransport = _MockHttpTransport((method, uri, headers, body) async {
        return const HttpResponseData(statusCode: 422, body: '{"detail":"bad ADC range"}');
      });
      final failClient = BackendApiClient(
        config: const BackendConfig(baseUrl: 'http://192.168.1.25:8000'),
        transport: failTransport,
        retryBaseDelay: const Duration(milliseconds: 5),
      )..setToken('tok-123');

      await expectLater(
        failClient.uploadTelemetryBatch({'batchId': 'b2'}),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 422)),
      );
      expect(failTransport.callCount, 1);
    });

    test('OfflineTelemetryQueue persists across restarts, deduplicates, and reports evictions',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('cc_queue_test_');
      try {
        final q1 = OfflineTelemetryQueue(maxQueueBatches: 2, overrideDir: tempDir);
        TelemetryBatchPayload mk(String id, int seq) => TelemetryBatchPayload(
              batchId: id,
              deviceId: 'CardioCore-C3',
              sessionId: 'sess-a',
              sequenceNumber: seq,
              startTimestamp: 1730000000.0 + seq * 5,
              endTimestamp: 1730000005.0 + seq * 5,
              mobileReceivedTimestamp: 1730000005.1 + seq * 5,
              signalQuality: 'UNKNOWN',
              ecgSamples: const [10.0, -12.0, 25.0],
              sampleCount: 3,
              packetCount: 1,
              sensorAvailability: const {'ecg': true, 'motion': true},
            );

        expect(await q1.enqueue(mk('b1', 0)), isTrue);
        // Duplicate batchId or sequence rejected silently without duplicating
        expect(await q1.enqueue(mk('b1', 0)), isFalse);
        expect(await q1.enqueue(mk('b2', 1)), isTrue);
        // Enqueuing 3rd exceeds maxQueueBatches=2 -> evicts b1 and records drop counters
        expect(await q1.enqueue(mk('b3', 2)), isTrue);
        expect(q1.pendingCount, 2);
        expect(q1.droppedBatches, 1);
        expect(q1.droppedSamples, 3);

        // Simulate app restart loading from same directory
        final q2 = OfflineTelemetryQueue(maxQueueBatches: 2, overrideDir: tempDir);
        await q2.load();
        expect(q2.pendingCount, 2);
        expect(q2.pendingBatches.map((b) => b.batchId).toList(), ['b2', 'b3']);
        expect(q2.droppedBatches, 1);

        await q2.markUploaded('b2');
        expect(q2.pendingCount, 1);
        expect(q2.uploadedBatches, 1);
        expect(q2.uploadedSamples, 3);
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test(
        'TelemetrySyncService preserves raw ECG/flags/rollover, isolates Demo Mode, and syncs cleanly',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('cc_sync_test_');
      final mockBle = MockBleService();
      final repo = WearableRepository(mockBle);
      final uploadedBodies = <Map<String, dynamic>>[];

      final transport = _MockHttpTransport((method, uri, headers, body) async {
        if (body != null) {
          uploadedBodies.add(jsonDecode(body) as Map<String, dynamic>);
        }
        return const HttpResponseData(statusCode: 200, body: '{"status":"ACK","duplicate":false}');
      });

      final client = BackendApiClient(
        config: const BackendConfig(baseUrl: 'http://192.168.1.50:8000'),
        transport: transport,
        retryBaseDelay: const Duration(milliseconds: 5),
      )..setToken('tok-wearable');

      final queue = OfflineTelemetryQueue(overrideDir: tempDir)
        ..savedUserId = 1
        ..savedUserEmail = 'patient@test.local';
      final sync = TelemetrySyncService(
        wearableRepository: repo,
        apiClient: client,
        queue: queue,
        isWearableMode: false, // Initially Demo Mode
      );

      try {
        await sync.start();

        // In Demo Mode, simulated/injected ECG MUST be ignored by backend sync pipeline
        mockBle.injectEcgBatch(
          BleEcgBatch(
            timestamp: DateTime.now(),
            samples: List<double>.filled(25, 15.0),
            unit: BleEcgUnit.adcCounts,
            sampleRate: 250,
            sequenceNumber: 1,
            signalQuality: BleSignalQuality.unknown,
            isLeadOff: false,
            isSaturated: false,
            deviceTimestampMs: 5000,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await sync.flushCurrentBufferAndSync();
        expect(uploadedBodies, isEmpty);

        // Switch to Wearable Mode and inject heartbeat, motion, & ECG packets with reboot rewind
        sync.setWearableMode(true);
        mockBle.injectHeartbeat(
          const BleHeartbeat(
            timestampMs: 50000,
            uptimeSeconds: 50,
            firmwareVersion: '1.1.0',
            statusFlags: 0x09, // ECG active (bit 0) + IMU active (bit 3); SpO2 & Battery off
            batteryPct: null,
          ),
        );
        mockBle.injectMotion(
          BleMotion(
            activityLevel: 'Stationary',
            motionIndex: 0.011,
            ax: 0.005,
            ay: -0.010,
            az: 1.002,
            deviceTimestampMs: 50100,
            timestamp: DateTime.now(),
          ),
        );
        mockBle.injectEcgBatch(
          BleEcgBatch(
            timestamp: DateTime.now(),
            samples: List<double>.filled(25, -2048.0),
            unit: BleEcgUnit.adcCounts,
            sampleRate: 250,
            sequenceNumber: 255,
            signalQuality: BleSignalQuality.poor,
            isLeadOff: true,
            isSaturated: true,
            deviceTimestampMs: 50200,
          ),
        );
        // Second packet shows device millis() rewind -> reboot detected + uint8 rollover 255 -> 0
        mockBle.injectEcgBatch(
          BleEcgBatch(
            timestamp: DateTime.now(),
            samples: List<double>.filled(25, 42.0),
            unit: BleEcgUnit.adcCounts,
            sampleRate: 250,
            sequenceNumber: 0,
            signalQuality: BleSignalQuality.unknown,
            isLeadOff: false,
            isSaturated: false,
            deviceTimestampMs: 1200,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        await sync.flushCurrentBufferAndSync();

        expect(uploadedBodies.length, 1);
        final sent = uploadedBodies.first;
        expect(sent['schemaVersion'], '1.1.0');
        expect(sent['ecgUnit'], 'adc_counts');
        expect(sent['sampleCount'], 50);
        expect(sent['isLeadOff'], isTrue);
        expect(sent['isSaturated'], isTrue);
        expect(sent['deviceRebootDetected'], isTrue);
        expect(sent['ecgSequenceNumbers'], [255, 0]);
        expect(sent['ecgSequenceGaps'], 0);
        expect((sent['motion'] as Map)['axMg'], 5);
        expect((sent['sensorAvailability'] as Map)['spo2'], isFalse);
        expect((sent['sensorAvailability'] as Map)['battery'], isFalse);
      } finally {
        sync.dispose();
        repo.dispose();
        mockBle.dispose();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test('DigitalTwinNotifier Wearable Mode preserves insufficient-data state from backend',
        () async {
      final transport = _MockHttpTransport((method, uri, headers, body) async {
        return HttpResponseData(
          statusCode: 200,
          body: jsonEncode({
            'ok': true,
            'has_profile': false,
            'baseline': {
              'overall_status': 'warming_up',
              'warmup_samples': 5,
              'channels': {
                'motion_index': {'mean': 1.004, 'std': null, 'n': 2, 'status': 'warming_up', 'progress': 0.4},
              },
            },
            'twin_state': null,
            'sufficiency': {
              'status': 'PARTIAL_HARDWARE_ONLY',
              'capable_of_biomarker_inference': false,
              'measured_channels': ['ecg_raw_adc', 'imu_motion'],
              'unavailable_channels': ['resting_heart_rate', 'hrv_rmssd', 'spo2', 'battery'],
              'reason': 'Awaiting Phase E HR/HRV and MAX30100.',
            },
            'factor_provenance': {
              'total_factors': 72,
              'active_factors': 70,
              'retired_factors': 2,
              'retired_ids': ['F34', 'F35'],
            },
          }),
        );
      });

      final client = BackendApiClient(
        config: const BackendConfig(baseUrl: 'http://192.168.1.25:8000'),
        transport: transport,
      )..setToken('tok-twin');

      final notifier = DigitalTwinNotifier(client, false);
      await notifier.refreshTwin();

      expect(notifier.state.isDemo, isFalse);
      expect(notifier.state.twin, isNull);
      expect(notifier.state.capableOfBiomarkers, isFalse);
      expect(notifier.state.sufficiencyStatus, 'PARTIAL_HARDWARE_ONLY');
      expect(notifier.state.measuredChannels, containsAll(['ecg_raw_adc', 'imu_motion']));
      expect(notifier.state.collectedSamples, 2);
      expect(notifier.state.factorProvenance['active_factors'], 70);
    });

    test('Regression: accepts http://10.248.209.151:8000 with whitespace/paste cleanup', () {
      expect(
        BackendApiClient.normalizeAndValidateUrl('http://10.248.209.151:8000'),
        'http://10.248.209.151:8000',
      );
      expect(
        BackendApiClient.normalizeAndValidateUrl('  http://10.248.209.151:8000/ \n'),
        'http://10.248.209.151:8000',
      );
      expect(
        BackendApiClient.normalizeAndValidateUrl('HTTP://10.248.209.151:8000\u200B/'),
        'http://10.248.209.151:8000',
      );

      final client = BackendApiClient();
      client.setBaseUrl('  http://10.248.209.151:8000  ');
      expect(client.config.baseUrl, 'http://10.248.209.151:8000');
    });

    test('RFC1918 private IPv4 ranges and boundary addresses are validated accurately', () {
      const validPrivateUrls = [
        // 10.0.0.0/8 boundaries & reported host
        'http://10.0.0.0:8000',
        'http://10.0.0.1:8000',
        'http://10.248.209.151:8000',
        'http://10.255.255.255:8000',
        // 172.16.0.0/12 boundaries
        'http://172.16.0.0:8000',
        'http://172.16.0.1:8000',
        'http://172.20.10.4:8000',
        'http://172.31.255.255:8000',
        // 192.168.0.0/16 boundaries
        'http://192.168.0.0:8000',
        'http://192.168.1.25:8000',
        'http://192.168.255.255:8000',
        // Loopback hosts
        'http://localhost:8000',
        'http://127.0.0.1:8000',
      ];
      for (final url in validPrivateUrls) {
        expect(BackendApiClient.normalizeAndValidateUrl(url), url, reason: 'Should allow $url');
      }

      const publicOrOutsideRangeUrls = [
        // Outside 10.0.0.0/8
        'http://9.255.255.255:8000',
        'http://11.0.0.0:8000',
        // Outside 172.16.0.0/12
        'http://172.15.255.255:8000',
        'http://172.32.0.0:8000',
        // Outside 192.168.0.0/16
        'http://192.167.255.255:8000',
        'http://192.169.0.0:8000',
        // Public IPs and domains
        'http://8.8.8.8:8000',
        'http://api.cardiocore.ai:8000',
      ];
      for (final url in publicOrOutsideRangeUrls) {
        expect(
          () => BackendApiClient.normalizeAndValidateUrl(url),
          throwsA(
            isA<ApiException>()
                .having((e) => e.errorKind, 'errorKind', ApiErrorKind.securityRestriction),
          ),
          reason: 'Should reject plain HTTP for non-RFC1918 host $url',
        );
        final httpsUrl = url.replaceFirst('http://', 'https://');
        expect(BackendApiClient.normalizeAndValidateUrl(httpsUrl), httpsUrl);
      }
    });

    test('Production BackendConfig enforces HTTPS-only even for RFC1918 IPs and distinguishes errors',
        () async {
      final prodClient = BackendApiClient(config: const BackendConfig.production());
      expect(
        () => prodClient.setBaseUrl('http://10.248.209.151:8000'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.errorKind, 'errorKind', ApiErrorKind.securityRestriction),
        ),
      );
      prodClient.setBaseUrl('https://twin.cardiocore.ai');
      expect(prodClient.config.baseUrl, 'https://twin.cardiocore.ai');

      // Malformed / invalid URLs are flagged as invalidUrl (not securityRestriction)
      for (final bad in [
        '10.248.209.151:8000',
        'http://10.248.209.999:8000',
        'http://10.248.209.151.:8000',
        'http://10.248.209.151:99999',
        'ftp://10.248.209.151:8000',
      ]) {
        expect(
          () => BackendApiClient.normalizeAndValidateUrl(bad),
          throwsA(
            isA<ApiException>().having((e) => e.errorKind, 'errorKind', ApiErrorKind.invalidUrl),
          ),
          reason: 'Should flag invalidUrl for $bad',
        );
      }

      // Verify BackendSyncNotifier stores trimmed URL & surfaces /api/health & backendUnavailable errors
      final tempDir = await Directory.systemTemp.createTemp('cc_url_sync_');
      final mockBle = MockBleService();
      final repo = WearableRepository(mockBle);
      bool failNextHealth = false;
      final transport = _MockHttpTransport((method, uri, headers, body) async {
        if (failNextHealth) {
          return const HttpResponseData(statusCode: 503, body: '{"detail":"Backend starting"}');
        }
        expect(uri.toString(), 'http://10.248.209.151:8000/api/health');
        return const HttpResponseData(
          statusCode: 200,
          body: '{"ok":true,"protocol_version":"1.1.0","telemetry_batches":0}',
        );
      });
      final devClient = BackendApiClient(
        transport: transport,
        retryBaseDelay: const Duration(milliseconds: 5),
      );
      final queue = OfflineTelemetryQueue(overrideDir: tempDir);
      final sync = TelemetrySyncService(
        wearableRepository: repo,
        apiClient: devClient,
        queue: queue,
      );
      final notifier = BackendSyncNotifier(devClient, queue, sync);
      try {
        final ok = await notifier.setBackendUrl('  http://10.248.209.151:8000/  ');
        expect(ok, isTrue);
        expect(notifier.state.baseUrl, 'http://10.248.209.151:8000');
        expect(notifier.state.isBackendReachable, isTrue);

        failNextHealth = true;
        final okAfterDown = await notifier.checkHealth();
        expect(okAfterDown, isFalse);
        expect(notifier.state.isBackendReachable, isFalse);
        expect(notifier.state.lastError, contains('Backend starting'));
      } finally {
        notifier.dispose();
        sync.dispose();
        repo.dispose();
        mockBle.dispose();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });

  group('Phase D2.6.1 - BLE Lifecycle, Sequence Deduplication, Per-Stream Clocks & Reachability', () {
    List<int> buildEcgPacketBytes({
      required int tsMs,
      required int seq,
      int flags = 0x10,
      int sampleValue = 123,
    }) {
      final bd = ByteData(56);
      bd.setUint32(0, tsMs, Endian.little);
      bd.setUint8(4, seq & 0xFF);
      bd.setUint8(5, flags);
      for (int i = 0; i < 25; i++) {
        bd.setInt16(6 + i * 2, sampleValue + i, Endian.little);
      }
      return bd.buffer.asUint8List();
    }

    test('EcgSequenceTracker handles 10->11, 10->10 dup, 255->0 rollover, 10->13, 254->1, 10->11->10', () {
      final tracker = EcgSequenceTracker();
      BleEcgBatch mk(int seq, int ts, {double s0 = 10.0}) => BleEcgBatch(
            timestamp: DateTime.now(),
            deviceTimestampMs: ts,
            sampleRate: 250,
            samples: List<double>.filled(25, s0),
            sequenceNumber: seq,
          );

      // 10 -> 11 even with identical samples (sequential allowed!)
      final e10 = tracker.evaluate(mk(10, 1000, s0: 2047.0));
      expect(e10.accepted, isTrue);
      final e11 = tracker.evaluate(mk(11, 1100, s0: 2047.0));
      expect(e11.accepted, isTrue);
      expect(e11.gapCountAdded, 0);

      // Duplicate 11 -> 11: rejected cleanly, 0 missed packets
      final dup11 = tracker.evaluate(mk(11, 1100, s0: 2047.0));
      expect(dup11.accepted, isFalse);
      expect(dup11.isDuplicate, isTrue);
      expect(dup11.missedPacketsAdded, 0);

      // Delayed duplicate 10 -> 11 -> 10: NOT 254 missed packets, sequence stays 11
      final delayed10 = tracker.evaluate(mk(10, 1000, s0: 2047.0));
      expect(delayed10.accepted, isFalse);
      expect(delayed10.isDuplicate, isTrue);
      expect(tracker.lastAcceptedSequence, 11);

      // Unseen late packet 9 while at 11 -> outOfOrder, not 253 missed
      final ooo9 = tracker.evaluate(mk(9, 900, s0: 15.0));
      expect(ooo9.accepted, isFalse);
      expect(ooo9.isOutOfOrder, isTrue);
      expect(tracker.lastAcceptedSequence, 11);

      // Genuine forward loss: 11 -> 14 (missed 12, 13 = 2 packets)
      final f14 = tracker.evaluate(mk(14, 1400));
      expect(f14.accepted, isTrue);
      expect(f14.gapCountAdded, 1);
      expect(f14.missedPacketsAdded, 2);

      // Clean rollover 254 -> 255 -> 0
      final t2 = EcgSequenceTracker();
      expect(t2.evaluate(mk(254, 2000)).accepted, isTrue);
      expect(t2.evaluate(mk(255, 2100)).missedPacketsAdded, 0);
      final r0 = t2.evaluate(mk(0, 2200));
      expect(r0.accepted, isTrue);
      expect(r0.isRollover, isTrue);
      expect(r0.missedPacketsAdded, 0);

      // Rollover with 2 missed packets: 254 -> 1 (missed 255, 0)
      final t3 = EcgSequenceTracker();
      expect(t3.evaluate(mk(254, 3000)).accepted, isTrue);
      final g1 = t3.evaluate(mk(1, 3300));
      expect(g1.accepted, isTrue);
      expect(g1.gapCountAdded, 1);
      expect(g1.missedPacketsAdded, 2);
    });

    test('FlutterBluePlusBleService serializes connects, deduplicates chars, ignores initial disconnected, and isolates epochs', () async {
      final connCtrl = StreamController<BluetoothConnectionState>.broadcast();
      final notifyCtrl = StreamController<List<int>>.broadcast();
      final setNotifyCompleter = Completer<void>();
      int notifyEnableCalls = 0;

      final fakeChar = _FakeGattChar(
        serviceUuid: BleConstants.primaryServiceUuid,
        charUuid: BleConstants.ecgStreamCharUuid,
        notifyStream: notifyCtrl.stream,
        onSetNotify: (enabled) async {
          if (enabled) {
            notifyEnableCalls++;
            await setNotifyCompleter.future;
          }
        },
      );
      final dupFakeChar = _FakeGattChar(
        serviceUuid: BleConstants.primaryServiceUuid,
        charUuid: BleConstants.ecgStreamCharUuid,
        notifyStream: notifyCtrl.stream,
        onSetNotify: (_) async {},
      );

      final fakeDevice = _FakeGattDevice(
        id: '10:00:3B:CB:E0:12',
        name: 'CardioCore-C3',
        connStream: connCtrl.stream,
        chars: [fakeChar, dupFakeChar],
        onConnect: () async {
          // Simulate flutter_blue_plus immediately emitting initial disconnected before connect completes
          connCtrl.add(BluetoothConnectionState.disconnected);
        },
      );

      final ble = FlutterBluePlusBleService(
        deviceFactory: (_) => fakeDevice,
        ensureReadyOverride: () async => true,
        reconnectInitialDelay: const Duration(milliseconds: 5),
        reconnectMaxDelay: const Duration(milliseconds: 10),
      );
      final receivedBatches = <BleEcgBatch>[];
      final sub = ble.ecgStream.listen(receivedBatches.add);

      // Fire two concurrent connect() calls while setNotifyValue is blocked
      final f1 = ble.connect('10:00:3B:CB:E0:12', deviceName: 'CardioCore-C3');
      final f2 = ble.connect('10:00:3B:CB:E0:12', deviceName: 'CardioCore-C3');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      setNotifyCompleter.complete();
      final results = await Future.wait([f1, f2]);

      expect(results[0], isFalse); // Superseded by second connect epoch
      expect(results[1], isTrue);
      expect(notifyEnableCalls, 1); // Duplicate char in discoverCharacteristics skipped & stale epoch aborted
      expect(ble.activeSubscriptionCount, 1);

      notifyCtrl.add(buildEcgPacketBytes(tsMs: 1000, seq: 1));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(receivedBatches.length, 1);

      // Disconnect increments epoch -> any subsequent late notification MUST be ignored
      await ble.disconnect();
      notifyCtrl.add(buildEcgPacketBytes(tsMs: 1100, seq: 2));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(receivedBatches.length, 1);

      await sub.cancel();
      ble.dispose();
      await connCtrl.close();
      await notifyCtrl.close();
    });

    test('WearableRepository and TelemetrySyncService filter duplicates and isolate ECG vs Motion timestamps', () async {
      final tempDir = await Directory.systemTemp.createTemp('cc_d261_sync_');
      final mockBle = MockBleService();
      final repo = WearableRepository(mockBle);
      final uploaded = <Map<String, dynamic>>[];
      final transport = _MockHttpTransport((method, uri, headers, body) async {
        if (uri.path == '/api/telemetry/batch' && body != null) {
          uploaded.add(jsonDecode(body) as Map<String, dynamic>);
          return const HttpResponseData(statusCode: 200, body: '{"status":"ACK"}');
        }
        return const HttpResponseData(statusCode: 200, body: '{"ok":true,"batches":[]}');
      });
      final client = BackendApiClient(
        config: const BackendConfig(baseUrl: 'http://10.28.43.224:8001'),
        transport: transport,
      )..setToken('tok-d261');
      final queue = OfflineTelemetryQueue(overrideDir: tempDir)
        ..savedUserId = 1
        ..savedUserEmail = 'patient@test.local';
      final sync = TelemetrySyncService(
        wearableRepository: repo,
        apiClient: client,
        queue: queue,
        isWearableMode: true,
      );
      await sync.start();

      try {
        // Interleave higher Motion deviceTimestampMs (50,500ms) with slightly buffered ECG (49,200ms)
        mockBle.injectMotion(
          BleMotion(
            activityLevel: 'Rest',
            motionIndex: 0.01,
            ax: 0.0,
            ay: 0.0,
            az: 1.0,
            deviceTimestampMs: 50500,
            timestamp: DateTime.now(),
          ),
        );
        final pkt10 = BleEcgBatch(
          timestamp: DateTime.now(),
          samples: List<double>.generate(25, (i) => 100.0 + i),
          unit: BleEcgUnit.adcCounts,
          sampleRate: 250,
          sequenceNumber: 10,
          signalQuality: BleSignalQuality.unknown,
          deviceTimestampMs: 49200,
        );
        mockBle.injectEcgBatch(pkt10);
        // Inject duplicate seq 10 (must be dropped cleanly!)
        mockBle.injectEcgBatch(pkt10);
        // Inject seq 11
        mockBle.injectEcgBatch(
          BleEcgBatch(
            timestamp: DateTime.now(),
            samples: List<double>.generate(25, (i) => 200.0 + i),
            unit: BleEcgUnit.adcCounts,
            sampleRate: 250,
            sequenceNumber: 11,
            signalQuality: BleSignalQuality.unknown,
            deviceTimestampMs: 49300,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(repo.currentDiagnostics.totalEcgPackets, 2);
        expect(repo.currentDiagnostics.totalEcgSamples, 50);
        expect(repo.currentDiagnostics.duplicateEcgPacketsIgnored, 1);
        expect(repo.currentDiagnostics.ecgSequenceGaps, 0);
        expect(repo.currentDiagnostics.ecgMissedPackets, 0);

        await sync.flushCurrentBufferAndSync();
        expect(uploaded.length, 1);
        expect(uploaded.first['sampleCount'], 50);
        expect(uploaded.first['ecgSequenceNumbers'], [10, 11]);
        expect(uploaded.first['ecgSequenceGaps'], 0);
        // Motion 50500 -> ECG 49200 (1.3s buffered delta) MUST NOT trigger false reboot!
        expect(uploaded.first['deviceRebootDetected'], isFalse);

        // Motion-only batch (0 ECG) must report UNKNOWN, not GOOD
        mockBle.injectMotion(
          BleMotion(
            activityLevel: 'Rest',
            motionIndex: 0.01,
            ax: 0.0,
            ay: 0.0,
            az: 1.0,
            deviceTimestampMs: 55500,
            timestamp: DateTime.now(),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await sync.flushCurrentBufferAndSync();
        expect(uploaded.length, 2);
        expect(uploaded[1]['sampleCount'], 0);
        expect(uploaded[1]['signalQuality'], 'UNKNOWN');
      } finally {
        sync.dispose();
        repo.dispose();
        mockBle.dispose();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test('BackendSyncNotifier checks health on restore, updates reachability on upload, and blocks stale health overwrite', () async {
      final tempDir = await Directory.systemTemp.createTemp('cc_d261_reach_');
      final mockBle = MockBleService();
      final repo = WearableRepository(mockBle);
      final queue = OfflineTelemetryQueue(overrideDir: tempDir)
        ..savedBaseUrl = 'http://10.28.43.224:8001'
        ..savedToken = 'tok-live'
        ..savedUserId = 1
        ..savedUserEmail = 'patient@test.local';
      await queue.saveMeta();

      final healthCompleter = Completer<HttpResponseData>();
      int mode = 0; // 0=delay health, 1=401 auth error, 2=network down
      final transport = _MockHttpTransport((method, uri, headers, body) async {
        if (uri.path == '/api/health') {
          if (mode == 0) return healthCompleter.future;
          if (mode == 2) {
            throw const ApiException(
              statusCode: 0,
              message: 'offline',
              isNetworkError: true,
              errorKind: ApiErrorKind.backendUnavailable,
            );
          }
          return const HttpResponseData(statusCode: 200, body: '{"ok":true,"telemetry_batches":1}');
        }
        if (uri.path == '/api/telemetry/batch') {
          if (mode == 1) {
            return const HttpResponseData(statusCode: 401, body: '{"detail":"Expired"}');
          }
          return const HttpResponseData(statusCode: 200, body: '{"status":"ACK"}');
        }
        return const HttpResponseData(statusCode: 200, body: '{"ok":true,"batches":[]}');
      });

      final client = BackendApiClient(transport: transport, retryBaseDelay: const Duration(milliseconds: 5));
      final sync = TelemetrySyncService(
        wearableRepository: repo,
        apiClient: client,
        queue: queue,
        isWearableMode: true,
      );
      await sync.start();
      final notifier = BackendSyncNotifier(client, queue, sync);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(notifier.state.reachabilityStatus, BackendReachabilityStatus.checking);

      // Live upload succeeds WHILE initial health check is still pending!
      await queue.enqueue(
        TelemetryBatchPayload(
          schemaVersion: '1.1.0',
          batchId: 'live-b1',
          deviceId: '10:00:3B:CB:E0:12',
          deviceName: 'CardioCore-C3',
          sessionId: 's-live',
          sequenceNumber: 1,
          startTimestamp: 100.0,
          endTimestamp: 105.0,
          mobileReceivedTimestamp: 105.0,
          signalQuality: 'UNKNOWN',
          ecgSamples: const [1.0, 2.0],
          ecgUnit: 'adc_counts',
          ecgSampleRate: 250.0,
          sampleCount: 2,
          packetCount: 1,
          isLeadOff: false,
          isSaturated: false,
          sensorAvailability: const {'ecg': true},
          ownerBackendUrl: 'http://10.28.43.224:8001',
          ownerUserId: 1,
          ownerUserEmail: 'patient@test.local',
        ),
      );
      await sync.flushQueue();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(notifier.state.isBackendReachable, isTrue);
      expect(notifier.state.reachabilityStatus, BackendReachabilityStatus.connected);

      // Stale failed health probe completing later MUST NOT overwrite live connected state!
      healthCompleter.complete(const HttpResponseData(statusCode: 503, body: '{"detail":"stale"}'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(notifier.state.isBackendReachable, isTrue);
      expect(notifier.state.reachabilityStatus, BackendReachabilityStatus.connected);

      // Auth 401 keeps server reachable as authRequired
      mode = 1;
      await queue.enqueue(
        TelemetryBatchPayload(
          schemaVersion: '1.1.0',
          batchId: 'live-b2',
          deviceId: '10:00:3B:CB:E0:12',
          deviceName: 'CardioCore-C3',
          sessionId: 's-live',
          sequenceNumber: 2,
          startTimestamp: 105.0,
          endTimestamp: 110.0,
          mobileReceivedTimestamp: 110.0,
          signalQuality: 'UNKNOWN',
          ecgSamples: const [1.0, 2.0],
          ecgUnit: 'adc_counts',
          ecgSampleRate: 250.0,
          sampleCount: 2,
          packetCount: 1,
          isLeadOff: false,
          isSaturated: false,
          sensorAvailability: const {'ecg': true},
          ownerBackendUrl: 'http://10.28.43.224:8001',
          ownerUserId: 1,
          ownerUserEmail: 'patient@test.local',
        ),
      );
      await sync.flushQueue();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(notifier.state.reachabilityStatus, BackendReachabilityStatus.authRequired);

      notifier.dispose();
      sync.dispose();
      repo.dispose();
      mockBle.dispose();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });
  });
}

class _FakeGattChar implements BleGattCharHandle {
  @override
  final String serviceUuid;
  @override
  final String charUuid;
  final Stream<List<int>> notifyStream;
  final Future<void> Function(bool enabled) onSetNotify;

  _FakeGattChar({
    required this.serviceUuid,
    required this.charUuid,
    required this.notifyStream,
    required this.onSetNotify,
  });

  @override
  bool get canNotifyOrIndicate => true;
  @override
  bool get canRead => false;
  @override
  Stream<List<int>> get onValueReceived => notifyStream;
  @override
  Future<List<int>> read() async => const [];
  @override
  Future<void> setNotifyValue(bool enabled) => onSetNotify(enabled);
}

class _FakeGattDevice implements BleGattDeviceHandle {
  @override
  final String id;
  @override
  final String name;
  final Stream<BluetoothConnectionState> connStream;
  final List<BleGattCharHandle> chars;
  final Future<void> Function() onConnect;

  _FakeGattDevice({
    required this.id,
    required this.name,
    required this.connStream,
    required this.chars,
    required this.onConnect,
  });

  @override
  int? get mtuNow => 185;
  @override
  Stream<BluetoothConnectionState> get connectionState => connStream;
  @override
  Future<void> connect({required Duration timeout}) => onConnect();
  @override
  Future<int> requestMtu(int desiredMtu) async => 185;
  @override
  Future<List<BleGattCharHandle>> discoverCharacteristics() async => chars;
  @override
  Future<void> disconnect() async {}
}
