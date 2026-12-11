import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/backend_sync_provider.dart';
import '../../../core/state/digital_twin_provider.dart';
import '../../../core/widgets/health_chart.dart';

class TrendsScreen extends ConsumerStatefulWidget {
  const TrendsScreen({super.key});

  @override
  ConsumerState<TrendsScreen> createState() => _TrendsScreenState();
}

class _TrendsScreenState extends ConsumerState<TrendsScreen> {
  String _selectedRange = '7D';

  List<double> _getTrendData(String metric) {
    switch (metric) {
      case 'hr':
        return [71, 73, 72, 75, 74, 73, 74];
      case 'hrv':
        return [54, 52, 51, 49, 47, 50, 48];
      case 'spo2':
        return [99, 98, 98, 98, 97, 98, 98];
      default:
        return [70, 72, 71, 74, 73, 75, 74];
    }
  }

  final _dayLabels = const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Today'];

  @override
  Widget build(BuildContext context) {
    final isDemo = ref.watch(appModeProvider).isDemo;
    final twin = ref.watch(digitalTwinProvider).twin;
    final sync = ref.watch(backendSyncProvider);

    return ListView(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.screenPadding,
        vertical: AppSpacing.xs,
      ),
      children: [
        // Header
        Text(
          'Physiological Trends',
          style: AppTypography.headingLg.copyWith(color: AppColors.textPrimary),
        ),
        const SizedBox(height: 2),
        Text(
          'Your vital trends compared against your personal normal.',
          style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.sm),

        // Global Range Switcher Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 8),
          decoration: BoxDecoration(
            color: AppColors.surfaceSubtle,
            borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
            border: Border.all(color: AppColors.borderSubtle),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'ACTIVE HORIZON:',
                style: AppTypography.monoXs.copyWith(color: AppColors.textMuted),
              ),
              Row(
                children: ['24H', '7D', '30D', '3M', '1Y'].map((rng) {
                  final isSelected = _selectedRange == rng;
                  return InkWell(
                    onTap: () => setState(() => _selectedRange = rng),
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      margin: const EdgeInsets.only(left: 4),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.brandTeal.withValues(alpha: 0.2)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: isSelected ? AppColors.brandTealBright : Colors.transparent,
                        ),
                      ),
                      child: Text(
                        rng,
                        style: AppTypography.tiny.copyWith(
                          color: isSelected ? AppColors.brandTealBright : AppColors.textMuted,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),

        // Resting Heart Rate Chart (Demo Preview ONLY)
        if (isDemo && twin != null) ...[
          HealthChart(
            title: 'Resting Heart Rate (RHR)',
            data: _getTrendData('hr'),
            labels: _dayLabels,
            unit: 'bpm',
            lineColor: AppColors.brandCrimson,
            baselineValue: twin.personalBaseline.restingHr.toDouble(),
            selectedRange: _selectedRange,
            onRangeChange: (r) => setState(() => _selectedRange = r),
          ),

          // HRV RMSSD Chart
          HealthChart(
            title: 'Heart Rate Variability (HRV RMSSD)',
            data: _getTrendData('hrv'),
            labels: _dayLabels,
            unit: 'ms',
            lineColor: AppColors.brandTealBright,
            baselineValue: twin.personalBaseline.hrvRmssd.toDouble(),
            selectedRange: _selectedRange,
            onRangeChange: (r) => setState(() => _selectedRange = r),
          ),

          // Nocturnal SpO2 Chart (optional when baseline available)
          if (twin.personalBaseline.spo2 != null)
            HealthChart(
              title: 'Blood Oxygen (SpO2)',
              data: _getTrendData('spo2'),
              labels: _dayLabels,
              unit: '%',
              lineColor: AppColors.dataCyanBright,
              baselineValue: twin.personalBaseline.spo2,
              selectedRange: _selectedRange,
              onRangeChange: (r) => setState(() => _selectedRange = r),
              minVal: 94,
              maxVal: 100,
            ),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Text(
              'Wearable physiological HR/HRV/SpO2 trends remain gated until Phase G hardware electrical safety & calibration validation complete. Uploaded batches stored: ${sync.uploadedBatches} (${sync.uploadedSamples} samples).',
              style: AppTypography.bodySmall.copyWith(color: AppColors.textSecondary),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.sm),

        // Summary Card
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
                isDemo ? '14-DAY SUMMARY (DEMO)' : 'LIVE TELEMETRY TREND STATUS',
                style: AppTypography.monoXs.copyWith(color: AppColors.brandTealBright),
              ),
              const SizedBox(height: 4),
              Text(
                isDemo
                    ? 'Simulated demo vitals trajectory preview.'
                    : 'Recent synced batches: ${sync.recentStoredBatches.length} • Pending offline queue: ${sync.pendingCount}.',
                style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
      ],
    );
  }
}
