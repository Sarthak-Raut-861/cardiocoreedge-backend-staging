import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';

enum AppButtonVariant {
  primary,
  crimson,
  violet,
  outline,
}

/// CardioCore Reusable Primary Button
class AppButton extends StatelessWidget {
  final String title;
  final VoidCallback? onPress;
  final AppButtonVariant variant;
  final bool loading;
  final bool disabled;
  final dynamic icon;

  const AppButton({
    super.key,
    String? title,
    String? text,
    VoidCallback? onPress,
    VoidCallback? onPressed,
    this.variant = AppButtonVariant.primary,
    bool? loading,
    bool? isLoading,
    this.disabled = false,
    this.icon,
  })  : title = title ?? (text ?? ''),
        loading = loading ?? (isLoading ?? false),
        onPress = onPress ?? onPressed;

  Color _getBackgroundColor() {
    if (disabled) return AppColors.surfaceHover;
    switch (variant) {
      case AppButtonVariant.primary:
        return AppColors.brandTeal;
      case AppButtonVariant.crimson:
        return AppColors.brandCrimson;
      case AppButtonVariant.violet:
        return AppColors.twinViolet;
      case AppButtonVariant.outline:
        return Colors.transparent;
    }
  }

  Color _getBorderColor() {
    if (disabled) return AppColors.border;
    if (variant == AppButtonVariant.outline) return AppColors.brandTealBright;
    return Colors.transparent;
  }

  Color _getTextColor() {
    if (disabled) return AppColors.textFaint;
    if (variant == AppButtonVariant.outline) return AppColors.brandTealBright;
    return AppColors.textPrimary;
  }

  Widget? _buildIcon() {
    if (icon == null) return null;
    if (icon is IconData) {
      return Icon(icon as IconData, size: 18, color: _getTextColor());
    }
    if (icon is Widget) {
      return icon as Widget;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final isInteractive = !disabled && !loading && onPress != null;

    final iconWidget = _buildIcon();

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: isInteractive ? onPress : null,
        borderRadius: AppRadius.radiusMd,
        splashColor: AppColors.surfaceHover,
        highlightColor: AppColors.surfaceHover,
        child: Ink(
          height: 48,
          decoration: BoxDecoration(
            color: _getBackgroundColor(),
            borderRadius: AppRadius.radiusMd,
            border: Border.all(color: _getBorderColor(), width: 1.0),
          ),
          child: Center(
            child: loading
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      valueColor: AlwaysStoppedAnimation<Color>(_getTextColor()),
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (iconWidget != null) ...[
                        iconWidget,
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      Text(
                        title,
                        style: AppTypography.headingMd.copyWith(
                          color: _getTextColor(),
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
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
