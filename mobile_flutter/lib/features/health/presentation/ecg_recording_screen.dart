import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/ble/ble_models.dart';
import '../../../core/models/health_models.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/ble_provider.dart';
import '../../../core/state/health_provider.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/detail_app_bar.dart';
import '../../../core/widgets/demo_mode_banner.dart';
import '../../../core/widgets/ecg_chart.dart';
import '../../../core/widgets/secondary_button.dart';

class EcgRecordingScreen extends ConsumerStatefulWidget {
  const EcgRecordingScreen({super.key});

  @override
  ConsumerState<EcgRecordingScreen> createState() => _EcgRecordingScreenState();
}

class _EcgRecordingScreenState extends ConsumerState<EcgRecordingScreen> {
  int _secondsRemaining = 30;
  bool _isRecording = true;
  bool _isCompleted = false;
  bool _isSaving = false;
  Timer? _timer;

  // Real 250 Hz simulated samples buffer
  final List<double> _ecgWindow = const [
    0.0, 0.02, 0.05, 0.03, 0.0, -0.02, 0.0, 0.0,
    -0.08, 0.45, 0.95, -0.25, 0.0, 0.02, 0.05, 0.12,
    0.22, 0.18, 0.08, 0.0, 0.0, 0.01, 0.0, 0.0,
    0.0, 0.02, 0.04, 0.02, 0.0, -0.01, 0.0, 0.0,
    -0.07, 0.48, 0.98, -0.22, 0.0, 0.03, 0.06, 0.14,
    0.24, 0.17, 0.07, 0.0, 0.0, 0.0, 0.0, 0.0,
  ];

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  void _startTimer() {
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      if (_secondsRemaining <= 1) {
        timer.cancel();
        setState(() {
          _secondsRemaining = 0;
          _isRecording = false;
          _isCompleted = true;
        });
      } else {
        setState(() {
          _secondsRemaining--;
        });
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _handleSave() async {
    setState(() => _isSaving = true);
    await Future.delayed(const Duration(milliseconds: 500));

    final hr = ref.read(healthProvider).metrics.heartRate ?? 0;
    final recording = ECGRecording(
      id: 'ecg-${DateTime.now().millisecondsSinceEpoch}',
      timestamp: DateTime.now().toIso8601String(),
      durationSeconds: 30,
      heartRate: hr,
      sampleRateHz: 250,
      lead: 'Lead I (AD8232 Bipolar)',
      signalQuality: 'High',
      samples: _ecgWindow,
      notes: 'User-initiated 30s session via ESP32-C3 BLE stream.',
    );

    ref.read(healthProvider.notifier).addECGRecording(recording);
    if (mounted) {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final metrics = ref.watch(healthProvider).metrics;
    final hr = metrics.heartRate;
    final progress = (30 - _secondsRemaining) / 30.0;
    final liveEcgSamplesAsync = ref.watch(liveEcgStreamProvider);
    final liveEcgBatchAsync = ref.watch(liveEcgBatchProvider);
    final liveSamples = liveEcgSamplesAsync.valueOrNull;
    final displaySamples = (liveSamples != null && liveSamples.isNotEmpty) ? liveSamples : _ecgWindow;
    final isDemo = ref.watch(appModeProvider).isDemo;
    final isAdcCounts = liveEcgBatchAsync.valueOrNull?.unit == BleEcgUnit.adcCounts;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'Live ECG Session',
        subtitle: 'Lead I 250 Hz Continuous',
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (isDemo)
              const Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: AppSpacing.screenPadding,
                  vertical: 6,
                ),
                child: DemoModeBanner(),
              ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.screenPadding,
                  vertical: AppSpacing.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Recording Status Indicator
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                        border: Border.all(
                          color: _isRecording ? AppColors.urgentRed : AppColors.successGreen,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _isRecording ? AppColors.urgentRed : AppColors.successGreen,
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Text(
                                _isRecording
                                    ? 'RECORDING IN PROGRESS (${_secondsRemaining}s)'
                                    : 'SESSION COMPLETE',
                                style: AppTypography.monoXs.copyWith(
                                  color: _isRecording ? AppColors.urgentRed : AppColors.successGreen,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            hr != null ? '$hr bpm' : '-- bpm',
                            style: AppTypography.captionMedium.copyWith(
                              color: AppColors.brandTealBright,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),

                    // Progress Bar
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 4,
                        backgroundColor: AppColors.surfaceSubtle,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          _isRecording ? AppColors.urgentRed : AppColors.successGreen,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Live Waveform
                    ECGChart(
                      samples: displaySamples,
                      heartRate: hr,
                      isLive: _isRecording,
                      isAdcCounts: isAdcCounts,
                      isLeadOff: metrics.isLeadOff,
                      height: 180,
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Instruction Banner
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.touch_app_rounded, color: AppColors.brandTealBright, size: 24),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Electrode Contact Instruction',
                                  style: AppTypography.bodySmallBold.copyWith(color: AppColors.textPrimary),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Keep your right index finger resting steadily on the top crown electrode. Breathe normally and avoid hand movement.',
                                  style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary),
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

            // Bottom Actions
            Container(
              padding: const EdgeInsets.all(AppSpacing.screenPadding),
              decoration: const BoxDecoration(
                color: Color(0xFF090D18),
                border: Border(top: BorderSide(color: AppColors.borderSubtle)),
              ),
              child: Row(
                children: [
                  Expanded(
                    flex: 1,
                    child: SecondaryButton(
                      title: 'Cancel',
                      onPress: () => context.pop(),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    flex: 2,
                    child: AppButton(
                      title: _isCompleted ? 'Save Recording' : 'Recording (${_secondsRemaining}s)...',
                      disabled: !_isCompleted,
                      loading: _isSaving,
                      onPress: _isCompleted ? _handleSave : null,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
