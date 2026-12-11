import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';
import '../models/health_models.dart';

/// CardioCore Reusable DigitalTwinCard Widget
/// Displays statistical cardiovascular digital twin summary.
class DigitalTwinCard extends StatelessWidget {
  final DigitalTwinModel twin;
  final String? lifecycleStatus;
  final String? freshness;
  final VoidCallback? onPressDetails;

  const DigitalTwinCard({
    super.key,
    required this.twin,
    this.lifecycleStatus,
    this.freshness,
    this.onPressDetails,
  });

  @override
  Widget build(BuildContext context) {
    final badgeText = lifecycleStatus != null
        ? (lifecycleStatus == 'READY'
            ? 'BASELINE READY'
            : lifecycleStatus == 'CALIBRATING'
                ? 'CALIBRATING'
                : 'AWAITING DATA')
        : (twin.personalBaseline.isCalibrated ? 'BASELINE READY' : 'CALIBRATING');

    final badgeColor = badgeText == 'BASELINE READY'
        ? AppColors.successGreen
        : AppColors.attentionAmber;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.radiusMd,
        border: Border.all(
          color: const Color(0x598B5CF6), // rgba(139, 92, 246, 0.35)
          width: 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: AppColors.twinVioletBright,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'DIGITAL TWIN SUMMARY',
                    style: TextStyle(
                      fontSize: AppTypography.fontXs,
                      color: AppColors.twinVioletBright,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0x0FFFFFFF), // rgba(255, 255, 255, 0.06)
                  borderRadius: AppRadius.radiusXs,
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),

          // Cluster Title and Description
          Text(
            'Adaptive Twin Model',
            style: AppTypography.headingMd,
          ),
          const SizedBox(height: 2),
          Text(
            'Calibrated to your personal cardiovascular baseline.',
            style: AppTypography.caption,
          ),

          // Stats Grid (3 Boxes)
          Container(
            margin: const EdgeInsets.symmetric(vertical: AppSpacing.md),
            padding: const EdgeInsets.all(AppSpacing.sm),
            decoration: BoxDecoration(
              color: AppColors.surfaceSubtle,
              borderRadius: AppRadius.radiusSm,
              border: Border.all(color: AppColors.borderSubtle, width: 1.0),
            ),
            child: Row(
              children: [
                _buildStatBox(
                  label: 'CONFIDENCE',
                  value: '${twin.personalBaseline.confidenceScore}%',
                  valueColor: AppColors.twinVioletBright,
                  sub: 'Calibrated',
                ),
                _buildStatBox(
                  label: 'CARDIO RISK',
                  value: '${(twin.riskScore * 100).toStringAsFixed(0)}%',
                  valueColor: AppColors.brandTealBright,
                  sub: twin.riskCategory,
                ),
                _buildStatBox(
                  label: 'THROMBOSIS',
                  value: '${(twin.thrombosisRisk * 100).toStringAsFixed(0)}%',
                  valueColor: AppColors.dataCyanBright,
                  sub: 'Low Risk',
                ),
              ],
            ),
          ),

          // Details Action Link
          if (onPressDetails != null)
            GestureDetector(
              onTap: onPressDetails,
              child: const Text(
                'View Full Twin Details →',
                style: TextStyle(
                  fontSize: AppTypography.fontXs,
                  color: AppColors.twinVioletBright,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStatBox({
    required String label,
    required String value,
    required Color valueColor,
    required String sub,
  }) {
    return Expanded(
      child: Column(
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w600,
              color: AppColors.textFaint,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: AppTypography.fontMd,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            sub,
            style: const TextStyle(
              fontSize: 10,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
