import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/ble/ble_models.dart';
import '../../../core/ble/ecg_signal_processor.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/backend_sync_provider.dart';
import '../../../core/state/ble_provider.dart';
import '../../../core/state/digital_twin_provider.dart';
import '../../../core/state/health_provider.dart';
import '../../../core/state/wearable_provider.dart';
import '../../../core/widgets/baseline_indicator.dart';
import '../../../core/widgets/demo_mode_banner.dart';
import '../../../core/widgets/ecg_chart.dart';
import '../../../core/widgets/metric_card.dart';
import '../../../core/widgets/section_header.dart';

class LiveHealthView extends ConsumerWidget {
  const LiveHealthView({super.key});

  String _sqiText(BleSignalQuality sqi) {
    switch (sqi) {
      case BleSignalQuality.good:
        return 'GOOD';
      case BleSignalQuality.fair:
        return 'FAIR';
      case BleSignalQuality.poor:
        return 'POOR';
      case BleSignalQuality.unknown:
        return 'UNKNOWN';
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final healthState = ref.watch(healthProvider);
    final metrics = healthState.metrics;
    final wearable = ref.watch(wearableProvider);
    final twin = ref.watch(digitalTwinProvider).twin;
    final ecgSamples = ref.watch(liveEcgStreamProvider).valueOrNull ?? const [];
    final ecgBatch = ref.watch(liveEcgBatchProvider).valueOrNull;
    final diag = ref.watch(wearableDiagnosticsProvider).valueOrNull ??
        const WearableDiagnostics();
    final isDemo = ref.watch(appModeProvider).isDemo;
    final authEcg = ref.watch(backendSyncProvider).latestDerivedEcg;

    final isAdcCounts = ecgBatch?.unit == BleEcgUnit.adcCounts || !isDemo;
    final provisional = (!isDemo && ecgSamples.isNotEmpty)
        ? EcgSignalProcessor.processBuffer(
            ecgSamples,
            sampleRateHz: ecgBatch?.sampleRate ?? 250,
            isLeadOff: ecgBatch?.isLeadOff ?? diag.isLeadOff || metrics.isLeadOff,
            isSaturated: ecgBatch?.isSaturated ?? diag.isSaturated || metrics.isSaturated,
            isAdcCounts: isAdcCounts,
            motionIndex: metrics.motionIndex,
          )
        : null;

    final effectiveHr = isDemo
        ? metrics.heartRate
        : (authEcg?.heartRateBpm ?? provisional?.provisionalHrBpm);
    final effectiveHrv = isDemo
        ? metrics.hrv
        : authEcg?.hrvRmssdMs?.round();
    final hrDisplay = effectiveHr?.toString() ?? '--';
    final hrvDisplay = effectiveHrv?.toString() ?? '--';
    final spo2Display = metrics.spo2 != null ? '${metrics.spo2}%' : '--';
    final motionDisplay = metrics.activityLevel ?? (diag.hasMotion ? 'Rest' : '--');
    final sqiLabel = !isDemo && authEcg != null
        ? authEcg.sqi
        : (provisional != null && provisional.sqi != 'UNKNOWN'
            ? provisional.sqi
            : _sqiText(ecgBatch?.signalQuality ?? diag.signalQuality));

    return RefreshIndicator(
      color: AppColors.brandTealBright,
      backgroundColor: AppColors.surface,
      onRefresh: () => ref.read(healthProvider.notifier).fetchMetrics(),
      child: ListView(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.screenPadding,
          vertical: AppSpacing.xs,
        ),
        children: [
          isDemo
              ? const DemoModeBanner()
              : InkWell(
                  onTap: () => context.push('/profile/device'),
                  borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceSubtle,
                      borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                      border: Border.all(
                        color: metrics.isLeadOff
                            ? AppColors.urgentRed
                            : (wearable.isConnected
                                ? AppColors.brandTeal.withValues(alpha: 0.45)
                                : AppColors.borderSubtle),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: metrics.isLeadOff
                                      ? AppColors.urgentRed
                                      : (wearable.isConnected
                                          ? AppColors.brandTealBright
                                          : AppColors.textMuted),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Flexible(
                                child: Text(
                                  metrics.isLeadOff
                                      ? 'LEAD-OFF (ELECTRODES DISCONNECTED)'
                                      : (wearable.isConnected
                                          ? 'LIVE BLE • ${diag.ecgPacketsPerSec} ECG pkt/s • MTU ${wearable.negotiatedMtu ?? diag.negotiatedMtu ?? "--"}'
                                          : 'ESP32-C3 OFFLINE (Tap for Diagnostics)'),
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.monoXs.copyWith(
                                    color: metrics.isLeadOff
                                        ? AppColors.urgentRed
                                        : (wearable.isConnected
                                            ? AppColors.brandTealBright
                                            : AppColors.textMuted),
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'SQI: $sqiLabel',
                          style: AppTypography.monoXs.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
          const SizedBox(height: AppSpacing.sm),

          // Primary Vitals 2x2 Grid with clear Provenance Subtitles
          Row(
            children: [
              Expanded(
                child: MetricCard(
                  title: 'Heart Rate',
                  value: hrDisplay,
                  unit: effectiveHr != null ? 'bpm' : 'Gated / N/A',
                  baselineValue: isDemo && twin != null ? twin.personalBaseline.restingHr : null,
                  statusColor: effectiveHr != null
                      ? AppColors.dataCyanBright
                      : AppColors.textMuted,
                  trendText: isDemo
                      ? 'Demo Data'
                      : (authEcg?.heartRateBpm != null
                          ? 'Backend Phase E'
                          : (provisional?.provisionalHrBpm != null
                              ? 'Provisional Local'
                              : (authEcg?.rejectionReason ?? provisional?.rejectionReason ?? 'Awaiting SQI'))),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: InkWell(
                  onTap: () => context.push('/health/hrv-detail'),
                  child: MetricCard(
                    title: 'HRV (RMSSD)',
                    value: hrvDisplay,
                    unit: effectiveHrv != null ? 'ms' : 'Requires >=60s',
                    baselineValue: isDemo && twin != null ? twin.personalBaseline.hrvRmssd : null,
                    statusColor: effectiveHrv != null
                        ? AppColors.brandTealBright
                        : AppColors.textMuted,
                    trendText: isDemo
                        ? 'Demo Data'
                        : (authEcg?.hrvRmssdMs != null
                            ? (authEcg?.hrvWindowClass == 'hrv_standard_300s' ? '5-Min Standard' : '60s Short Exp.')
                            : (authEcg?.hrvRejectionReason ?? '5s Batch Gated')),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () => context.push('/ppg'),
                  child: MetricCard(
                    title: 'Blood Oxygen',
                    value: spo2Display,
                    unit: metrics.spo2 != null ? 'SpO₂' : 'PPG / Uncal.',
                    baselineValue: isDemo && twin != null ? twin.personalBaseline.spo2 : null,
                    statusColor: metrics.spo2 != null
                        ? AppColors.successGreen
                        : AppColors.textMuted,
                    trendText: metrics.spo2 != null
                        ? (isDemo ? 'Demo Data' : 'Optical')
                        : 'Open PPG →',
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: InkWell(
                  onTap: () => context.push('/health/activity'),
                  child: MetricCard(
                    title: 'Motion (MPU6050)',
                    value: motionDisplay,
                    unit: diag.accelMagnitudeMg != null
                        ? '${diag.accelMagnitudeMg} mg'
                        : (metrics.motionIndex != null
                            ? '${metrics.motionIndex!.toStringAsFixed(2)} g'
                            : 'No IMU'),
                    statusColor: diag.hasMotion || isDemo
                        ? AppColors.dataCyanBright
                        : AppColors.textMuted,
                    trendText: isDemo ? 'Demo Data' : 'Exp. Threshold',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),

          // Real-time ECG rhythm snapshot
          SectionHeader(
            title: isAdcCounts
                ? 'Live Lead I (Centered ADC Counts)'
                : 'Live Single-Lead I Rhythm',
            actionText: 'Full Waveform →',
            onAction: () => context.push('/ecg'),
          ),
          InkWell(
            onTap: () => context.push('/ecg'),
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
            child: ECGChart(
              samples: ecgSamples,
              heartRate: effectiveHr,
              signalQuality: sqiLabel,
              isLive: true,
              isAdcCounts: isAdcCounts,
              isLeadOff: metrics.isLeadOff,
              isSaturated: metrics.isSaturated,
              height: 150,
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          // Diagnostics Shortcut
          if (!isDemo) ...[
            OutlinedButton.icon(
              onPressed: () => context.push('/profile/device'),
              icon: const Icon(Icons.troubleshoot_rounded, size: 18),
              label: const Text('Open Wearable & BLE Diagnostics'),
            ),
            const SizedBox(height: AppSpacing.md),
          ],

          // Baseline comparisons (shown only in Demo or when real metrics exist)
          const SectionHeader(
            title: 'Live Baseline Concordance',
            actionText: 'Details',
          ),
          if (metrics.heartRate != null && twin != null) ...[
            BaselineIndicator(
              label: 'Heart Rate Concordance',
              currentValue: metrics.heartRate!,
              baselineValue: twin.personalBaseline.restingHr,
              unit: 'bpm',
              minRange: 50,
              maxRange: 100,
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          if (metrics.hrv != null && twin != null) ...[
            BaselineIndicator(
              label: 'HRV Autonomic Tone',
              currentValue: metrics.hrv!,
              baselineValue: twin.personalBaseline.hrvRmssd,
              unit: 'ms',
              minRange: 20,
              maxRange: 80,
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          if (metrics.spo2 != null && twin?.personalBaseline.spo2 != null)
            BaselineIndicator(
              label: 'Oxygen Saturation',
              currentValue: metrics.spo2!,
              baselineValue: twin!.personalBaseline.spo2!,
              unit: '%',
              minRange: 90,
              maxRange: 100,
            ),
          if (effectiveHr == null && effectiveHrv == null && metrics.spo2 == null)
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: Text(
                'No eligible ECG HR/HRV window accepted (${authEcg?.rejectionReason ?? provisional?.rejectionReason ?? "awaiting valid Lead-I telemetry"}). '
                'Physiological Digital Twin baselines remain gated until hardware electrical safety is validated; '
                'SpO₂ is disabled (MAX30100 off) and skin temperature is permanently removed.',
                style: AppTypography.captionMedium.copyWith(color: AppColors.textMuted),
              ),
            ),
          const SizedBox(height: AppSpacing.xl),
        ],
      ),
    );
  }
}
