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
import '../../../core/state/health_provider.dart';
import '../../../core/state/wearable_provider.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/demo_mode_banner.dart';
import '../../../core/widgets/detail_app_bar.dart';
import '../../../core/widgets/ecg_chart.dart';
import '../../../core/widgets/section_header.dart';

/// Live 250 Hz AD8232 Lead-I ECG Waveform Viewer & Quality Monitor.
class EcgScreen extends ConsumerStatefulWidget {
  const EcgScreen({super.key});

  @override
  ConsumerState<EcgScreen> createState() => _EcgScreenState();
}

class _EcgScreenState extends ConsumerState<EcgScreen> {
  bool _isPaused = false;
  bool _useFilteredTrace = true;
  int _notchHz = 50; // India default 50 Hz mains
  bool _showRPeaks = true;
  List<double> _frozenSamples = const [];
  final List<double> _provisionalRing = [];
  int? _lastAppendedSeq;

  String _sqiLabel(BleSignalQuality sqi) {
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
  Widget build(BuildContext context) {
    final isDemo = ref.watch(appModeProvider).isDemo;
    final wearable = ref.watch(wearableProvider);
    final metrics = ref.watch(healthProvider).metrics;
    final syncState = ref.watch(backendSyncProvider);
    final authEcg = syncState.latestDerivedEcg;
    final liveSamples = ref.watch(liveEcgStreamProvider).valueOrNull ?? const [];
    final latestBatch = ref.watch(liveEcgBatchProvider).valueOrNull;
    final diag = ref.watch(wearableDiagnosticsProvider).valueOrNull ??
        const WearableDiagnostics();

    if (!_isPaused && latestBatch != null && latestBatch.sequenceNumber != _lastAppendedSeq) {
      _lastAppendedSeq = latestBatch.sequenceNumber;
      _provisionalRing.addAll(latestBatch.samples);
      if (_provisionalRing.length > 1250) {
        _provisionalRing.removeRange(0, _provisionalRing.length - 1250);
      }
    }

    if (!_isPaused && liveSamples.isNotEmpty) {
      _frozenSamples = _provisionalRing.length >= liveSamples.length
          ? List<double>.from(_provisionalRing)
          : List<double>.from(liveSamples);
    }
    final analysisInput = _isPaused
        ? _frozenSamples
        : (_provisionalRing.length >= 125 ? _provisionalRing : liveSamples);
    final rawDisplayWindow = analysisInput.length > 500
        ? analysisInput.sublist(analysisInput.length - 500)
        : analysisInput;

    final isAdcCounts = latestBatch?.unit == BleEcgUnit.adcCounts || !isDemo;
    final isLeadOff = latestBatch?.isLeadOff ?? diag.isLeadOff || metrics.isLeadOff;
    final isSaturated =
        latestBatch?.isSaturated ?? diag.isSaturated || metrics.isSaturated;

    final provisional = EcgSignalProcessor.processBuffer(
      analysisInput,
      sampleRateHz: latestBatch?.sampleRate ?? 250,
      notchHz: _notchHz == 0 ? null : _notchHz,
      isLeadOff: isLeadOff,
      isSaturated: isSaturated,
      isAdcCounts: isAdcCounts,
      motionIndex: metrics.motionIndex,
    );

    final filteredDisplayWindow = provisional.filteredSamples.length > 500
        ? provisional.filteredSamples.sublist(provisional.filteredSamples.length - 500)
        : provisional.filteredSamples;
    final windowOffset = provisional.filteredSamples.length - filteredDisplayWindow.length;
    final visiblePeaks = _showRPeaks
        ? provisional.rPeakIndices
            .map((i) => i - windowOffset)
            .where((i) => i >= 0 && i < filteredDisplayWindow.length)
            .toList()
        : const <int>[];

    final displayedSamples = _useFilteredTrace ? filteredDisplayWindow : rawDisplayWindow;
    final sqiText = !isDemo && authEcg != null
        ? authEcg.sqi
        : (provisional.sqi != 'UNKNOWN'
            ? provisional.sqi
            : _sqiLabel(latestBatch?.signalQuality ?? diag.signalQuality));
    final displayedHr = isDemo
        ? metrics.heartRate
        : (authEcg?.heartRateBpm ?? provisional.provisionalHrBpm);

    final statusText = _isPaused
        ? 'PAUSED'
        : (wearable.isReconnecting
            ? 'RECONNECTING'
            : (wearable.isConnected
                ? (diag.ecgPacketsPerSec > 0 ? 'STREAMING' : 'CONNECTED')
                : 'OFFLINE'));

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: DetailAppBar(
        title: 'Live ECG Waveform',
        subtitle: isDemo
            ? 'Demo Mode (Simulated 250 Hz)'
            : 'AD8232 Lead I • Centered ADC Counts',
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
              ] else ...[
                _buildProvenanceStrip(
                  wearable: wearable,
                  isLeadOff: isLeadOff,
                  isSaturated: isSaturated,
                  sqiText: sqiText,
                ),
                const SizedBox(height: AppSpacing.sm),
              ],

              // Lead-Off / Invalid Physiology Warning Banner
              if (isLeadOff || isSaturated)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: (isLeadOff ? AppColors.urgentRed : AppColors.attentionAmber)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                    border: Border.all(
                      color: isLeadOff ? AppColors.urgentRed : AppColors.attentionAmber,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: isLeadOff ? AppColors.urgentRed : AppColors.attentionAmber,
                        size: 20,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          isLeadOff
                              ? 'Lead-Off Detected (LO+/LO- HIGH): Electrodes are disconnected. Incoming samples are preserved for diagnostics and are INVALID for physiological analysis.'
                              : 'ADC Saturation Detected: AD8232 output hit 12-bit rail limits (0 or 4095). Signal quality marked POOR.',
                          style: AppTypography.captionMedium.copyWith(
                            color: AppColors.textPrimary,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

              // Trace Filter Mode Controls (Raw ADC vs Phase E Filtered + R-Peak Overlay)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ChoiceChip(
                    label: const Text('Raw ADC'),
                    selected: !_useFilteredTrace,
                    onSelected: (_) => setState(() => _useFilteredTrace = false),
                  ),
                  ChoiceChip(
                    label: Text(_notchHz == 60 ? 'Filtered (60 Hz)' : 'Filtered (50 Hz)'),
                    selected: _useFilteredTrace,
                    onSelected: (_) => setState(() => _useFilteredTrace = true),
                  ),
                  if (_useFilteredTrace)
                    FilterChip(
                      label: Text(_notchHz == 50 ? 'Notch: 50 Hz IN' : 'Notch: 60 Hz'),
                      selected: true,
                      onSelected: (_) => setState(() => _notchHz = _notchHz == 50 ? 60 : 50),
                    ),
                  FilterChip(
                    label: const Text('R-Peaks'),
                    selected: _showRPeaks,
                    onSelected: (v) => setState(() => _showRPeaks = v),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),

              // Primary ECG Chart Component
              ECGChart(
                samples: displayedSamples,
                sampleRateHz: latestBatch?.sampleRate ?? 250,
                isLive: true,
                isAdcCounts: isAdcCounts,
                isFilteredTrace: _useFilteredTrace,
                traceModeLabel: _useFilteredTrace
                    ? '0.5-40 Hz + ${_notchHz}Hz Notch'
                    : 'Centered ADC (raw - 2048)',
                rPeakIndices: visiblePeaks,
                isLeadOff: isLeadOff,
                isSaturated: isSaturated,
                signalQuality: sqiText,
                heartRate: displayedHr,
                leadLabel: 'Lead I (AD8232)',
                height: 220,
              ),
              const SizedBox(height: AppSpacing.md),

              // Real-Time Stream Diagnostics Row
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _buildTelemetryItem(
                          label: 'RX RATE',
                          value: '${diag.ecgPacketsPerSec} pkt/s',
                          color: AppColors.brandTealBright,
                        ),
                        _dividerV(),
                        _buildTelemetryItem(
                          label: 'SAMPLES/S',
                          value: '${diag.ecgSamplesPerSec} Hz',
                          color: AppColors.dataCyanBright,
                        ),
                        _dividerV(),
                        _buildTelemetryItem(
                          label: 'SEQ / GAPS',
                          value: '${diag.lastEcgSequence ?? "--"} / ${diag.ecgSequenceGaps}',
                          color: diag.ecgSequenceGaps > 0
                              ? AppColors.attentionAmber
                              : AppColors.successGreen,
                        ),
                        _dividerV(),
                        _buildTelemetryItem(
                          label: 'STATUS',
                          value: statusText,
                          color: _isPaused
                              ? AppColors.warningAmber
                              : (wearable.isConnected
                                  ? AppColors.brandTealBright
                                  : AppColors.textMuted),
                        ),
                      ],
                    ),
                    const Divider(color: AppColors.borderSubtle, height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _buildTelemetryItem(
                          label: 'UNIT',
                          value: isAdcCounts ? 'ADC counts' : 'Normalized',
                          color: AppColors.textPrimary,
                        ),
                        _dividerV(),
                        _buildTelemetryItem(
                          label: 'BUFFER',
                          value: '${displayedSamples.length} smp',
                          color: AppColors.textSecondary,
                        ),
                        _dividerV(),
                        _buildTelemetryItem(
                          label: 'RANGE',
                          value: diag.lastEcgMin != null && diag.lastEcgMax != null
                              ? '${diag.lastEcgMin!.round()}..${diag.lastEcgMax!.round()}'
                              : '--',
                          color: AppColors.textSecondary,
                        ),
                        _dividerV(),
                        _buildTelemetryItem(
                          label: authEcg != null ? 'BACKEND HR' : 'LOCAL HR*',
                          value: displayedHr != null
                              ? '$displayedHr bpm'
                              : (provisional.rejectionReason != null ? 'GATED' : '--'),
                          color: displayedHr != null
                              ? AppColors.brandTealBright
                              : AppColors.textMuted,
                        ),
                      ],
                    ),
                    if (!isDemo) ...[
                      const Divider(color: AppColors.borderSubtle, height: 14),
                      Text(
                        authEcg != null
                            ? 'Authoritative Backend (${authEcg.algorithmVersion}): SQI ${authEcg.sqi}'
                                '${authEcg.hrvRmssdMs != null ? " • HRV ${authEcg.hrvRmssdMs!.toStringAsFixed(1)} ms (${authEcg.hrvWindowClass})" : ""}'
                                '${(authEcg.heartRateBpm == null && authEcg.rejectionReason != null) ? " • Gate: ${authEcg.rejectionReason}" : ""}'
                            : 'Provisional Local* (${provisional.rPeakIndices.length} R-peaks): SQI ${provisional.sqi}'
                                '${provisional.snrDb != null ? " • SNR ${provisional.snrDb} dB" : ""}'
                                '${provisional.rejectionReason != null ? " • Gate: ${provisional.rejectionReason}" : ""}',
                        style: AppTypography.monoXs.copyWith(
                          color: AppColors.textSecondary,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),

              // Display Controls
              const SectionHeader(title: 'Waveform Controls & Diagnostics'),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        setState(() {
                          if (!_isPaused) {
                            _frozenSamples = List.from(liveSamples);
                          }
                          _isPaused = !_isPaused;
                        });
                      },
                      icon: Icon(
                        _isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                        size: 18,
                      ),
                      label: Text(_isPaused ? 'Resume Trace' : 'Freeze Trace'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => context.push('/profile/device'),
                      icon: const Icon(Icons.troubleshoot_rounded, size: 18),
                      label: const Text('BLE Diagnostics'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),

              // Honest Hardware & Scope Notice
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
                      'Phase E Signal Processing & Provenance',
                      style: AppTypography.bodySmallBold.copyWith(color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Raw ADC samples are never overwritten. Filtered view applies causal 0.5–40 Hz '
                      'morphology filtering + $_notchHz Hz mains notch. Authoritative HR & HRV (>=60s '
                      'experimental short / >=300s standard 5-min) come strictly from the FastAPI backend. '
                      'USB-powered bench tests must never touch human skin.',
                      style: AppTypography.captionMedium.copyWith(
                        color: AppColors.textSecondary,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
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

  Widget _buildProvenanceStrip({
    required WearableState wearable,
    required bool isLeadOff,
    required bool isSaturated,
    required String sqiText,
  }) {
    final color = isLeadOff
        ? AppColors.urgentRed
        : (isSaturated
            ? AppColors.attentionAmber
            : (wearable.isConnected ? AppColors.brandTealBright : AppColors.textMuted));
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            wearable.isConnected
                ? 'LIVE HARDWARE • ${wearable.deviceName ?? "CardioCore-C3"}'
                : (wearable.isReconnecting ? 'RECONNECTING TO ESP32-C3...' : 'WEARABLE OFFLINE'),
            style: AppTypography.monoXs.copyWith(color: color, fontWeight: FontWeight.bold),
          ),
          Text(
            'SQI: $sqiText',
            style: AppTypography.monoXs.copyWith(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _dividerV() => Container(height: 24, width: 1, color: AppColors.borderSubtle);

  Widget _buildTelemetryItem({
    required String label,
    required String value,
    required Color color,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: AppTypography.monoXs.copyWith(color: AppColors.textMuted)),
        const SizedBox(height: 2),
        Text(
          value,
          style: AppTypography.monoCaption.copyWith(
            color: color,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }
}
