import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/wearable_provider.dart';
import '../../../core/widgets/app_button.dart';

/// Splash entry screen — CardioCore brand identity.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _fadeAnimation;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );

    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );

    _scaleAnimation = Tween<double>(begin: 0.92, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
    );

    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _launchDemoMode() async {
    // Set mode to demo and auto-connect MockBleService
    ref.read(appModeProvider.notifier).state = AppMode.demo;
    await ref.read(wearableProvider.notifier).activateDemoMode();
    if (mounted) context.go('/home');
  }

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
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Spacer(),
              // Animated Brand Logo Beacon
              FadeTransition(
                opacity: _fadeAnimation,
                child: ScaleTransition(
                  scale: _scaleAnimation,
                  child: Column(
                    children: [
                      Container(
                        width: 96,
                        height: 96,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.surface,
                          border: Border.all(
                            color: AppColors.brandTeal.withValues(alpha: 0.35),
                            width: 2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.brandTeal.withValues(alpha: 0.2),
                              blurRadius: 32,
                              spreadRadius: 4,
                            ),
                          ],
                        ),
                        child: Center(
                          child: Icon(
                            Icons.favorite_rounded,
                            color: AppColors.crimsonBright,
                            size: 48,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      Text(
                        'CardioCore',
                        style: AppTypography.display.copyWith(
                          color: AppColors.textPrimary,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        'Cardiovascular Command Center',
                        style: AppTypography.captionMedium.copyWith(
                          color: AppColors.brandTealBright,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'Edge AI Telemetry & Hemodynamic Digital Twin',
                        textAlign: TextAlign.center,
                        style: AppTypography.bodySmall.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              // Primary CTA — Demo Mode (no hardware needed)
              AppButton(
                text: 'Try Demo Mode',
                icon: Icons.science_rounded,
                onPressed: _launchDemoMode,
              ),
              const SizedBox(height: AppSpacing.sm),
              // Onboarding pipeline for full setup
              AppButton(
                text: 'Setup & Pair Sensor',
                variant: AppButtonVariant.outline,
                icon: Icons.arrow_forward_rounded,
                onPressed: () => context.go('/onboarding'),
              ),
              const SizedBox(height: AppSpacing.sm),
              // Quick skip to dashboard (returning users)
              TextButton(
                onPressed: () => context.go('/home'),
                child: Text(
                  'Open Dashboard →',
                  style: AppTypography.captionMedium.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'CardioCore Edge • Phase 5 Production Build',
                style: AppTypography.monoXs.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
          ),
        ),
      ),
    );
  }
}
