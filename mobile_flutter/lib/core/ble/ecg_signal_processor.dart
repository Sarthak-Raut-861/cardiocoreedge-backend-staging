import 'dart:math' as math;

/// Causal second-order IIR biquad section (Direct Form II Transposed).
class _BiquadSection {
  final double b0;
  final double b1;
  final double b2;
  final double a1;
  final double a2;

  double _z1 = 0.0;
  double _z2 = 0.0;

  _BiquadSection({
    required this.b0,
    required this.b1,
    required this.b2,
    required this.a1,
    required this.a2,
  });

  double process(double x) {
    final y = b0 * x + _z1;
    _z1 = b1 * x - a1 * y + _z2;
    _z2 = b2 * x - a2 * y;
    return y;
  }

  List<double> processList(List<double> input) {
    final out = List<double>.filled(input.length, 0.0);
    for (int i = 0; i < input.length; i++) {
      out[i] = process(input[i]);
    }
    return out;
  }

  static _BiquadSection lowPass(double fs, double fc, {double q = 0.7071067811865475}) {
    final w0 = 2.0 * math.pi * fc / fs;
    final cosW0 = math.cos(w0);
    final alpha = math.sin(w0) / (2.0 * q);
    final a0 = 1.0 + alpha;
    return _BiquadSection(
      b0: ((1.0 - cosW0) * 0.5) / a0,
      b1: (1.0 - cosW0) / a0,
      b2: ((1.0 - cosW0) * 0.5) / a0,
      a1: (-2.0 * cosW0) / a0,
      a2: (1.0 - alpha) / a0,
    );
  }

  static _BiquadSection highPass(double fs, double fc, {double q = 0.7071067811865475}) {
    final w0 = 2.0 * math.pi * fc / fs;
    final cosW0 = math.cos(w0);
    final alpha = math.sin(w0) / (2.0 * q);
    final a0 = 1.0 + alpha;
    return _BiquadSection(
      b0: ((1.0 + cosW0) * 0.5) / a0,
      b1: -(1.0 + cosW0) / a0,
      b2: ((1.0 + cosW0) * 0.5) / a0,
      a1: (-2.0 * cosW0) / a0,
      a2: (1.0 - alpha) / a0,
    );
  }

  static _BiquadSection notch(double fs, double f0, {double q = 30.0}) {
    final w0 = 2.0 * math.pi * f0 / fs;
    final cosW0 = math.cos(w0);
    final alpha = math.sin(w0) / (2.0 * q);
    final a0 = 1.0 + alpha;
    return _BiquadSection(
      b0: 1.0 / a0,
      b1: (-2.0 * cosW0) / a0,
      b2: 1.0 / a0,
      a1: (-2.0 * cosW0) / a0,
      a2: (1.0 - alpha) / a0,
    );
  }
}

/// Authoritative backend Phase E derived ECG summary parsed from upload ACKs
/// or `/api/telemetry/derived`.
class AuthoritativeDerivedEcg {
  final String sqi;
  final double? sqiScore;
  final int? heartRateBpm;
  final int rPeakCount;
  final String? rejectionReason;
  final String algorithmVersion;
  final double? hrvRmssdMs;
  final double? hrvSdnnMs;
  final String? hrvWindowClass;
  final double? hrvDurationSeconds;
  final String? hrvRejectionReason;
  final String? sessionId;

  const AuthoritativeDerivedEcg({
    this.sqi = 'UNKNOWN',
    this.sqiScore,
    this.heartRateBpm,
    this.rPeakCount = 0,
    this.rejectionReason,
    this.algorithmVersion = 'pan_tompkins_250hz_v1.0.0',
    this.hrvRmssdMs,
    this.hrvSdnnMs,
    this.hrvWindowClass,
    this.hrvDurationSeconds,
    this.hrvRejectionReason,
    this.sessionId,
  });

  factory AuthoritativeDerivedEcg.fromAckJson(
    Map<String, dynamic> json, {
    String? sessionId,
  }) {
    final hrRaw = json['heartRateBpm'];
    return AuthoritativeDerivedEcg(
      sqi: (json['sqi'] ?? 'UNKNOWN').toString().toUpperCase(),
      sqiScore: (json['sqiScore'] as num?)?.toDouble(),
      heartRateBpm: hrRaw is num ? hrRaw.round() : null,
      rPeakCount: (json['rPeakCount'] as num?)?.toInt() ?? 0,
      rejectionReason: json['rejectionReason'] as String?,
      algorithmVersion:
          (json['algorithmVersion'] ?? 'pan_tompkins_250hz_v1.0.0').toString(),
      sessionId: sessionId,
    );
  }

  AuthoritativeDerivedEcg mergeHrv({
    double? rmssdMs,
    double? sdnnMs,
    String? windowClass,
    double? durationSeconds,
    String? hrvRejectionReason,
  }) {
    return AuthoritativeDerivedEcg(
      sqi: sqi,
      sqiScore: sqiScore,
      heartRateBpm: heartRateBpm,
      rPeakCount: rPeakCount,
      rejectionReason: rejectionReason,
      algorithmVersion: algorithmVersion,
      hrvRmssdMs: rmssdMs,
      hrvSdnnMs: sdnnMs,
      hrvWindowClass: windowClass,
      hrvDurationSeconds: durationSeconds,
      hrvRejectionReason: hrvRejectionReason,
      sessionId: sessionId,
    );
  }
}

/// Client-side provisional visualization + quality preview (distinct from
/// authoritative backend Phase E SQLite persistence). Never computes 5s HRV.
class ProvisionalEcgResult {
  final List<double> rawSamples;
  final List<double> filteredSamples;
  final List<double> qrsSamples;
  final List<int> rPeakIndices;
  final String sqi;
  final double? snrDb;
  final int? provisionalHrBpm;
  final String? rejectionReason;
  final int? notchHz;

  const ProvisionalEcgResult({
    required this.rawSamples,
    required this.filteredSamples,
    required this.qrsSamples,
    required this.rPeakIndices,
    required this.sqi,
    this.snrDb,
    this.provisionalHrBpm,
    this.rejectionReason,
    this.notchHz,
  });
}

/// Pure-Dart 250 Hz ECG filtering and provisional QRS preview engine.
/// Authoritative physiological derivation remains on the FastAPI backend.
class EcgSignalProcessor {
  static ProvisionalEcgResult processBuffer(
    List<double> rawSamples, {
    int sampleRateHz = 250,
    int? notchHz = 50,
    bool isLeadOff = false,
    bool isSaturated = false,
    bool isAdcCounts = true,
    double? motionIndex,
  }) {
    if (rawSamples.length < 25) {
      return ProvisionalEcgResult(
        rawSamples: rawSamples,
        filteredSamples: rawSamples,
        qrsSamples: rawSamples,
        rPeakIndices: const [],
        sqi: (isLeadOff || isSaturated) ? 'POOR' : 'UNKNOWN',
        rejectionReason: isLeadOff
            ? 'REJ_LEAD_OFF'
            : (isSaturated ? 'REJ_SATURATION' : 'REJ_INSUFFICIENT_SAMPLES'),
        notchHz: notchHz,
      );
    }

    final fs = sampleRateHz.toDouble().clamp(50.0, 1000.0);
    // Remove initial DC offset before causal IIR warm-up to prevent step ringing
    final dc = rawSamples.first;
    var work = rawSamples.map((x) => x - dc).toList(growable: false);

    // 1. Visualization cascade: optional 50/60 Hz notch + 0.5 Hz HP + 40 Hz LP
    List<double> vis = work;
    if (notchHz != null && (notchHz == 50 || notchHz == 60) && notchHz < fs * 0.48) {
      vis = _BiquadSection.notch(fs, notchHz.toDouble(), q: 30.0).processList(vis);
    }
    vis = _BiquadSection.highPass(fs, 0.5).processList(vis);
    vis = _BiquadSection.lowPass(fs, math.min(40.0, fs * 0.45)).processList(vis);

    // 2. QRS bandpass cascade: 5.0 Hz HP + 15.0 Hz LP
    List<double> qrs = work;
    if (notchHz != null && (notchHz == 50 || notchHz == 60) && notchHz < fs * 0.48) {
      qrs = _BiquadSection.notch(fs, notchHz.toDouble(), q: 30.0).processList(qrs);
    }
    qrs = _BiquadSection.highPass(fs, 5.0).processList(qrs);
    qrs = _BiquadSection.lowPass(fs, math.min(15.0, fs * 0.45)).processList(qrs);

    // 3. Hardware faults, flatline, rail saturation, and motion checks
    double minRaw = rawSamples.first;
    double maxRaw = rawSamples.first;
    int satCount = 0;
    int zeroDiff = 0;
    final satLimit = isAdcCounts ? 1980.0 : 0.98;
    for (int i = 0; i < rawSamples.length; i++) {
      final v = rawSamples[i];
      if (v < minRaw) minRaw = v;
      if (v > maxRaw) maxRaw = v;
      if (v.abs() >= satLimit) satCount++;
      if (i > 0 && (v - rawSamples[i - 1]).abs() < (isAdcCounts ? 1e-3 : 1e-6)) {
        zeroDiff++;
      }
    }
    final satFrac = satCount / rawSamples.length;
    final flatline = (maxRaw - minRaw) < (isAdcCounts ? 12.0 : 0.05) ||
        (zeroDiff / (rawSamples.length - 1)) > 0.92;
    final severeMotion = motionIndex != null && motionIndex > 0.15;

    // Post-filter SNR estimate (skip initial 0.25s settle)
    final skip = math.min((fs * 0.25).round(), vis.length ~/ 3);
    final absQrs = [for (int i = skip; i < qrs.length; i++) qrs[i].abs()]..sort();
    double snrDb = 0.0;
    if (absQrs.length >= 10) {
      final p98 = absQrs[((absQrs.length - 1) * 0.98).round()];
      final medianNoise = absQrs[(absQrs.length - 1) ~/ 2] * 1.4826 + 1e-6;
      snrDb = 20.0 * math.log((p98 / medianNoise).clamp(0.1, 1000.0)) / math.ln10;
    }

    if (isLeadOff) {
      return ProvisionalEcgResult(
        rawSamples: rawSamples,
        filteredSamples: vis,
        qrsSamples: qrs,
        rPeakIndices: const [],
        sqi: 'POOR',
        snrDb: double.parse(snrDb.toStringAsFixed(1)),
        provisionalHrBpm: null,
        rejectionReason: 'REJ_LEAD_OFF',
        notchHz: notchHz,
      );
    }
    if (isSaturated || satFrac >= 0.02) {
      return ProvisionalEcgResult(
        rawSamples: rawSamples,
        filteredSamples: vis,
        qrsSamples: qrs,
        rPeakIndices: const [],
        sqi: 'POOR',
        snrDb: double.parse(snrDb.toStringAsFixed(1)),
        provisionalHrBpm: null,
        rejectionReason: 'REJ_SATURATION',
        notchHz: notchHz,
      );
    }
    if (flatline) {
      return ProvisionalEcgResult(
        rawSamples: rawSamples,
        filteredSamples: vis,
        qrsSamples: qrs,
        rPeakIndices: const [],
        sqi: 'POOR',
        snrDb: double.parse(snrDb.toStringAsFixed(1)),
        provisionalHrBpm: null,
        rejectionReason: 'REJ_FLATLINE',
        notchHz: notchHz,
      );
    }
    if (severeMotion) {
      return ProvisionalEcgResult(
        rawSamples: rawSamples,
        filteredSamples: vis,
        qrsSamples: qrs,
        rPeakIndices: const [],
        sqi: 'POOR',
        snrDb: double.parse(snrDb.toStringAsFixed(1)),
        provisionalHrBpm: null,
        rejectionReason: 'REJ_MOTION_ARTIFACT_SEVERE',
        notchHz: notchHz,
      );
    }
    if (snrDb < 11.5) {
      return ProvisionalEcgResult(
        rawSamples: rawSamples,
        filteredSamples: vis,
        qrsSamples: qrs,
        rPeakIndices: const [],
        sqi: 'POOR',
        snrDb: double.parse(snrDb.toStringAsFixed(1)),
        provisionalHrBpm: null,
        rejectionReason: 'REJ_EXCESSIVE_NOISE',
        notchHz: notchHz,
      );
    }

    // 4. Provisional Pan-Tompkins MWI peak localization
    final peaks = _detectProvisionalPeaks(vis, qrs, fs, skip);
    final sqi = snrDb >= 16.0 ? 'GOOD' : 'FAIR';

    if (peaks.length < 3) {
      return ProvisionalEcgResult(
        rawSamples: rawSamples,
        filteredSamples: vis,
        qrsSamples: qrs,
        rPeakIndices: peaks,
        sqi: sqi,
        snrDb: double.parse(snrDb.toStringAsFixed(1)),
        provisionalHrBpm: null,
        rejectionReason: 'REJ_INSUFFICIENT_INTERVALS',
        notchHz: notchHz,
      );
    }

    final validRRs = <double>[];
    for (int i = 1; i < peaks.length; i++) {
      final rrMs = ((peaks[i] - peaks[i - 1]) / fs) * 1000.0;
      if (rrMs >= 300.0 && rrMs <= 1800.0) {
        validRRs.add(rrMs);
      }
    }
    if (validRRs.length < 2) {
      return ProvisionalEcgResult(
        rawSamples: rawSamples,
        filteredSamples: vis,
        qrsSamples: qrs,
        rPeakIndices: peaks,
        sqi: 'POOR',
        snrDb: double.parse(snrDb.toStringAsFixed(1)),
        provisionalHrBpm: null,
        rejectionReason: 'REJ_IMPL_RR_INTERVALS',
        notchHz: notchHz,
      );
    }

    validRRs.sort();
    final medRr = validRRs[validRRs.length ~/ 2];
    final hrBpm = (60000.0 / medRr).round().clamp(30, 220);

    return ProvisionalEcgResult(
      rawSamples: rawSamples,
      filteredSamples: vis,
      qrsSamples: qrs,
      rPeakIndices: peaks,
      sqi: sqi,
      snrDb: double.parse(snrDb.toStringAsFixed(1)),
      provisionalHrBpm: hrBpm,
      rejectionReason: null,
      notchHz: notchHz,
    );
  }

  static List<int> _detectProvisionalPeaks(
    List<double> vis,
    List<double> qrs,
    double fs,
    int skip,
  ) {
    final n = qrs.length;
    if (n < 20) return const [];

    // 5-point derivative -> squaring -> 150 ms MWI
    final sq = List<double>.filled(n, 0.0);
    for (int i = 2; i < n - 2; i++) {
      final d = (-qrs[i - 2] - 2.0 * qrs[i - 1] + 2.0 * qrs[i + 1] + qrs[i + 2]) * (fs / 8.0);
      sq[i] = d * d;
    }

    final win = math.max(3, (0.150 * fs).round());
    final mwi = List<double>.filled(n, 0.0);
    double runSum = 0.0;
    for (int i = 0; i < n; i++) {
      runSum += sq[i];
      if (i >= win) runSum -= sq[i - win];
      mwi[i] = runSum / win;
    }

    final initVals = mwi.sublist(skip);
    if (initVals.isEmpty) return const [];
    final maxMwi = initVals.reduce(math.max);
    if (maxMwi <= 1e-9) return const [];

    double spki = maxMwi * 0.45;
    double npki = maxMwi * 0.05;
    double thr = npki + 0.25 * (spki - npki);

    final refrac = (0.200 * fs).round();
    final searchWin = (0.045 * fs).round();
    final peaks = <int>[];
    int lastAccept = -refrac * 2;

    for (int i = math.max(skip + 1, 2); i < n - 1; i++) {
      final isLocMax = mwi[i] >= mwi[i - 1] && mwi[i] > mwi[i + 1];
      if (!isLocMax) continue;

      if (mwi[i] >= thr && (i - lastAccept) >= refrac) {
        // Refine to R apex in vis_filtered nearby
        final lo = math.max(skip, i - searchWin);
        final hi = math.min(n - 1, i + (searchWin ~/ 2));
        int bestIdx = i;
        double bestMag = -1.0;
        for (int k = lo; k <= hi; k++) {
          if (vis[k].abs() > bestMag) {
            bestMag = vis[k].abs();
            bestIdx = k;
          }
        }
        if (peaks.isEmpty || (bestIdx - peaks.last) >= refrac) {
          peaks.add(bestIdx);
          lastAccept = bestIdx;
          spki = 0.125 * mwi[i] + 0.875 * spki;
        }
      } else {
        npki = 0.125 * mwi[i] + 0.875 * npki;
      }
      thr = npki + 0.25 * (spki - npki);
    }
    return peaks;
  }
}
