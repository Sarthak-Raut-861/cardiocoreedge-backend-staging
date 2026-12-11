import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';

/// CardioCore Reusable BaselineIndicator Widget
/// Visualizes current physiological metric against learned personal baseline norm.
class BaselineIndicator extends StatelessWidget {
  final String label;
  final double currentValue;
  final double baselineValue;
  final String unit;
  final double minRange;
  final double maxRange;
  final bool? isNormal;

  BaselineIndicator({
    super.key,
    String? label,
    String? title,
    required num currentValue,
    required num baselineValue,
    required this.unit,
    num? minRange,
    num? maxRange,
    this.isNormal,
  })  : label = label ?? title ?? '',
        currentValue = currentValue.toDouble(),
        baselineValue = baselineValue.toDouble(),
        minRange = (minRange ?? (baselineValue.toDouble() * 0.6)).toDouble(),
        maxRange = (maxRange ?? (baselineValue.toDouble() * 1.4)).toDouble();

  @override
  Widget build(BuildContext context) {
    final range = maxRange - minRange;
    final currentPct = range > 0
        ? ((currentValue - minRange) / range).clamp(0.0, 1.0)
        : 0.5;
    final baselinePct = range > 0
        ? ((baselineValue - minRange) / range).clamp(0.0, 1.0)
        : 0.5;

    final delta = currentValue - baselineValue;
    final deltaPct = baselineValue > 0
        ? ((delta / baselineValue) * 100).toStringAsFixed(1)
        : '0.0';

    Color getDeltaColor() {
      if (delta == 0) return AppColors.brandTealBright;
      if (delta > 0) return AppColors.attentionAmber;
      return AppColors.dataCyanBright;
    }

    String getDeltaText() {
      if (delta == 0) return 'Exact Baseline Match';
      final sign = delta > 0 ? '+' : '';
      return '$sign$deltaPct% vs Baseline';
    }

    return Container(
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceSubtle,
        borderRadius: AppRadius.radiusSm,
        border: Border.all(color: AppColors.borderSubtle, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Row: Label and Summary
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: AppTypography.headingMd.copyWith(
                  color: AppColors.textPrimary,
                  fontSize: 14,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: 2.0,
                ),
                decoration: BoxDecoration(
                  color: getDeltaColor().withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4.0),
                ),
                child: Text(
                  getDeltaText(),
                  style: AppTypography.tiny.copyWith(
                    color: getDeltaColor(),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),

          // Visual Track Comparison Bar
          Stack(
            children: [
              // Track background
              Container(
                height: 8,
                decoration: BoxDecoration(
                  color: AppColors.surfaceHover,
                  borderRadius: BorderRadius.circular(4.0),
                ),
              ),
              // Current Value Fill
              FractionallySizedBox(
                widthFactor: currentPct,
                child: Container(
                  height: 8,
                  decoration: BoxDecoration(
                    color: getDeltaColor(),
                    borderRadius: BorderRadius.circular(4.0),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6.0),

          // Baseline Indicator Marker & Label
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Current: ${currentValue.toStringAsFixed(0)} $unit',
                style: AppTypography.captionMedium.copyWith(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 2.0,
                    height: 10.0,
                    color: AppColors.brandTealBright,
                  ),
                  const SizedBox(width: 4.0),
                  Text(
                    'Learned Norm: ${baselineValue.toStringAsFixed(0)} $unit (${(baselinePct * 100).toInt()}%)',
                    style: AppTypography.monoXs.copyWith(
                      color: AppColors.brandTealBright,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
