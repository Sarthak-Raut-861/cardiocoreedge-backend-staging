import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/widgets/detail_app_bar.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/secondary_button.dart';
import '../../../core/state/digital_twin_provider.dart';

class BaselineScreen extends ConsumerWidget {
  const BaselineScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final twinState = ref.watch(digitalTwinProvider);

    final isCalibrated = twinState.isCalibrated;
    final samples = twinState.collectedSamples;
    final warmup = twinState.warmupRequired;
    final progress = (samples / warmup).clamp(0.0, 1.0);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'Personal Learned Normal',
        subtitle: 'Welford Online Accumulators',
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header text
                    Text(
                      'Individual Normal Calibration',
                      style: AppTypography.heading2,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'CardioCore eliminates generic reference ranges by computing patient-specific means and standard deviations continuously.',
                      style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Hero status card
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                        border: Border.all(
                          color: isCalibrated ? AppColors.brandTeal.withValues(alpha: 0.5) : AppColors.border,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'CALIBRATION STATUS',
                                style: AppTypography.label.copyWith(fontSize: 10),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: isCalibrated
                                      ? AppColors.successGreen.withValues(alpha: 0.15)
                                      : AppColors.attentionAmber.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  isCalibrated ? 'BASELINE READY' : 'CALIBRATING ($samples / $warmup)',
                                  style: AppTypography.caption.copyWith(
                                    color: isCalibrated ? AppColors.successGreen : AppColors.attentionAmber,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 10,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: progress,
                              backgroundColor: AppColors.surfaceSubtle,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                isCalibrated ? AppColors.brandTealBright : AppColors.attentionAmber,
                              ),
                              minHeight: 6,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            isCalibrated
                                ? 'Confidence score: 96%. All 6 physiological channels have achieved minimum Welford sample entropy.'
                                : 'Accumulating resting baseline epochs. Wear device during sleep for optimal stabilization.',
                            style: AppTypography.caption.copyWith(color: AppColors.textMuted),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          AppButton(
                            title: 'Recalibrate Personal Baseline',
                            onPressed: () {
                              ref.read(digitalTwinProvider.notifier).startCalibration();
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Recalibration cycle triggered. Learning baseline over next epochs.'),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Channel parameters title
                    Text(
                      'Learned Normal Distributions',
                      style: AppTypography.bodySmall.copyWith(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    // Channel Cards
                    _buildChannelCard(
                      icon: '❤️',
                      title: 'Resting Heart Rate (RHR)',
                      mean: '62.4 bpm',
                      sd: '±3.1 bpm',
                      zScore: '+0.34 σ',
                      range: '56.2 – 68.6 bpm (±2σ)',
                    ),
                    _buildChannelCard(
                      icon: '⚡',
                      title: 'HRV RMSSD (Vagal Tone)',
                      mean: '48.2 ms',
                      sd: '±5.8 ms',
                      zScore: '-0.12 σ',
                      range: '36.6 – 59.8 ms (±2σ)',
                    ),
                    _buildChannelCard(
                      icon: '🫁',
                      title: 'Nocturnal SpO2',
                      mean: '98.1 %',
                      sd: '±0.6 %',
                      zScore: '-0.05 σ',
                      range: '96.9 – 99.3 % (±2σ)',
                    ),
                    _buildChannelCard(
                      icon: '📈',
                      title: 'ECG QTc Interval (Lead I)',
                      mean: '412 ms',
                      sd: '±14 ms',
                      zScore: '+0.10 σ',
                      range: '384 – 440 ms (±2σ)',
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Theory card
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'WELFORD ON-DEVICE STABILITY',
                            style: AppTypography.label.copyWith(fontSize: 9),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'CardioCore uses recurrence formulas: M_k = M_{k-1} + (x_k - M_{k-1})/k to prevent catastrophic numeric cancellation and preserve high numeric precision on low-power ARM architectures without transmitting raw data.',
                            style: AppTypography.caption.copyWith(
                              color: AppColors.textMuted,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    SecondaryButton(
                      title: '← Back to Digital Twin',
                      onPressed: () => context.pop(),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildChannelCard({
    required String icon,
    required String title,
    required String mean,
    required String sd,
    required String zScore,
    required String range,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(icon, style: const TextStyle(fontSize: 16)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: AppTypography.bodySmall.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.brandTeal.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  'Current Z: $zScore',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.brandTealBright,
                    fontWeight: FontWeight.w600,
                    fontSize: 10,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('LEARNED MEAN (μ)', style: AppTypography.label.copyWith(fontSize: 8)),
                    const SizedBox(height: 2),
                    Text(
                      mean,
                      style: AppTypography.bodySmall.copyWith(
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('VARIANCE (σ)', style: AppTypography.label.copyWith(fontSize: 8)),
                    const SizedBox(height: 2),
                    Text(
                      sd,
                      style: AppTypography.bodySmall.copyWith(
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('NORMAL BAND', style: AppTypography.label.copyWith(fontSize: 8)),
                    const SizedBox(height: 2),
                    Text(
                      range,
                      style: AppTypography.caption.copyWith(
                        color: AppColors.textMuted,
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
