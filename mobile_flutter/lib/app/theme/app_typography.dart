import 'package:flutter/material.dart';
import 'app_colors.dart';

/// CardioCore Design System - Typography
abstract class AppTypography {
  static const double fontXxs = 10.0;
  static const double fontXs = 12.0;
  static const double fontSm = 14.0;
  static const double fontMd = 16.0;
  static const double fontLg = 18.0;
  static const double fontXl = 20.0;
  static const double fontXxl = 24.0;
  static const double fontXxxl = 32.0;
  static const double fontDisplay = 40.0;

  static const TextStyle display = TextStyle(
    fontSize: fontDisplay,
    fontWeight: FontWeight.w800,
    color: AppColors.textPrimary,
    height: 48 / 40,
    letterSpacing: -1.0,
  );

  static const TextStyle headingXxxl = TextStyle(
    fontSize: fontXxxl,
    fontWeight: FontWeight.w800,
    color: AppColors.textPrimary,
    height: 40 / 32,
    letterSpacing: -0.5,
  );

  static const TextStyle headingXxl = TextStyle(
    fontSize: fontXxl,
    fontWeight: FontWeight.w700,
    color: AppColors.textPrimary,
    height: 32 / 24,
    letterSpacing: -0.3,
  );

  static const TextStyle headingXl = TextStyle(
    fontSize: fontXl,
    fontWeight: FontWeight.w700,
    color: AppColors.textPrimary,
    height: 28 / 20,
    letterSpacing: -0.2,
  );

  static const TextStyle headingLg = TextStyle(
    fontSize: fontLg,
    fontWeight: FontWeight.w700,
    color: AppColors.textPrimary,
    height: 26 / 18,
    letterSpacing: -0.2,
  );

  static const TextStyle headingMd = TextStyle(
    fontSize: fontMd,
    fontWeight: FontWeight.w600,
    color: AppColors.textPrimary,
    height: 24 / 16,
  );

  static const TextStyle titleMedium = TextStyle(
    fontSize: fontMd,
    fontWeight: FontWeight.w600,
    color: AppColors.textPrimary,
    height: 24 / 16,
  );

  static const TextStyle titleSmall = TextStyle(
    fontSize: fontSm,
    fontWeight: FontWeight.w600,
    color: AppColors.textPrimary,
    height: 20 / 14,
  );

  static const TextStyle body = TextStyle(
    fontSize: fontSm,
    fontWeight: FontWeight.w400,
    color: AppColors.textSecondary,
    height: 20 / 14,
  );

  static const TextStyle bodyMedium = TextStyle(
    fontSize: fontSm,
    fontWeight: FontWeight.w500,
    color: AppColors.textPrimary,
    height: 20 / 14,
  );

  static const TextStyle bodySmall = TextStyle(
    fontSize: fontXs,
    fontWeight: FontWeight.w400,
    color: AppColors.textSecondary,
    height: 16 / 12,
  );

  static const TextStyle bodySmallBold = TextStyle(
    fontSize: fontXs,
    fontWeight: FontWeight.w600,
    color: AppColors.textPrimary,
    height: 16 / 12,
  );

  static const TextStyle caption = TextStyle(
    fontSize: fontXs,
    fontWeight: FontWeight.w400,
    color: AppColors.textMuted,
    height: 16 / 12,
  );

  static const TextStyle captionMedium = TextStyle(
    fontSize: fontXs,
    fontWeight: FontWeight.w500,
    color: AppColors.textSecondary,
    height: 16 / 12,
  );

  static const TextStyle sectionHeader = TextStyle(
    fontSize: 11.0,
    fontWeight: FontWeight.w700,
    color: AppColors.textMuted,
    letterSpacing: 0.8,
  );

  static const TextStyle tiny = TextStyle(
    fontSize: fontXxs,
    fontWeight: FontWeight.w500,
    color: AppColors.textFaint,
    height: 14 / 10,
    letterSpacing: 0.3,
  );

  static const TextStyle monoCaption = TextStyle(
    fontFamily: 'monospace',
    fontSize: fontXs,
    fontWeight: FontWeight.w500,
    color: AppColors.textSecondary,
    height: 16 / 12,
  );

  static const TextStyle monoXs = TextStyle(
    fontFamily: 'monospace',
    fontSize: fontXxs,
    fontWeight: FontWeight.w500,
    color: AppColors.textMuted,
    height: 14 / 10,
  );

  // Convenient aliases for UI screens
  static const TextStyle heading1 = headingXxl;
  static const TextStyle heading2 = headingXl;
  static const TextStyle heading3 = headingLg;
  static const TextStyle bodyLarge = bodyMedium;
  static const TextStyle label = sectionHeader;
}
