import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/state/alert_provider.dart';
import '../../../core/state/wearable_provider.dart';
import '../../../core/widgets/cardio_header.dart';
import 'activity_screen.dart';
import 'ecg_archive_view.dart';
import 'live_health_view.dart';
import 'trends_screen.dart';

enum HealthTab {
  live,
  trends,
  ecg,
  activity,
}

class HealthScreen extends ConsumerStatefulWidget {
  const HealthScreen({super.key});

  @override
  ConsumerState<HealthScreen> createState() => _HealthScreenState();
}

class _HealthScreenState extends ConsumerState<HealthScreen> {
  HealthTab _activeTab = HealthTab.live;

  @override
  Widget build(BuildContext context) {
    final wearable = ref.watch(wearableProvider).device;
    final unreadAlerts = ref.watch(alertProvider).unreadCount;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            CardioHeader(
              title: 'CardioCore Health',
              wearableConnected: wearable?.isConnected ?? false,
              batteryLevel: wearable?.batteryLevel,
              unreadAlertsCount: unreadAlerts,
            ),

            // 4 Segmented Tab Selector
            Container(
              margin: const EdgeInsets.symmetric(
                horizontal: AppSpacing.screenPadding,
                vertical: AppSpacing.xs,
              ),
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: AppColors.surfaceSubtle,
                borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: Row(
                children: [
                  _buildTabButton('LIVE', HealthTab.live),
                  _buildTabButton('TRENDS', HealthTab.trends),
                  _buildTabButton('ECG', HealthTab.ecg),
                  _buildTabButton('ACTIVITY', HealthTab.activity),
                ],
              ),
            ),

            // Tab Content
            Expanded(
              child: IndexedStack(
                index: _activeTab.index,
                children: const [
                  LiveHealthView(),
                  TrendsScreen(),
                  EcgArchiveView(),
                  ActivityScreen(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabButton(String label, HealthTab tab) {
    final isActive = _activeTab == tab;

    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _activeTab = tab),
        borderRadius: BorderRadius.circular(AppSpacing.radiusXs),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isActive ? AppColors.surfaceElevated : Colors.transparent,
            borderRadius: BorderRadius.circular(AppSpacing.radiusXs),
          ),
          child: Center(
            child: Text(
              label,
              style: AppTypography.tiny.copyWith(
                fontWeight: isActive ? FontWeight.bold : FontWeight.w600,
                color: isActive ? AppColors.brandTealBright : AppColors.textMuted,
                letterSpacing: 0.5,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
