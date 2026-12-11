import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/widgets/detail_app_bar.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/secondary_button.dart';
import '../../../core/state/appointment_provider.dart';

class AppointmentDetailScreen extends ConsumerWidget {
  final String? appointmentId;

  const AppointmentDetailScreen({
    super.key,
    this.appointmentId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final aptState = ref.watch(appointmentProvider);

    final appointment = aptState.appointments.firstWhere(
      (a) => a.id == appointmentId,
      orElse: () => aptState.appointments.first,
    );

    final isUpcoming = appointment.status == 'upcoming';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: DetailAppBar(
        title: 'Consultation Details',
        subtitle: appointment.doctorName,
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Status Badge & Doctor Info Card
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
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  appointment.type == 'video' ? '📹 Video Teleconsult' : '🏥 In-Person Hospital Visit',
                                  style: AppTypography.caption.copyWith(
                                    color: AppColors.brandTealBright,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: isUpcoming ? AppColors.successGreen.withValues(alpha: 0.15) : AppColors.brandTeal.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  appointment.status.toUpperCase(),
                                  style: AppTypography.caption.copyWith(
                                    color: isUpcoming ? AppColors.successGreen : AppColors.brandTealBright,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.md),
                          Text(appointment.doctorName, style: AppTypography.heading2),
                          const SizedBox(height: 2),
                          Text(appointment.specialization, style: AppTypography.bodySmall.copyWith(color: AppColors.brandTealBright, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text(appointment.hospital, style: AppTypography.caption.copyWith(color: AppColors.textMuted)),
                          const SizedBox(height: AppSpacing.md),

                          Row(
                            children: [
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.all(AppSpacing.sm),
                                  decoration: BoxDecoration(
                                    color: AppColors.surfaceSubtle,
                                    borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('DATE', style: AppTypography.label.copyWith(fontSize: 8)),
                                      const SizedBox(height: 2),
                                      Text(appointment.date, style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.all(AppSpacing.sm),
                                  decoration: BoxDecoration(
                                    color: AppColors.surfaceSubtle,
                                    borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('TIME SLOT', style: AppTypography.label.copyWith(fontSize: 8)),
                                      const SizedBox(height: 2),
                                      Text(appointment.time, style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700, color: AppColors.brandTealBright)),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Pre-consultation instructions
                    Text('PRE-CONSULTATION INSTRUCTIONS', style: AppTypography.label.copyWith(fontSize: 10)),
                    const SizedBox(height: AppSpacing.xs),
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
                          if (appointment.type == 'video') ...[
                            Text('📹 Video Room Access', style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                            const SizedBox(height: 4),
                            Text(
                              'The encrypted consultation room will unlock 10 minutes prior to your scheduled time slot.',
                              style: AppTypography.caption.copyWith(color: AppColors.textSecondary),
                            ),
                            const SizedBox(height: AppSpacing.md),
                            AppButton(
                              title: 'Test Audio & Video Hardware',
                              onPressed: () {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Camera & microphone ready for encrypted video consult.')),
                                );
                              },
                            ),
                          ] else ...[
                            Text('🏥 Clinic Check-In Instructions', style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                            const SizedBox(height: 4),
                            Text(
                              'Please arrive 15 minutes before your slot at ${appointment.hospital}, Outpatient Cardiology Desk 4.',
                              style: AppTypography.caption.copyWith(color: AppColors.textSecondary),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Shared Telemetry Status
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          const Text('🔒', style: TextStyle(fontSize: 20)),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Protected Health Telemetry Shared',
                                  style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Your 7-day Welford baseline and archived single-lead ECG strips are accessible to ${appointment.doctorName}.',
                                  style: AppTypography.caption.copyWith(color: AppColors.textMuted, fontSize: 10),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),

                    if (isUpcoming) ...[
                      OutlinedButton(
                        onPressed: () {
                          ref.read(appointmentProvider.notifier).cancelAppointment(appointment.id);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Appointment has been cancelled.')),
                          );
                          context.pop();
                        },
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(double.infinity, 48),
                          side: BorderSide(color: AppColors.urgentRed.withValues(alpha: 0.5)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                          ),
                        ),
                        child: Text(
                          'Cancel This Appointment',
                          style: AppTypography.bodySmall.copyWith(
                            color: AppColors.urgentRed,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                    ],

                    SecondaryButton(
                      title: '← Back to Appointments',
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
