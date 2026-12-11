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
import '../../../core/widgets/app_toggle.dart';
import '../../../core/state/patient_provider.dart';

class EmergencyPreferencesScreen extends ConsumerStatefulWidget {
  const EmergencyPreferencesScreen({super.key});

  @override
  ConsumerState<EmergencyPreferencesScreen> createState() => _EmergencyPreferencesScreenState();
}

class _EmergencyPreferencesScreenState extends ConsumerState<EmergencyPreferencesScreen> {
  late TextEditingController _nameCtrl;
  late TextEditingController _phoneCtrl;
  late TextEditingController _relCtrl;
  late TextEditingController _hospitalCtrl;
  late TextEditingController _doctorCtrl;

  late bool _notifyContact;
  late bool _shareData;
  late bool _autoUrgent;

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(patientProvider).emergencyPreferences;
    _nameCtrl = TextEditingController(text: prefs.emergencyContactName);
    _phoneCtrl = TextEditingController(text: prefs.emergencyContactPhone);
    _relCtrl = TextEditingController(text: prefs.emergencyContactRelation);
    _hospitalCtrl = TextEditingController(text: prefs.preferredHospital);
    _doctorCtrl = TextEditingController(text: prefs.preferredDoctor);
    _notifyContact = prefs.notifyContactOnUrgent;
    _shareData = prefs.shareDataInEmergency;
    _autoUrgent = prefs.autoUrgentBookingEnabled;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _relCtrl.dispose();
    _hospitalCtrl.dispose();
    _doctorCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'Emergency Preferences',
        subtitle: 'Safety Protocols & Triage',
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Emergency Preferences', style: AppTypography.heading2),
                    const SizedBox(height: 4),
                    Text(
                      'Configure emergency contacts, preferred cardiac centers, and automated triage behavior.',
                      style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    Text('DESIGNATED EMERGENCY CONTACT', style: AppTypography.label.copyWith(fontSize: 10)),
                    const SizedBox(height: AppSpacing.xs),
                    AppInput(label: 'Contact Full Name', controller: _nameCtrl),
                    const SizedBox(height: AppSpacing.sm),
                    AppInput(label: 'Phone Number', controller: _phoneCtrl, keyboardType: TextInputType.phone),
                    const SizedBox(height: AppSpacing.sm),
                    AppInput(label: 'Relationship to Patient', controller: _relCtrl),
                    const SizedBox(height: AppSpacing.lg),

                    Text('PREFERRED MEDICAL FACILITIES', style: AppTypography.label.copyWith(fontSize: 10)),
                    const SizedBox(height: AppSpacing.xs),
                    AppInput(label: 'Preferred Cardiac Emergency Center / Hospital', controller: _hospitalCtrl),
                    const SizedBox(height: AppSpacing.sm),
                    AppInput(label: 'Primary Attending Cardiologist', controller: _doctorCtrl),
                    const SizedBox(height: AppSpacing.lg),

                    Text('AUTOMATED SAFETY PERMISSIONS', style: AppTypography.label.copyWith(fontSize: 10)),
                    const SizedBox(height: AppSpacing.xs),
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        children: [
                          AppToggle(
                            title: 'Notify Emergency Contact',
                            description: 'Send automated SMS alert when a Level 3 urgent pattern persists.',
                            value: _notifyContact,
                            onChanged: (val) => setState(() => _notifyContact = val),
                          ),
                          const Divider(color: AppColors.borderSubtle, height: 16),
                          AppToggle(
                            title: 'Share Telemetry in Emergency',
                            description: 'Generate emergency encrypted access token for paramedic / hospital triage.',
                            value: _shareData,
                            onChanged: (val) => setState(() => _shareData = val),
                          ),
                          const Divider(color: AppColors.borderSubtle, height: 16),
                          AppToggle(
                            title: 'Automated Urgent Booking',
                            description: 'Auto-schedule priority telemedicine consultation if malignant arrhythmia flagged.',
                            value: _autoUrgent,
                            onChanged: (val) => setState(() => _autoUrgent = val),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),

                    AppButton(
                      title: 'Save Emergency Preferences',
                      onPressed: () {
                        final current = ref.read(patientProvider).emergencyPreferences;
                        ref.read(patientProvider.notifier).setEmergencyPreferences(
                          current.copyWith(
                            emergencyContactName: _nameCtrl.text.trim(),
                            emergencyContactPhone: _phoneCtrl.text.trim(),
                            emergencyContactRelation: _relCtrl.text.trim(),
                            preferredHospital: _hospitalCtrl.text.trim(),
                            preferredDoctor: _doctorCtrl.text.trim(),
                            notifyContactOnUrgent: _notifyContact,
                            shareDataInEmergency: _shareData,
                            autoUrgentBookingEnabled: _autoUrgent,
                          ),
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Emergency preferences saved.')),
                        );
                        context.pop();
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
