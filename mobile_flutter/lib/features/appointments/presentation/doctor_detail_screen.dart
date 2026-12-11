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

class DoctorDetailScreen extends ConsumerStatefulWidget {
  const DoctorDetailScreen({super.key});

  @override
  ConsumerState<DoctorDetailScreen> createState() => _DoctorDetailScreenState();
}

class _DoctorDetailScreenState extends ConsumerState<DoctorDetailScreen> {
  String? _selectedSlot;
  String _consultType = 'in-person';

  @override
  Widget build(BuildContext context) {
    final aptState = ref.watch(appointmentProvider);
    final doctor = aptState.selectedDoctor ?? (aptState.doctors.isNotEmpty ? aptState.doctors.first : null);

    if (doctor == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: SecondaryButton(
            title: '← Return to Directory',
            onPressed: () => context.pop(),
          ),
        ),
      );
    }

    _selectedSlot ??= doctor.availableSlots.isNotEmpty ? doctor.availableSlots.first : '10:00 AM';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: DetailAppBar(
        title: doctor.name,
        subtitle: doctor.specialization,
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Profile Card
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 64,
                            height: 64,
                            decoration: BoxDecoration(
                              color: AppColors.surfaceSubtle,
                              shape: BoxShape.circle,
                              border: Border.all(color: AppColors.borderSubtle),
                            ),
                            alignment: Alignment.center,
                            child: const Text('👨‍⚕️', style: TextStyle(fontSize: 32)),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          Text(doctor.name, style: AppTypography.heading2),
                          const SizedBox(height: 2),
                          Text(
                            doctor.specialization,
                            style: AppTypography.bodySmall.copyWith(
                              color: AppColors.brandTealBright,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${doctor.hospital} • ${doctor.distanceKm} km away',
                            style: AppTypography.caption.copyWith(color: AppColors.textMuted),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text('★ ${doctor.rating} Rating', style: AppTypography.caption.copyWith(color: AppColors.brandTealBright, fontWeight: FontWeight.w700)),
                              const SizedBox(width: 8),
                              Text('• ${doctor.experienceYears} Years Experience', style: AppTypography.caption.copyWith(color: AppColors.textSecondary)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Meta Grid
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('CONSULTATION FEE', style: AppTypography.label.copyWith(fontSize: 9)),
                                const SizedBox(height: 4),
                                Text(doctor.fee, style: AppTypography.bodyLarge.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('LANGUAGES', style: AppTypography.label.copyWith(fontSize: 9)),
                                const SizedBox(height: 4),
                                Text(
                                  doctor.languages.join(', '),
                                  style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Consultation Mode Picker
                    Text('SELECT CONSULTATION MODE', style: AppTypography.label.copyWith(fontSize: 10)),
                    const SizedBox(height: AppSpacing.xs),
                    Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            onTap: () => setState(() => _consultType = 'in-person'),
                            child: Container(
                              padding: const EdgeInsets.all(AppSpacing.md),
                              decoration: BoxDecoration(
                                color: _consultType == 'in-person' ? AppColors.surfaceElevated : AppColors.surface,
                                borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                                border: Border.all(
                                  color: _consultType == 'in-person' ? AppColors.brandTealBright : AppColors.border,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('🏥', style: TextStyle(fontSize: 20)),
                                  const SizedBox(height: 6),
                                  Text(
                                    'In-Person Clinic',
                                    style: AppTypography.bodySmall.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: _consultType == 'in-person' ? AppColors.brandTealBright : AppColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    doctor.hospital,
                                    style: AppTypography.caption.copyWith(color: AppColors.textMuted, fontSize: 10),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: GestureDetector(
                            onTap: () => setState(() => _consultType = 'video'),
                            child: Container(
                              padding: const EdgeInsets.all(AppSpacing.md),
                              decoration: BoxDecoration(
                                color: _consultType == 'video' ? AppColors.surfaceElevated : AppColors.surface,
                                borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                                border: Border.all(
                                  color: _consultType == 'video' ? AppColors.brandTealBright : AppColors.border,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('📹', style: TextStyle(fontSize: 20)),
                                  const SizedBox(height: 6),
                                  Text(
                                    'Video Teleconsult',
                                    style: AppTypography.bodySmall.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: _consultType == 'video' ? AppColors.brandTealBright : AppColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Encrypted Video Room',
                                    style: AppTypography.caption.copyWith(color: AppColors.textMuted, fontSize: 10),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Available Slots
                    Text('AVAILABLE APPOINTMENT SLOTS', style: AppTypography.label.copyWith(fontSize: 10)),
                    const SizedBox(height: AppSpacing.xs),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xs,
                      children: doctor.availableSlots.map((slot) {
                        final isSelected = _selectedSlot == slot;
                        return ChoiceChip(
                          label: Text(slot),
                          selected: isSelected,
                          onSelected: (_) => setState(() => _selectedSlot = slot),
                          selectedColor: AppColors.surfaceElevated,
                          backgroundColor: AppColors.surfaceSubtle,
                          labelStyle: AppTypography.caption.copyWith(
                            color: isSelected ? AppColors.brandTealBright : AppColors.textMuted,
                            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                          ),
                          side: BorderSide(
                            color: isSelected ? AppColors.brandTealBright : AppColors.borderSubtle,
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: AppSpacing.xl),

                    AppButton(
                      title: 'Proceed to Data Sharing Consent →',
                      onPressed: () {
                        context.push(
                          '/appointments/confirmation?slot=${Uri.encodeComponent(_selectedSlot!)}&type=$_consultType',
                        );
                      },
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    SecondaryButton(
                      title: '← Choose Different Specialist',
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
