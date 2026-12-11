import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/widgets/detail_app_bar.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/secondary_button.dart';
import '../../../core/widgets/app_toggle.dart';

class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  bool _urgentAlerts = true;
  bool _attentionAlerts = true;
  bool _morningSummary = true;
  bool _medReminders = true;
  bool _batteryWarnings = true;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'Notification Settings',
        subtitle: 'Alert Delivery Rules',
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Notification Settings', style: AppTypography.heading2),
                    const SizedBox(height: 4),
                    Text(
                      'Control push notifications, clinical alarms, and daily cardiovascular briefings.',
                      style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
                    ),
                    const SizedBox(height: AppSpacing.md),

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
                            title: 'Level 3 • Urgent Pattern Alarms',
                            description: 'High-priority critical alerts that bypass system do-not-disturb.',
                            value: _urgentAlerts,
                            onChanged: (val) => setState(() => _urgentAlerts = val),
                          ),
                          const Divider(color: AppColors.borderSubtle, height: 16),
                          AppToggle(
                            title: 'Level 2 • Attention Notices',
                            description: 'Notifies of moderate sustained multi-parameter baseline shifts.',
                            value: _attentionAlerts,
                            onChanged: (val) => setState(() => _attentionAlerts = val),
                          ),
                          const Divider(color: AppColors.borderSubtle, height: 16),
                          AppToggle(
                            title: 'Morning "Know Your Normal" Briefing',
                            description: 'Daily 8:00 AM summary of nocturnal SpO2, RHR, and overnight recovery.',
                            value: _morningSummary,
                            onChanged: (val) => setState(() => _morningSummary = val),
                          ),
                          const Divider(color: AppColors.borderSubtle, height: 16),
                          AppToggle(
                            title: 'Medication Adherence Reminders',
                            description: 'Scheduled notifications synchronized with your prescribed dosage timings.',
                            value: _medReminders,
                            onChanged: (val) => setState(() => _medReminders = val),
                          ),
                          const Divider(color: AppColors.borderSubtle, height: 16),
                          AppToggle(
                            title: 'Wearable Battery & Lead Detach',
                            description: 'Low battery (<20%) and poor dry-electrode contact impedance warnings.',
                            value: _batteryWarnings,
                            onChanged: (val) => setState(() => _batteryWarnings = val),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),

                    AppButton(
                      title: 'Save Notification Preferences',
                      onPressed: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Notification delivery rules updated.')),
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
