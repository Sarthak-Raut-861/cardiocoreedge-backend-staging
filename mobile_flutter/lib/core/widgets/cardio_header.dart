import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';

/// CardioCore Top Application Header Widget
class CardioHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool showStatus;
  final bool showBack;
  final VoidCallback? onBackPress;
  final bool wearableConnected;
  final int? batteryLevel;
  final VoidCallback? onAlertPress;
  final int unreadAlertsCount;

  const CardioHeader({
    super.key,
    this.title = 'CardioCore',
    this.subtitle,
    this.showStatus = true,
    this.showBack = false,
    this.onBackPress,
    this.wearableConnected = true,
    this.batteryLevel,
    this.onAlertPress,
    this.unreadAlertsCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top + 8.0;

    return Container(
      padding: EdgeInsets.only(
        top: topPadding,
        left: AppSpacing.screenPadding,
        right: AppSpacing.screenPadding,
        bottom: AppSpacing.md,
      ),
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(
          bottom: BorderSide(color: AppColors.borderSubtle, width: 1.0),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Back button or Brand Title with Pulse Dot
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showBack) ...[
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: const Icon(
                    Icons.arrow_back_ios_new_rounded,
                    color: AppColors.textPrimary,
                    size: 18,
                  ),
                  onPressed: onBackPress,
                ),
                const SizedBox(width: AppSpacing.sm),
              ] else ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: AppColors.brandCrimson,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: AppTypography.headingLg.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: AppTypography.captionMedium.copyWith(
                        color: AppColors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),

          // Right Status & Actions Area
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showStatus) ...[
                // Wearable Bluetooth Status Pill
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: 4.0,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: AppRadius.radiusPill,
                    border: Border.all(
                      color: wearableConnected
                          ? AppColors.brandTeal.withValues(alpha: 0.3)
                          : AppColors.borderSubtle,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: wearableConnected
                              ? AppColors.brandTealBright
                              : AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        wearableConnected
                            ? (batteryLevel != null ? '$batteryLevel%' : 'BLE Live')
                            : 'Offline',
                        style: AppTypography.tiny.copyWith(
                          color: wearableConnected
                              ? AppColors.textPrimary
                              : AppColors.textMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
              ],

              // Alert Notification Icon with Badge
              Stack(
                clipBehavior: Clip.none,
                children: [
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: const Icon(
                      Icons.notifications_none_rounded,
                      color: AppColors.textPrimary,
                      size: 22,
                    ),
                    onPressed: onAlertPress,
                  ),
                  if (unreadAlertsCount > 0)
                    Positioned(
                      right: -3,
                      top: -3,
                      child: Container(
                        padding: const EdgeInsets.all(2.5),
                        decoration: const BoxDecoration(
                          color: AppColors.urgentRed,
                          shape: BoxShape.circle,
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 14,
                          minHeight: 14,
                        ),
                        child: Text(
                          '$unreadAlertsCount',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),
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
