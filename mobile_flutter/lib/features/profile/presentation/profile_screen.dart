import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/patient_provider.dart';
import '../../../core/state/wearable_provider.dart';
import '../../../core/models/health_models.dart';
import '../../../core/widgets/demo_mode_banner.dart';

/// CardioCore Profile — account hub.
///
/// Design principles (Phase 5.1):
/// - Clean section list — no full content on this screen
/// - Each item opens a dedicated detail screen
/// - No emoji icons — consistent Material icon set
/// - No repeated stats already shown on Health/Twin tabs
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final patientState = ref.watch(patientProvider);
    final patient = patientState.patient;
    final wearable = ref.watch(wearableProvider);
    final isDemo = ref.watch(appModeProvider).isDemo;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // ── Header ───────────────────────────────────────────────────
            SliverToBoxAdapter(child: _buildHeader(patient, wearable, isDemo)),

            // ── Demo Mode Banner ─────────────────────────────────────────
            if (isDemo)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: AppSpacing.screenPadding,
                    vertical: AppSpacing.xs,
                  ),
                  child: DemoModeBanner(),
                ),
              ),

            // ── Sections ─────────────────────────────────────────────────
            SliverPadding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.screenPadding,
              ),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  const SizedBox(height: AppSpacing.lg),

                  // MY HEALTH
                  _sectionLabel('MY HEALTH'),
                  const SizedBox(height: AppSpacing.xs),
                  _navRow(
                    context,
                    icon: Icons.person_outline_rounded,
                    title: 'Personal Information',
                    subtitle: 'Age ${patient.age} · ${patient.sex} · BMI ${patient.bmi.toStringAsFixed(1)}',
                    onTap: () => context.push('/profile/personal-info'),
                  ),
                  _divider(),
                  _navRow(
                    context,
                    icon: Icons.medical_information_outlined,
                    title: 'Medical Profile',
                    subtitle: '${patientState.conditions.length} conditions · ${patientState.medications.length} medications',
                    onTap: () => context.push('/twin/profile'),
                  ),
                  _divider(),
                  _navRow(
                    context,
                    icon: Icons.science_outlined,
                    title: 'Lipid Profile',
                    subtitle: 'Laboratory results & atherogenic indices',
                    onTap: () => context.push('/twin/lipid-history'),
                  ),

                  const SizedBox(height: AppSpacing.lg),

                  // MY DEVICES
                  _sectionLabel('MY DEVICES'),
                  const SizedBox(height: AppSpacing.xs),
                  _navRow(
                    context,
                    icon: Icons.watch_outlined,
                    title: 'Connected Wearable',
                    subtitle: isDemo
                        ? 'Demo Mode — simulated data'
                        : (wearable.isConnected
                            ? '${wearable.deviceName ?? "CardioCore Band"} · Active'
                            : 'Offline'),
                    onTap: () => context.push('/profile/device'),
                    subtitleColor: isDemo ? const Color(0xFFFFA726) : null,
                  ),

                  const SizedBox(height: AppSpacing.lg),

                  // SAFETY
                  _sectionLabel('SAFETY'),
                  const SizedBox(height: AppSpacing.xs),
                  _navRow(
                    context,
                    icon: Icons.emergency_outlined,
                    title: 'Emergency Contacts',
                    subtitle: patientState.emergencyPreferences.preferredHospital,
                    onTap: () => context.push('/profile/emergency'),
                  ),

                  const SizedBox(height: AppSpacing.lg),

                  // APP
                  _sectionLabel('APP'),
                  const SizedBox(height: AppSpacing.xs),
                  _navRow(
                    context,
                    icon: Icons.notifications_none_rounded,
                    title: 'Notifications',
                    subtitle: 'Alerts, quiet hours & briefings',
                    onTap: () => context.push('/profile/notifications'),
                  ),
                  _divider(),
                  _navRow(
                    context,
                    icon: Icons.lock_outline_rounded,
                    title: 'Privacy & Data',
                    subtitle: 'Local encrypted storage',
                    onTap: () => context.push('/profile/privacy'),
                  ),
                  _divider(),
                  _navRow(
                    context,
                    icon: Icons.settings_outlined,
                    title: 'Settings',
                    subtitle: 'Units, filters & configuration',
                    onTap: () => context.push('/profile/settings'),
                  ),

                  const SizedBox(height: AppSpacing.xl),

                  // Re-run onboarding
                  _outlinedAction(
                    context,
                    label: 'Restart Onboarding',
                    color: AppColors.textFaint,
                    onTap: () {
                      ref.read(patientProvider.notifier).resetOnboarding();
                      context.go('/onboarding/welcome');
                    },
                  ),

                  const SizedBox(height: AppSpacing.xxxl),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Profile header ────────────────────────────────────────────────────────

  Widget _buildHeader(Patient patient, WearableState wearable, bool isDemo) {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenPadding,
        AppSpacing.md,
        AppSpacing.screenPadding,
        AppSpacing.lg,
      ),
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(
          bottom: BorderSide(color: AppColors.borderSubtle, width: 0.5),
        ),
      ),
      child: Row(
        children: [
          // Avatar
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: AppColors.brandTeal.withValues(alpha: 0.12),
              shape: BoxShape.circle,
              border: Border.all(
                color: AppColors.brandTealBright.withValues(alpha: 0.4),
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              patient.fullName.isNotEmpty
                  ? patient.fullName[0].toUpperCase()
                  : 'P',
              style: AppTypography.heading2.copyWith(
                color: AppColors.brandTealBright,
                fontSize: 20,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  patient.fullName.isNotEmpty ? patient.fullName : 'Patient',
                  style: AppTypography.titleMedium.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'CC-78291 · Age ${patient.age}',
                  style: AppTypography.tiny.copyWith(color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: AppTypography.sectionHeader.copyWith(
        color: AppColors.textFaint,
        fontSize: 10,
        letterSpacing: 1.0,
      ),
    );
  }

  Widget _navRow(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    Color? subtitleColor,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppSpacing.radiusXs),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 20, color: AppColors.textMuted),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTypography.bodyMedium.copyWith(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: AppTypography.tiny.copyWith(
                        color: subtitleColor ?? AppColors.textMuted,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: AppColors.textFaint,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _divider() {
    return const Divider(
      height: 0.5,
      thickness: 0.5,
      color: AppColors.borderSubtle,
      indent: 36,
    );
  }

  Widget _outlinedAction(
    BuildContext context, {
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 12),
          side: BorderSide(color: color.withValues(alpha: 0.3)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          ),
        ),
        child: Text(
          label,
          style: AppTypography.bodySmall.copyWith(color: color),
        ),
      ),
    );
  }
}
