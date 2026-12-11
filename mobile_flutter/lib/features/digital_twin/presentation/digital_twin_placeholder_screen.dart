import 'package:flutter/material.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/models/health_models.dart';
import '../../../core/widgets/baseline_indicator.dart';
import '../../../core/widgets/cardio_header.dart';
import '../../../core/widgets/digital_twin_card.dart';
import '../../../core/widgets/insight_card.dart';
import '../../../core/widgets/section_header.dart';

/// Digital Twin Tab Screen
class DigitalTwinPlaceholderScreen extends StatelessWidget {
  const DigitalTwinPlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final twin = MockHealthData.twin;
    final insight = MockHealthData.sampleInsight;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            const CardioHeader(
              title: 'Digital Twin',
              subtitle: 'Biophysical Hemodynamic Simulator',
              wearableConnected: true,
              batteryLevel: 78,
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.screenPadding,
                  vertical: AppSpacing.xs,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Digital Twin Status Card
                    DigitalTwinCard(
                      twin: twin,
                      lifecycleStatus: 'STABLE_HOMEOSTASIS',
                      freshness: 'Synchronized 4m ago',
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Personalized Baselines
                    const SectionHeader(title: 'Learned Personalized Norms'),
                    BaselineIndicator(
                      title: 'Resting Heart Rate',
                      currentValue: 72,
                      baselineValue: twin.personalBaseline.restingHr,
                      unit: 'bpm',
                      isNormal: true,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    BaselineIndicator(
                      title: 'Heart Rate Variability (RMSSD)',
                      currentValue: 48,
                      baselineValue: twin.personalBaseline.hrvRmssd,
                      unit: 'ms',
                      isNormal: true,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    BaselineIndicator(
                      title: 'Systolic Blood Pressure',
                      currentValue: 120,
                      baselineValue: twin.personalBaseline.systolicBp,
                      unit: 'mmHg',
                      isNormal: true,
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Active Clinical Insight
                    const SectionHeader(title: 'Twin Mechanistic Insight'),
                    InsightCard(insight: insight),
                    const SizedBox(height: AppSpacing.xl),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
