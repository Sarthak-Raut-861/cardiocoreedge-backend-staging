import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/models/health_models.dart';
import '../../../core/state/patient_provider.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_input.dart';
import '../../../core/widgets/secondary_button.dart';

class LipidProfileScreen extends ConsumerStatefulWidget {
  const LipidProfileScreen({super.key});

  @override
  ConsumerState<LipidProfileScreen> createState() => _LipidProfileScreenState();
}

class _LipidProfileScreenState extends ConsumerState<LipidProfileScreen> {
  late final TextEditingController _tcController;
  late final TextEditingController _ldlController;
  late final TextEditingController _hdlController;
  late final TextEditingController _tgController;
  late final TextEditingController _vldlController;
  late final TextEditingController _dateController;
  String _source = 'Laboratory Blood Test';

  @override
  void initState() {
    super.initState();
    final lipids = ref.read(patientProvider).lipids;
    _tcController = TextEditingController(text: lipids.totalCholesterol.toInt().toString());
    _ldlController = TextEditingController(text: lipids.ldl.toInt().toString());
    _hdlController = TextEditingController(text: lipids.hdl.toInt().toString());
    _tgController = TextEditingController(text: lipids.triglycerides.toInt().toString());
    _vldlController = TextEditingController(text: (lipids.vldl ?? 26).toInt().toString());
    _dateController = TextEditingController(text: lipids.reportDate);
    _source = lipids.source;
  }

  @override
  void dispose() {
    _tcController.dispose();
    _ldlController.dispose();
    _hdlController.dispose();
    _tgController.dispose();
    _vldlController.dispose();
    _dateController.dispose();
    super.dispose();
  }

  double get _derivedNonHdl {
    final tc = double.tryParse(_tcController.text) ?? 188;
    final hdl = double.tryParse(_hdlController.text) ?? 52;
    return (tc - hdl).clamp(0.0, 999.0);
  }

  void _handleContinue() {
    final tc = double.tryParse(_tcController.text) ?? 188;
    final ldl = double.tryParse(_ldlController.text) ?? 110;
    final hdl = double.tryParse(_hdlController.text) ?? 52;
    final tg = double.tryParse(_tgController.text) ?? 130;
    final vldl = double.tryParse(_vldlController.text) ?? 26;

    final updated = LipidProfile(
      totalCholesterol: tc,
      ldl: ldl,
      hdl: hdl,
      triglycerides: tg,
      vldl: vldl,
      nonHdl: _derivedNonHdl,
      reportDate: _dateController.text.trim(),
      source: _source,
    );

    ref.read(patientProvider.notifier).setLipids(updated);
    context.push('/onboarding/medications');
  }

  @override
  Widget build(BuildContext context) {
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
                        'Step 4 of 8',
                        style: AppTypography.monoXs.copyWith(
                          color: AppColors.brandTealBright,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    Text(
                      'Lipid Profile',
                      style: AppTypography.headingXxl.copyWith(
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Enter your recent cholesterol numbers from your lab report.',
                      style: AppTypography.captionMedium.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    Row(
                      children: [
                        Expanded(
                          child: AppInput(
                            label: 'Total Cholesterol',
                            unit: 'mg/dL',
                            keyboardType: TextInputType.number,
                            controller: _tcController,
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: AppInput(
                            label: 'LDL Cholesterol',
                            unit: 'mg/dL',
                            keyboardType: TextInputType.number,
                            controller: _ldlController,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    Row(
                      children: [
                        Expanded(
                          child: AppInput(
                            label: 'HDL Cholesterol',
                            unit: 'mg/dL',
                            keyboardType: TextInputType.number,
                            controller: _hdlController,
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: AppInput(
                            label: 'Triglycerides',
                            unit: 'mg/dL',
                            keyboardType: TextInputType.number,
                            controller: _tgController,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    Row(
                      children: [
                        Expanded(
                          child: AppInput(
                            label: 'Optional VLDL',
                            unit: 'mg/dL',
                            keyboardType: TextInputType.number,
                            controller: _vldlController,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: AppInput(
                            label: 'Report Date',
                            hint: 'YYYY-MM-DD',
                            controller: _dateController,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Lab Source Selection
                    Text(
                      'Laboratory Report Source',
                      style: AppTypography.captionMedium.copyWith(
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Row(
                      children: [
                        for (final src in ['Laboratory Blood Test', 'Self-Reported Lab'])
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(right: 6.0),
                              child: InkWell(
                                onTap: () => setState(() => _source = src),
                                borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  decoration: BoxDecoration(
                                    color: _source == src
                                        ? AppColors.brandTeal.withValues(alpha: 0.15)
                                        : AppColors.surface,
                                    borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                                    border: Border.all(
                                      color: _source == src
                                          ? AppColors.brandTealBright
                                          : AppColors.borderSubtle,
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      src,
                                      style: AppTypography.captionMedium.copyWith(
                                        color: _source == src
                                            ? AppColors.brandTealBright
                                            : AppColors.textSecondary,
                                        fontWeight: _source == src ? FontWeight.bold : FontWeight.normal,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Live Derived Non-HDL Card
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'DERIVED NON-HDL CHOLESTEROL',
                                style: AppTypography.monoXs.copyWith(color: AppColors.textMuted),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    _derivedNonHdl.toInt().toString(),
                                    style: AppTypography.headingXxl.copyWith(
                                      color: AppColors.textPrimary,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'mg/dL',
                                    style: AppTypography.tiny.copyWith(color: AppColors.textMuted),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: AppColors.brandTeal.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: AppColors.brandTealBright.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Text(
                              _derivedNonHdl < 130 ? 'Optimal' : 'Moderate',
                              style: AppTypography.captionMedium.copyWith(
                                color: AppColors.brandTealBright,
                                fontWeight: FontWeight.bold,
                              ),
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
                      title: 'Continue →',
                      onPress: _handleContinue,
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
