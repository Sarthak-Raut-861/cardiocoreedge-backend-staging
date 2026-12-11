import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.screenPadding,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: AppSpacing.md),
              // Step Badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.brandTeal.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
                ),
                child: Text(
                  'CardioCore',
                  style: AppTypography.monoXs.copyWith(
                    color: AppColors.brandTealBright,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),

              Text(
                'Know Your Normal',
                style: AppTypography.headingXxl.copyWith(
                  color: AppColors.textPrimary,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Cardiovascular health is personal. Instead of comparing you to generic averages, CardioCore learns what is normal for your unique body.',
                style: AppTypography.bodySmall.copyWith(
                  color: AppColors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: AppSpacing.xl),

              // 3 Core Value Pillars
              Expanded(
                child: ListView(
                  children: [
                    _buildPillarCard(
                      emoji: '💓',
                      iconBg: AppColors.brandTeal.withValues(alpha: 0.15),
                      title: 'Live Vitals Tracking',
                      description: 'Tracks resting heart rate, heart rate variability, and oxygen in real-time.',
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    _buildPillarCard(
                      emoji: '🧬',
                      iconBg: AppColors.twinViolet.withValues(alpha: 0.15),
                      title: 'Personalized Digital Twin',
                      description: 'Builds an adaptive cardiovascular model calibrated to your lifestyle and lab values.',
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    _buildPillarCard(
                      emoji: '📊',
                      iconBg: AppColors.dataCyan.withValues(alpha: 0.15),
                      title: 'Actionable Clinical Insights',
                      description: 'Clear explanations when your numbers shift, with verified doctor recommendations.',
                    ),
                  ],
                ),
              ),

              // Action Buttons
              AppButton(
                title: 'Get Started →',
                onPress: () => context.push('/onboarding/personal-info'),
              ),
              const SizedBox(height: AppSpacing.sm),
              Center(
                child: TextButton(
                  onPressed: () => context.go('/home'),
                  child: Text(
                    'Skip to Command Center',
                    style: AppTypography.captionMedium.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPillarCard({
    required String emoji,
    required Color iconBg,
    required String title,
    required String description,
  }) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
            ),
            child: Center(
              child: Text(
                emoji,
                style: const TextStyle(fontSize: 22),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTypography.bodySmallBold.copyWith(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: AppTypography.captionMedium.copyWith(
                    color: AppColors.textSecondary,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
