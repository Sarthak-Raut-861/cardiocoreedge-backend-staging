import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/backend_sync_provider.dart';
import '../../../core/state/digital_twin_provider.dart';
import '../../../core/widgets/baseline_indicator.dart';
import '../../../core/widgets/detail_app_bar.dart';
import '../../../core/widgets/health_chart.dart';
import '../../../core/widgets/section_header.dart';

class HrvDetailScreen extends ConsumerWidget {
  const HrvDetailScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDemo = ref.watch(appModeProvider).isDemo;
    final twin = ref.watch(digitalTwinProvider).twin;
    final derived = ref.watch(backendSyncProvider).latestDerivedEcg;
    final rmssdStr = isDemo
        ? '48'
        : (derived?.hrvRmssdMs != null ? derived!.hrvRmssdMs!.round().toString() : '--');
    final sdnnStr = isDemo
        ? '62 ms'
        : (derived?.hrvSdnnMs != null ? '${derived!.hrvSdnnMs!.round()} ms' : '--');
    final windowBadge = isDemo
        ? 'DEMO MODE'
        : (derived?.hrvWindowClass == 'hrv_standard_300s'
            ? 'STANDARD 5-MIN (>=300s)'
            : (derived?.hrvWindowClass == 'hrv_short_60s'
                ? 'SHORT WINDOW (60-299s EXP.)'
                : 'REQUIRES >=60s VALID NN'));

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'HRV Deep Dive',
        subtitle: 'Autonomic Vagal Modulation',
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.screenPadding,
            vertical: AppSpacing.xs,
          ),
          children: [
                  // Hero Autonomic Tone Card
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
                              'CURRENT AUTONOMIC TONE',
                              style: AppTypography.monoXs.copyWith(color: AppColors.textMuted),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppColors.twinViolet.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                windowBadge,
                                style: AppTypography.monoXs.copyWith(
                                  color: AppColors.twinVioletBright,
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
                              rmssdStr,
                              style: AppTypography.display.copyWith(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.bold,
                                fontSize: 36,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'ms RMSSD',
                              style: AppTypography.bodySmall.copyWith(color: AppColors.textMuted),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isDemo && twin != null
                              ? 'Learned Normal: ${twin.personalBaseline.hrvRmssd} ms (-7.7% today)'
                              : (derived?.hrvRejectionReason != null
                                  ? 'HRV Gated: ${derived!.hrvRejectionReason}'
                                  : 'Personal Baseline: Gated until hardware electrical safety is validated'),
                          style: AppTypography.captionMedium.copyWith(color: AppColors.brandTealBright),
                        ),
                        const Divider(color: AppColors.borderSubtle, height: 24),

                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            _buildMetricBox('SDNN (OVERALL)', sdnnStr),
                            Container(height: 24, width: 1, color: AppColors.borderSubtle),
                            _buildMetricBox('WINDOW DURATION', isDemo ? '300 s' : (derived?.hrvDurationSeconds != null ? '${derived!.hrvDurationSeconds!.round()} s' : '--')),
                            Container(height: 24, width: 1, color: AppColors.borderSubtle),
                            _buildMetricBox('SQI / SOURCE', isDemo ? 'DEMO' : (derived?.sqi ?? 'UNKNOWN')),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // Longitudinal 7-day chart
                  HealthChart(
                    title: '7-Day HRV Trajectory',
                    data: isDemo && twin != null ? const [54, 52, 51, 49, 47, 50, 48] : const [],
                    labels: const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Today'],
                    unit: 'ms',
                    lineColor: AppColors.brandTealBright,
                    baselineValue: isDemo ? (twin?.personalBaseline.hrvRmssd.toDouble() ?? 0.0) : 0.0,
                  ),
                  const SizedBox(height: AppSpacing.md),

                  const SectionHeader(
                    title: 'Autonomic Indicators',
                    subtitle: 'Comparing autonomic metrics to your personal normal',
                  ),

                  if (isDemo && twin != null) ...[
                    BaselineIndicator(
                      label: 'Parasympathetic Tone (RMSSD)',
                      currentValue: 48,
                      baselineValue: twin.personalBaseline.hrvRmssd,
                      unit: 'ms',
                      minRange: 20,
                      maxRange: 80,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    BaselineIndicator(
                      label: 'Circadian Nocturnal Dip',
                      currentValue: 14,
                      baselineValue: 15,
                      unit: '%',
                      minRange: 5,
                      maxRange: 25,
                    ),
                  ],
                  const SizedBox(height: AppSpacing.md),

                  // Clinical Guidance Card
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
                          'WHAT HRV MEANS FOR YOUR NORMAL',
                          style: AppTypography.monoXs.copyWith(color: AppColors.brandTealBright),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Higher HRV typically correlates with cardiovascular adaptability and vagal modulation. Temporary declines reflect acute physiological load, poor sleep, or training stress. CardioCore uses this to understand recovery rather than diagnosing disease.',
                          style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary, height: 1.3),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                ],
              ),
            ),
    );
  }

  Widget _buildMetricBox(String label, String value) {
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
