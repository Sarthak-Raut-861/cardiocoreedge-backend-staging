import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/models/health_models.dart';
import '../../../core/widgets/detail_app_bar.dart';
import '../../../core/widgets/insight_card.dart';
import '../../../core/widgets/secondary_button.dart';

class TwinInsightsScreen extends ConsumerStatefulWidget {
  const TwinInsightsScreen({super.key});

  @override
  ConsumerState<TwinInsightsScreen> createState() => _TwinInsightsScreenState();
}

class _TwinInsightsScreenState extends ConsumerState<TwinInsightsScreen> {
  String _selectedFilter = 'ALL';

  final List<InsightModel> _allInsights = [
    InsightModel(
      id: 'ins-01',
      title: 'Optimal Parasympathetic Recovery',
      category: 'HRV',
      severity: 'positive',
      timestamp: '2 hours ago',
      observation: 'Overnight HRV RMSSD rose by +14% relative to learned baseline.',
      physiologicalContext: 'Deep sleep slow-wave epochs normalized cardiac vagal tone.',
      actionableGuidance: 'Current physiological state is primed for moderate aerobic training.',
    ),
    InsightModel(
      id: 'ins-02',
      title: 'Resting Heart Rate Drift Detected',
      category: 'TWIN',
      severity: 'attention',
      timestamp: 'Yesterday',
      observation: 'Resting heart rate remained elevated at +6 bpm above your personal baseline.',
      physiologicalContext: 'Elevated daytime sympathetic drive coupled with late evening meal.',
      actionableGuidance: 'Prioritize hydration and maintain evening wind-down routine 1 hour prior to sleep.',
    ),
    InsightModel(
      id: 'ins-03',
      title: 'Cardioprotective Active Minutes Met',
      category: 'ACTIVITY',
      severity: 'positive',
      timestamp: '2 days ago',
      observation: 'Completed 45 minutes of Zone 2 steady-state movement.',
      physiologicalContext: 'Sustained sub-lactate threshold exertion enhances microvascular endothelial shear stress.',
      actionableGuidance: 'Maintain current 3x weekly Zone 2 regimen for atheroprotective benefits.',
    ),
    InsightModel(
      id: 'ins-04',
      title: 'IMU Motion Context Stability',
      category: 'TWIN',
      severity: 'info',
      timestamp: '3 days ago',
      observation: 'Resting ECG epochs consistently aligned with low MPU6050 motion variance (<0.05 g).',
      physiologicalContext: 'Low skeletal-muscle artifact allows cleaner Lead-I waveform morphology assessment.',
      actionableGuidance: 'Continue resting quietly for 60 seconds during manual ECG capture.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final filtered = _selectedFilter == 'ALL'
        ? _allInsights
        : _allInsights.where((i) => i.category.toUpperCase() == _selectedFilter).toList();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'Cardiovascular Twin Insights',
        subtitle: 'Physiological Pattern Analysis',
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Cardiovascular Twin Insights', style: AppTypography.heading2),
                    const SizedBox(height: 4),
                    Text(
                      'Pattern explanations generated from your recent multi-sensor observations using the 3-part clinical guidance model.',
                      style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Filter pills
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: ['ALL', 'HRV', 'TWIN', 'ACTIVITY'].map((cat) {
                          final isSelected = _selectedFilter == cat;
                          return Padding(
                            padding: const EdgeInsets.only(right: AppSpacing.sm),
                            child: ChoiceChip(
                              label: Text(cat),
                              selected: isSelected,
                              onSelected: (_) => setState(() => _selectedFilter = cat),
                              selectedColor: AppColors.surfaceElevated,
                              backgroundColor: AppColors.surfaceSubtle,
                              labelStyle: AppTypography.caption.copyWith(
                                color: isSelected ? AppColors.brandTealBright : AppColors.textMuted,
                                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                              ),
                              side: BorderSide(
                                color: isSelected ? AppColors.brandTealBright : AppColors.borderSubtle,
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Insights list
                    ...filtered.map((item) => InsightCard(insight: item)),

                    const SizedBox(height: AppSpacing.md),
                    // Advisory card
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceSubtle,
                        borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('CLINICAL GUIDANCE PHILOSOPHY', style: AppTypography.label.copyWith(fontSize: 9)),
                          const SizedBox(height: 4),
                          Text(
                            'Insights contextualize physiological drifts against your learned baseline. CardioCore provides lifestyle and recovery guidance only. Never initiate or discontinue prescribed medications without explicit physician direction.',
                            style: AppTypography.caption.copyWith(color: AppColors.textMuted, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    SecondaryButton(
                      title: '← Back to Digital Twin',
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
