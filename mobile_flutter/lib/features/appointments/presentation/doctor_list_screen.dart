import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/widgets/detail_app_bar.dart';
import '../../../core/widgets/app_input.dart';
import '../../../core/widgets/doctor_card.dart';
import '../../../core/widgets/secondary_button.dart';
import '../../../core/state/appointment_provider.dart';

class DoctorListScreen extends ConsumerStatefulWidget {
  const DoctorListScreen({super.key});

  @override
  ConsumerState<DoctorListScreen> createState() => _DoctorListScreenState();
}

class _DoctorListScreenState extends ConsumerState<DoctorListScreen> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final aptState = ref.watch(appointmentProvider);

    final query = _searchCtrl.text.toLowerCase().trim();
    final doctors = aptState.doctors.where((d) {
      if (query.isEmpty) return true;
      return d.name.toLowerCase().contains(query) ||
          d.specialization.toLowerCase().contains(query) ||
          d.hospital.toLowerCase().contains(query);
    }).toList();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'Find a Specialist',
        subtitle: 'Cardiology Network',
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Find a Specialist', style: AppTypography.heading2),
                    const SizedBox(height: 4),
                    Text(
                      'Connect with verified cardiologists, lipidologists, and electrophysiologists integrated with the CardioCore platform.',
                      style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    AppInput(
                      label: 'Search Specialists or Hospitals',
                      hintText: 'e.g. Apollo, Electrophysiologist, Sen',
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    if (doctors.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(AppSpacing.xl),
                        child: Center(
                          child: Text(
                            'No specialists match your search criteria.',
                            style: AppTypography.bodySmall.copyWith(color: AppColors.textMuted),
                          ),
                        ),
                      )
                    else
                      ...doctors.map(
                        (doc) => DoctorCard(
                          doctor: doc,
                          onSelect: () {
                            ref.read(appointmentProvider.notifier).selectDoctor(doc);
                            context.push('/appointments/doctor-detail');
                          },
                        ),
                      ),

                    const SizedBox(height: AppSpacing.lg),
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
