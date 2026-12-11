import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_flutter/core/ble/ble_packet_parser.dart';
import 'package:mobile_flutter/core/ble/ppg_signal_processor.dart';
import 'package:mobile_flutter/core/widgets/ppg_chart.dart';
import 'package:mobile_flutter/features/health/presentation/ppg_screen.dart';

void main() {
  group('Phase F BlePacketParser & PpgSignalProcessor', () {
    test('decodes 88-byte binary PPG dual-wavelength packet with unavailable sentinel and flags', () {
      final bytes = Uint8List(88);
      final bd = ByteData.sublistView(bytes);
      bd.setUint32(0, 0x00012345, Endian.little);
      bd.setUint8(4, 42);
      bd.setUint8(5, 0x44); // sensorConnected (0x40) + fingerPresent (0x04), calibrated = 0
      bd.setUint8(6, 50);
      bd.setUint8(7, 10);
      for (int i = 0; i < 10; i++) {
        if (i == 9) {
          bd.setUint32(8 + i * 8, 0xFFFFFFFF, Endian.little);
          bd.setUint32(8 + i * 8 + 4, 0xFFFFFFFF, Endian.little);
        } else {
          bd.setUint32(8 + i * 8, 81000 + i * 100, Endian.little);
          bd.setUint32(8 + i * 8 + 4, 104000 + i * 120, Endian.little);
        }
      }

      final parsed = BlePacketParser.parsePpgBatch(bytes);
      expect(parsed, isNotNull);
      expect(parsed!.sequenceNumber, 42);
      expect(parsed.sampleRateHz, 50);
      expect(parsed.fingerPresent, isTrue);
      expect(parsed.sensorConnected, isTrue);
      expect(parsed.isCalibrated, isFalse);
      expect(parsed.redSamples.length, 10);
      expect(parsed.redSamples[0], 81000.0);
      expect(parsed.irSamples[0], 104000.0);
      expect(parsed.redSamples[9], -1.0); // missing sentinel mapped safely
    });

    test('extracts pulse rate and ratio-of-ratios while gating faults', () {
      const fs = 50;
      const n = fs * 8;
      const fHz = 72.0 / 60.0;
      final red = <double>[];
      final ir = <double>[];
      for (int i = 0; i < n; i++) {
        final t = i / fs;
        final w = math.sin(2.0 * math.pi * fHz * t);
        ir.add(100000.0 + 2500.0 * w);
        red.add(80000.0 + 1120.0 * w); // R = (1120/80000) / (2500/100000) = 0.56
      }

      final res = PpgSignalProcessor.processBuffer(
        red,
        ir,
        sampleRateHz: 50,
        sensorConnected: true,
        fingerPresentFlag: true,
        motionIndex: 0.01,
      );
      expect(res.fingerDetected, isTrue);
      expect(res.provisionalPulseRateBpm, isNotNull);
      expect((res.provisionalPulseRateBpm! - 72).abs(), lessThanOrEqualTo(3));
      expect(res.ratioOfRatiosR, isNotNull);
      expect((res.ratioOfRatiosR! - 0.56).abs(), lessThanOrEqualTo(0.08));
      expect(res.rejectionReason, 'REJ_CALIBRATION_AND_HW_UNVALIDATED');

      final disconn = PpgSignalProcessor.processBuffer(red, ir, sensorConnected: false);
      expect(disconn.provisionalPulseRateBpm, isNull);
      expect(disconn.rejectionReason, 'REJ_SENSOR_DISCONNECTED');

      final noFinger = PpgSignalProcessor.processBuffer(
        List<double>.filled(n, 300.0),
        List<double>.filled(n, 400.0),
        sensorConnected: true,
      );
      expect(noFinger.fingerDetected, isFalse);
      expect(noFinger.provisionalPulseRateBpm, isNull);
      expect(noFinger.rejectionReason, 'REJ_NO_FINGER');
    });
  });

  group('Phase F PpgChart & PpgScreen UI', () {
    testWidgets('displays honest sensor disconnected state when MAX30100 is off', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: PpgChart(sensorConnected: false),
            ),
          ),
        ),
      );
      expect(find.textContaining('SENSOR DISCONNECTED'), findsOneWidget);
      expect(find.textContaining('MAX30100 fault guard'), findsOneWidget);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: PpgScreen(),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Optical PPG & SpO₂'), findsOneWidget);
    });
  });
}
