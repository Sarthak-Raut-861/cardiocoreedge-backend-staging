import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/state/patient_provider.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_input.dart';
import '../../../core/widgets/secondary_button.dart';

class PersonalInfoScreen extends ConsumerStatefulWidget {
  const PersonalInfoScreen({super.key});

  @override
  ConsumerState<PersonalInfoScreen> createState() => _PersonalInfoScreenState();
}

class _PersonalInfoScreenState extends ConsumerState<PersonalInfoScreen> {
  late final TextEditingController _nameController;
  late final TextEditingController _dobController;
  late final TextEditingController _ageController;
  late final TextEditingController _heightController;
  late final TextEditingController _weightController;
  String _sex = 'male';

  @override
  void initState() {
    super.initState();
    final patient = ref.read(patientProvider).patient;
    _nameController = TextEditingController(text: patient.fullName);
    _dobController = TextEditingController(text: patient.dateOfBirth);
    _ageController = TextEditingController(text: patient.age.toString());
    _heightController = TextEditingController(text: patient.heightCm.toInt().toString());
    _weightController = TextEditingController(text: patient.weightKg.toString());
    _sex = patient.sex;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _dobController.dispose();
    _ageController.dispose();
    _heightController.dispose();
    _weightController.dispose();
    super.dispose();
  }

  double get _calculatedBmi {
    final h = double.tryParse(_heightController.text) ?? 178;
    final w = double.tryParse(_weightController.text) ?? 75.5;
    if (h <= 0) return 23.8;
    return w / ((h / 100) * (h / 100));
  }

  String get _bmiCategory {
    final bmi = _calculatedBmi;
    if (bmi < 18.5) return 'Underweight';
    if (bmi < 25.0) return 'Normal weight';
    if (bmi < 30.0) return 'Overweight';
    return 'Obese';
  }

  Color get _bmiColor {
    final bmi = _calculatedBmi;
    if (bmi >= 18.5 && bmi < 25.0) return AppColors.successGreen;
    if (bmi >= 25.0 && bmi < 30.0) return AppColors.attentionAmber;
    return AppColors.urgentRed;
  }

  void _handleContinue() {
    final h = double.tryParse(_heightController.text) ?? 178.0;
    final w = double.tryParse(_weightController.text) ?? 75.5;
    final a = int.tryParse(_ageController.text) ?? 34;

    ref.read(patientProvider.notifier).updateDemographics(
      fullName: _nameController.text.trim(),
      dateOfBirth: _dobController.text.trim(),
      age: a,
      sex: _sex,
      heightCm: h,
      weightKg: w,
      bmi: _calculatedBmi,
    );

    context.push('/onboarding/medical-history');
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
                        'Step 2 of 8',
                        style: AppTypography.monoXs.copyWith(
                          color: AppColors.brandTealBright,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    Text(
                      'Personal Information',
                      style: AppTypography.headingXxl.copyWith(
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Basic details to calibrate your personal cardiovascular baseline.',
                      style: AppTypography.captionMedium.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    AppInput(
                      label: 'Full Legal Name',
                      hint: 'e.g. Sarthak Raut',
                      controller: _nameController,
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    Row(
                      children: [
                        Expanded(
                          child: AppInput(
                            label: 'Date of Birth',
                            hint: 'YYYY-MM-DD',
                            controller: _dobController,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: AppInput(
                            label: 'Age',
                            unit: 'yrs',
                            keyboardType: TextInputType.number,
                            controller: _ageController,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    // Biological Sex selection
                    Text(
                      'Biological Sex',
                      style: AppTypography.captionMedium.copyWith(
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Used for clinical normal ranges and phenotype clustering.',
                      style: AppTypography.tiny.copyWith(color: AppColors.textMuted),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Row(
                      children: [
                        for (final s in ['male', 'female', 'other'])
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(right: 6.0),
                              child: InkWell(
                                onTap: () => setState(() => _sex = s),
                                borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  decoration: BoxDecoration(
                                    color: _sex == s
                                        ? AppColors.brandTeal.withValues(alpha: 0.15)
                                        : AppColors.surface,
                                    borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                                    border: Border.all(
                                      color: _sex == s
                                          ? AppColors.brandTealBright
                                          : AppColors.borderSubtle,
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      s[0].toUpperCase() + s.substring(1),
                                      style: AppTypography.captionMedium.copyWith(
                                        color: _sex == s
                                            ? AppColors.brandTealBright
                                            : AppColors.textSecondary,
                                        fontWeight: _sex == s ? FontWeight.bold : FontWeight.normal,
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

                    // Height & Weight
                    Row(
                      children: [
                        Expanded(
                          child: AppInput(
                            label: 'Height',
                            unit: 'cm',
                            keyboardType: TextInputType.number,
                            controller: _heightController,
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: AppInput(
                            label: 'Weight',
                            unit: 'kg',
                            keyboardType: TextInputType.number,
                            controller: _weightController,
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Live Derived BMI Card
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
                                'BODY MASS INDEX (BMI)',
                                style: AppTypography.monoXs.copyWith(color: AppColors.textMuted),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    _calculatedBmi.toStringAsFixed(1),
                                    style: AppTypography.headingXxl.copyWith(
                                      color: AppColors.textPrimary,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'kg/m²',
                                    style: AppTypography.tiny.copyWith(color: AppColors.textMuted),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: _bmiColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: _bmiColor.withValues(alpha: 0.3)),
                            ),
                            child: Text(
                              _bmiCategory,
                              style: AppTypography.captionMedium.copyWith(
                                color: _bmiColor,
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
