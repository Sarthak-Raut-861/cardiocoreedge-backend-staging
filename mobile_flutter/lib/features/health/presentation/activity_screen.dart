import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/ble/ble_models.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/ble_provider.dart';
import '../../../core/state/health_provider.dart';
import '../../../core/state/wearable_provider.dart';
import '../../../core/widgets/demo_mode_banner.dart';

/// Live MPU6050 Accelerometer & Experimental Activity Classification View.
/// Never displays fabricated step counts in Wearable Mode and never displays
/// gyroscope values as live measurements (not present in current GATT motion packet).
class ActivityScreen extends ConsumerWidget {
  const ActivityScreen({super.key});

  String _formatGAndMg(double? gVal, int? mgVal) {
    if (gVal == null && mgVal == null) return '--';
    final mg = mgVal ?? (gVal! * 1000.0).round();
    final g = gVal ?? (mg / 1000.0);
    return '$mg mg (${g.toStringAsFixed(3)} g)';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDemo = ref.watch(appModeProvider).isDemo;
    final wearable = ref.watch(wearableProvider);
    final metrics = ref.watch(healthProvider).metrics;
    final diag = ref.watch(wearableDiagnosticsProvider).valueOrNull ??
        const WearableDiagnostics();

    final hasMotion = diag.hasMotion ||
        metrics.ax != null ||
        metrics.motionIndex != null;
    final activityLabel = metrics.activityLevel ?? diag.activityLevel;
    final magG = metrics.accelMagnitudeG ??
        (diag.accelMagnitudeMg != null ? diag.accelMagnitudeMg! / 1000.0 : null);
    final intensityMg = diag.motionIntensityMg ??
        (metrics.motionIndex != null ? (metrics.motionIndex! * 1000.0).round() : null);

    return ListView(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.screenPadding,
        vertical: AppSpacing.xs,
      ),
      children: [
        if (isDemo) ...[
          const DemoModeBanner(),
          const SizedBox(height: AppSpacing.sm),
        ],
        Text(
          'MPU6050 Accelerometer Motion',
          style: AppTypography.headingLg.copyWith(color: AppColors.textPrimary),
        ),
        const SizedBox(height: 2),
        Text(
          isDemo
              ? 'Simulated accelerometer motion context (Demo Mode).'
              : 'Live ±2g 3-axis accelerometer readings over BLE 19B10007 (${diag.motionPacketsPerSec} pkt/s received).',
          style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.sm),

        // Hero Motion Card
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
            border: Border.all(
              color: hasMotion
                  ? AppColors.dataCyanBright.withValues(alpha: 0.35)
                  : AppColors.borderSubtle,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isDemo ? 'DEMO MOTION STATE' : 'EXPERIMENTAL CLASSIFICATION',
                    style: AppTypography.monoXs.copyWith(color: AppColors.textMuted),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: (hasMotion ? AppColors.attentionAmber : AppColors.textMuted)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      hasMotion ? 'UNVALIDATED THRESHOLD' : 'NO MOTION STREAM',
                      style: AppTypography.monoXs.copyWith(
                        color: hasMotion ? AppColors.attentionAmber : AppColors.textMuted,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),

              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    activityLabel ?? 'Unavailable',
                    style: AppTypography.display.copyWith(
                      color: hasMotion ? AppColors.textPrimary : AppColors.textMuted,
                      fontWeight: FontWeight.bold,
                      fontSize: 32,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    wearable.isConnected ? 'MPU6050' : 'Offline',
                    style: AppTypography.bodySmall.copyWith(color: AppColors.textMuted),
                  ),
                ],
              ),
              const Divider(color: AppColors.borderSubtle, height: 24),

              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _buildStatItem(
                    'MAGNITUDE',
                    magG != null ? '${(magG * 1000).round()} mg' : '--',
                  ),
                  Container(height: 24, width: 1, color: AppColors.borderSubtle),
                  _buildStatItem(
                    'INTENSITY',
                    intensityMg != null ? '$intensityMg mg' : '--',
                  ),
                  Container(height: 24, width: 1, color: AppColors.borderSubtle),
                  _buildStatItem(
                    'RX RATE',
                    '${diag.motionPacketsPerSec} pkt/s',
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),

        // 3-Axis Raw Acceleration Readout
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
            border: Border.all(color: AppColors.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'ACCELEROMETER AXES (±2g)',
                    style: AppTypography.monoXs.copyWith(color: AppColors.dataCyanBright),
                  ),
                  Text(
                    isDemo ? 'DEMO DATA' : (hasMotion ? 'LIVE HARDWARE' : 'UNAVAILABLE'),
                    style: AppTypography.monoXs.copyWith(
                      color: isDemo
                          ? AppColors.warningAmber
                          : (hasMotion ? AppColors.successGreen : AppColors.textMuted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              _axisRow('X-Axis Acceleration', _formatGAndMg(metrics.ax, diag.axMg)),
              _axisRow('Y-Axis Acceleration', _formatGAndMg(metrics.ay, diag.ayMg)),
              _axisRow('Z-Axis Acceleration', _formatGAndMg(metrics.az, diag.azMg)),
              const Divider(color: AppColors.borderSubtle, height: 18),
              _axisRow(
                'Vector Magnitude |a|',
                _formatGAndMg(magG, diag.accelMagnitudeMg),
              ),
              _axisRow(
                'Dynamic Motion Intensity ||a| - 1g|',
                _formatGAndMg(metrics.motionIndex, intensityMg),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),

        // Protocol Scope Note
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surfaceSubtle,
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
            border: Border.all(color: AppColors.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'SENSOR & PROTOCOL SCOPE NOTE',
                style: AppTypography.monoXs.copyWith(color: AppColors.textSecondary),
              ),
              const SizedBox(height: 4),
              Text(
                '• Accelerometer values are transmitted at 5 Hz on characteristic 19B10007 in milligravity (mg).\n'
                '• Activity labels (Rest / Walking / Active) reflect unvalidated threshold heuristics (<80 mg, 80–349 mg, >=350 mg), not validated gait or clinical exertion.\n'
                '• Gyroscope readings are buffered on the ESP32-C3 for future processing and are not transmitted over BLE in GATT v1.1.0.',
                style: AppTypography.captionMedium.copyWith(
                  color: AppColors.textMuted,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
      ],
    );
  }

  Widget _axisRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary)),
          Text(
            value,
            style: AppTypography.monoCaption.copyWith(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatItem(String label, String value) {
    return Column(
      children: [
        Text(label, style: AppTypography.monoXs.copyWith(color: AppColors.textMuted, fontSize: 9)),
        const SizedBox(height: 2),
        Text(
          value,
          style: AppTypography.captionMedium.copyWith(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }
}
