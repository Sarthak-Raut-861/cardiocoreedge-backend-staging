import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/backend_sync_provider.dart';
import '../../../core/state/health_provider.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/ecg_chart.dart';
import '../../../core/widgets/section_header.dart';

class EcgArchiveView extends ConsumerWidget {
  const EcgArchiveView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDemo = ref.watch(appModeProvider).isDemo;
    final healthState = ref.watch(healthProvider);
    final sync = ref.watch(backendSyncProvider);
    final recordings = isDemo ? healthState.recordings : const [];

    return ListView(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.screenPadding,
        vertical: AppSpacing.xs,
      ),
      children: [
        // Live Monitor Card
        Text(
          'Electrocardiography (ECG)',
          style: AppTypography.headingLg.copyWith(color: AppColors.textPrimary),
        ),
        const SizedBox(height: 2),
        Text(
          'Single-lead wrist-to-chest electrical potential acquisition for rhythm monitoring.',
          style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.sm),

        ECGChart(
          heartRate: healthState.metrics.heartRate,
          isLive: true,
          height: 150,
        ),
        const SizedBox(height: AppSpacing.md),

        // Record CTA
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
              Text(
                'Take 30-Second ECG Recording',
                style: AppTypography.bodySmallBold.copyWith(color: AppColors.textPrimary, fontSize: 14),
              ),
              const SizedBox(height: 2),
              Text(
                'Rest your right index finger on the crown sensor',
                style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary),
              ),
              const SizedBox(height: AppSpacing.md),
              AppButton(
                title: 'Start Recording',
                variant: AppButtonVariant.crimson,
                icon: Icons.fiber_manual_record_rounded,
                onPress: () => context.push('/health/ecg-recording'),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),

        // Previous Recordings
        SectionHeader(
          title: isDemo ? 'Archived ECG Recordings (Demo)' : 'Backend ECG Batches (${sync.recentStoredBatches.length})',
          actionText: isDemo ? '${recordings.length} recorded' : '${sync.uploadedBatches} uploaded',
        ),

        if (!isDemo && sync.recentStoredBatches.isEmpty)
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Text(
              'No stored backend ECG batches fetched yet. Connect CardioCore-C3 or pull down on Digital Twin to sync.',
              style: AppTypography.captionMedium.copyWith(color: AppColors.textMuted),
            ),
          )
        else if (!isDemo)
          ...sync.recentStoredBatches.take(10).map((b) => Container(
                margin: const EdgeInsets.only(bottom: AppSpacing.xs),
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Seq #${b['sequence_number']} • ${b['sample_count']} samples (${b['ecg_unit'] ?? 'adc_counts'})',
                      style: AppTypography.captionMedium.copyWith(color: AppColors.textPrimary),
                    ),
                    Text(
                      b['is_lead_off'] == true ? 'LEAD-OFF' : (b['signal_quality'] ?? 'UNKNOWN').toString(),
                      style: AppTypography.monoXs.copyWith(color: AppColors.brandTealBright),
                    ),
                  ],
                ),
              )),

        ...recordings.map((rec) {
          return Container(
            margin: const EdgeInsets.only(bottom: AppSpacing.xs),
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: AppColors.brandTeal.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                  ),
                  child: const Center(
                    child: Text('📈', style: TextStyle(fontSize: 18)),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            rec.timestamp.length >= 10 ? rec.timestamp.substring(0, 10) : rec.timestamp,
                            style: AppTypography.bodySmallBold.copyWith(color: AppColors.textPrimary),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.brandTeal.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'Signal: ${rec.signalQuality}',
                              style: AppTypography.tiny.copyWith(color: AppColors.brandTealBright),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '⏱ ${rec.durationSeconds}s Duration • ❤️ ${rec.heartRate} bpm • ⚡ ${rec.sampleRateHz} Hz',
                        style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary),
                      ),
                      if (rec.notes != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          rec.notes!,
                          style: AppTypography.tiny.copyWith(color: AppColors.textMuted),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: AppSpacing.md),

        // Clinical Notice
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surfaceSubtle,
            borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
            border: Border.all(color: AppColors.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'CLINICAL INTERPRETATION NOTICE',
                style: AppTypography.monoXs.copyWith(color: AppColors.attentionAmber),
              ),
              const SizedBox(height: 3),
              Text(
                'Single-lead wearable ECG records rhythm morphology and rate. It does NOT detect cardiac ischemia, STEMI, or structural anomalies. Never alter cardiac prescriptions based on wearable ECG waveforms.',
                style: AppTypography.captionMedium.copyWith(color: AppColors.textMuted, height: 1.3),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
      ],
    );
  }
}
