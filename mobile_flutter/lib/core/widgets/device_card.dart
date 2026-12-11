import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_typography.dart';
import '../../app/theme/app_spacing.dart';

class DeviceCard extends StatelessWidget {
  final String deviceName;
  final String deviceMac;
  final bool isConnected;
  final int? batteryLevel;
  final String signalQuality;
  final String firmwareVersion;
  final VoidCallback? onSync;
  final VoidCallback? onDisconnect;
  final VoidCallback? onReconnect;
  final bool isSyncing;

  const DeviceCard({
    super.key,
    required this.deviceName,
    required this.deviceMac,
    required this.isConnected,
    required this.batteryLevel,
    required this.signalQuality,
    required this.firmwareVersion,
    this.onSync,
    this.onDisconnect,
    this.onReconnect,
    this.isSyncing = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: AppColors.border),
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                alignment: Alignment.center,
                child: const Text('⌚', style: TextStyle(fontSize: 24)),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          deviceName,
                          style: AppTypography.bodySmall.copyWith(
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: isConnected
                                ? AppColors.successGreen.withValues(alpha: 0.15)
                                : AppColors.attentionAmber.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isConnected
                                      ? AppColors.successGreen
                                      : AppColors.attentionAmber,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                isConnected ? 'CONNECTED' : 'DISCONNECTED',
                                style: AppTypography.caption.copyWith(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700,
                                  color: isConnected
                                      ? AppColors.successGreen
                                      : AppColors.attentionAmber,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'ESP32-C3 Wearable • MAC: $deviceMac',
                      style: AppTypography.caption.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
            decoration: BoxDecoration(
              color: AppColors.surfaceSubtle,
              borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('BATTERY', style: AppTypography.label.copyWith(fontSize: 9)),
                      const SizedBox(height: 2),
                      Text(
                        batteryLevel != null ? '🔋 $batteryLevel%' : 'Unavailable',
                        style: AppTypography.bodySmall.copyWith(
                          fontWeight: FontWeight.w700,
                          color: batteryLevel == null
                              ? AppColors.textMuted
                              : (batteryLevel! > 20
                                  ? AppColors.textPrimary
                                  : AppColors.attentionAmber),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(width: 1, height: 28, color: AppColors.borderSubtle),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('SIGNAL (SQI)', style: AppTypography.label.copyWith(fontSize: 9)),
                        const SizedBox(height: 2),
                        Text(
                          '📶 $signalQuality',
                          style: AppTypography.bodySmall.copyWith(
                            fontWeight: FontWeight.w700,
                            color: AppColors.brandTealBright,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Container(width: 1, height: 28, color: AppColors.borderSubtle),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('FIRMWARE', style: AppTypography.label.copyWith(fontSize: 9)),
                        const SizedBox(height: 2),
                        Text(
                          firmwareVersion,
                          style: AppTypography.bodySmall.copyWith(
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              if (isConnected && onSync != null) ...[
                Expanded(
                  child: ElevatedButton(
                    onPressed: isSyncing ? null : onSync,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.brandTeal,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                      ),
                    ),
                    child: isSyncing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : Text(
                            'Sync Telemetry',
                            style: AppTypography.caption.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
              ],
              Expanded(
                child: OutlinedButton(
                  onPressed: isConnected ? onDisconnect : onReconnect,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(
                      color: isConnected
                          ? AppColors.urgentRed.withValues(alpha: 0.5)
                          : AppColors.brandTealBright,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                    ),
                  ),
                  child: Text(
                    isConnected ? 'Disconnect' : 'Connect Wearable',
                    style: AppTypography.caption.copyWith(
                      color: isConnected ? AppColors.urgentRed : AppColors.brandTealBright,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
