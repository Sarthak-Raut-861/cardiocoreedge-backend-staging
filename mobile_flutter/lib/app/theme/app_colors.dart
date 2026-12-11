import 'package:flutter/material.dart';

/// CardioCore Design System - Colors
/// Dark Modern Medical-Tech Theme
/// Brand Positioning: "Know Your Normal"
abstract class AppColors {
  // Background & Core Surfaces
  static const Color background = Color(0xFF0A0E1A); // Deep midnight navy base
  static const Color surface = Color(0xFF121927); // Card & component background
  static const Color surfaceElevated = Color(0xFF1A2338); // Elevated cards & modal background
  static const Color surfaceSubtle = Color(0xFF0F1524); // Dark recessed container background
  static const Color surfaceHover = Color(0xFF222D46); // Active / pressed surface state

  // Borders & Dividers
  static const Color border = Color(0xFF1E293B); // Default container border
  static const Color borderSubtle = Color(0xFF162032); // Subtle separator line
  static const Color borderFocus = Color(0xFF14B8A6); // Focused input border (Brand teal)
  static const Color borderGlow = Color(0x5914B8A6);

  // Brand Accents
  static const Color brandTeal = Color(0xFF0D9488); // Deep clinical teal
  static const Color brandTealBright = Color(0xFF14B8A6); // Interactive bright teal
  static const Color brandTealGlow = Color(0x2E14B8A6);
  static const Color brandCrimson = Color(0xFFE11D48); // CardioCore heart accent / urgent beacon
  static const Color brandRose = Color(0xFFFB7185); // Soft cardiac red
  static const Color brandCrimsonGlow = Color(0x38E11D48);

  // Data & Biosignals
  static const Color dataCyan = Color(0xFF06B6D4); // Heart rate / SpO2 data
  static const Color dataCyanBright = Color(0xFF38BDF8); // Real-time telemetry pulse
  static const Color dataCyanGlow = Color(0x3338BDF8);
  static const Color ecgWaveform = Color(0xFF22D3EE); // Sharp crisp ECG line

  // Clinical Status & Risk Hierarchy
  static const Color successGreen = Color(0xFF10B981); // Optimal / normal baseline
  static const Color successGreenDark = Color(0xFF059669);
  static const Color successGreenGlow = Color(0x3310B981);

  static const Color attentionAmber = Color(0xFFF59E0B); // Moderate deviation / alert
  static const Color attentionAmberDark = Color(0xFFD97706);
  static const Color attentionAmberGlow = Color(0x33F59E0B);

  static const Color urgentRed = Color(0xFFEF4444); // Severe deviation / urgent review
  static const Color urgentRedDark = Color(0xFFDC2626);
  static const Color urgentRedGlow = Color(0x40EF4444);

  // Digital Twin System
  static const Color twinViolet = Color(0xFF8B5CF6); // Digital twin AI model
  static const Color twinVioletBright = Color(0xFFA78BFA); // Digital twin highlight
  static const Color twinVioletGlow = Color(0x388B5CF6);

  // Text & Typography
  static const Color textPrimary = Color(0xFFF8FAFC); // High-emphasis white
  static const Color textSecondary = Color(0xFFCBD5E1); // Medium-emphasis soft slate
  static const Color textMuted = Color(0xFF94A3B8); // Secondary metrics / captions
  static const Color textFaint = Color(0xFF64748B); // Disabled / inactive indicators
  static const Color textInverse = Color(0xFF0A0E1A); // Black on bright badges

  // Transparent Overlays
  static const Color overlay = Color(0xBF0A0E1A);

  // Convenience Aliases
  static const Color crimsonBright = brandRose;
  static const Color warningAmber = attentionAmber;
  static const Color surfaceHigh = surfaceElevated;
  static const Color modalBackdrop = Color(0xD9030712);
}

class StatusColorConfig {
  final Color primary;
  final Color glow;
  final String label;

  const StatusColorConfig({
    required this.primary,
    required this.glow,
    required this.label,
  });
}

abstract class AppStatusColors {
  static const StatusColorConfig optimal = StatusColorConfig(
    primary: AppColors.successGreen,
    glow: AppColors.successGreenGlow,
    label: 'Optimal',
  );

  static const StatusColorConfig stable = StatusColorConfig(
    primary: AppColors.brandTealBright,
    glow: AppColors.brandTealGlow,
    label: 'Stable (Baseline)',
  );

  static const StatusColorConfig borderline = StatusColorConfig(
    primary: Color(0xFF38BDF8),
    glow: AppColors.dataCyanGlow,
    label: 'Borderline',
  );

  static const StatusColorConfig elevated = StatusColorConfig(
    primary: Color(0xFF38BDF8),
    glow: AppColors.dataCyanGlow,
    label: 'Elevated State',
  );

  static const StatusColorConfig attention = StatusColorConfig(
    primary: AppColors.attentionAmber,
    glow: AppColors.attentionAmberGlow,
    label: 'Attention Required',
  );

  static const StatusColorConfig moderate = StatusColorConfig(
    primary: AppColors.attentionAmber,
    glow: AppColors.attentionAmberGlow,
    label: 'Moderate Deviation',
  );

  static const StatusColorConfig high = StatusColorConfig(
    primary: Color(0xFFF97316),
    glow: Color(0x33F97316),
    label: 'High Attention',
  );

  static const StatusColorConfig critical = StatusColorConfig(
    primary: AppColors.urgentRed,
    glow: AppColors.urgentRedGlow,
    label: 'Urgent Review',
  );

  static StatusColorConfig fromLabel(String label) {
    switch (label.toUpperCase()) {
      case 'OPTIMAL':
        return optimal;
      case 'STABLE':
        return stable;
      case 'BORDERLINE':
        return borderline;
      case 'ELEVATED':
        return elevated;
      case 'ATTENTION':
        return attention;
      case 'MODERATE':
        return moderate;
      case 'HIGH':
        return high;
      case 'CRITICAL':
        return critical;
      default:
        return stable;
    }
  }
}
