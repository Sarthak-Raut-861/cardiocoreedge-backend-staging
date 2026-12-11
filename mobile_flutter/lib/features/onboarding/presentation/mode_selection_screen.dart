import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/wearable_provider.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/secondary_button.dart';

/// Step 7 of 8 — Mode selection.
/// User chooses between Demo Mode (MockBleService) or
/// Wearable Mode (physical ESP32-S3 BLE).
class ModeSelectionScreen extends ConsumerStatefulWidget {
  const ModeSelectionScreen({super.key});

  @override
  ConsumerState<ModeSelectionScreen> createState() => _ModeSelectionScreenState();
}

class _ModeSelectionScreenState extends ConsumerState<ModeSelectionScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  late final Animation<double> _fadeAnim;
  late final Animation<Offset> _slideAnim;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _fadeAnim = CurvedAnimation(parent: _animController, curve: Curves.easeOutCubic);
    _slideAnim = Tween<Offset>(
      begin: const Offset(0, 0.06),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _animController, curve: Curves.easeOutCubic));
    _animController.forward();
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  void _selectMode(AppMode mode) {
    ref.read(appModeProvider.notifier).state = mode;
  }

  void _handleContinue() {
    final mode = ref.read(appModeProvider);
    if (mode.isDemo) {
      // Auto-connect MockBleService so telemetry flows immediately
      ref.read(wearableProvider.notifier).activateDemoMode();
      context.push('/onboarding/baseline-calibration');
    } else {
      context.push('/onboarding/wearable-pairing');
    }
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(appModeProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: FadeTransition(
          opacity: _fadeAnim,
          child: SlideTransition(
            position: _slideAnim,
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.screenPadding,
                      vertical: AppSpacing.md,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Step badge
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.brandTeal.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
                          ),
                          child: Text(
                            'Step 7 of 8',
                            style: AppTypography.monoXs.copyWith(
                              color: AppColors.brandTealBright,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Text(
                          'Choose Your Data Source',
                          style: AppTypography.headingXxl.copyWith(
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'CardioCore works with or without physical hardware. You can switch modes at any time from your profile.',
                          style: AppTypography.captionMedium.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.lg),

                        // ── Demo Mode Card ──────────────────────────────────
                        _ModeCard(
                          title: 'Demo Mode',
                          subtitle: 'Experience CardioCore with simulated cardiovascular data',
                          icon: Icons.science_rounded,
                          iconColor: AppColors.brandTealBright,
                          accentColor: AppColors.brandTeal,
                          isSelected: mode.isDemo,
                          onTap: () => _selectMode(AppMode.demo),
                          badge: 'NO HARDWARE NEEDED',
                          badgeColor: AppColors.brandTeal,
                          features: const [
                            _Feature(
                              icon: Icons.show_chart_rounded,
                              text: 'Realistic P-QRS-T ECG waveform at 250 Hz',
                            ),
                            _Feature(
                              icon: Icons.monitor_heart_rounded,
                              text: 'Simulated HR, HRV, SpO₂ & Motion',
                            ),
                            _Feature(
                              icon: Icons.bluetooth_disabled_rounded,
                              text: 'No Bluetooth required — works offline',
                            ),
                            _Feature(
                              icon: Icons.swap_horiz_rounded,
                              text: 'Switch to Wearable Mode anytime',
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.md),

                        // ── Wearable Mode Card ──────────────────────────────
                        _ModeCard(
                          title: 'Connect ESP32-C3',
                          subtitle: 'Live telemetry from your physical CardioCore wearable',
                          icon: Icons.sensors_rounded,
                          iconColor: const Color(0xFFFF6B6B),
                          accentColor: AppColors.crimsonBright,
                          isSelected: mode.isWearable,
                          onTap: () => _selectMode(AppMode.wearable),
                          badge: 'HARDWARE REQUIRED',
                          badgeColor: AppColors.crimsonBright,
                          features: const [
                            _Feature(
                              icon: Icons.bluetooth_rounded,
                              text: 'Pairs with CardioCore-C3 via BLE',
                            ),
                            _Feature(
                              icon: Icons.memory_rounded,
                              text: 'Real-time AD8232 ECG & MPU6050 IMU',
                            ),
                            _Feature(
                              icon: Icons.verified_rounded,
                              text: 'Lead-I ECG acquisition with lead-off detection',
                            ),
                            _Feature(
                              icon: Icons.wifi_tethering_rounded,
                              text: '250 Hz continuous streaming',
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.md),

                        // Disclaimer notice
                        Container(
                          padding: const EdgeInsets.all(AppSpacing.sm),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceSubtle,
                            borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: 16,
                                color: AppColors.textMuted,
                              ),
                              const SizedBox(width: AppSpacing.xs),
                              Expanded(
                                child: Text(
                                  'Demo Mode data is computer-generated for exploration only. '
                                  'It does not represent clinical measurements and must not be used for medical decisions.',
                                  style: AppTypography.tiny.copyWith(
                                    color: AppColors.textMuted,
                                    height: 1.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xl),
                      ],
                    ),
                  ),
                ),

                // Bottom navigation
                Container(
                  padding: const EdgeInsets.all(AppSpacing.screenPadding),
                  decoration: const BoxDecoration(
                    color: Color(0xFF090D18),
                    border: Border(top: BorderSide(color: AppColors.borderSubtle)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 1,
                        child: SecondaryButton(
                          title: '← Back',
                          onPress: () => context.pop(),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        flex: 2,
                        child: AppButton(
                          text: mode.isDemo ? 'Start Demo →' : 'Pair Sensor →',
                          onPressed: _handleContinue,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Private widgets ─────────────────────────────────────────────────────────

class _Feature {
  final IconData icon;
  final String text;
  const _Feature({required this.icon, required this.text});
}

class _ModeCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color iconColor;
  final Color accentColor;
  final bool isSelected;
  final VoidCallback onTap;
  final String badge;
  final Color badgeColor;
  final List<_Feature> features;

  const _ModeCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.iconColor,
    required this.accentColor,
    required this.isSelected,
    required this.onTap,
    required this.badge,
    required this.badgeColor,
    required this.features,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: isSelected
            ? accentColor.withValues(alpha: 0.07)
            : AppColors.surface,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(
          color: isSelected ? accentColor : AppColors.borderSubtle,
          width: isSelected ? 1.5 : 1.0,
        ),
        boxShadow: isSelected
            ? [
                BoxShadow(
                  color: accentColor.withValues(alpha: 0.15),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header row
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: accentColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                      ),
                      child: Icon(icon, color: iconColor, size: 22),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: AppTypography.bodySmallBold.copyWith(
                              color: AppColors.textPrimary,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: badgeColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              badge,
                              style: AppTypography.monoXs.copyWith(
                                color: badgeColor,
                                fontWeight: FontWeight.bold,
                                fontSize: 9,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isSelected ? accentColor : Colors.transparent,
                        border: Border.all(
                          color: isSelected ? accentColor : AppColors.borderSubtle,
                          width: 2,
                        ),
                      ),
                      child: isSelected
                          ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
                          : null,
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  subtitle,
                  style: AppTypography.captionMedium.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                const Divider(color: AppColors.borderSubtle, height: 1),
                const SizedBox(height: AppSpacing.sm),
                // Feature list
                ...features.map((f) => Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          Icon(f.icon, size: 14, color: iconColor.withValues(alpha: 0.8)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              f.text,
                              style: AppTypography.tiny.copyWith(
                                color: AppColors.textSecondary,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
