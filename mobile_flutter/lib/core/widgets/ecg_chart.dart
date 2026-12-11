import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';

/// CardioCore Reusable ECGChart Widget
/// High-performance Single-Lead I ECG Waveform renderer with medical grid.
/// Uses CustomPainter for 60/120 FPS hardware-accelerated rendering.
class ECGChart extends StatelessWidget {
  final List<double> samples;
  final String lead;
  final int sampleRateHz;
  final int? heartRate;
  final String signalQuality;
  final bool isLive;
  final bool isAdcCounts;
  final bool isLeadOff;
  final bool isSaturated;
  final double? height;
  final bool showGrid;
  final List<int> rPeakIndices;
  final String traceModeLabel;
  final bool isFilteredTrace;

  const ECGChart({
    super.key,
    this.samples = const [],
    String? lead,
    String? leadLabel,
    int? sampleRate,
    int? sampleRateHz,
    this.heartRate,
    this.signalQuality = 'UNKNOWN',
    this.isLive = false,
    this.isAdcCounts = false,
    this.isLeadOff = false,
    this.isSaturated = false,
    this.height,
    this.showGrid = true,
    this.rPeakIndices = const [],
    this.traceModeLabel = 'RAW',
    this.isFilteredTrace = false,
  })  : lead = lead ?? leadLabel ?? 'Lead I',
        sampleRateHz = sampleRateHz ?? sampleRate ?? 250;

  // Template rhythm used ONLY for static non-live preview cards
  static const List<double> defaultTemplate = [
    0.0, 0.02, 0.05, 0.12, 0.08, 0.0, -0.05, -0.15, 0.95, -0.35, 0.0, 0.12, 0.25, 0.22, 0.08, 0.0,
    0.0, 0.02, 0.05, 0.12, 0.08, 0.0, -0.05, -0.15, 0.92, -0.32, 0.0, 0.13, 0.26, 0.21, 0.07, 0.0,
    0.0, 0.03, 0.06, 0.14, 0.09, 0.0, -0.04, -0.14, 0.98, -0.34, 0.0, 0.14, 0.27, 0.20, 0.08, 0.0,
  ];

  @override
  Widget build(BuildContext context) {
    final hasLiveSamples = samples.length >= 2;
    // Never substitute a fake template waveform when rendering live telemetry.
    final waveData = isLive ? samples : (hasLiveSamples ? samples : defaultTemplate);
    final chartHeight = height ?? 160.0;
    final hasFault = isLeadOff || isSaturated;

    final Color traceColor = isLeadOff
        ? AppColors.urgentRed
        : (isSaturated ? AppColors.attentionAmber : AppColors.brandTealBright);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: const Color(0xFF08101C),
        borderRadius: AppRadius.radiusMd,
        border: Border.all(
          color: hasFault
              ? traceColor.withValues(alpha: 0.45)
              : const Color(0x4014B8A6),
          width: 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Bar
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: hasFault ? traceColor : AppColors.brandCrimson,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    lead.toUpperCase(),
                    style: AppTypography.headingMd.copyWith(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isLive)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs,
                        vertical: 2.0,
                      ),
                      margin: const EdgeInsets.only(right: AppSpacing.sm),
                      decoration: BoxDecoration(
                        color: (hasFault ? traceColor : AppColors.brandCrimson)
                            .withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(4.0),
                        border: Border.all(
                          color: (hasFault ? traceColor : AppColors.brandCrimson)
                              .withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        isLeadOff ? 'LEAD-OFF' : (isSaturated ? 'SATURATED' : 'LIVE'),
                        style: AppTypography.tiny.copyWith(
                          color: hasFault ? traceColor : AppColors.crimsonBright,
                          fontWeight: FontWeight.bold,
                          fontSize: 9,
                        ),
                      ),
                    ),
                  Text(
                    heartRate != null ? '$heartRate bpm' : '-- bpm',
                    style: AppTypography.captionMedium.copyWith(
                      color: heartRate != null ? AppColors.brandTealBright : AppColors.textMuted,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),

          // Medical Grid Canvas with Vector Waveform
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.xs),
            child: SizedBox(
              width: double.infinity,
              height: chartHeight,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _ECGWaveformPainter(
                        samples: waveData,
                        isAdcCounts: isAdcCounts,
                        isFilteredTrace: isFilteredTrace,
                        traceColor: traceColor,
                        showGrid: showGrid,
                        rPeakIndices: hasFault ? const [] : rPeakIndices,
                      ),
                    ),
                  ),
                  if (isLive && !hasLiveSamples)
                    Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xCC08101C),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppColors.borderSubtle),
                        ),
                        child: Text(
                          'Awaiting live 250 Hz ECG samples...',
                          style: AppTypography.monoXs.copyWith(color: AppColors.textMuted),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),

          // Footer Telemetry
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  isLeadOff
                      ? 'LEAD OFF — SAMPLES INVALID FOR PHYSIOLOGY'
                      : (isSaturated
                          ? 'ADC SATURATED — CLIPPED AT RAIL'
                          : (isAdcCounts
                              ? 'Lead I • $sampleRateHz Hz • ${isFilteredTrace ? traceModeLabel : "Centered ADC (raw - 2048)"}'
                              : 'Lead I • $sampleRateHz Hz • Normalized')),
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.monoXs.copyWith(
                    color: hasFault ? traceColor : AppColors.textMuted,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'SQI: ',
                    style: AppTypography.tiny.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                  Text(
                    signalQuality,
                    style: AppTypography.tiny.copyWith(
                      color: hasFault ? traceColor : AppColors.brandTealBright,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ECGWaveformPainter extends CustomPainter {
  final List<double> samples;
  final bool isAdcCounts;
  final bool isFilteredTrace;
  final Color traceColor;
  final bool showGrid;
  final List<int> rPeakIndices;

  _ECGWaveformPainter({
    required this.samples,
    this.isAdcCounts = false,
    this.isFilteredTrace = false,
    this.traceColor = AppColors.brandTealBright,
    this.showGrid = true,
    this.rPeakIndices = const [],
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (showGrid) {
      _drawMedicalGrid(canvas, size);
    }

    // Draw Nominal Center / Isoelectric Baseline
    final baselinePaint = Paint()
      ..color = const Color(0x2514B8A6)
      ..strokeWidth = 1.0;
    final centerY = size.height / 2.0;
    canvas.drawLine(
      Offset(0, centerY),
      Offset(size.width, centerY),
      baselinePaint,
    );

    if (samples.length < 2) return;

    final wavePaint = Paint()
      ..color = traceColor
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path();
    final stepX = size.width / (samples.length - 1);
    final maxAbs = samples.fold<double>(0.0, (m, v) => v.abs() > m ? v.abs() : m);
    final divisor = (isAdcCounts && !isFilteredTrace)
        ? (maxAbs > 2048.0 ? maxAbs : 2048.0)
        : (isFilteredTrace
            ? (maxAbs > 50.0 ? maxAbs * 1.1 : 100.0)
            : (maxAbs > 1.0 ? maxAbs : 1.0));
    final amplitudeScale = size.height * 0.42;

    for (int i = 0; i < samples.length; i++) {
      final x = i * stepX;
      final normalizedSample = (samples[i] / divisor).clamp(-1.0, 1.0);
      final y = centerY - (normalizedSample * amplitudeScale);

      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(path, wavePaint);

    if (rPeakIndices.isNotEmpty) {
      final dotPaint = Paint()
        ..color = AppColors.brandCrimson
        ..style = PaintingStyle.fill;
      final ringPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.75)
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke;
      for (final idx in rPeakIndices) {
        if (idx < 0 || idx >= samples.length) continue;
        final x = idx * stepX;
        final norm = (samples[idx] / divisor).clamp(-1.0, 1.0);
        final y = centerY - (norm * amplitudeScale);
        canvas.drawCircle(Offset(x, y), 3.6, dotPaint);
        canvas.drawCircle(Offset(x, y), 4.6, ringPaint);
      }
    }
  }

  void _drawMedicalGrid(Canvas canvas, Size size) {
    const gridSpacing = 25.0;
    final gridPaint = Paint()
      ..color = const Color(0x12FFFFFF)
      ..strokeWidth = 0.5;

    for (double x = 0; x <= size.width; x += gridSpacing) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }

    for (double y = 0; y <= size.height; y += gridSpacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _ECGWaveformPainter oldDelegate) {
    return oldDelegate.samples != samples ||
        oldDelegate.isAdcCounts != isAdcCounts ||
        oldDelegate.isFilteredTrace != isFilteredTrace ||
        oldDelegate.traceColor != traceColor ||
        oldDelegate.showGrid != showGrid ||
        oldDelegate.rPeakIndices != rPeakIndices;
  }
}
