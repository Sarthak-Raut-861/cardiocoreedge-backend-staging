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

class MedicationsScreen extends ConsumerStatefulWidget {
  const MedicationsScreen({super.key});

  @override
  ConsumerState<MedicationsScreen> createState() => _MedicationsScreenState();
}

class _MedicationsScreenState extends ConsumerState<MedicationsScreen> {
  bool _showAddForm = false;
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _dosageController = TextEditingController();
  String _schedule = 'Once daily';
  bool _reminder = true;

  @override
  void dispose() {
    _nameController.dispose();
    _dosageController.dispose();
    super.dispose();
  }

  void _handleAddMedication() {
    final name = _nameController.text.trim();
    if (name.isEmpty) return;

    final med = Medication(
      id: 'med-${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      dosage: _dosageController.text.trim().isEmpty ? 'Standard dose' : _dosageController.text.trim(),
      schedule: _schedule,
      timeOfDay: const ['08:00 AM'],
      reminderEnabled: _reminder,
    );

    ref.read(patientProvider.notifier).addMedication(med);
    _nameController.clear();
    _dosageController.clear();
    setState(() => _showAddForm = false);
  }

  @override
  Widget build(BuildContext context) {
    final medications = ref.watch(patientProvider).medications;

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
                        'Step 5 of 8',
                        style: AppTypography.monoXs.copyWith(
                          color: AppColors.brandTealBright,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    Text(
                      'Current Medications',
                      style: AppTypography.headingXxl.copyWith(
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Add any cardiovascular prescriptions or supplements you take regularly.',
                      style: AppTypography.captionMedium.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Medications List
                    ...medications.map(
                      (item) => Container(
                        margin: const EdgeInsets.only(bottom: AppSpacing.xs),
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                          border: Border.all(color: AppColors.borderSubtle),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: AppColors.brandTeal.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                              ),
                              child: const Center(
                                child: Text('💊', style: TextStyle(fontSize: 18)),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.name,
                                    style: AppTypography.bodySmallBold.copyWith(
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  Text(
                                    '${item.dosage} • ${item.schedule}',
                                    style: AppTypography.captionMedium.copyWith(
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                  Text(
                                    item.reminderEnabled ? '🔔 Daily Reminder On' : 'Reminders disabled',
                                    style: AppTypography.tiny.copyWith(
                                      color: item.reminderEnabled
                                          ? AppColors.brandTealBright
                                          : AppColors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.textMuted),
                              onPressed: () => ref.read(patientProvider.notifier).removeMedication(item.id),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Add Medication Form or Trigger
                    if (!_showAddForm)
                      SecondaryButton(
                        title: '+ Add Another Medication',
                        onPress: () => setState(() => _showAddForm = true),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceSubtle,
                          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                          border: Border.all(color: AppColors.brandTealBright.withValues(alpha: 0.3)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'NEW MEDICATION',
                              style: AppTypography.monoXs.copyWith(color: AppColors.brandTealBright),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            AppInput(
                              label: 'Medication Name',
                              hint: 'e.g. Atorvastatin, Metoprolol',
                              controller: _nameController,
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            AppInput(
                              label: 'Dosage',
                              hint: 'e.g. 10 mg',
                              controller: _dosageController,
                            ),
                            const SizedBox(height: AppSpacing.sm),

                            Text(
                              'Dosing Schedule',
                              style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Row(
                              children: [
                                for (final s in ['Once daily', 'Twice daily', 'As needed'])
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: InkWell(
                                        onTap: () => setState(() => _schedule = s),
                                        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(vertical: 8),
                                          decoration: BoxDecoration(
                                            color: _schedule == s
                                                ? AppColors.brandTeal.withValues(alpha: 0.15)
                                                : AppColors.surface,
                                            borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                                            border: Border.all(
                                              color: _schedule == s
                                                  ? AppColors.brandTealBright
                                                  : AppColors.borderSubtle,
                                            ),
                                          ),
                                          child: Center(
                                            child: Text(
                                              s,
                                              style: AppTypography.tiny.copyWith(
                                                color: _schedule == s
                                                    ? AppColors.brandTealBright
                                                    : AppColors.textSecondary,
                                                fontWeight: FontWeight.bold,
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

                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Medication Reminder',
                                      style: AppTypography.bodySmallBold.copyWith(color: AppColors.textPrimary),
                                    ),
                                    Text(
                                      'Receive push notification for dose adherence',
                                      style: AppTypography.tiny.copyWith(color: AppColors.textMuted),
                                    ),
                                  ],
                                ),
                                Switch(
                                  value: _reminder,
                                  onChanged: (v) => setState(() => _reminder = v),
                                  activeThumbColor: AppColors.brandTealBright,
                                ),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.md),

                            Row(
                              children: [
                                Expanded(
                                  child: SecondaryButton(
                                    title: 'Cancel',
                                    onPress: () => setState(() => _showAddForm = false),
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.sm),
                                Expanded(
                                  child: AppButton(
                                    title: 'Save Medication',
                                    onPress: _handleAddMedication,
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
                      title: 'Continue →',
                      onPress: () => context.push('/onboarding/family-history'),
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
