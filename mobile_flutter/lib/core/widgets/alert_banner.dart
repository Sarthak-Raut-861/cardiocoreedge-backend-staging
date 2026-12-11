import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';
import '../models/health_models.dart';

/// CardioCore Reusable AlertBanner Widget
/// Renders tiered physiological warnings with clinical conservative guidance.
class AlertBanner extends StatelessWidget {
  final AlertLevel level;
  final String title;
  final String message;
  final VoidCallback? onDismiss;
  final VoidCallback? onAction;
  final String actionLabel;

  const AlertBanner({
    super.key,
    required this.level,
    required this.title,
    required this.message,
    this.onDismiss,
    this.onAction,
    this.actionLabel = 'Review Pattern',
  });

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color border;
    Color badgeBg;
    Color textColor;
    String badgeLabel;

    switch (level) {
      case AlertLevel.urgent:
        bg = const Color(0x1FEF4444); // rgba(239, 68, 68, 0.12)
        border = AppColors.urgentRed;
        badgeBg = AppColors.urgentRed;
        textColor = AppColors.urgentRed;
        badgeLabel = 'Urgent Pattern';
        break;
      case AlertLevel.attention:
        bg = const Color(0x1FF59E0B); // rgba(245, 158, 11, 0.12)
        border = AppColors.attentionAmber;
        badgeBg = AppColors.attentionAmber;
        textColor = AppColors.attentionAmber;
        badgeLabel = 'Attention Notice';
        break;
      case AlertLevel.informational:
        bg = const Color(0x1A14B8A6); // rgba(20, 184, 166, 0.10)
        border = AppColors.brandTeal;
        badgeBg = AppColors.brandTeal;
        textColor = AppColors.brandTealBright;
        badgeLabel = 'System Notice';
        break;
    }

    return Container(
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: AppRadius.radiusMd,
        border: Border.all(color: border, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Row: Badge & Dismiss
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: AppRadius.radiusXs,
                ),
                child: Text(
                  badgeLabel,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              if (onDismiss != null)
                GestureDetector(
                  onTap: onDismiss,
                  behavior: HitTestBehavior.opaque,
                  child: const Padding(
                    padding: EdgeInsets.all(4.0),
                    child: Text(
                      '✕',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),

          // Title
          Text(
            title,
            style: AppTypography.headingMd,
          ),
          const SizedBox(height: 4),

          // Message
          Text(
            message,
            style: AppTypography.body.copyWith(
              color: AppColors.textSecondary,
              height: 18 / 14,
            ),
          ),

          // Action Button
          if (onAction != null) ...[
            const SizedBox(height: AppSpacing.sm),
            GestureDetector(
              onTap: onAction,
              child: Text(
                '$actionLabel →',
                style: TextStyle(
                  fontSize: AppTypography.fontXs,
                  fontWeight: FontWeight.w600,
                  color: textColor,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
