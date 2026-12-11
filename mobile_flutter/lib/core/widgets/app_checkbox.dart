import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';

/// CardioCore Checkbox Widget with Title and Description
class AppCheckbox extends StatelessWidget {
  final String label;
  final String? description;
  final bool checked;
  final VoidCallback? onPress;
  final ValueChanged<bool>? onChanged;

  const AppCheckbox({
    super.key,
    String? label,
    String? title,
    this.description,
    bool? checked,
    bool? value,
    this.onPress,
    this.onChanged,
  })  : label = label ?? (title ?? ''),
        checked = checked ?? (value ?? false);

  @override
  Widget build(BuildContext context) {
    final handleTap = onPress ?? (onChanged != null ? () => onChanged!(!checked) : null);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: handleTap,
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        child: Container(
          margin: const EdgeInsets.only(bottom: AppSpacing.xs),
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: checked ? AppColors.brandTeal.withValues(alpha: 0.12) : AppColors.surface,
            borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
            border: Border.all(
              color: checked ? AppColors.brandTealBright : AppColors.borderSubtle,
              width: 1.0,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 20,
                height: 20,
                margin: const EdgeInsets.only(top: 2, right: AppSpacing.sm),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  color: checked ? AppColors.brandTealBright : Colors.transparent,
                  border: Border.all(
                    color: checked ? AppColors.brandTealBright : AppColors.textMuted,
                    width: 1.5,
                  ),
                ),
                child: checked
                    ? const Icon(
                        Icons.check,
                        size: 14,
                        color: AppColors.background,
                      )
                    : null,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: AppTypography.bodySmallBold.copyWith(
                        color: checked ? AppColors.textPrimary : AppColors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                    if (description != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        description!,
                        style: AppTypography.captionMedium.copyWith(
                          color: AppColors.textMuted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
