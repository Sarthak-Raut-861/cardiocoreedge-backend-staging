import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/models/health_models.dart';
import '../../../core/state/patient_provider.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_checkbox.dart';
import '../../../core/widgets/app_input.dart';
import '../../../core/widgets/secondary_button.dart';

class MedicalHistoryScreen extends ConsumerStatefulWidget {
  const MedicalHistoryScreen({super.key});

  @override
  ConsumerState<MedicalHistoryScreen> createState() => _MedicalHistoryScreenState();
}

class _MedicalHistoryScreenState extends ConsumerState<MedicalHistoryScreen> {
  final List<Map<String, String>> _presetConditions = const [
    {
      'id': 'hyp',
      'name': 'Hypertension (High Blood Pressure)',
      'desc': 'Clinically diagnosed systolic ≥130 or diastolic ≥80 mmHg',
    },
    {
      'id': 'cad',
      'name': 'Coronary Artery Disease (CAD)',
      'desc': 'History of stenosis, angina, stenting, or bypass',
    },
    {
      'id': 'arr',
      'name': 'Arrhythmia / Atrial Fibrillation',
      'desc': 'Clinically documented irregular rhythm',
    },
    {
      'id': 'hf',
      'name': 'Heart Failure',
      'desc': 'Diagnosed systolic or diastolic impairment',
    },
    {
      'id': 'mi',
      'name': 'Previous Heart Attack',
      'desc': 'Documented acute coronary event',
    },
    {
      'id': 't2d',
      'name': 'Type 2 Diabetes / Pre-Diabetes',
      'desc': 'Elevated fasting blood glucose or HbA1c ≥5.7%',
    },
    {
      'id': 'dys',
      'name': 'High Cholesterol / Dyslipidemia',
      'desc': 'Elevated LDL or total cholesterol requiring treatment',
    },
  ];

  late Set<String> _selectedIds;
  final TextEditingController _otherController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final conditions = ref.read(patientProvider).conditions;
    _selectedIds = conditions.map((c) => c.id).toSet();
  }

  @override
  void dispose() {
    _otherController.dispose();
    super.dispose();
  }

  void _toggle(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _handleContinue() {
    final updated = _presetConditions
        .where((c) => _selectedIds.contains(c['id']))
        .map((c) => MedicalCondition(
              id: c['id']!,
              name: c['name']!,
              doctorDiagnosed: true,
              notes: c['desc'],
            ))
        .toList();

    if (_otherController.text.trim().isNotEmpty) {
      updated.add(
        MedicalCondition(
          id: 'other-${DateTime.now().millisecondsSinceEpoch}',
          name: _otherController.text.trim(),
          doctorDiagnosed: true,
        ),
      );
    }

    ref.read(patientProvider.notifier).setConditions(updated);

    context.push('/onboarding/lipid-profile');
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
                        'Step 3 of 8',
                        style: AppTypography.monoXs.copyWith(
                          color: AppColors.brandTealBright,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    Text(
                      'Medical History',
                      style: AppTypography.headingXxl.copyWith(
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Select conditions formally diagnosed by your healthcare provider.',
                      style: AppTypography.captionMedium.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Conditions List
                    ..._presetConditions.map(
                      (cond) => AppCheckbox(
                        label: cond['name']!,
                        description: cond['desc'],
                        checked: _selectedIds.contains(cond['id']),
                        onPress: () => _toggle(cond['id']!),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    AppInput(
                      label: 'Other Doctor-Diagnosed Conditions',
                      hint: 'e.g. Kidney disease, peripheral vascular disease',
                      helperText: 'Leave empty if none apply.',
                      controller: _otherController,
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
