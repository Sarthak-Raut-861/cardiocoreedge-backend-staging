import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/state/wearable_provider.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/secondary_button.dart';

class WearablePairingScreen extends ConsumerStatefulWidget {
  const WearablePairingScreen({super.key});

  @override
  ConsumerState<WearablePairingScreen> createState() => _WearablePairingScreenState();
}

class _WearablePairingScreenState extends ConsumerState<WearablePairingScreen> {
  String? _selectedId;
  bool _pairedSuccess = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(wearableProvider.notifier).scanDevices());
  }

  Future<void> _handlePair() async {
    final targetId = _selectedId;
    if (targetId == null) return;
    final success = await ref.read(wearableProvider.notifier).pairDevice(targetId);
    if (success && mounted) {
      setState(() => _pairedSuccess = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wearableState = ref.watch(wearableProvider);
    final devices = wearableState.availableDevices;
    if (_selectedId == null && devices.isNotEmpty) {
      _selectedId = devices.first.id;
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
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
                    // Step Badge
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.brandTeal.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
                      ),
                      child: Text(
                        'Step 8 of 8',
                        style: AppTypography.monoXs.copyWith(
                          color: AppColors.brandTealBright,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    Text(
                      'Connect Your Sensor',
                      style: AppTypography.headingXxl.copyWith(
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Connect your CardioCore band to start tracking your vitals.',
                      style: AppTypography.captionMedium.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Scan Status Banner
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: wearableState.isScanning
                                      ? AppColors.brandTealBright
                                      : AppColors.successGreen,
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Text(
                                wearableState.isScanning
                                    ? 'Searching for nearby devices...'
                                    : '${devices.length} sensors found',
                                style: AppTypography.captionMedium.copyWith(
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          if (wearableState.isScanning)
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brandTealBright),
                            )
                          else
                            InkWell(
                              onTap: () => ref.read(wearableProvider.notifier).scanDevices(),
                              child: Text(
                                'Scan Again',
                                style: AppTypography.tiny.copyWith(
                                  color: AppColors.brandTealBright,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Error / Empty Scan State Banner
                    if (wearableState.error != null) ...[
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        margin: const EdgeInsets.only(bottom: AppSpacing.md),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                          border: Border.all(color: AppColors.attentionAmber),
                        ),
                        child: Text(
                          wearableState.error!,
                          style: AppTypography.captionMedium.copyWith(color: AppColors.attentionAmber),
                        ),
                      ),
                    ],

                      // Discovered Devices List & Connected MTU Summary
                    if (_pairedSuccess && wearableState.isConnected)
                      Container(
                        margin: const EdgeInsets.only(bottom: AppSpacing.md),
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: AppColors.successGreen.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                          border: Border.all(
                            color: AppColors.successGreen.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          'Connected to ${wearableState.deviceName ?? "CardioCore-C3"} • '
                          'MTU ${wearableState.negotiatedMtu ?? "--"} bytes • '
                          'USB ECG testing must remain bench-only without human electrode contact.',
                          style: AppTypography.captionMedium.copyWith(
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),

                    ...devices.map((item) {
                      final isSelected = _selectedId == item.id;
                      final isConnected = _pairedSuccess && isSelected;

                      return InkWell(
                        onTap: () => setState(() => _selectedId = item.id),
                        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                          padding: const EdgeInsets.all(AppSpacing.md),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? AppColors.brandTeal.withValues(alpha: 0.1)
                                : AppColors.surface,
                            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                            border: Border.all(
                              color: isConnected
                                  ? AppColors.successGreen
                                  : (isSelected ? AppColors.brandTealBright : AppColors.borderSubtle),
                              width: isSelected ? 1.5 : 1.0,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceElevated,
                                  borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                                ),
                                child: const Center(
                                  child: Text('⌚', style: TextStyle(fontSize: 22)),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text(
                                          item.name,
                                          style: AppTypography.bodySmallBold.copyWith(
                                            color: AppColors.textPrimary,
                                            fontSize: 14,
                                          ),
                                        ),
                                        if (isConnected) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: AppColors.successGreen.withValues(alpha: 0.15),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              'CONNECTED',
                                              style: AppTypography.monoXs.copyWith(
                                                color: AppColors.successGreen,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      item.batteryLevel != null
                                          ? '🔋 ${item.batteryLevel}% Battery • 📶 ${item.signalQuality}'
                                          : '📶 ${item.signalQuality} • ${item.model}',
                                      style: AppTypography.captionMedium.copyWith(
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: AppSpacing.xl),
                  ],
                ),
              ),
            ),

            // Bottom Navigation Controls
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
                      title: _pairedSuccess ? 'Continue →' : 'Pair Sensor',
                      loading: wearableState.isPairing,
                      onPress: _pairedSuccess
                          ? () => context.push('/onboarding/baseline-calibration')
                          : (_selectedId != null ? _handlePair : null),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
