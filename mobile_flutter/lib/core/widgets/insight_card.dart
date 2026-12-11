import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';
import '../models/health_models.dart';

/// CardioCore Reusable InsightCard Widget
/// Explains physiological changes, context, and actionable lifestyle suggestions.
class InsightCard extends StatelessWidget {
  final InsightModel insight;

  const InsightCard({
    super.key,
    required this.insight,
  });

  Color _getBadgeColor() {
    switch (insight.severity) {
      case 'positive':
        return AppColors.successGreen;
      case 'attention':
        return AppColors.attentionAmber;
      case 'info':
      default:
        return AppColors.brandTealBright;
    }
  }

  @override
  Widget build(BuildContext context) {
    final badgeColor = _getBadgeColor();

    return Container(
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.radiusMd,
        border: Border.all(color: AppColors.border, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Row: Category tag and timestamp
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: badgeColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${insight.category} INSIGHT',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                      color: badgeColor,
                    ),
                  ),
                ],
              ),
              Text(
                insight.timestamp,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textFaint,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),

          // Title
          Text(
            insight.title,
            style: AppTypography.headingMd,
          ),
          const SizedBox(height: AppSpacing.xs),

          // Body text (whatChanged)
          Text(
            insight.whatChanged,
            style: AppTypography.body.copyWith(
              height: 19 / 14,
            ),
          ),

          // Action Recommendation Block
          if (insight.suggestedAction.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: const Color(0x1414B8A6), // rgba(20, 184, 166, 0.08)
                borderRadius: AppRadius.radiusSm,
                border: Border.all(
                  color: const Color(0x3314B8A6), // rgba(20, 184, 166, 0.2)
                  width: 1.0,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '💡 Recommendation',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: AppColors.brandTealBright,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    insight.suggestedAction,
                    style: AppTypography.body.copyWith(
                      color: AppColors.textPrimary,
                      height: 18 / 14,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
