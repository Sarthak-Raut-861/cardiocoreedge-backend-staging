import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';

/// Dark Teal Dual-Wavelength PPG Chart supporting Red (660 nm) and Infrared (880 nm)
/// waveforms, pulse peak annotations, and honest disconnected empty states.
class PpgChart extends StatelessWidget {
  final List<double> redSamples;
  final List<double> irSamples;
  final String channelMode; // 'dual' | 'red' | 'ir'
  final List<int> peakIndices;
  final bool sensorConnected;
  final bool fingerDetected;
  final bool isSaturated;
  final String signalQuality;
  final int sampleRateHz;
  final double height;

  const PpgChart({
    super.key,
    this.redSamples = const [],
    this.irSamples = const [],
    this.channelMode = 'dual',
    this.peakIndices = const [],
    this.sensorConnected = false,
    this.fingerDetected = false,
    this.isSaturated = false,
    this.signalQuality = 'UNKNOWN',
    this.sampleRateHz = 50,
    this.height = 190,
  });

  @override
  Widget build(BuildContext context) {
    final hasData =
        (channelMode == 'red' ? redSamples.length : irSamples.length) >= 4;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: const Color(0xFF08101C),
        borderRadius: AppRadius.radiusMd,
        border: Border.all(
          color: isSaturated
              ? AppColors.attentionAmber.withValues(alpha: 0.5)
              : const Color(0x4014B8A6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
                      shape: BoxShape.circle,
                      color: sensorConnected
                          ? AppColors.brandTealBright
                          : AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'OPTICAL PPG ($sampleRateHz HZ)',
                    style: AppTypography.monoXs.copyWith(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              Text(
                sensorConnected
                    ? (fingerDetected ? 'FINGER ON · SQI: $signalQuality' : 'NO FINGER')
                    : 'SENSOR DISCONNECTED',
                style: AppTypography.monoXs.copyWith(
                  color: sensorConnected && fingerDetected
                      ? AppColors.brandTealBright
                      : AppColors.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            width: double.infinity,
            height: height,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _PpgWaveformPainter(
                      redSamples: redSamples,
                      irSamples: irSamples,
                      channelMode: channelMode,
                      peakIndices: peakIndices,
                    ),
                  ),
                ),
                if (!sensorConnected || !hasData)
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xDD08101C),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Text(
                        sensorConnected
                            ? 'Awaiting PPG optical samples...'
                            : 'PPG sensor disconnected (MAX30100 fault guard active)',
                        textAlign: TextAlign.center,
                        style: AppTypography.monoXs.copyWith(color: AppColors.textMuted),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                channelMode == 'dual'
                    ? 'Cyan: IR (880 nm) · Coral: Red (660 nm)'
                    : (channelMode == 'ir' ? 'Infrared 880 nm AC' : 'Red 660 nm AC'),
                style: AppTypography.tiny.copyWith(color: AppColors.textMuted),
              ),
              Text(
                'Peaks: ${peakIndices.length}',
                style: AppTypography.monoXs.copyWith(color: AppColors.textSecondary),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PpgWaveformPainter extends CustomPainter {
  final List<double> redSamples;
  final List<double> irSamples;
  final String channelMode;
  final List<int> peakIndices;

  _PpgWaveformPainter({
    required this.redSamples,
    required this.irSamples,
    required this.channelMode,
    required this.peakIndices,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = const Color(0x12FFFFFF)
      ..strokeWidth = 0.5;
    for (double x = 0; x <= size.width; x += 25.0) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = 0; y <= size.height; y += 25.0) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final midY = size.height * 0.5;
    canvas.drawLine(
      Offset(0, midY),
      Offset(size.width, midY),
      Paint()
        ..color = const Color(0x2514B8A6)
        ..strokeWidth = 1.0,
    );

    if (channelMode != 'ir' && redSamples.length >= 2) {
      _drawSeries(canvas, size, redSamples, AppColors.crimsonBright, 1.5);
    }
    if (channelMode != 'red' && irSamples.length >= 2) {
      final div = _drawSeries(canvas, size, irSamples, AppColors.brandTealBright, 2.0);
      if (peakIndices.isNotEmpty && irSamples.length >= 2) {
        final stepX = size.width / (irSamples.length - 1);
        final pkPaint = Paint()
          ..color = AppColors.brandCrimson
          ..style = PaintingStyle.fill;
        for (final idx in peakIndices) {
          if (idx < 0 || idx >= irSamples.length) continue;
          final norm = (irSamples[idx] / div).clamp(-1.0, 1.0);
          final y = midY - norm * (size.height * 0.40);
          canvas.drawCircle(Offset(idx * stepX, y), 3.2, pkPaint);
        }
      }
    }
  }

  double _drawSeries(
    Canvas canvas,
    Size size,
    List<double> pts,
    Color color,
    double width,
  ) {
    final maxAbs = pts.fold<double>(0.0, (m, v) => math.max(m, v.abs()));
    final div = math.max(maxAbs * 1.1, 1.0);
    final midY = size.height * 0.5;
    final scaleY = size.height * 0.40;
    final stepX = size.width / (pts.length - 1);
    final path = Path();
    for (int i = 0; i < pts.length; i++) {
      final y = midY - ((pts[i] / div).clamp(-1.0, 1.0) * scaleY);
      if (i == 0) {
        path.moveTo(0, y);
      } else {
        path.lineTo(i * stepX, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = width
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
    return div;
  }

  @override
  bool shouldRepaint(covariant _PpgWaveformPainter oldDelegate) {
    return oldDelegate.redSamples != redSamples ||
        oldDelegate.irSamples != irSamples ||
        oldDelegate.channelMode != channelMode ||
        oldDelegate.peakIndices != peakIndices;
  }
}
