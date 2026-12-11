import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';

/// CardioCore Reusable Input Widget
/// Medical-grade text input with label, unit badge, and validation state.
class AppInput extends StatelessWidget {
  final String label;
  final String? unit;
  final String? helperText;
  final String? errorText;
  final String? placeholder;
  final String? initialValue;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final TextInputType keyboardType;
  final bool obscureText;
  final bool autocorrect;
  final bool enableSuggestions;

  const AppInput({
    super.key,
    required this.label,
    this.unit,
    this.helperText,
    this.errorText,
    String? placeholder,
    String? hint,
    String? hintText,
    this.initialValue,
    this.controller,
    this.onChanged,
    this.keyboardType = TextInputType.text,
    this.obscureText = false,
    this.autocorrect = true,
    this.enableSuggestions = true,
  }) : placeholder = placeholder ?? (hint ?? hintText);

  @override
  Widget build(BuildContext context) {
    final hasError = errorText != null && errorText!.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Label Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: AppTypography.captionMedium.copyWith(
                  fontSize: AppTypography.fontSm,
                ),
              ),
              if (unit != null)
                Text(
                  unit!,
                  style: AppTypography.captionMedium.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),

          // Input Field
          Container(
            height: 48,
            decoration: BoxDecoration(
              color: AppColors.surfaceSubtle,
              borderRadius: AppRadius.radiusSm,
              border: Border.all(
                color: hasError ? AppColors.urgentRed : AppColors.border,
                width: 1.0,
              ),
            ),
            child: TextFormField(
              controller: controller,
              initialValue: controller == null ? initialValue : null,
              onChanged: onChanged,
              keyboardType: keyboardType,
              obscureText: obscureText,
              autocorrect: autocorrect,
              enableSuggestions: enableSuggestions,
              style: const TextStyle(
                fontSize: AppTypography.fontMd,
                color: AppColors.textPrimary,
              ),
              decoration: InputDecoration(
                hintText: placeholder,
                hintStyle: const TextStyle(
                  fontSize: AppTypography.fontMd,
                  color: AppColors.textFaint,
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 12),
                border: InputBorder.none,
                focusedBorder: const OutlineInputBorder(
                  borderRadius: AppRadius.radiusSm,
                  borderSide: BorderSide(color: AppColors.borderFocus, width: 1.0),
                ),
              ),
            ),
          ),

          // Error or Helper Text
          if (hasError)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                errorText!,
                style: const TextStyle(
                  fontSize: AppTypography.fontXs,
                  color: AppColors.urgentRed,
                ),
              ),
            )
          else if (helperText != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                helperText!,
                style: AppTypography.caption,
              ),
            ),
        ],
      ),
    );
  }
}
