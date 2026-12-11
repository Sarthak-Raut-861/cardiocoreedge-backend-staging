import 'dart:math' as math;

class _PpgBiquad {
  final double b0, b1, b2, a1, a2;
  double _z1 = 0.0, _z2 = 0.0;

  _PpgBiquad(this.b0, this.b1, this.b2, this.a1, this.a2);

  double step(double x) {
    final y = b0 * x + _z1;
    _z1 = b1 * x - a1 * y + _z2;
    _z2 = b2 * x - a2 * y;
    return y;
  }

  List<double> process(List<double> xs) => [for (final x in xs) step(x)];

  static _PpgBiquad lowPass(double fs, double fc, {double q = 0.7071067811865475}) {
    final w0 = 2.0 * math.pi * fc / fs;
    final cosW0 = math.cos(w0);
    final alpha = math.sin(w0) / (2.0 * q);
    final a0 = 1.0 + alpha;
    return _PpgBiquad(
      ((1.0 - cosW0) * 0.5) / a0,
      (1.0 - cosW0) / a0,
      ((1.0 - cosW0) * 0.5) / a0,
      (-2.0 * cosW0) / a0,
      (1.0 - alpha) / a0,
    );
  }

  static _PpgBiquad highPass(double fs, double fc, {double q = 0.7071067811865475}) {
    final w0 = 2.0 * math.pi * fc / fs;
    final cosW0 = math.cos(w0);
    final alpha = math.sin(w0) / (2.0 * q);
    final a0 = 1.0 + alpha;
    return _PpgBiquad(
      ((1.0 + cosW0) * 0.5) / a0,
      -(1.0 + cosW0) / a0,
      ((1.0 + cosW0) * 0.5) / a0,
      (-2.0 * cosW0) / a0,
      (1.0 - alpha) / a0,
    );
  }
}

class AuthoritativeDerivedPpg {
  final String sqi;
  final double? sqiScore;
  final bool fingerDetected;
  final int? pulseRateBpm;
  final double? perfusionIndexPct;
  final double? ratioOfRatiosR;
  final double? experimentalSpo2Pct;
  final double? calibratedSpo2Pct;
  final String calibrationStatus;
  final String? rejectionReason;
  final String algorithmVersion;

  const AuthoritativeDerivedPpg({
    this.sqi = 'UNKNOWN',
    this.sqiScore,
    this.fingerDetected = false,
    this.pulseRateBpm,
    this.perfusionIndexPct,
    this.ratioOfRatiosR,
    this.experimentalSpo2Pct,
    this.calibratedSpo2Pct,
    this.calibrationStatus = 'UNCALIBRATED_EXPERIMENTAL',
    this.rejectionReason,
    this.algorithmVersion = 'ppg_spo2_r_v1.0.0',
  });

  factory AuthoritativeDerivedPpg.fromJson(Map<String, dynamic> json) {
    return AuthoritativeDerivedPpg(
      sqi: (json['sqi'] ?? 'UNKNOWN').toString().toUpperCase(),
      sqiScore: (json['sqiScore'] as num?)?.toDouble(),
      fingerDetected: json['fingerDetected'] == true,
      pulseRateBpm: (json['pulseRateBpm'] as num?)?.round(),
      perfusionIndexPct: (json['perfusionIndexPct'] as num?)?.toDouble(),
      ratioOfRatiosR: (json['ratioOfRatiosR'] as num?)?.toDouble(),
      experimentalSpo2Pct: (json['experimentalSpo2Pct'] as num?)?.toDouble(),
      calibratedSpo2Pct: (json['calibratedSpo2Pct'] as num?)?.toDouble(),
      calibrationStatus: (json['calibrationStatus'] ?? 'UNCALIBRATED_EXPERIMENTAL').toString(),
      rejectionReason: json['rejectionReason'] as String?,
      algorithmVersion: (json['algorithmVersion'] ?? 'ppg_spo2_r_v1.0.0').toString(),
    );
  }
}

class ProvisionalPpgResult {
  final List<double> redAc;
  final List<double> irAc;
  final List<int> peakIndices;
  final String sqi;
  final bool fingerDetected;
  final int? provisionalPulseRateBpm;
  final double? perfusionIndexPct;
  final double? ratioOfRatiosR;
  final double? experimentalSpo2Pct;
  final String? rejectionReason;

  const ProvisionalPpgResult({
    required this.redAc,
    required this.irAc,
    required this.peakIndices,
    required this.sqi,
    required this.fingerDetected,
    this.provisionalPulseRateBpm,
    this.perfusionIndexPct,
    this.ratioOfRatiosR,
    this.experimentalSpo2Pct,
    this.rejectionReason,
  });
}

class PpgSignalProcessor {
  static ProvisionalPpgResult processBuffer(
    List<double> redSamples,
    List<double> irSamples, {
    int sampleRateHz = 50,
    bool sensorConnected = false,
    bool? fingerPresentFlag,
    bool isSaturated = false,
    bool fifoOverflow = false,
    double? motionIndex,
  }) {
    final n = math.min(redSamples.length, irSamples.length);
    if (!sensorConnected || n < sampleRateHz * 2) {
      return ProvisionalPpgResult(
        redAc: const [],
        irAc: const [],
        peakIndices: const [],
        sqi: sensorConnected ? 'POOR' : 'UNKNOWN',
        fingerDetected: false,
        rejectionReason: sensorConnected ? 'REJ_INSUFFICIENT_DURATION' : 'REJ_SENSOR_DISCONNECTED',
      );
    }

    final fs = sampleRateHz.toDouble().clamp(20.0, 200.0);
    final redClean = <double>[];
    final irClean = <double>[];
    double redSum = 0.0;
    double irSum = 0.0;
    int satCount = 0;

    for (int i = 0; i < n; i++) {
      final r = redSamples[i] < 0 ? (redClean.isNotEmpty ? redClean.last : 0.0) : redSamples[i];
      final ir = irSamples[i] < 0 ? (irClean.isNotEmpty ? irClean.last : 0.0) : irSamples[i];
      redClean.add(r);
      irClean.add(ir);
      redSum += r;
      irSum += ir;
      if (r >= 249000.0 || ir >= 249000.0) satCount++;
    }

    final dcRed = redSum / n;
    final dcIr = irSum / n;
    final fingerOk = (fingerPresentFlag ?? true) && dcIr >= 15000.0 && dcRed >= 3750.0;
    final sat = isSaturated || (satCount / n) >= 0.02;
    final motionSevere = motionIndex != null && motionIndex > 0.15;

    final rWork = redClean.map((x) => x - redClean.first).toList();
    final iWork = irClean.map((x) => x - irClean.first).toList();

    var redAc = _PpgBiquad.highPass(fs, 0.5).process(rWork);
    redAc = _PpgBiquad.lowPass(fs, math.min(5.0, fs * 0.42)).process(redAc);
    var irAc = _PpgBiquad.highPass(fs, 0.5).process(iWork);
    irAc = _PpgBiquad.lowPass(fs, math.min(5.0, fs * 0.42)).process(irAc);

    final skip = math.min((fs * 0.8).round(), n ~/ 3);
    double rSq = 0.0, iSq = 0.0;
    int cnt = 0;
    for (int i = skip; i < n; i++) {
      rSq += redAc[i] * redAc[i];
      iSq += irAc[i] * irAc[i];
      cnt++;
    }
    final acRedRms = cnt > 0 ? math.sqrt(rSq / cnt) : 0.0;
    final acIrRms = cnt > 0 ? math.sqrt(iSq / cnt) : 0.0;
    final piPct = dcIr > 1e-6 ? (acIrRms / dcIr) * 100.0 : 0.0;

    if (!fingerOk) {
      return ProvisionalPpgResult(
        redAc: redAc,
        irAc: irAc,
        peakIndices: const [],
        sqi: 'POOR',
        fingerDetected: false,
        perfusionIndexPct: double.parse(piPct.toStringAsFixed(2)),
        rejectionReason: 'REJ_NO_FINGER',
      );
    }
    if (sat) {
      return ProvisionalPpgResult(
        redAc: redAc,
        irAc: irAc,
        peakIndices: const [],
        sqi: 'POOR',
        fingerDetected: fingerOk,
        perfusionIndexPct: double.parse(piPct.toStringAsFixed(2)),
        rejectionReason: 'REJ_SATURATION',
      );
    }
    if (piPct < 0.15) {
      return ProvisionalPpgResult(
        redAc: redAc,
        irAc: irAc,
        peakIndices: const [],
        sqi: 'POOR',
        fingerDetected: fingerOk,
        perfusionIndexPct: double.parse(piPct.toStringAsFixed(2)),
        rejectionReason: 'REJ_LOW_PERFUSION',
      );
    }
    if (motionSevere) {
      return ProvisionalPpgResult(
        redAc: redAc,
        irAc: irAc,
        peakIndices: const [],
        sqi: 'POOR',
        fingerDetected: fingerOk,
        perfusionIndexPct: double.parse(piPct.toStringAsFixed(2)),
        rejectionReason: 'REJ_MOTION_ARTIFACT_SEVERE',
      );
    }

    // Simple systolic peak detection with 280 ms refractory separation
    final peaks = <int>[];
    final minDist = (0.28 * fs).round();
    final minAmp = 0.45 * acIrRms;
    int lastPk = -minDist * 2;
    for (int i = math.max(skip + 1, 1); i < n - 1; i++) {
      if (irAc[i] > minAmp && irAc[i] >= irAc[i - 1] && irAc[i] > irAc[i + 1]) {
        if (i - lastPk >= minDist) {
          peaks.add(i);
          lastPk = i;
        }
      }
    }

    final ppis = <double>[];
    for (int i = 1; i < peaks.length; i++) {
      final dt = ((peaks[i] - peaks[i - 1]) / fs) * 1000.0;
      if (dt >= 250.0 && dt <= 2000.0) ppis.add(dt);
    }
    if (ppis.length < 2) {
      return ProvisionalPpgResult(
        redAc: redAc,
        irAc: irAc,
        peakIndices: peaks,
        sqi: 'FAIR',
        fingerDetected: fingerOk,
        perfusionIndexPct: double.parse(piPct.toStringAsFixed(2)),
        rejectionReason: 'REJ_INSUFFICIENT_INTERVALS',
      );
    }

    ppis.sort();
    final bpm = (60000.0 / ppis[ppis.length ~/ 2]).round().clamp(30, 220);
    final rRatio = (acRedRms / dcRed) / math.max(acIrRms / dcIr, 1e-6);
    final expSpo2 = (110.0 - 25.0 * rRatio).clamp(70.0, 100.0);

    return ProvisionalPpgResult(
      redAc: redAc,
      irAc: irAc,
      peakIndices: peaks,
      sqi: fifoOverflow ? 'FAIR' : 'GOOD',
      fingerDetected: fingerOk,
      provisionalPulseRateBpm: bpm,
      perfusionIndexPct: double.parse(piPct.toStringAsFixed(2)),
      ratioOfRatiosR: double.parse(rRatio.toStringAsFixed(3)),
      experimentalSpo2Pct: double.parse(expSpo2.toStringAsFixed(1)),
      rejectionReason: 'REJ_CALIBRATION_AND_HW_UNVALIDATED',
    );
  }
}
