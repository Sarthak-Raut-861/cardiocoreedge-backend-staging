import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/network/backend_api_client.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/backend_sync_provider.dart';
import '../../../core/state/digital_twin_provider.dart';
import '../../../core/state/patient_provider.dart';
import '../../../core/widgets/app_input.dart';
import '../../../core/widgets/detail_app_bar.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  String _unitSystem = 'Metric';
  String _notchFilter = '50 Hz';
  late final TextEditingController _apiUrlCtrl;
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _pwCtrl = TextEditingController();
  bool _isSignup = false;
  bool _authBusy = false;

  @override
  void initState() {
    super.initState();
    final initialUrl = ref.read(backendSyncProvider).baseUrl;
    _apiUrlCtrl = TextEditingController(text: initialUrl);
  }

  @override
  void dispose() {
    _apiUrlCtrl.dispose();
    _emailCtrl.dispose();
    _nameCtrl.dispose();
    _pwCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleTestAndSaveUrl() async {
    final notifier = ref.read(backendSyncProvider.notifier);
    await notifier.setBackendUrl(_apiUrlCtrl.text);
    if (!mounted) return;
    final savedUrl = ref.read(backendSyncProvider).baseUrl;
    if (savedUrl.isNotEmpty && _apiUrlCtrl.text != savedUrl) {
      _apiUrlCtrl.text = savedUrl;
    }
  }

  Future<void> _handleAuthSubmit() async {
    setState(() => _authBusy = true);
    final notifier = ref.read(backendSyncProvider.notifier);
    bool ok;
    if (_isSignup) {
      ok = await notifier.signup(
        email: _emailCtrl.text.trim(),
        name: _nameCtrl.text.trim().isNotEmpty ? _nameCtrl.text.trim() : 'Patient',
        password: _pwCtrl.text,
      );
    } else {
      ok = await notifier.login(
        email: _emailCtrl.text.trim(),
        password: _pwCtrl.text,
      );
    }
    if (ok && mounted) {
      _pwCtrl.clear();
      await ref.read(digitalTwinProvider.notifier).syncFromBackend();
    }
    if (mounted) {
      setState(() => _authBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sync = ref.watch(backendSyncProvider);
    final isDemo = ref.watch(appModeProvider).isDemo;

    if (_apiUrlCtrl.text.isEmpty && sync.baseUrl.isNotEmpty) {
      _apiUrlCtrl.text = sync.baseUrl;
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'System Settings',
        subtitle: 'Cloud HTTPS, LAN Config & Retention',
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Backend API Endpoint
              Text('FASTAPI BACKEND (CLOUD HTTPS OR LAN DEV)', style: AppTypography.label.copyWith(fontSize: 10)),
              const SizedBox(height: AppSpacing.xs),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                  border: Border.all(
                    color: sync.isBackendReachable
                        ? AppColors.successGreen.withValues(alpha: 0.45)
                        : AppColors.border,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _buildChoiceChip(
                            label: 'Cloud Staging (HTTPS)',
                            isSelected: sync.isCloudHttps,
                            onTap: () async {
                              _apiUrlCtrl.text = BackendConfig.cloudStagingUrl;
                              await _handleTestAndSaveUrl();
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildChoiceChip(
                            label: 'Local LAN Dev',
                            isSelected: !sync.isCloudHttps && sync.baseUrl.isNotEmpty,
                            onTap: () {
                              if (sync.isCloudHttps || _apiUrlCtrl.text.trim() == BackendConfig.cloudStagingUrl) {
                                _apiUrlCtrl.text = 'http://10.28.43.224:8001';
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    AppInput(
                      label: 'Backend URL (Cloud HTTPS or Private LAN IPv4)',
                      hintText: BackendConfig.cloudStagingUrl,
                      controller: _apiUrlCtrl,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      enableSuggestions: false,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Default cloud staging uses HTTPS (${BackendConfig.cloudStagingUrl}). Note: Render Free cold starts can take up to 50s on the first request. For local Wi-Fi testing, enter an RFC1918 LAN IPv4 URL.',
                      style: AppTypography.caption.copyWith(
                        color: AppColors.textMuted,
                        fontSize: 10.5,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton(
                            onPressed: _handleTestAndSaveUrl,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.brandTeal,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                              ),
                            ),
                            child: const Text('Save & Check /api/health'),
                          ),
                        ),
                      ],
                    ),
                    if (sync.healthMessage != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        sync.healthMessage!,
                        style: AppTypography.caption.copyWith(
                          color: sync.isBackendReachable
                              ? AppColors.successGreen
                              : AppColors.attentionAmber,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.md),
                    Text('TELEMETRY UPLOAD INTERVAL', style: AppTypography.label.copyWith(fontSize: 9)),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        for (final sec in [5, 10, 15]) ...[
                          Expanded(
                            child: _buildChoiceChip(
                              label: '${sec}s',
                              isSelected: sync.uploadIntervalSeconds == sec,
                              onTap: () => ref
                                  .read(backendSyncProvider.notifier)
                                  .setUploadIntervalSeconds(sec),
                            ),
                          ),
                          if (sec != 15) const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),

              // Patient Authentication
              Text('PATIENT AUTHENTICATION', style: AppTypography.label.copyWith(fontSize: 10)),
              const SizedBox(height: AppSpacing.xs),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                  border: Border.all(color: AppColors.border),
                ),
                child: sync.isAuthenticated
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Signed in as ${sync.userName ?? "Patient"}',
                            style: AppTypography.bodySmall.copyWith(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (sync.userEmail != null)
                            Text(
                              sync.userEmail!,
                              style: AppTypography.caption.copyWith(color: AppColors.textMuted),
                            ),
                          const SizedBox(height: AppSpacing.sm),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => ref.read(backendSyncProvider.notifier).syncNow(),
                                  child: Text(sync.isSyncing ? 'Syncing...' : 'Sync Now'),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => ref.read(backendSyncProvider.notifier).logout(),
                                  child: const Text('Sign Out'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: _buildChoiceChip(
                                  label: 'Sign In',
                                  isSelected: !_isSignup,
                                  onTap: () => setState(() => _isSignup = false),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _buildChoiceChip(
                                  label: 'Create Account',
                                  isSelected: _isSignup,
                                  onTap: () => setState(() => _isSignup = true),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          if (_isSignup) ...[
                            AppInput(label: 'Full Name', controller: _nameCtrl),
                            const SizedBox(height: AppSpacing.sm),
                          ],
                          AppInput(label: 'Email', controller: _emailCtrl),
                          const SizedBox(height: AppSpacing.sm),
                          AppInput(
                            label: 'Password (min 8 chars)',
                            controller: _pwCtrl,
                            obscureText: true,
                          ),
                          if (_isSignup && sync.isCloudHttps) ...[
                            const SizedBox(height: 6),
                            Text(
                              'Note: Public self-registration is disabled on cloud staging; sign in with an administrator-provisioned account.',
                              style: AppTypography.caption.copyWith(
                                color: AppColors.textMuted,
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                          if (sync.lastError != null && sync.lastError!.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              sync.lastError!,
                              style: AppTypography.caption.copyWith(
                                color: AppColors.attentionAmber,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                          const SizedBox(height: AppSpacing.sm),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed: _authBusy ? null : _handleAuthSubmit,
                              style: ElevatedButton.styleFrom(backgroundColor: AppColors.brandTeal),
                              child: Text(
                                _authBusy
                                    ? 'Authenticating...'
                                    : (_isSignup ? 'Sign Up & Connect' : 'Sign In & Sync'),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
              const SizedBox(height: AppSpacing.lg),

              // Queue, Synchronization Telemetry & Retention Controls
              Text('SYNC QUEUE & DATA RETENTION', style: AppTypography.label.copyWith(fontSize: 10)),
              const SizedBox(height: AppSpacing.xs),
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
                    _kv('Mode Isolation', isDemo ? 'Demo Mode (Uploads Disabled)' : 'Wearable Mode (Live Sync)'),
                    _kv(
                      sync.isCloudHttps ? 'Active Cloud Queue' : 'Active Scope Queue',
                      '${sync.pendingCount}/360 batches',
                    ),
                    _kv(
                      sync.isCloudHttps ? 'Cloud Uploaded' : 'Scope Uploaded',
                      '${sync.uploadedBatches} batches (${sync.uploadedSamples} samples)',
                    ),
                    _kv(
                      sync.isCloudHttps ? 'Cloud Dropped' : 'Scope Dropped',
                      '${sync.droppedBatches} batches (${sync.droppedSamples} samples)',
                    ),
                    if (sync.quarantinedCount > 0)
                      _kv(
                        'Quarantined Legacy',
                        '${sync.quarantinedCount} batches (${sync.quarantinedSamples} samples held)',
                      ),
                    if (sync.otherScopePendingCount > 0)
                      _kv(
                        'Other Server/Account Held',
                        '${sync.otherScopePendingCount} batches isolated',
                      ),
                    if (sync.historicalUploadedBatches > 0 || sync.historicalDroppedBatches > 0)
                      _kv(
                        'Historical Local Total',
                        '${sync.historicalUploadedBatches} sent (${sync.historicalUploadedSamples}) • ${sync.historicalDroppedBatches} dropped',
                      ),
                    if (sync.legacyBackupPath != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Legacy backup saved safely: ${sync.legacyBackupPath}',
                        style: AppTypography.caption.copyWith(
                          color: AppColors.textMuted,
                          fontSize: 10,
                        ),
                      ),
                    ],
                    _kv('Last Synced', sync.lastSyncedAtIso ?? 'Never'),
                    if (sync.lastError != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Last Error: ${sync.lastError}',
                        style: AppTypography.caption.copyWith(color: AppColors.attentionAmber),
                      ),
                    ],
                    if (sync.lastDropReason != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        sync.lastDropReason!,
                        style: AppTypography.caption.copyWith(color: AppColors.urgentRed),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: sync.isAuthenticated
                                ? () => ref.read(backendSyncProvider.notifier).applyRetention(maxAgeDays: 30)
                                : null,
                            child: const Text('Purge >30d'),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: sync.isAuthenticated
                                ? () => ref.read(backendSyncProvider.notifier).deleteAllTelemetry()
                                : null,
                            child: const Text('Delete Telemetry'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),

              // Existing Unit & Filter Preferences
              Text('DISPLAY & FILTER PREFERENCES', style: AppTypography.label.copyWith(fontSize: 10)),
              const SizedBox(height: AppSpacing.xs),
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
                      children: [
                        Expanded(
                          child: _buildChoiceChip(
                            label: 'Metric (kg, cm)',
                            isSelected: _unitSystem == 'Metric',
                            onTap: () => setState(() => _unitSystem = 'Metric'),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: _buildChoiceChip(
                            label: 'Imperial (lbs, in)',
                            isSelected: _unitSystem == 'Imperial',
                            onTap: () => setState(() => _unitSystem = 'Imperial'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: _buildChoiceChip(
                            label: '50 Hz Notch (India/EU)',
                            isSelected: _notchFilter == '50 Hz',
                            onTap: () => setState(() => _notchFilter = '50 Hz'),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: _buildChoiceChip(
                            label: '60 Hz Notch (US)',
                            isSelected: _notchFilter == '60 Hz',
                            onTap: () => setState(() => _notchFilter = '60 Hz'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),

              // Reset Onboarding Flow
              OutlinedButton(
                onPressed: () {
                  ref.read(patientProvider.notifier).resetOnboarding();
                  context.go('/onboarding/welcome');
                },
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 44),
                  side: BorderSide(color: AppColors.urgentRed.withValues(alpha: 0.5)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                  ),
                ),
                child: Text(
                  'Replay Onboarding Calibration Flow',
                  style: AppTypography.caption.copyWith(color: AppColors.urgentRed, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: AppTypography.caption.copyWith(color: AppColors.textMuted)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              v,
              textAlign: TextAlign.right,
              style: AppTypography.monoXs.copyWith(color: AppColors.textSecondary, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChoiceChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.brandTeal.withValues(alpha: 0.18) : AppColors.surfaceSubtle,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
          border: Border.all(
            color: isSelected ? AppColors.brandTealBright : AppColors.borderSubtle,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: AppTypography.caption.copyWith(
            color: isSelected ? AppColors.brandTealBright : AppColors.textSecondary,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
