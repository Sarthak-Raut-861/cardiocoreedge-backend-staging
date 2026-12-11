import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/models/health_models.dart';
import '../../../core/widgets/cardio_header.dart';
import '../../../core/widgets/ecg_chart.dart';
import '../../../core/widgets/metric_card.dart';
import '../../../core/widgets/section_header.dart';

/// Health Telemetry Tab Screen
class HealthPlaceholderScreen extends StatelessWidget {
  const HealthPlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final metrics = MockHealthData.currentMetrics;
    final baseline = MockHealthData.baseline;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            const CardioHeader(
              title: 'Health Telemetry',
              subtitle: 'Continuous Biomarker Surveillance',
              wearableConnected: true,
              batteryLevel: 78,
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.screenPadding,
                  vertical: AppSpacing.xs,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ECG Telemetry Section
                    SectionHeader(
                      title: 'Live Lead I ECG',
                      actionText: 'Full Waveform →',
                      onAction: () => context.push('/ecg'),
                    ),
                    InkWell(
                      onTap: () => context.push('/ecg'),
                      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                      child: const ECGChart(
                        samples: [
                          0.0, 0.03, 0.05, 0.0, -0.05, 0.5, 0.95, -0.2, 0.0, 0.05, 0.15, 0.08, 0.0,
                          0.0, 0.02, 0.04, 0.0, -0.04, 0.48, 0.98, -0.22, 0.0, 0.06, 0.16, 0.07, 0.0,
                        ],
                        height: 150,
                        isLive: true,
                        heartRate: 72,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Continuous Vitals
                    const SectionHeader(title: 'Real-time Biomarkers'),
                    Row(
                      children: [
                        Expanded(
                          child: MetricCard(
                            title: 'Heart Rate',
                            value: metrics.heartRate,
                            unit: 'bpm',
                            baselineValue: baseline.restingHr,
                            statusColor: AppColors.dataCyanBright,
                            trendText: 'Normal Rhythm',
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: MetricCard(
                            title: 'HRV Tone',
                            value: metrics.hrv,
                            unit: 'ms',
                            baselineValue: baseline.hrvRmssd,
                            statusColor: AppColors.brandTealBright,
                            trendText: 'Optimal +6%',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: MetricCard(
                            title: 'Blood Oxygen',
                            value: metrics.spo2 != null ? '${metrics.spo2}%' : '--',
                            unit: 'SpO2',
                            baselineValue: baseline.spo2,
                            statusColor: metrics.spo2 != null
                                ? AppColors.successGreen
                                : AppColors.textMuted,
                            trendText: metrics.spo2 != null ? 'Normoxic' : 'Disabled',
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: MetricCard(
                            title: 'Motion (IMU)',
                            value: metrics.activityLevel ?? '--',
                            unit: 'MPU6050',
                            statusColor: AppColors.dataCyanBright,
                            trendText: '6-Axis Activity',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Historical Trends Placeholder
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.query_stats_rounded,
                            color: AppColors.brandTealBright,
                            size: 28,
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Longitudinal Trends',
                                  style: AppTypography.titleSmall.copyWith(
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '7-day and 30-day spectral analysis will be ported in Phase 2.',
                                  style: AppTypography.captionMedium.copyWith(
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
