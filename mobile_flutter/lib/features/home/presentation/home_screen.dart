import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/ble/ble_models.dart';
import '../../../core/models/health_models.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/backend_sync_provider.dart';
import '../../../core/state/ble_provider.dart';
import '../../../core/state/digital_twin_provider.dart';
import '../../../core/state/health_provider.dart';
import '../../../core/state/wearable_provider.dart';
import '../../../core/widgets/alert_banner.dart';
import '../../../core/widgets/demo_mode_banner.dart';
import '../../../core/widgets/insight_card.dart';
import '../../../core/widgets/status_card.dart';

/// CardioCore Home — primary overview dashboard.
///
/// Design principles (Phase 5.1):
/// - Overview only — no feature dump
/// - Scannable in 2–3 seconds
/// - Cardiovascular status is the visual hero
/// - Compact metrics grid, one insight, twin summary link
/// - No emoji icons in the content area
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({
    super.key,
    this.onNavigateToTab,
  });

  final void Function(int tabIndex)? onNavigateToTab;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with SingleTickerProviderStateMixin {
  final DigitalTwin _twin = MockHealthData.twin;
  final ClinicalAlert _activeAlert = MockHealthData.sampleAlert;
  final ClinicalInsight _topInsight = MockHealthData.sampleInsight;

  bool _isAlertDismissed = false;
  late AnimationController _animController;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOut,
    );
    _animController.forward();
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  void _goToTab(int index) {
    if (widget.onNavigateToTab != null) {
      widget.onNavigateToTab!(index);
    } else {
      switch (index) {
        case 1:
          context.go('/health');
        case 2:
          context.go('/twin');
        case 3:
          context.go('/appointments');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final wearable = ref.watch(wearableProvider);
    final metrics = ref.watch(healthProvider).metrics;
    final sync = ref.watch(backendSyncProvider);
    final twinState = ref.watch(digitalTwinProvider);
    final diag = ref.watch(wearableDiagnosticsProvider).valueOrNull ??
        const WearableDiagnostics();
    final isDemo = ref.watch(appModeProvider).isDemo;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.brandTealBright,
          backgroundColor: AppColors.surface,
          onRefresh: () async {
            await Future.delayed(const Duration(milliseconds: 500));
            if (mounted) {
              _animController.reset();
              _animController.forward();
              setState(() {});
            }
          },
          child: FadeTransition(
            opacity: _fadeAnimation,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                // ── Header ──────────────────────────────────────────────
                SliverToBoxAdapter(
                  child: _buildHeader(wearable, isDemo),
                ),

                // ── Content ─────────────────────────────────────────────
                SliverPadding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.screenPadding,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      const SizedBox(height: AppSpacing.md),

                      // Alert (Demo-only simulated alert or live wearable lead-off fault)
                      if (isDemo && !_isAlertDismissed) ...[
                        AlertBanner(
                          level: _activeAlert.level,
                          title: _activeAlert.title,
                          message: _activeAlert.message,
                          actionLabel: 'View ECG',
                          onAction: () => context.push('/ecg'),
                          onDismiss: () =>
                              setState(() => _isAlertDismissed = true),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ] else if (!isDemo && (metrics.isLeadOff || metrics.isSaturated)) ...[
                        AlertBanner(
                          level: metrics.isLeadOff ? AlertLevel.urgent : AlertLevel.attention,
                          title: metrics.isLeadOff
                              ? 'ECG Lead-Off Detected'
                              : 'ECG ADC Saturation',
                          message: metrics.isLeadOff
                              ? 'Electrodes are disconnected (LO+/LO- HIGH). Samples are invalid for physiological analysis.'
                              : 'AD8232 output hit 12-bit rail limits. Check electrode seating or simulator level.',
                          actionLabel: 'Open ECG',
                          onAction: () => context.push('/ecg'),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],

                      // ── Hero Card: Demo Digital Twin OR Physical Wearable Hardware Card ──
                      if (isDemo)
                        StatusCard(
                          score: _twin.currentState.cvStateScore,
                          stateLabel: _twin.currentState.cvStateLabel,
                          trajectory: _twin.currentState.dailyTrajectory,
                          wearableConnected: wearable.isConnected,
                          wearableStatus: WearableLiveStatus.live,
                          batteryLevel: wearable.batteryLevel,
                          lastUpdated: wearable.device?.lastSyncTime ?? 'Now',
                        )
                      else
                        _buildWearableHeroCard(context, wearable, diag),
                      const SizedBox(height: AppSpacing.lg),

                      // ── Today's Metrics (compact grid) ───────────────
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _sectionLabel(
                            isDemo ? "TODAY'S VITALS" : 'LIVE WEARABLE TELEMETRY',
                          ),
                          if (isDemo)
                            Text(
                              'DEMO DATA',
                              style: AppTypography.monoXs.copyWith(
                                color: AppColors.warningAmber,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      _buildMetricsGrid(metrics, diag, isDemo),
                      const SizedBox(height: AppSpacing.lg),

                      if (isDemo) ...[
                        // ── Latest Insight (Demo) ────────────────────────
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _sectionLabel('LATEST INSIGHT (DEMO)'),
                            GestureDetector(
                              onTap: () => _goToTab(2),
                              child: Text(
                                'All insights',
                                style: AppTypography.tiny.copyWith(
                                  color: AppColors.brandTealBright,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        InsightCard(insight: _topInsight),
                        const SizedBox(height: AppSpacing.lg),

                        // ── Digital Twin Summary link ───────────────────
                        _buildTwinSummaryRow(),
                      ] else ...[
                        _buildDiagnosticsShortcut(context, wearable, diag, sync, twinState),
                      ],
                      const SizedBox(height: AppSpacing.xxl),
                    ]),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWearableHeroCard(
    BuildContext context,
    WearableState wearable,
    WearableDiagnostics diag,
  ) {
    final color = wearable.isConnected
        ? AppColors.brandTealBright
        : (wearable.isReconnecting ? AppColors.dataCyanBright : AppColors.textMuted);
    final mtu = wearable.negotiatedMtu ?? diag.negotiatedMtu;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.radiusLg,
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                wearable.isConnected
                    ? (wearable.deviceName ?? 'CardioCore-C3')
                    : (wearable.isReconnecting
                        ? 'Reconnecting to CardioCore-C3...'
                        : 'ESP32-C3 Not Connected'),
                style: AppTypography.headingMd.copyWith(color: AppColors.textPrimary),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  wearable.isConnected
                      ? 'LIVE HARDWARE'
                      : (wearable.isReconnecting ? 'RECONNECTING' : 'OFFLINE'),
                  style: AppTypography.monoXs.copyWith(
                    color: color,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            wearable.isConnected
                ? 'ECG ${diag.ecgPacketsPerSec} pkt/s (${diag.ecgSamplesPerSec} Hz) • Motion ${diag.motionPacketsPerSec} pkt/s • MTU ${mtu ?? "--"}'
                : 'Pair your CardioCore-C3 wearable to stream 250 Hz AD8232 ECG and 5 Hz MPU6050 motion telemetry.',
            style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => context.push(
                    wearable.isConnected
                        ? '/ecg'
                        : '/onboarding/wearable-pairing',
                  ),
                  icon: Icon(
                    wearable.isConnected
                        ? Icons.monitor_heart_outlined
                        : Icons.bluetooth_searching_rounded,
                    size: 16,
                  ),
                  label: Text(wearable.isConnected ? 'Live ECG' : 'Pair ESP32-C3'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => context.push('/profile/device'),
                  icon: const Icon(Icons.troubleshoot_rounded, size: 16),
                  label: const Text('Diagnostics'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDiagnosticsShortcut(
    BuildContext context,
    WearableState wearable,
    WearableDiagnostics diag,
    BackendSyncState sync,
    DigitalTwinState twinState,
  ) {
    return GestureDetector(
      onTap: () => context.push('/profile/device'),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          border: Border.all(color: AppColors.borderSubtle),
        ),
        child: Row(
          children: [
            const Icon(Icons.sensors_rounded, color: AppColors.brandTealBright, size: 22),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'BLE & Backend Sync Diagnostics',
                    style: AppTypography.bodySmallBold.copyWith(color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Gaps: ${diag.ecgSequenceGaps} • Pending: ${sync.pendingCount} • Sent: ${sync.uploadedBatches} • Twin: ${twinState.sufficiencyStatus}',
                    style: AppTypography.tiny.copyWith(color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.textFaint, size: 18),
          ],
        ),
      ),
    );
  }

  // ── Header ──────────────────────────────────────────────────────────────

  Widget _buildHeader(WearableState wearable, bool isDemo) {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenPadding,
        AppSpacing.sm,
        AppSpacing.screenPadding,
        AppSpacing.md,
      ),
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(
          bottom: BorderSide(color: AppColors.borderSubtle, width: 0.5),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Brand pulse dot
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              color: AppColors.brandCrimson,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'CardioCore',
                  style: AppTypography.headingLg.copyWith(
                    color: AppColors.textPrimary,
                  ),
                ),
                Text(
                  'Cardiovascular Command Center',
                  style: AppTypography.tiny.copyWith(color: AppColors.textMuted),
                ),
              ],
            ),
          ),
          // Status pills
          Row(
            children: [
              if (isDemo)
                const DemoModeBanner(compact: true)
              else
                _wearablePill(wearable),
              const SizedBox(width: AppSpacing.sm),
              const Icon(
                Icons.notifications_none_rounded,
                color: AppColors.textMuted,
                size: 22,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _wearablePill(WearableState wearable) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
        border: Border.all(
          color: wearable.isConnected
              ? AppColors.brandTeal.withValues(alpha: 0.3)
              : AppColors.borderSubtle,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: wearable.isConnected
                  ? AppColors.brandTealBright
                  : AppColors.textFaint,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            wearable.isConnected
                ? (wearable.batteryLevel != null ? '${wearable.batteryLevel}%' : 'BLE Live')
                : 'Offline',
            style: AppTypography.tiny.copyWith(
              color: wearable.isConnected
                  ? AppColors.textPrimary
                  : AppColors.textFaint,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  // ── Section label ────────────────────────────────────────────────────────

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: AppTypography.sectionHeader.copyWith(
        color: AppColors.textFaint,
      ),
    );
  }

  // ── Metrics grid ─────────────────────────────────────────────────────────

  Widget _buildMetricsGrid(
    HealthMetricsModel metrics,
    WearableDiagnostics diag,
    bool isDemo,
  ) {
    return Row(
      children: [
        Expanded(
          child: _metricTile(
            'Heart Rate',
            metrics.heartRate?.toString() ?? '--',
            metrics.heartRate != null ? 'bpm' : (isDemo ? 'bpm' : 'Phase E'),
            metrics.heartRate != null ? AppColors.dataCyanBright : AppColors.textMuted,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: _metricTile(
            'HRV',
            metrics.hrv?.toString() ?? '--',
            metrics.hrv != null ? 'ms' : (isDemo ? 'ms' : 'Phase E'),
            metrics.hrv != null ? AppColors.brandTealBright : AppColors.textMuted,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: _metricTile(
            'SpO₂',
            metrics.spo2?.toString() ?? '--',
            metrics.spo2 != null ? '%' : 'Disabled',
            metrics.spo2 != null ? AppColors.successGreen : AppColors.textMuted,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: _metricTile(
            'Motion',
            metrics.activityLevel ?? '--',
            diag.accelMagnitudeMg != null
                ? '${diag.accelMagnitudeMg}mg'
                : (metrics.motionIndex != null
                    ? '${metrics.motionIndex!.toStringAsFixed(2)}g'
                    : 'IMU'),
            AppColors.dataCyanBright,
          ),
        ),
      ],
    );
  }

  Widget _metricTile(String label, String value, String unit, Color color) {
    return GestureDetector(
      onTap: () => _goToTab(1),
      child: Container(
        padding: const EdgeInsets.symmetric(
          vertical: AppSpacing.md,
          horizontal: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          border: Border.all(color: AppColors.borderSubtle),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: AppTypography.headingMd.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
                fontSize: 17,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              unit,
              style: AppTypography.tiny.copyWith(color: color.withValues(alpha: 0.7)),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: AppTypography.tiny.copyWith(color: AppColors.textMuted),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  // ── Digital Twin summary row ──────────────────────────────────────────────

  Widget _buildTwinSummaryRow() {
    return GestureDetector(
      onTap: () => _goToTab(2),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: AppColors.twinViolet.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          border: Border.all(
            color: AppColors.twinViolet.withValues(alpha: 0.2),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.twinViolet.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
              ),
              child: const Icon(
                Icons.account_tree_rounded,
                color: AppColors.twinVioletBright,
                size: 20,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Digital Twin',
                    style: AppTypography.bodySmallBold.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${_twin.currentState.cvStateLabel} · ${_twin.currentState.cvStateScore}/100',
                    style: AppTypography.tiny.copyWith(
                      color: AppColors.twinVioletBright,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppColors.textFaint,
              size: 18,
            ),
          ],
        ),
      ),
    );
  }
}
