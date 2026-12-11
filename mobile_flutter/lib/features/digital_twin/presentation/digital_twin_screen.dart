import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/widgets/cardio_header.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/backend_sync_provider.dart';
import '../../../core/state/digital_twin_provider.dart';
import '../../../core/state/wearable_provider.dart';
import '../../../core/state/alert_provider.dart';

class DigitalTwinScreen extends ConsumerStatefulWidget {
  const DigitalTwinScreen({super.key});

  @override
  ConsumerState<DigitalTwinScreen> createState() => _DigitalTwinScreenState();
}

class _DigitalTwinScreenState extends ConsumerState<DigitalTwinScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _animController;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _scaleAnimation = Tween<double>(begin: 1.0, end: 1.05).animate(
      CurvedAnimation(parent: _animController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDemo = ref.watch(appModeProvider).isDemo;
    final twin = ref.watch(digitalTwinProvider);
    final sync = ref.watch(backendSyncProvider);
    final wearable = ref.watch(wearableProvider);
    final alertState = ref.watch(alertProvider);

    final isCalibrated = twin.isCalibrated;
    final samples = twin.collectedSamples;
    final warmup = twin.warmupRequired;

    if (!isDemo) {
      return _buildWearableTwinScaffold(
        context,
        twin: twin,
        sync: sync,
        wearable: wearable,
        unreadCount: alertState.unreadCount,
      );
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            CardioHeader(
              title: 'Digital Twin',
              subtitle: 'Biophysical Hemodynamic Engine',
              wearableConnected: wearable.isConnected,
              batteryLevel: wearable.batteryLevel,
              unreadAlertsCount: alertState.unreadCount,
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  await Future.delayed(const Duration(milliseconds: 800));
                  ref.read(digitalTwinProvider.notifier).refreshTwin();
                },
                color: AppColors.twinVioletBright,
                backgroundColor: AppColors.surfaceElevated,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Status & Freshness bar
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: const BoxDecoration(
                                    color: AppColors.successGreen,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'CONTINUOUS SYNC • ${twin.freshness}',
                                  style: AppTypography.caption.copyWith(
                                    color: AppColors.successGreen,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 10,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              'Synced just now',
                              style: AppTypography.caption.copyWith(
                                color: AppColors.textMuted,
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),

                      // Core Twin Hero Card
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.lg),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                          border: Border.all(
                            color: AppColors.twinViolet.withValues(alpha: 0.4),
                            width: 1.5,
                          ),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              AppColors.surface,
                              AppColors.twinViolet.withValues(alpha: 0.12),
                            ],
                          ),
                        ),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.twinViolet.withValues(alpha: 0.2),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: const BoxDecoration(
                                          color: AppColors.twinVioletBright,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'PERSONAL DIGITAL TWIN',
                                        style: AppTypography.label.copyWith(
                                          fontSize: 9,
                                          color: AppColors.twinVioletBright,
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
                                    color: isCalibrated
                                        ? AppColors.successGreen.withValues(alpha: 0.15)
                                        : AppColors.attentionAmber.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    isCalibrated
                                        ? 'BASELINE READY'
                                        : 'CALIBRATING ($samples/$warmup)',
                                    style: AppTypography.caption.copyWith(
                                      color: isCalibrated
                                          ? AppColors.successGreen
                                          : AppColors.attentionAmber,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 9,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.lg),

                            // Breathing Score Center
                            ScaleTransition(
                              scale: _scaleAnimation,
                              child: Container(
                                width: 120,
                                height: 120,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: AppColors.surfaceSubtle,
                                  border: Border.all(
                                    color: AppColors.twinVioletBright.withValues(alpha: 0.6),
                                    width: 2,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: AppColors.twinViolet.withValues(alpha: 0.25),
                                      blurRadius: 18,
                                      spreadRadius: 2,
                                    ),
                                  ],
                                ),
                                alignment: Alignment.center,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      '${twin.cvScore}',
                                      style: AppTypography.heading1.copyWith(
                                        fontSize: 38,
                                        color: AppColors.twinVioletBright,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    Text(
                                      '/100',
                                      style: AppTypography.caption.copyWith(
                                        color: AppColors.textMuted,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.md),
                            Text(
                              'Cardiovascular Adaptation Score',
                              style: AppTypography.bodySmall.copyWith(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.lg),

                            // Risk Overview Row
                            Container(
                              padding: const EdgeInsets.all(AppSpacing.md),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceSubtle,
                                borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('ESTIMATED CVD RISK', style: AppTypography.label.copyWith(fontSize: 8)),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${(twin.riskScore * 100).toStringAsFixed(0)}%',
                                          style: AppTypography.bodySmall.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.brandTealBright,
                                          ),
                                        ),
                                        Text(
                                          twin.riskCategory,
                                          style: AppTypography.caption.copyWith(
                                            color: AppColors.brandTealBright,
                                            fontSize: 9,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(width: 1, height: 32, color: AppColors.borderSubtle),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.only(left: 8),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('THROMBOSIS (CTR)', style: AppTypography.label.copyWith(fontSize: 8)),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${(twin.thrombosisRisk * 100).toStringAsFixed(0)}%',
                                            style: AppTypography.bodySmall.copyWith(
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                          Text('Index', style: AppTypography.caption.copyWith(color: AppColors.textMuted, fontSize: 9)),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Container(width: 1, height: 32, color: AppColors.borderSubtle),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.only(left: 8),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('TRAJECTORY', style: AppTypography.label.copyWith(fontSize: 8)),
                                          const SizedBox(height: 2),
                                          Text(
                                            twin.trajectory,
                                            style: AppTypography.bodySmall.copyWith(
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.successGreen,
                                            ),
                                          ),
                                          Text('Trend', style: AppTypography.caption.copyWith(color: AppColors.textMuted, fontSize: 9)),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),

                      // What-if Simulation Scenarios
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'SIMULATE WHAT-IF SCENARIOS:',
                              style: AppTypography.label.copyWith(fontSize: 9),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            Row(
                              children: [
                                _buildScenarioPill(
                                  label: 'Stable Baseline',
                                  scenario: 'stable',
                                  activeScenario: twin.selectedScenario,
                                ),
                                const SizedBox(width: 8),
                                _buildScenarioPill(
                                  label: 'Improving Regimen',
                                  scenario: 'improving',
                                  activeScenario: twin.selectedScenario,
                                ),
                                const SizedBox(width: 8),
                                _buildScenarioPill(
                                  label: 'Drift / Stress',
                                  scenario: 'declining',
                                  activeScenario: twin.selectedScenario,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),

                      // Secondary screen navigation buttons
                      Text(
                        'TWIN SUBSYSTEMS & DIAGNOSTICS',
                        style: AppTypography.label.copyWith(fontSize: 10),
                      ),
                      const SizedBox(height: AppSpacing.sm),

                      _buildNavTile(
                        icon: '🎯',
                        title: 'Personal Learned Baseline',
                        subtitle: 'Learned normal Welford distribution & calibration',
                        route: '/twin/baseline',
                      ),
                      _buildNavTile(
                        icon: '💡',
                        title: 'Cardiovascular Twin Insights',
                        subtitle: 'Multi-sensor physiological drift explanations',
                        route: '/twin/insights',
                      ),
                      _buildNavTile(
                        icon: '🧬',
                        title: 'Cardiovascular Profile',
                        subtitle: 'Lipid panel, medical history & atherogenic risk',
                        route: '/twin/profile',
                      ),
                      const SizedBox(height: AppSpacing.xl),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScenarioPill({
    required String label,
    required String scenario,
    required String activeScenario,
  }) {
    final isSelected = activeScenario == scenario;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          ref.read(digitalTwinProvider.notifier).setScenario(scenario);
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.twinViolet.withValues(alpha: 0.2) : AppColors.surfaceSubtle,
            borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
            border: Border.all(
              color: isSelected ? AppColors.twinVioletBright : AppColors.borderSubtle,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: AppTypography.caption.copyWith(
              fontSize: 10,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              color: isSelected ? AppColors.twinVioletBright : AppColors.textMuted,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }

  Widget _buildNavTile({
    required String icon,
    required String title,
    required String subtitle,
    required String route,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.xs),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
        border: Border.all(color: AppColors.border),
      ),
      child: Material(
        color: Colors.transparent,
        child: ListTile(
          leading: Text(icon, style: const TextStyle(fontSize: 22)),
          title: Text(
            title,
            style: AppTypography.bodySmall.copyWith(
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          subtitle: Text(
            subtitle,
            style: AppTypography.caption.copyWith(
              color: AppColors.textMuted,
              fontSize: 11,
            ),
          ),
          trailing: const Icon(
            Icons.arrow_forward_ios,
            size: 14,
            color: AppColors.textMuted,
          ),
          onTap: () => context.push(route),
        ),
      ),
    );
  }

  Widget _buildWearableTwinScaffold(
    BuildContext context, {
    required DigitalTwinState twin,
    required BackendSyncState sync,
    required WearableState wearable,
    required int unreadCount,
  }) {
    final prov = twin.factorProvenance;
    final ch = twin.baselineChannels;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            CardioHeader(
              title: 'Digital Twin',
              subtitle: 'Wearable Baseline & Backend Sync',
              wearableConnected: wearable.isConnected,
              batteryLevel: wearable.batteryLevel,
              unreadAlertsCount: unreadCount,
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  await ref.read(backendSyncProvider.notifier).syncNow();
                  await ref.read(digitalTwinProvider.notifier).syncFromBackend();
                },
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Backend Sync Status Card
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  sync.isAuthenticated && sync.isBackendReachable
                                      ? 'BACKEND CONNECTED'
                                      : 'BACKEND SYNC CONFIG REQUIRED',
                                  style: AppTypography.monoXs.copyWith(
                                    color: sync.isBackendReachable
                                        ? AppColors.successGreen
                                        : AppColors.attentionAmber,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  'Pending: ${sync.pendingCount} • Sent: ${sync.uploadedBatches}',
                                  style: AppTypography.monoXs.copyWith(color: AppColors.textMuted),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () => ref.read(digitalTwinProvider.notifier).assimilateNow(),
                                    child: Text(twin.isLoadingRemote ? 'Syncing...' : 'Assimilate & Refresh'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () => context.push('/profile/settings'),
                                    child: const Text('Backend Settings'),
                                  ),
                                ),
                              ],
                            ),
                            if (twin.error != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                twin.error!,
                                style: AppTypography.caption.copyWith(color: AppColors.attentionAmber),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),

                      // Honest Digital Twin Sufficiency State
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                          border: Border.all(
                            color: twin.capableOfBiomarkers
                                ? AppColors.brandTeal.withValues(alpha: 0.4)
                                : AppColors.attentionAmber.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'DIGITAL TWIN SUFFICIENCY: ${twin.sufficiencyStatus}',
                              style: AppTypography.monoXs.copyWith(
                                color: twin.capableOfBiomarkers
                                    ? AppColors.brandTealBright
                                    : AppColors.attentionAmber,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              twin.capableOfBiomarkers && twin.twin != null
                                  ? 'Adaptation Score: ${twin.cvScore}/100 (${twin.riskCategory})'
                                  : 'Cardiovascular Risk & Biomarkers: Unavailable (--)',
                              style: AppTypography.heading2.copyWith(color: AppColors.textPrimary),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              twin.sufficiencyReason,
                              style: AppTypography.caption.copyWith(
                                color: AppColors.textSecondary,
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Factor Registry: ${prov['active_factors'] ?? 70} active + ${prov['retired_factors'] ?? 2} retired (${(prov['retired_ids'] as List?)?.join(", ") ?? "F34, F35"})',
                              style: AppTypography.monoXs.copyWith(color: AppColors.textMuted),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),

                      // PersonalBaselineTracker Progress
                      Text('PERSONAL BASELINE TRACKER', style: AppTypography.label.copyWith(fontSize: 10)),
                      const SizedBox(height: AppSpacing.xs),
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          children: [
                            for (final key in [
                              'motion_index',
                              'accel_magnitude_mg',
                              'resting_heart_rate',
                              'hrv_rmssd',
                              'spo2',
                              'ecg_amplitude_range',
                            ])
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(key, style: AppTypography.caption.copyWith(color: AppColors.textSecondary)),
                                    Text(
                                      ch[key] != null
                                          ? '${ch[key]!['status']} (n=${ch[key]!['n']}/${twin.warmupRequired}${ch[key]!['mean'] != null ? " • μ=${ch[key]!['mean']}" : ""})'
                                          : 'INSUFFICIENT_DATA (n=0/${twin.warmupRequired})',
                                      style: AppTypography.monoXs.copyWith(color: AppColors.textPrimary),
                                    ),
                                  ],
                                ),
                              ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton(
                                onPressed: () =>
                                    ref.read(digitalTwinProvider.notifier).resetWearableBaseline(),
                                child: const Text('Reset Wearable Baseline'),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),

                      // Phase H: Laboratory Biomarkers, Anomalies & Explainability
                      _buildPhaseHIntelligenceSection(context, twin),
                      const SizedBox(height: AppSpacing.md),

                      // Recent Uploaded Backend Telemetry History
                      Text('RECENT BACKEND BATCHES (${sync.recentStoredBatches.length})',
                          style: AppTypography.label.copyWith(fontSize: 10)),
                      const SizedBox(height: AppSpacing.xs),
                      if (sync.recentStoredBatches.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(AppSpacing.md),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Text(
                            'No uploaded wearable batches fetched yet. Pull down or tap Assimilate & Refresh once connected.',
                            style: AppTypography.caption.copyWith(color: AppColors.textMuted),
                          ),
                        )
                      else
                        ...sync.recentStoredBatches.take(5).map(
                              (b) => Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppColors.surface,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: AppColors.borderSubtle),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      'Seq #${b['sequence_number']} • ${b['sample_count']} ECG (${b['ecg_unit'] ?? 'adc_counts'})',
                                      style: AppTypography.monoXs.copyWith(color: AppColors.textPrimary),
                                    ),
                                    Text(
                                      b['is_lead_off'] == true
                                          ? 'LEAD-OFF'
                                          : (b['signal_quality'] ?? 'UNKNOWN').toString(),
                                      style: AppTypography.monoXs.copyWith(
                                        color: b['is_lead_off'] == true
                                            ? AppColors.urgentRed
                                            : AppColors.brandTealBright,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPhaseHIntelligenceSection(BuildContext context, DigitalTwinState twin) {
    final intel = twin.phaseHIntelligence;
    final labSummary = intel['lab_biomarker_panel'] is Map
        ? Map<String, dynamic>.from(intel['lab_biomarker_panel'] as Map)
        : <String, dynamic>{};
    final labPanel = labSummary['panel'] is Map
        ? Map<String, dynamic>.from(labSummary['panel'] as Map)
        : <String, dynamic>{};
    final enteredCount = (labSummary['entered_count'] as num?)?.toInt() ?? 0;
    final totalSupported = (labSummary['total_supported'] as num?)?.toInt() ?? 12;

    final anomaliesObj = intel['anomalies'] is Map
        ? Map<String, dynamic>.from(intel['anomalies'] as Map)
        : <String, dynamic>{};
    final recentAnoms = (anomaliesObj['recent'] as List?) ?? const [];

    final explainability = intel['explainability'] is Map
        ? Map<String, dynamic>.from(intel['explainability'] as Map)
        : <String, dynamic>{};
    final narrative = (explainability['narrative'] ?? '').toString();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'LAB BIOMARKERS ($enteredCount/$totalSupported ENTERED)',
              style: AppTypography.label.copyWith(fontSize: 10),
            ),
            TextButton(
              onPressed: () => _showRecordLabDialog(context),
              child: const Text('+ Record Lab'),
            ),
          ],
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
            border: Border.all(color: AppColors.border),
          ),
          child: labPanel.isEmpty
              ? Text(
                  'Tap Assimilate & Refresh to load source-isolated clinical laboratory biomarker records.',
                  style: AppTypography.caption.copyWith(color: AppColors.textMuted),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final key in [
                      'total_cholesterol',
                      'ldl_cholesterol',
                      'hdl_cholesterol',
                      'triglycerides',
                      'fasting_glucose',
                      'hba1c',
                      'systolic_bp',
                      'diastolic_bp',
                    ])
                      if (labPanel[key] is Map)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  (labPanel[key]['label'] ?? key).toString(),
                                  style: AppTypography.caption.copyWith(color: AppColors.textSecondary),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text(
                                labPanel[key]['value'] != null
                                    ? '${labPanel[key]['value']} ${labPanel[key]['unit']} (${labPanel[key]['abnormal_flag']})'
                                    : 'null (${labPanel[key]['unit']})',
                                style: AppTypography.monoXs.copyWith(
                                  color: labPanel[key]['value'] != null
                                      ? AppColors.brandTealBright
                                      : AppColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                  ],
                ),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          'ANOMALIES (${recentAnoms.length}) & EXPLAINABILITY',
          style: AppTypography.label.copyWith(fontSize: 10),
        ),
        const SizedBox(height: AppSpacing.xs),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                narrative.isNotEmpty
                    ? narrative
                    : 'Rule-based factor attribution awaits profile or clinical laboratory entries; hardware baselines remain gated.',
                style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
              ),
              if (recentAnoms.isNotEmpty) ...[
                const SizedBox(height: 8),
                ...recentAnoms.take(3).map((a) {
                  final m = Map<String, dynamic>.from(a as Map);
                  return Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '[${(m['domain'] ?? '').toString().toUpperCase()}] ${m['channel']}: ${m['severity']} (${m['eligibility']})',
                      style: AppTypography.monoXs.copyWith(color: AppColors.attentionAmber),
                    ),
                  );
                }),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showRecordLabDialog(BuildContext context) async {
    String selectedKey = 'total_cholesterol';
    final controller = TextEditingController();
    const keys = {
      'total_cholesterol': 'Total Cholesterol (mg/dL)',
      'ldl_cholesterol': 'LDL Cholesterol (mg/dL)',
      'hdl_cholesterol': 'HDL Cholesterol (mg/dL)',
      'triglycerides': 'Triglycerides (mg/dL)',
      'fasting_glucose': 'Fasting Glucose (mg/dL)',
      'hba1c': 'HbA1c (%)',
      'hs_crp': 'hs-CRP (mg/L)',
      'd_dimer': 'D-Dimer (mg/L)',
      'systolic_bp': 'Cuff Systolic BP (mmHg)',
      'diastolic_bp': 'Cuff Diastolic BP (mmHg)',
    };

    final submitted = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text('Record Laboratory Result', style: AppTypography.heading3),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: selectedKey,
                dropdownColor: AppColors.surface,
                items: keys.entries
                    .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setModalState(() => selectedKey = v);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Numeric Value',
                  hintText: 'e.g. 185',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (submitted == true) {
      final parsed = double.tryParse(controller.text.trim());
      if (parsed != null) {
        await ref.read(digitalTwinProvider.notifier).recordLabResult(
              biomarkerKey: selectedKey,
              value: parsed,
            );
      }
    }
    controller.dispose();
  }
}
