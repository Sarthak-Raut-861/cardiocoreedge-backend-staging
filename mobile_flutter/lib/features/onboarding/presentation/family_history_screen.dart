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
import '../../../core/widgets/secondary_button.dart';

class FamilyHistoryScreen extends ConsumerStatefulWidget {
  const FamilyHistoryScreen({super.key});

  @override
  ConsumerState<FamilyHistoryScreen> createState() => _FamilyHistoryScreenState();
}

class _FamilyHistoryScreenState extends ConsumerState<FamilyHistoryScreen> {
  final List<Map<String, String>> _presetFamilyConditions = const [
    {
      'id': 'f-cad',
      'condition': 'Early Heart Disease',
      'desc': 'Heart attack or stent before age 55 (men) or 65 (women)',
      'relation': 'Parent',
    },
    {
      'id': 'f-str',
      'condition': 'Stroke or TIA',
      'desc': 'Cerebrovascular event in parent or sibling',
      'relation': 'Parent',
    },
    {
      'id': 'f-hyp',
      'condition': 'Severe Hypertension',
      'desc': 'Early high blood pressure requiring multiple medications',
      'relation': 'Parent',
    },
    {
      'id': 'f-scd',
      'condition': 'Sudden Cardiac Death',
      'desc': 'Unexplained cardiac death before age 50 in close relatives',
      'relation': 'Parent',
    },
    {
      'id': 'f-dia',
      'condition': 'Type 2 Diabetes',
      'desc': 'Family history of diabetes in parents or siblings',
      'relation': 'Grandparent',
    },
  ];

  late Set<String> _selectedIds;

  @override
  void initState() {
    super.initState();
    final history = ref.read(patientProvider).familyHistory;
    _selectedIds = history.map((f) => f.id).toSet();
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
    final updated = _presetFamilyConditions
        .where((p) => _selectedIds.contains(p['id']))
        .map((p) => FamilyHistoryItem(
              id: p['id']!,
              condition: p['condition']!,
              relation: p['relation']!,
              notes: p['desc'],
            ))
        .toList();

    ref.read(patientProvider.notifier).setFamilyHistory(updated);

    context.push('/onboarding/mode-selection');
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
                        'Step 6 of 8',
                        style: AppTypography.monoXs.copyWith(
                          color: AppColors.brandTealBright,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    Text(
                      'Family History',
                      style: AppTypography.headingXxl.copyWith(
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Select conditions diagnosed in your immediate family.',
                      style: AppTypography.captionMedium.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Family Conditions List
                    ..._presetFamilyConditions.map(
                      (item) => AppCheckbox(
                        label: item['condition']!,
                        description: '${item['desc']} (${item['relation']})',
                        checked: _selectedIds.contains(item['id']),
                        onPress: () => _toggle(item['id']!),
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
