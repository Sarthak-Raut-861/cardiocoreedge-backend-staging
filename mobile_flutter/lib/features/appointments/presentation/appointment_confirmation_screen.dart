import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/widgets/detail_app_bar.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/secondary_button.dart';
import '../../../core/widgets/app_checkbox.dart';
import '../../../core/state/appointment_provider.dart';

class AppointmentConfirmationScreen extends ConsumerStatefulWidget {
  final String slot;
  final String consultType;

  const AppointmentConfirmationScreen({
    super.key,
    required this.slot,
    required this.consultType,
  });

  @override
  ConsumerState<AppointmentConfirmationScreen> createState() => _AppointmentConfirmationScreenState();
}

class _AppointmentConfirmationScreenState extends ConsumerState<AppointmentConfirmationScreen> {
  bool _shareTwin = true;
  bool _shareECG = true;
  bool _shareLipids = true;
  bool _isBooking = false;

  @override
  Widget build(BuildContext context) {
    final aptState = ref.watch(appointmentProvider);
    final doctor = aptState.selectedDoctor ?? (aptState.doctors.isNotEmpty ? aptState.doctors.first : null);

    if (doctor == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: SecondaryButton(
            title: '← Return to Appointments',
            onPressed: () => context.go('/appointments'),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'Confirm Consultation',
        subtitle: 'Booking Summary & Consent',
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Confirm Consultation', style: AppTypography.heading2),
                    const SizedBox(height: 4),
                    Text(
                      'Review consultation scheduling and configure granular health data sharing.',
                      style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Appointment Summary Card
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
                          Text(doctor.name, style: AppTypography.bodyLarge.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                          const SizedBox(height: 2),
                          Text(doctor.specialization, style: AppTypography.caption.copyWith(color: AppColors.brandTealBright, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text(doctor.hospital, style: AppTypography.caption.copyWith(color: AppColors.textMuted)),
                          const SizedBox(height: AppSpacing.md),

                          Container(
                            padding: const EdgeInsets.all(AppSpacing.sm),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceSubtle,
                              borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('MODE', style: AppTypography.label.copyWith(fontSize: 8)),
                                      const SizedBox(height: 2),
                                      Text(
                                        widget.consultType == 'video' ? '📹 Video Consult' : '🏥 In-Person Visit',
                                        style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(width: 1, height: 28, color: AppColors.borderSubtle),
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(left: 8),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('SLOT', style: AppTypography.label.copyWith(fontSize: 8)),
                                        const SizedBox(height: 2),
                                        Text(
                                          widget.slot,
                                          style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w600, color: AppColors.brandTealBright),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                Container(width: 1, height: 28, color: AppColors.borderSubtle),
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(left: 8),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('FEE', style: AppTypography.label.copyWith(fontSize: 8)),
                                        const SizedBox(height: 2),
                                        Text(
                                          doctor.fee,
                                          style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Granular Data Sharing Consent
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                        border: Border.all(color: AppColors.brandTeal.withValues(alpha: 0.3)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Text('🔒', style: TextStyle(fontSize: 16)),
                              const SizedBox(width: 8),
                              Text(
                                'AUTHORIZE HEALTH DATA SHARING',
                                style: AppTypography.label.copyWith(fontSize: 10, color: AppColors.brandTealBright),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Explicitly select which cardiovascular parameters ${doctor.name} may inspect before your consultation:',
                            style: AppTypography.caption.copyWith(color: AppColors.textSecondary),
                          ),
                          const SizedBox(height: AppSpacing.sm),

                          AppCheckbox(
                            title: 'Digital Twin State & 7-Day Baseline',
                            description: 'Resting heart rate, HRV RMSSD, SpO2 personal norm, and Welford stability score.',
                            value: _shareTwin,
                            onChanged: (val) => setState(() => _shareTwin = val),
                          ),
                          AppCheckbox(
                            title: 'Raw ECG Waveforms & Rhythm Strips',
                            description: 'Archived 30-second single-lead Lead I recordings and arrhythmia flags.',
                            value: _shareECG,
                            onChanged: (val) => setState(() => _shareECG = val),
                          ),
                          AppCheckbox(
                            title: 'Verified Laboratory Lipid Draws',
                            description: 'Historical cholesterol panels, LDL-C trajectories, and non-HDL ratios.',
                            value: _shareLipids,
                            onChanged: (val) => setState(() => _shareLipids = val),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),

                    AppButton(
                      title: _isBooking ? 'Scheduling Consultation...' : 'Confirm & Schedule Consultation',
                      isLoading: _isBooking,
                      onPressed: () async {
                        setState(() => _isBooking = true);
                        await Future.delayed(const Duration(milliseconds: 600));
                        ref.read(appointmentProvider.notifier).bookAppointment(
                          doctor: doctor,
                          date: DateTime.now().toIso8601String().split('T').first,
                          time: widget.slot,
                          type: widget.consultType,
                        );
                        setState(() => _isBooking = false);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Consultation booked with ${doctor.name} for ${widget.slot}.'),
                            ),
                          );
                          context.go('/appointments');
                        }
                      },
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    SecondaryButton(
                      title: '← Change Slot or Specialist',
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
