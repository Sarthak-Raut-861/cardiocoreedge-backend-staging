import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/widgets/detail_app_bar.dart';
import '../../../core/widgets/app_input.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/secondary_button.dart';
import '../../../core/state/patient_provider.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/backend_sync_provider.dart';

class PersonalInformationScreen extends ConsumerStatefulWidget {
  const PersonalInformationScreen({super.key});

  @override
  ConsumerState<PersonalInformationScreen> createState() => _PersonalInformationScreenState();
}

class _PersonalInformationScreenState extends ConsumerState<PersonalInformationScreen> {
  late TextEditingController _nameCtrl;
  late TextEditingController _ageCtrl;
  late TextEditingController _heightCtrl;
  late TextEditingController _weightCtrl;
  String _sex = 'Male';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final patient = ref.read(patientProvider).patient;
    _nameCtrl = TextEditingController(text: patient.fullName);
    _ageCtrl = TextEditingController(text: patient.age.toString());
    _heightCtrl = TextEditingController(text: patient.heightCm.toStringAsFixed(0));
    _weightCtrl = TextEditingController(text: patient.weightKg.toStringAsFixed(0));
    _sex = patient.sex;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _ageCtrl.dispose();
    _heightCtrl.dispose();
    _weightCtrl.dispose();
    super.dispose();
  }

  double _computeBmi() {
    final h = double.tryParse(_heightCtrl.text) ?? 175.0;
    final w = double.tryParse(_weightCtrl.text) ?? 72.0;
    if (h <= 0) return 23.5;
    return w / ((h / 100) * (h / 100));
  }

  @override
  Widget build(BuildContext context) {
    final bmi = _computeBmi();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'Personal Information',
        subtitle: 'Biometrics & Demographics',
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Biometrics & Demographics', style: AppTypography.heading2),
                    const SizedBox(height: 4),
                    Text(
                      'Anchors your 40-factor Digital Twin body composition and hemodynamic normal ranges.',
                      style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    AppInput(
                      label: 'Full Legal Name',
                      controller: _nameCtrl,
                    ),
                    const SizedBox(height: AppSpacing.md),

                    Row(
                      children: [
                        Expanded(
                          child: AppInput(
                            label: 'Age',
                            controller: _ageCtrl,
                            keyboardType: TextInputType.number,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Biological Sex', style: AppTypography.label.copyWith(fontSize: 10)),
                              const SizedBox(height: 4),
                              Row(
                                children: ['Male', 'Female'].map((s) {
                                  final isSelected = _sex == s;
                                  return Expanded(
                                    child: GestureDetector(
                                      onTap: () => setState(() => _sex = s),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(vertical: 12),
                                        margin: EdgeInsets.only(right: s == 'Male' ? 4 : 0),
                                        decoration: BoxDecoration(
                                          color: isSelected ? AppColors.surfaceElevated : AppColors.surface,
                                          borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                                          border: Border.all(
                                            color: isSelected ? AppColors.brandTealBright : AppColors.border,
                                          ),
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          s,
                                          style: AppTypography.caption.copyWith(
                                            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                            color: isSelected ? AppColors.brandTealBright : AppColors.textMuted,
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),

                    Row(
                      children: [
                        Expanded(
                          child: AppInput(
                            label: 'Height (cm)',
                            controller: _heightCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: AppInput(
                            label: 'Weight (kg)',
                            controller: _weightCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Live Derived BMI Box
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('BODY MASS INDEX (BMI)', style: AppTypography.label.copyWith(fontSize: 10)),
                              Text(
                                bmi < 18.5
                                    ? 'Underweight'
                                    : bmi <= 24.9
                                        ? 'Normal Range'
                                        : bmi <= 29.9
                                            ? 'Overweight'
                                            : 'Obese',
                                style: AppTypography.caption.copyWith(
                                  color: bmi <= 24.9 ? AppColors.successGreen : AppColors.attentionAmber,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${bmi.toStringAsFixed(1)} kg/m²',
                            style: AppTypography.heading1.copyWith(color: AppColors.brandTealBright),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Factor F31 (Body composition normalizer in digital twin hemodynamic engine).',
                            style: AppTypography.caption.copyWith(color: AppColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),

                    AppButton(
                      title: 'Save Profile Changes',
                      loading: _saving,
                      onPressed: _saving
                          ? null
                          : () async {
                              final messenger = ScaffoldMessenger.of(context);
                              final navigator = GoRouter.of(context);
                              final age = int.tryParse(_ageCtrl.text) ?? 38;
                              final h = double.tryParse(_heightCtrl.text) ?? 175.0;
                              final w = double.tryParse(_weightCtrl.text) ?? 72.0;
                              ref.read(patientProvider.notifier).updateDemographics(
                                    fullName: _nameCtrl.text.trim(),
                                    age: age,
                                    sex: _sex,
                                    heightCm: h,
                                    weightKg: w,
                                    bmi: bmi,
                                  );

                              final isDemo = ref.read(appModeProvider) == AppMode.demo;
                              final sync = ref.read(backendSyncProvider);
                              if (!isDemo && sync.isAuthenticated) {
                                setState(() => _saving = true);
                                try {
                                  final client = ref.read(backendApiClientProvider);
                                  final me = await client.getMe();
                                  final existing = Map<String, dynamic>.from(
                                    (me['profile'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{},
                                  );
                                  existing['age'] = age.clamp(18, 100);
                                  existing['sex'] = _sex.toLowerCase() == 'female' ? 'female' : 'male';
                                  existing['height_cm'] = h.clamp(101.0, 230.0);
                                  existing['weight_kg'] = w.clamp(31.0, 300.0);
                                  await client.saveProfile(existing);
                                  if (mounted) {
                                    messenger.showSnackBar(
                                      const SnackBar(content: Text('Personal profile synced to backend.')),
                                    );
                                    navigator.pop();
                                  }
                                } catch (e) {
                                  if (mounted) {
                                    messenger.showSnackBar(
                                      SnackBar(content: Text('Saved locally; backend sync failed: $e')),
                                    );
                                  }
                                } finally {
                                  if (mounted) setState(() => _saving = false);
                                }
                                return;
                              }

                              messenger.showSnackBar(
                                const SnackBar(content: Text('Personal demographics saved.')),
                              );
                              navigator.pop();
                            },
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    SecondaryButton(
                      title: 'Cancel',
                      onPressed: () => context.pop(),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                  ],
                ),
              ),
            ),
    );
  }
}
