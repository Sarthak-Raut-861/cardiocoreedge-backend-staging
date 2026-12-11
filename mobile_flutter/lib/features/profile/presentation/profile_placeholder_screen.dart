import 'package:flutter/material.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/widgets/cardio_header.dart';
import '../../../core/widgets/section_header.dart';

/// Patient Profile & System Settings Tab Screen
class ProfilePlaceholderScreen extends StatelessWidget {
  const ProfilePlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            const CardioHeader(
              title: 'Patient Profile',
              subtitle: 'CardioCore Phenotypic Identity',
              wearableConnected: true,
              batteryLevel: 78,
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.screenPadding,
                  vertical: AppSpacing.xs,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Patient Identity Card
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppColors.brandTeal.withValues(alpha: 0.15),
                              border: Border.all(
                                color: AppColors.brandTeal.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Center(
                              child: Text(
                                'SR',
                                style: AppTypography.titleMedium.copyWith(
                                  color: AppColors.brandTealBright,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Sarthak Raut',
                                  style: AppTypography.titleMedium.copyWith(
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'ID: CC-8942-X • Age 28 • Male',
                                  style: AppTypography.monoCaption.copyWith(
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: const BoxDecoration(
                                        color: AppColors.brandTealBright,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Twin Calibrated • Infinix X6873',
                                      style: AppTypography.monoXs.copyWith(
                                        color: AppColors.brandTealBright,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    const SectionHeader(title: 'Connected Hardware'),
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.bluetooth_connected_rounded,
                            color: AppColors.brandTealBright,
                            size: 24,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'CardioCore Sensor Node',
                                  style: AppTypography.bodySmallBold.copyWith(
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                Text(
                                  'Nordic nRF52840 • Battery 78% • 250 Hz Lead I',
                                  style: AppTypography.captionMedium.copyWith(
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.brandTeal.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'PAIRED',
                              style: AppTypography.monoXs.copyWith(
                                color: AppColors.brandTealBright,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    const SectionHeader(title: 'Clinical & Security Settings'),
                    _buildSettingsItem(
                      icon: Icons.favorite_border_rounded,
                      title: 'Cardiovascular Phenotype Baseline',
                      subtitle: 'Review baseline calibration records',
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    _buildSettingsItem(
                      icon: Icons.medication_outlined,
                      title: 'Active Medications & Dosage',
                      subtitle: 'Beta blockers, statins, antiarrhythmics',
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    _buildSettingsItem(
                      icon: Icons.shield_outlined,
                      title: 'Edge Privacy & Cryptography',
                      subtitle: 'On-device differential privacy and storage',
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    _buildSettingsItem(
                      icon: Icons.contact_emergency_outlined,
                      title: 'Emergency Contacts & Dispatch',
                      subtitle: 'Designated cardiologists and family proxies',
                    ),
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

  Widget _buildSettingsItem({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Row(
        children: [
          Icon(icon, color: AppColors.textSecondary, size: 20),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTypography.bodySmallBold.copyWith(
                    color: AppColors.textPrimary,
                  ),
                ),
                Text(
                  subtitle,
                  style: AppTypography.captionMedium.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: AppColors.textMuted, size: 20),
        ],
      ),
    );
  }
}
