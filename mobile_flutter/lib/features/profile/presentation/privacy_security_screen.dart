import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/network/backend_api_client.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/backend_sync_provider.dart';
import '../../../core/widgets/detail_app_bar.dart';
import '../../../core/widgets/secondary_button.dart';

class PrivacySecurityScreen extends ConsumerStatefulWidget {
  const PrivacySecurityScreen({super.key});

  @override
  ConsumerState<PrivacySecurityScreen> createState() => _PrivacySecurityScreenState();
}

class _PrivacySecurityScreenState extends ConsumerState<PrivacySecurityScreen> {
  bool _demoRevoked = false;
  bool _loading = false;
  String? _error;
  List<Map<String, dynamic>> _consents = const [];
  List<Map<String, dynamic>> _verifiedDoctors = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadRemoteConsents());
  }

  Future<void> _loadRemoteConsents() async {
    final isDemo = ref.read(appModeProvider).isDemo;
    final api = ref.read(backendApiClientProvider);
    if (isDemo || !api.isConfigured || !api.hasToken) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        api.getConsents(),
        api.getVerifiedDoctors(limit: 25),
      ]);
      if (!mounted) return;
      setState(() {
        _consents = List<Map<String, dynamic>>.from(results[0]['consents'] as List? ?? const []);
        _verifiedDoctors = List<Map<String, dynamic>>.from(results[1]['doctors'] as List? ?? const []);
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _grantScope(int doctorId, String scope) async {
    final api = ref.read(backendApiClientProvider);
    setState(() => _loading = true);
    try {
      await api.grantConsent(doctorId: doctorId, scope: scope);
      await _loadRemoteConsents();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Granted $scope access cleanly.')),
        );
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _revoke(int doctorId) async {
    final api = ref.read(backendApiClientProvider);
    setState(() => _loading = true);
    try {
      await api.revokeConsent(doctorId: doctorId);
      await _loadRemoteConsents();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Clinician consent revoked immediately.')),
        );
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDemo = ref.watch(appModeProvider).isDemo;
    final sync = ref.watch(backendSyncProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'Privacy & Security',
        subtitle: 'Doctor Consent & Governance',
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Data Privacy & Access', style: AppTypography.heading2),
              const SizedBox(height: 4),
              Text(
                'Your telemetry and Digital Twin records remain strictly private unless you explicitly grant clinician consent.',
                style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
              ),
              const SizedBox(height: AppSpacing.md),

              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isDemo ? 'Demo Consent Simulation' : 'RBAC & Consent Architecture',
                      style: AppTypography.bodySmall.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isDemo
                          ? 'Isolated Demo Mode preview. Switch to Wearable Mode and authenticate with FastAPI to manage real clinician consents.'
                          : 'Authoritative consents distinguish telemetry_only (waveforms & quality) from telemetry_and_twin (profile, labs & twin state).',
                      style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),

              if (isDemo) ...[
                Text('DEMO CLINICAL PERMISSION', style: AppTypography.label.copyWith(fontSize: 10)),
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
                      Text('Demo Clinician Record (Simulated)', style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text(
                        _demoRevoked ? 'REVOKED' : 'AUTHORIZED (DEMO)',
                        style: AppTypography.monoXs.copyWith(
                          color: _demoRevoked ? AppColors.urgentRed : AppColors.successGreen,
                        ),
                      ),
                      if (!_demoRevoked) ...[
                        const SizedBox(height: AppSpacing.sm),
                        OutlinedButton(
                          onPressed: () => setState(() => _demoRevoked = true),
                          child: const Text('Simulate Revoke'),
                        ),
                      ],
                    ],
                  ),
                ),
              ] else if (!sync.isAuthenticated) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                    border: Border.all(color: AppColors.attentionAmber.withValues(alpha: 0.4)),
                  ),
                  child: Text(
                    'Sign in under Settings to view or manage backend clinician consents.',
                    style: AppTypography.caption.copyWith(color: AppColors.attentionAmber),
                  ),
                ),
              ] else ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('ACTIVE CONSENTS (${_consents.length})', style: AppTypography.label.copyWith(fontSize: 10)),
                    TextButton(onPressed: _loadRemoteConsents, child: const Text('Refresh')),
                  ],
                ),
                if (_loading) const LinearProgressIndicator(),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(_error!, style: AppTypography.caption.copyWith(color: AppColors.urgentRed)),
                  ),
                if (_consents.isEmpty && !_loading)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Text(
                      'No clinician consents currently stored.',
                      style: AppTypography.caption.copyWith(color: AppColors.textMuted),
                    ),
                  )
                else
                  ..._consents.map((c) {
                    final active = c['status'] == 'ACTIVE';
                    final docId = (c['doctor_user_id'] as num?)?.toInt();
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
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
                            (c['doctor_name'] ?? 'Verified Clinician #$docId').toString(),
                            style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Scope: ${c['scope']} • Status: ${c['status']}',
                            style: AppTypography.monoXs.copyWith(
                              color: active ? AppColors.successGreen : AppColors.urgentRed,
                            ),
                          ),
                          if (active && docId != null) ...[
                            const SizedBox(height: 8),
                            OutlinedButton(
                              onPressed: () => _revoke(docId),
                              child: Text('Revoke Access', style: TextStyle(color: AppColors.urgentRed)),
                            ),
                          ],
                        ],
                      ),
                    );
                  }),

                const SizedBox(height: AppSpacing.md),
                Text('VERIFIED CLINICIANS (${_verifiedDoctors.length})', style: AppTypography.label.copyWith(fontSize: 10)),
                const SizedBox(height: AppSpacing.xs),
                ..._verifiedDoctors.map((d) {
                  final did = (d['doctor_user_id'] as num?)?.toInt();
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceSubtle,
                      borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          (d['full_name'] ?? 'Dr. #$did').toString(),
                          style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${d['specialty'] ?? 'Cardiology'} • Reg: ${d['registration_number'] ?? '--'}',
                          style: AppTypography.caption.copyWith(color: AppColors.textMuted),
                        ),
                        if (did != null) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            children: [
                              OutlinedButton(
                                onPressed: () => _grantScope(did, 'telemetry_only'),
                                child: const Text('Grant Telemetry Only'),
                              ),
                              ElevatedButton(
                                onPressed: () => _grantScope(did, 'telemetry_and_twin'),
                                child: const Text('Grant Telemetry & Twin'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  );
                }),
              ],

              const SizedBox(height: AppSpacing.xl),
              SecondaryButton(
                title: '← Back to Profile',
                onPressed: () => context.pop(),
              ),
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
    );
  }
}
