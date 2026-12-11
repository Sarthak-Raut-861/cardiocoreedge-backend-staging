import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_flutter/core/ble/ecg_signal_processor.dart';
import 'package:mobile_flutter/core/widgets/ecg_chart.dart';

List<double> _syntheticAd8232Ecg({
  required double durationSeconds,
  int fs = 250,
  double hrBpm = 75.0,
  double amplitude = 500.0,
  double mains50HzAmp = 80.0,
  double baselineDriftAmp = 150.0,
}) {
  final n = (durationSeconds * fs).round();
  final rrS = 60.0 / hrBpm;
  return List<double>.generate(n, (i) {
    final t = i / fs;
    double val = 0.0;
    double beat = 0.6;
    while (beat < durationSeconds - 0.2) {
      val -= 0.14 * amplitude * math.exp(-0.5 * math.pow((t - (beat - 0.025)) / 0.009, 2));
      val += 1.00 * amplitude * math.exp(-0.5 * math.pow((t - beat) / 0.011, 2));
      val -= 0.25 * amplitude * math.exp(-0.5 * math.pow((t - (beat + 0.026)) / 0.010, 2));
      val += 0.22 * amplitude * math.exp(-0.5 * math.pow((t - (beat + 0.22)) / 0.042, 2));
      beat += rrS;
    }
    if (mains50HzAmp > 0) {
      val += mains50HzAmp * math.sin(2.0 * math.pi * 50.0 * t);
    }
    if (baselineDriftAmp > 0) {
      val += baselineDriftAmp * math.sin(2.0 * math.pi * 0.2 * t);
    }
    return val;
  });
}

void main() {
  group('Phase E5 EcgSignalProcessor', () {
    test('filters 50 Hz interference and extracts accurate provisional HR', () {
      final raw = _syntheticAd8232Ecg(durationSeconds: 5.0, hrBpm: 75.0);
      final res = EcgSignalProcessor.processBuffer(
        raw,
        sampleRateHz: 250,
        notchHz: 50,
        isLeadOff: false,
        isSaturated: false,
        isAdcCounts: true,
        motionIndex: 0.01,
      );

      expect(res.filteredSamples.length, raw.length);
      expect(res.rPeakIndices.length, greaterThanOrEqualTo(4));
      expect(res.provisionalHrBpm, isNotNull);
      expect((res.provisionalHrBpm! - 75).abs(), lessThanOrEqualTo(3));
      expect(res.sqi, anyOf('GOOD', 'FAIR'));
      expect(res.rejectionReason, isNull);
    });

    test('blocks provisional HR when electrodes are lead-off, saturated, flatline, or moving vigorously', () {
      final raw = _syntheticAd8232Ecg(durationSeconds: 5.0, hrBpm: 75.0);

      final leadOffRes = EcgSignalProcessor.processBuffer(raw, isLeadOff: true);
      expect(leadOffRes.sqi, 'POOR');
      expect(leadOffRes.provisionalHrBpm, isNull);
      expect(leadOffRes.rPeakIndices, isEmpty);
      expect(leadOffRes.rejectionReason, 'REJ_LEAD_OFF');

      final satRaw = List<double>.from(raw)..fillRange(0, 150, 2045.0);
      final satRes = EcgSignalProcessor.processBuffer(satRaw, isSaturated: false);
      expect(satRes.sqi, 'POOR');
      expect(satRes.provisionalHrBpm, isNull);
      expect(satRes.rejectionReason, 'REJ_SATURATION');

      final flatRaw = List<double>.filled(1250, 0.0);
      final flatRes = EcgSignalProcessor.processBuffer(flatRaw);
      expect(flatRes.sqi, 'POOR');
      expect(flatRes.provisionalHrBpm, isNull);
      expect(flatRes.rejectionReason, 'REJ_FLATLINE');

      final motionRes = EcgSignalProcessor.processBuffer(raw, motionIndex: 0.25);
      expect(motionRes.sqi, 'POOR');
      expect(motionRes.provisionalHrBpm, isNull);
      expect(motionRes.rejectionReason, 'REJ_MOTION_ARTIFACT_SEVERE');
    });

    test('AuthoritativeDerivedEcg parses backend ACK payload cleanly', () {
      final parsed = AuthoritativeDerivedEcg.fromAckJson({
        'sqi': 'GOOD',
        'sqiScore': 0.94,
        'heartRateBpm': 72.4,
        'rPeakCount': 6,
        'rejectionReason': null,
        'algorithmVersion': 'pan_tompkins_250hz_v1.0.0',
      }, sessionId: 'esp32c3-abc');

      expect(parsed.sqi, 'GOOD');
      expect(parsed.heartRateBpm, 72);
      expect(parsed.rPeakCount, 6);
      expect(parsed.sessionId, 'esp32c3-abc');
    });
  });

  group('Phase E5 ECGChart widget', () {
    testWidgets('renders Filtered trace label and R-peak markers cleanly', (tester) async {
      final sig = _syntheticAd8232Ecg(durationSeconds: 2.0, hrBpm: 72.0);
      final res = EcgSignalProcessor.processBuffer(sig, notchHz: 50);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ECGChart(
              samples: res.filteredSamples,
              sampleRateHz: 250,
              isLive: true,
              isAdcCounts: true,
              isFilteredTrace: true,
              traceModeLabel: '0.5-40 Hz + 50Hz Notch',
              rPeakIndices: res.rPeakIndices,
              signalQuality: res.sqi,
              heartRate: res.provisionalHrBpm,
            ),
          ),
        ),
      );

      expect(find.textContaining('50Hz Notch'), findsOneWidget);
      expect(find.textContaining('bpm'), findsOneWidget);
    });
  });
}
