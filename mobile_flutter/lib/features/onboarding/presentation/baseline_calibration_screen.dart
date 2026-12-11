import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/state/digital_twin_provider.dart';
import '../../../core/state/patient_provider.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/secondary_button.dart';

class BaselineCalibrationScreen extends ConsumerStatefulWidget {
  const BaselineCalibrationScreen({super.key});

  @override
  ConsumerState<BaselineCalibrationScreen> createState() => _BaselineCalibrationScreenState();
}

class _BaselineCalibrationScreenState extends ConsumerState<BaselineCalibrationScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final Animation<double> _scaleAnimation;
  bool _calibrated = false;
  String? _syncStatus;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);

    _scaleAnimation = Tween<double>(begin: 1.0, end: 1.08).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _handleStartCalibration() async {
    setState(() => _syncStatus = 'Connecting to CardioCore Engine...');
    await Future.delayed(const Duration(milliseconds: 600));

    if (!mounted) return;
    setState(() => _syncStatus = 'Calibrating with on-device biophysical model...');

    await ref.read(digitalTwinProvider.notifier).startCalibration();

    if (mounted) {
      setState(() {
        _calibrated = true;
        _syncStatus = null;
      });
    }
  }

  void _handleFinish() {
    ref.read(patientProvider.notifier).completeOnboarding();
    context.go('/home');
  }

  @override
  Widget build(BuildContext context) {
    final twinState = ref.watch(digitalTwinProvider);
    final twin = twinState.twin;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.screenPadding,
                  vertical: AppSpacing.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Step Badge
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.brandTeal.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
                      ),
                      child: Text(
                        'Step 8 of 8',
                        style: AppTypography.monoXs.copyWith(
                          color: AppColors.brandTealBright,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    Text(
                      'Personal Baseline',
                      style: AppTypography.headingXxl.copyWith(
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'CardioCore learns your normal rhythm so alerts only trigger on genuine physiological deviations.',
                      style: AppTypography.captionMedium.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Calibration Card
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.xl),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Column(
                        children: [
                          ScaleTransition(
                            scale: _scaleAnimation,
                            child: Container(
                              width: 100,
                              height: 100,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppColors.surfaceElevated,
                                border: Border.all(
                                  color: AppColors.brandTealBright.withValues(alpha: 0.4),
                                  width: 2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: AppColors.brandTeal.withValues(alpha: 0.2),
                                    blurRadius: 24,
                                  ),
                                ],
                              ),
                              child: Center(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Text('🧬', style: TextStyle(fontSize: 28)),
                                    const SizedBox(height: 2),
                                    Text(
                                      _calibrated ? '100%' : '${twinState.calibrationProgress}%',
                                      style: AppTypography.monoXs.copyWith(
                                        color: AppColors.brandTealBright,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),

                          Text(
                            _calibrated
                                ? 'Personal Normal Calibrated'
                                : (twinState.isCalibrating ? 'Calibrating Normal...' : 'Ready to Calibrate'),
                            style: AppTypography.headingMd.copyWith(color: AppColors.textPrimary),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _calibrated
                                ? 'Your baseline anchors are active. Your digital twin adapts to your daily routine.'
                                : 'Combines your profile and sensor vitals to establish your personal normal.',
                            textAlign: TextAlign.center,
                            style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary),
                          ),

                          if (_syncStatus != null) ...[
                            const SizedBox(height: AppSpacing.md),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: AppColors.brandTeal.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '⚡ $_syncStatus',
                                style: AppTypography.monoXs.copyWith(color: AppColors.brandTealBright),
                              ),
                            ),
                          ],

                          if (_calibrated) ...[
                            const SizedBox(height: AppSpacing.md),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: AppColors.successGreen.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '✓ Initialized with On-Device Biophysical Model',
                                style: AppTypography.monoXs.copyWith(
                                  color: AppColors.successGreen,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: AppSpacing.lg),

                          // Calibrated Vitals Grid
                          Row(
                            children: [
                              Expanded(
                                child: _buildBaselineBox(
                                  label: 'RESTING HR',
                                  value: twin != null ? '${twin.personalBaseline.restingHr} bpm' : '--',
                                  status: twin != null ? 'Normal' : 'Pending',
                                ),
                              ),
                              const SizedBox(width: AppSpacing.xs),
                              Expanded(
                                child: _buildBaselineBox(
                                  label: 'HRV TONE',
                                  value: twin != null ? '${twin.personalBaseline.hrvRmssd} ms' : '--',
                                  status: twin != null ? 'Balanced' : 'Pending',
                                ),
                              ),
                              const SizedBox(width: AppSpacing.xs),
                              Expanded(
                                child: _buildBaselineBox(
                                  label: 'OXYGEN',
                                  value: twin?.personalBaseline.spo2 != null
                                      ? '${twin!.personalBaseline.spo2}%'
                                      : '--',
                                  status: twin?.personalBaseline.spo2 != null
                                      ? 'Optimal'
                                      : 'Disabled',
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                  ],
                ),
              ),
            ),

            // Bottom Navigation Controls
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
                      title: '← Back',
                      onPress: () => context.pop(),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    flex: 2,
                    child: AppButton(
                      title: _calibrated ? 'Enter Command Center →' : 'Calibrate Baseline',
                      loading: twinState.isCalibrating,
                      onPress: _calibrated ? _handleFinish : _handleStartCalibration,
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

  Widget _buildBaselineBox({
    required String label,
    required String value,
    required String status,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm, horizontal: 4),
      decoration: BoxDecoration(
        color: AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        children: [
          Text(label, style: AppTypography.monoXs.copyWith(color: AppColors.textMuted, fontSize: 9)),
          const SizedBox(height: 2),
          Text(
            value,
            style: AppTypography.captionMedium.copyWith(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            status,
            style: AppTypography.tiny.copyWith(color: AppColors.brandTealBright, fontSize: 10),
          ),
        ],
      ),
    );
  }
}
