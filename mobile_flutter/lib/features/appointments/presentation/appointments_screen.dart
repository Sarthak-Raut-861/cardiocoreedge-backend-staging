import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/widgets/cardio_header.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/appointment_card.dart';
import '../../../core/state/appointment_provider.dart';
import '../../../core/state/wearable_provider.dart';
import '../../../core/state/alert_provider.dart';

class AppointmentsScreen extends ConsumerWidget {
  const AppointmentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final aptState = ref.watch(appointmentProvider);
    final wearable = ref.watch(wearableProvider);
    final alertState = ref.watch(alertProvider);

    final upcoming = aptState.appointments.where((a) => a.status == 'upcoming').toList();
    final past = aptState.appointments.where((a) => a.status != 'upcoming').toList();

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            CardioHeader(
              title: 'CardioCore Clinical',
              subtitle: 'Specialist Consultations',
              wearableConnected: wearable.isConnected,
              batteryLevel: wearable.batteryLevel,
              unreadAlertsCount: alertState.unreadCount,
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Hero Box
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Physician Consultations', style: AppTypography.heading2),
                          const SizedBox(height: 4),
                          Text(
                            'Coordinate in-person visits and video teleconsultations with board-certified cardiologists and lipidologists.',
                            style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          AppButton(
                            title: '+ Book New Consultation',
                            onPressed: () => context.push('/appointments/find-doctor'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Upcoming Section
                    Text(
                      'Upcoming Consultations (${upcoming.length})',
                      style: AppTypography.bodySmall.copyWith(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),

                    if (upcoming.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.lg),
                        margin: const EdgeInsets.only(bottom: AppSpacing.md),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceSubtle,
                          borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                          border: Border.all(color: AppColors.borderSubtle),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          'No active consultations scheduled.',
                          style: AppTypography.caption.copyWith(color: AppColors.textMuted),
                        ),
                      )
                    else
                      ...upcoming.map(
                        (apt) => AppointmentCard(
                          appointment: apt,
                          onCancel: () {
                            ref.read(appointmentProvider.notifier).cancelAppointment(apt.id);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Appointment cancelled.')),
                            );
                          },
                          onPressDetails: () {
                            context.push('/appointments/detail?id=${apt.id}');
                          },
                        ),
                      ),

                    const SizedBox(height: AppSpacing.lg),

                    // Past Consultations
                    if (past.isNotEmpty) ...[
                      Text(
                        'Past Consultations',
                        style: AppTypography.bodySmall.copyWith(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      ...past.map(
                        (apt) => AppointmentCard(
                          appointment: apt,
                          onPressDetails: () {
                            context.push('/appointments/detail?id=${apt.id}');
                          },
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.xl),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
