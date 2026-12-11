import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';

/// CardioCore Reusable StatusCard Widget
/// Hero cardiovascular state dashboard card with authentic rhythmic pulse animation.
class StatusCard extends StatefulWidget {
  final int score;
  final String stateLabel;
  final String trajectory;
  final bool wearableConnected;
  final dynamic wearableStatus; // 'LIVE', 'STALE', 'DISCONNECTED', or WearableLiveStatus enum
  final int? batteryLevel;
  final String lastUpdated;

  const StatusCard({
    super.key,
    required this.score,
    required this.stateLabel,
    required this.trajectory,
    required this.wearableConnected,
    this.wearableStatus = 'LIVE',
    this.batteryLevel = 78,
    this.lastUpdated = 'Just now',
  });

  @override
  State<StatusCard> createState() => _StatusCardState();
}

class _StatusCardState extends State<StatusCard> with SingleTickerProviderStateMixin {
  late final AnimationController _cardiacController;
  late final Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    // Authentic cardiac cycle animation (~1.1s period: lub-dub then pause)
    _cardiacController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat();

    _pulseAnimation = TweenSequence<double>([
      // Beat 1: Systole lub (0 - 120ms)
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 1.08).chain(CurveTween(curve: Curves.easeOut)),
        weight: 12,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.08, end: 1.0).chain(CurveTween(curve: Curves.easeIn)),
        weight: 10,
      ),
      // Beat 2: Systole dub (220ms - 420ms)
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 1.04).chain(CurveTween(curve: Curves.easeOut)),
        weight: 10,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.04, end: 1.0).chain(CurveTween(curve: Curves.easeIn)),
        weight: 12,
      ),
      // Diastolic rest pause (420ms - 1100ms)
      TweenSequenceItem(
        tween: ConstantTween<double>(1.0),
        weight: 56,
      ),
    ]).animate(_cardiacController);
  }

  @override
  void dispose() {
    _cardiacController.dispose();
    super.dispose();
  }

  String get _normalizedStatus {
    if (widget.wearableStatus is Enum) {
      return (widget.wearableStatus as Enum).name.toUpperCase();
    }
    return widget.wearableStatus.toString().toUpperCase();
  }

  Color _getConnectionColor() {
    final s = _normalizedStatus;
    if (s == 'LIVE' || (widget.wearableConnected && s.isEmpty)) {
      return AppColors.successGreen;
    } else if (s == 'STALE') {
      return AppColors.attentionAmber;
    } else if (s == 'RECONNECTING') {
      return AppColors.dataCyanBright;
    }
    return AppColors.textMuted;
  }

  String _getConnectionText() {
    final battStr = widget.batteryLevel != null ? ' • ${widget.batteryLevel}%' : '';
    final s = _normalizedStatus;
    if (s == 'LIVE') {
      return 'Sensor Live$battStr';
    } else if (s == 'STALE') {
      return 'Sensor Stale';
    } else if (s == 'RECONNECTING') {
      return 'Reconnecting...';
    } else if (widget.wearableConnected) {
      return 'Connected$battStr';
    }
    return 'Sensor Offline';
  }

  @override
  Widget build(BuildContext context) {
    final statusConfig = AppStatusColors.fromLabel(widget.stateLabel);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.radiusLg,
        border: Border.all(color: AppColors.border, width: 1.0),
      ),
      child: Column(
        children: [
          // Top Row: Status badge and connection status
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Clinical status badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 5),
                decoration: BoxDecoration(
                  color: statusConfig.glow,
                  borderRadius: AppRadius.radiusPill,
                  border: Border.all(color: statusConfig.primary, width: 1.0),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedBuilder(
                      animation: _pulseAnimation,
                      builder: (context, child) {
                        return Transform.scale(
                          scale: _pulseAnimation.value,
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: statusConfig.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 6),
                    Text(
                      statusConfig.label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: statusConfig.primary,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),

              // Connection status pill
              Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.surfaceSubtle,
                  borderRadius: AppRadius.radiusPill,
                  border: Border.all(color: AppColors.borderSubtle, width: 1.0),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: _getConnectionColor(),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _getConnectionText(),
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // Main Score Center with Animated Pulse
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
            child: Column(
              children: [
                AnimatedBuilder(
                  animation: _pulseAnimation,
                  builder: (context, child) {
                    return Transform.scale(
                      scale: _pulseAnimation.value,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          const Text(
                            '🫀',
                            style: TextStyle(fontSize: 32),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${widget.score}',
                            style: const TextStyle(
                              fontSize: 60,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                              letterSpacing: -1.0,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Text(
                            '/100',
                            style: TextStyle(
                              fontSize: AppTypography.fontLg,
                              color: AppColors.textMuted,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 4),
                Text(
                  'Cardiovascular Score • ${widget.trajectory}',
                  style: AppTypography.body,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
