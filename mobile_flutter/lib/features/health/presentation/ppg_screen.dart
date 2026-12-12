import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/ble/ppg_signal_processor.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/backend_sync_provider.dart';
import '../../../core/state/ble_provider.dart';
import '../../../core/state/health_provider.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/demo_mode_banner.dart';
import '../../../core/widgets/detail_app_bar.dart';
import '../../../core/widgets/metric_card.dart';
import '../../../core/widgets/ppg_chart.dart';
import '../../../core/widgets/section_header.dart';

/// Phase F Optical PPG, Pulse Rate & Experimental SpO2 Screen.
/// Keeps sensor disconnected / calibration gates completely honest until physical verification.
class PpgScreen extends ConsumerStatefulWidget {
  const PpgScreen({super.key});

  @override
  ConsumerState<PpgScreen> createState() => _PpgScreenState();
}

class _PpgScreenState extends ConsumerState<PpgScreen> {
  String _channelMode = 'dual'; // 'dual' | 'red' | 'ir'

  @override
  Widget build(BuildContext context) {
    final isDemo = ref.watch(appModeProvider).isDemo;
    final healthMetrics = ref.watch(healthProvider).metrics;
    final latestPpg = ref.watch(livePpgBatchProvider).valueOrNull;
    final liveRed = ref.watch(livePpgRedStreamProvider).valueOrNull ?? const <double>[];
    final liveIr = ref.watch(livePpgIrStreamProvider).valueOrNull ?? const <double>[];
    final syncState = ref.watch(backendSyncProvider);
    final backendPpg = syncState.latestDerivedPpg;
    final backendEcg = syncState.latestDerivedEcg;

    final liveConnected = latestPpg?.sensorConnected ?? false;
    final provisional = (liveConnected && liveIr.isNotEmpty)
        ? PpgSignalProcessor.processBuffer(
            liveRed,
            liveIr,
            sampleRateHz: latestPpg?.sampleRateHz ?? 50,
            sensorConnected: liveConnected,
            fingerPresentFlag: latestPpg?.fingerPresent,
            isSaturated: latestPpg?.isSaturated ?? false,
            fifoOverflow: latestPpg?.fifoOverflow ?? false,
            motionIndex: healthMetrics.motionIndex,
          )
        : null;

    final effectiveSensorConnected = isDemo || liveConnected || (backendPpg?.fingerDetected ?? false);
    final effectivePr = isDemo
        ? (provisional?.provisionalPulseRateBpm ?? healthMetrics.heartRate ?? 74)
        : (provisional?.provisionalPulseRateBpm ?? backendPpg?.pulseRateBpm);
    final calibratedSpo2 = isDemo
        ? (healthMetrics.spo2 ?? provisional?.experimentalSpo2Pct?.round() ?? 98)
        : backendPpg?.calibratedSpo2Pct?.round();
    final expSpo2 = provisional?.experimentalSpo2Pct ?? (isDemo ? 98.2 : backendPpg?.experimentalSpo2Pct);
    final ratioR = provisional?.ratioOfRatiosR ?? (isDemo ? 0.51 : backendPpg?.ratioOfRatiosR);
    final piPct = provisional?.perfusionIndexPct ?? (isDemo ? 2.84 : backendPpg?.perfusionIndexPct);
    final fingerPresent = isDemo || (provisional?.fingerDetected ?? backendPpg?.fingerDetected ?? false);
    final sqiLabel = isDemo ? (provisional?.sqi ?? 'DEMO') : (provisional?.sqi ?? backendPpg?.sqi ?? 'UNKNOWN');
    final rejReason = isDemo ? null : (provisional?.rejectionReason ?? backendPpg?.rejectionReason);
    final ecgHr = isDemo ? (healthMetrics.heartRate ?? 74) : backendEcg?.heartRateBpm;
    final hrPrDelta = (ecgHr != null && effectivePr != null) ? (ecgHr - effectivePr).abs() : null;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: DetailAppBar(
        title: 'Optical PPG & SpO₂',
        subtitle: isDemo
            ? 'Demo Mode (Simulated Optical)'
            : (liveConnected ? 'Dual-Wavelength Red + IR (Uncalibrated)' : 'MAX30100 Off · Awaiting MAX30102'),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.screenPadding,
            vertical: AppSpacing.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isDemo) ...[
                const DemoModeBanner(),
                const SizedBox(height: AppSpacing.sm),
              ] else if (!liveConnected) ...[
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: AppColors.attentionAmber.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                    border: Border.all(color: AppColors.attentionAmber.withValues(alpha: 0.45)),
                  ),
                  child: Text(
                    'PPG Hardware Disabled by Default: Faulty MAX30100 remains physically '
                    'disconnected (power fault protection). Firmware MAX30102 acquisition stays '
                    'disabled until verified 3.3V module installation.',
                    style: AppTypography.captionMedium.copyWith(color: AppColors.textPrimary, height: 1.35),
                  ),
                ),
              ],

              // Channel View Selector (Dual / Red 660 nm / IR 880 nm)
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Dual Red+IR'),
                    selected: _channelMode == 'dual',
                    onSelected: (_) => setState(() => _channelMode = 'dual'),
                  ),
                  ChoiceChip(
                    label: const Text('Red (660 nm)'),
                    selected: _channelMode == 'red',
                    onSelected: (_) => setState(() => _channelMode = 'red'),
                  ),
                  ChoiceChip(
                    label: const Text('IR (880 nm)'),
                    selected: _channelMode == 'ir',
                    onSelected: (_) => setState(() => _channelMode = 'ir'),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),

              PpgChart(
                redSamples: provisional?.redAc ?? const [],
                irSamples: provisional?.irAc ?? const [],
                channelMode: _channelMode,
                peakIndices: provisional?.peakIndices ?? const [],
                sensorConnected: isDemo || liveConnected,
                fingerDetected: fingerPresent,
                isSaturated: latestPpg?.isSaturated ?? false,
                signalQuality: sqiLabel,
                sampleRateHz: latestPpg?.sampleRateHz ?? 50,
              ),
              const SizedBox(height: AppSpacing.md),

              // Primary Cards Row 1: Calibrated SpO2 vs Experimental R-ratio + Pulse Rate
              Row(
                children: [
                  Expanded(
                    child: MetricCard(
                      title: 'SpO₂ (Calibrated)',
                      value: calibratedSpo2 != null ? '$calibratedSpo2%' : '--',
                      unit: calibratedSpo2 != null ? '%' : 'Uncalibrated',
                      statusColor: calibratedSpo2 != null ? AppColors.successGreen : AppColors.textMuted,
                      trendText: expSpo2 != null
                          ? 'Exp R-est: ${expSpo2.toStringAsFixed(1)}%'
                          : (liveConnected ? 'Calib Gated' : 'Sensor Off'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: MetricCard(
                      title: 'PPG Pulse Rate',
                      value: effectivePr?.toString() ?? '--',
                      unit: effectivePr != null ? 'bpm' : 'Gated / Off',
                      statusColor: effectivePr != null ? AppColors.brandTealBright : AppColors.textMuted,
                      trendText: fingerPresent ? 'SQI: $sqiLabel' : 'No Finger / Off',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),

              // Secondary Cards Row 2: Perfusion Index + Ratio-of-Ratios R + ECG Parity
              Row(
                children: [
                  Expanded(
                    child: MetricCard(
                      title: 'Perfusion / R',
                      value: piPct != null ? '${piPct.toStringAsFixed(2)}%' : '--',
                      unit: ratioR != null ? 'R=${ratioR.toStringAsFixed(2)}' : 'PI%',
                      statusColor: AppColors.dataCyanBright,
                      trendText: fingerPresent ? 'Finger Detected' : 'No Finger',
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: MetricCard(
                      title: 'ECG vs PPG',
                      value: hrPrDelta != null ? 'Δ$hrPrDelta' : '--',
                      unit: hrPrDelta != null ? 'bpm diff' : 'Requires Both',
                      statusColor: (hrPrDelta != null && hrPrDelta <= 5)
                          ? AppColors.successGreen
                          : AppColors.textMuted,
                      trendText: hrPrDelta != null ? 'No BP / PAT' : 'Awaiting Overlap',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),

              const SectionHeader(title: 'Safety & Provenance Gate'),
              Container(
                width: double.infinity,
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
                      'Sensor Status: ${effectiveSensorConnected ? "Connected (${isDemo ? "Demo" : "Optical"})" : "Disconnected"}\n'
                      'Calibration: ${backendPpg?.calibrationStatus ?? "UNCALIBRATED_EXPERIMENTAL"}\n'
                      'Rejection / Gate: ${rejReason ?? "NONE"}\n'
                      'Digital Twin SpO₂ Factors (F26-F29, F45): Gated until calibrated MAX30102 + USB safety verification.',
                      style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary, height: 1.4),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              AppButton(
                text: 'Return',
                variant: AppButtonVariant.outline,
                icon: Icons.arrow_back_rounded,
                onPressed: () => context.pop(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
