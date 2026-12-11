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
import '../../../core/widgets/health_chart.dart';
import '../../../core/widgets/secondary_button.dart';

class LipidHistoryScreen extends ConsumerStatefulWidget {
  const LipidHistoryScreen({super.key});

  @override
  ConsumerState<LipidHistoryScreen> createState() => _LipidHistoryScreenState();
}

class _LipidHistoryScreenState extends ConsumerState<LipidHistoryScreen> {
  static const _mockLipidDraws = [
    {'date': '2026-08-20', 'tc': 188, 'ldl': 110, 'hdl': 52, 'tg': 130, 'source': 'Demo Fixture Panel'},
    {'date': '2026-02-15', 'tc': 196, 'ldl': 118, 'hdl': 50, 'tg': 140, 'source': 'Demo Fixture Panel'},
  ];

  bool _loading = false;
  String? _error;
  List<Map<String, dynamic>> _liveLabs = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadLiveLabs());
  }

  Future<void> _loadLiveLabs() async {
    final isDemo = ref.read(appModeProvider).isDemo;
    final api = ref.read(backendApiClientProvider);
    if (isDemo || !api.isConfigured || !api.hasToken) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await api.getTwinLabs(limit: 50, offset: 0);
      final hist = res['history'] is Map ? Map<String, dynamic>.from(res['history'] as Map) : <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _liveLabs = List<Map<String, dynamic>>.from(hist['items'] as List? ?? const []);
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

  @override
  Widget build(BuildContext context) {
    final isDemo = ref.watch(appModeProvider).isDemo;
    final sync = ref.watch(backendSyncProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'Lipid History & Labs',
        subtitle: 'Clinical Laboratory Records',
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Laboratory Biomarker Timeline', style: AppTypography.heading2),
              const SizedBox(height: 4),
              Text(
                isDemo
                    ? 'Demo Preview fixtures only. Switch to Wearable Mode for real FastAPI laboratory records.'
                    : 'Authoritative clinical lab entries stored on backend (/api/twin/labs). Never fabricated from wearable ECG/IMU.',
                style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
              ),
              const SizedBox(height: AppSpacing.md),

              if (isDemo) ...[
                HealthChart(
                  title: 'Demo LDL Cholesterol',
                  unit: 'mg/dL',
                  data: const [118.0, 110.0],
                  labels: const ['Feb 2026', 'Aug 2026'],
                  baselineValue: 100.0,
                  lineColor: AppColors.brandTealBright,
                ),
                const SizedBox(height: AppSpacing.md),
                ..._mockLipidDraws.map((draw) => _buildCard(
                      title: '${draw['date']} • TC ${draw['tc']} / LDL ${draw['ldl']} mg/dL',
                      subtitle: '${draw['source']} • HDL ${draw['hdl']} • TG ${draw['tg']}',
                      flag: 'DEMO',
                    )),
              ] else if (!sync.isAuthenticated) ...[
                _buildCard(
                  title: 'Sign in required',
                  subtitle: 'Configure backend URL and authenticate under Settings to load your clinical lab history.',
                  flag: 'AUTH',
                ),
              ] else ...[
                if (_loading) const LinearProgressIndicator(),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(_error!, style: AppTypography.caption.copyWith(color: AppColors.urgentRed)),
                  ),
                if (_liveLabs.isEmpty && !_loading)
                  _buildCard(
                    title: 'No laboratory biomarkers entered yet',
                    subtitle: 'Open Digital Twin -> + Record Lab to enter clinical cholesterol, glucose, HbA1c, hs-CRP, D-Dimer, or cuff BP.',
                    flag: 'EMPTY',
                  )
                else
                  ..._liveLabs.map((item) => _buildCard(
                        title: '${item['label']}: ${item['value']} ${item['unit']}',
                        subtitle: 'Source: ${item['source_name']} • Freshness: ${item['freshness_status']} • ${item['validation_status']}',
                        flag: (item['abnormal_flag'] ?? 'UNSPECIFIED').toString(),
                      )),
              ],

              const SizedBox(height: AppSpacing.lg),
              SecondaryButton(
                title: '← Back',
                onPressed: () => context.pop(),
              ),
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCard({required String title, required String subtitle, required String flag}) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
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
              Expanded(
                child: Text(
                  title,
                  style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
              ),
              Text(flag, style: AppTypography.monoXs.copyWith(color: AppColors.brandTealBright)),
            ],
          ),
          const SizedBox(height: 4),
          Text(subtitle, style: AppTypography.caption.copyWith(color: AppColors.textSecondary)),
        ],
      ),
    );
  }
}
