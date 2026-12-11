import 'package:flutter/material.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';

/// A persistent amber banner that appears on health screens in Demo Mode.
/// Clearly distinguishes simulated data from real clinical measurements.
class DemoModeBanner extends StatefulWidget {
  /// If true, renders the compact single-line variant suitable for app bars.
  final bool compact;

  const DemoModeBanner({super.key, this.compact = false});

  @override
  State<DemoModeBanner> createState() => _DemoModeBannerState();
}

class _DemoModeBannerState extends State<DemoModeBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnim;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);

    _pulseAnim = Tween<double>(begin: 0.5, end: 1.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.compact ? _buildCompact() : _buildFull();
  }

  Widget _buildCompact() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFFFA726).withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
        border: Border.all(
          color: const Color(0xFFFFA726).withValues(alpha: 0.4),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            opacity: _pulseAnim,
            child: Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFFFFA726),
              ),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            'DEMO',
            style: AppTypography.monoXs.copyWith(
              color: const Color(0xFFFFA726),
              fontWeight: FontWeight.bold,
              fontSize: 9,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFull() {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: 10,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFFFA726).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        border: Border.all(
          color: const Color(0xFFFFA726).withValues(alpha: 0.3),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          FadeTransition(
            opacity: _pulseAnim,
            child: Container(
              width: 8,
              height: 8,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFFFFA726),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'DEMO MODE — Simulated Wearable Data',
                  style: AppTypography.monoXs.copyWith(
                    color: const Color(0xFFFFA726),
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Not clinical data · For demonstration purposes only',
                  style: AppTypography.tiny.copyWith(
                    color: const Color(0xFFFFA726).withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
          const Icon(
            Icons.science_rounded,
            color: Color(0xFFFFA726),
            size: 16,
          ),
        ],
      ),
    );
  }
}
