import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';

/// CardioCore Reusable SecondaryButton Widget
class SecondaryButton extends StatelessWidget {
  final String title;
  final VoidCallback? onPress;
  final bool disabled;
  final Widget? icon;

  const SecondaryButton({
    super.key,
    required this.title,
    VoidCallback? onPress,
    VoidCallback? onPressed,
    this.disabled = false,
    this.icon,
  }) : onPress = onPress ?? onPressed;

  @override
  Widget build(BuildContext context) {
    final isInteractive = !disabled && onPress != null;

    return Opacity(
      opacity: disabled ? 0.5 : 1.0,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: isInteractive ? onPress : null,
          borderRadius: AppRadius.radiusMd,
          child: Ink(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            decoration: BoxDecoration(
              color: AppColors.surfaceSubtle,
              borderRadius: AppRadius.radiusMd,
              border: Border.all(color: AppColors.border, width: 1.0),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  icon!,
                  const SizedBox(width: AppSpacing.sm),
                ],
                Text(
                  title,
                  style: TextStyle(
                    fontSize: AppTypography.fontSm,
                    fontWeight: FontWeight.w500,
                    color: disabled ? AppColors.textFaint : AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
