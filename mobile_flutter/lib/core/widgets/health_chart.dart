import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';
import '../../app/theme/app_typography.dart';

/// Reusable HealthChart Component for Multi-Range Time Series Vitals.
/// Renders smooth spline curve, data points, and baseline comparison reference.
class HealthChart extends StatefulWidget {
  final String title;
  final List<double> data;
  final List<String> labels;
  final String unit;
  final Color lineColor;
  final double? baselineValue;
  final List<String> ranges;
  final String? selectedRange;
  final ValueChanged<String>? onRangeChange;
  final double? minVal;
  final double? maxVal;

  const HealthChart({
    super.key,
    required this.title,
    required this.data,
    required this.labels,
    required this.unit,
    this.lineColor = AppColors.brandTealBright,
    this.baselineValue,
    this.ranges = const ['24H', '7D', '30D', '3M', '1Y'],
    this.selectedRange,
    this.onRangeChange,
    this.minVal,
    this.maxVal,
  });

  @override
  State<HealthChart> createState() => _HealthChartState();
}

class _HealthChartState extends State<HealthChart> {
  late String _currentRange;

  @override
  void initState() {
    super.initState();
    _currentRange = widget.selectedRange ?? '7D';
  }

  @override
  void didUpdateWidget(covariant HealthChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedRange != null && widget.selectedRange != _currentRange) {
      _currentRange = widget.selectedRange!;
    }
  }

  void _onRangeSelect(String range) {
    setState(() => _currentRange = range);
    widget.onRangeChange?.call(range);
  }

  @override
  Widget build(BuildContext context) {
    final validData = widget.data.isNotEmpty ? widget.data : [70.0, 72.0, 71.0, 74.0, 73.0, 75.0, 74.0];
    final latestVal = validData.last;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header with latest value and range pills
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    style: AppTypography.captionMedium.copyWith(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        latestVal.toStringAsFixed(latestVal.truncateToDouble() == latestVal ? 0 : 1),
                        style: AppTypography.headingXl.copyWith(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        widget.unit,
                        style: AppTypography.tiny.copyWith(color: AppColors.textMuted),
                      ),
                    ],
                  ),
                ],
              ),

              // Range selector pills
              Row(
                mainAxisSize: MainAxisSize.min,
                children: widget.ranges.map((r) {
                  final isSelected = _currentRange == r;
                  return InkWell(
                    onTap: () => _onRangeSelect(r),
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      margin: const EdgeInsets.only(left: 3),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.brandTeal.withValues(alpha: 0.2)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: isSelected ? AppColors.brandTealBright : Colors.transparent,
                        ),
                      ),
                      child: Text(
                        r,
                        style: AppTypography.tiny.copyWith(
                          color: isSelected ? AppColors.brandTealBright : AppColors.textMuted,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                          fontSize: 10,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),

          // CustomPainter Spline Chart
          SizedBox(
            width: double.infinity,
            height: 120,
            child: CustomPaint(
              painter: _HealthTimeSeriesPainter(
                data: validData,
                lineColor: widget.lineColor,
                baselineValue: widget.baselineValue,
                minVal: widget.minVal,
                maxVal: widget.maxVal,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),

          // Labels
          if (widget.labels.isNotEmpty)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: widget.labels.map((l) {
                return Text(
                  l,
                  style: AppTypography.monoXs.copyWith(color: AppColors.textMuted, fontSize: 9),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}

class _HealthTimeSeriesPainter extends CustomPainter {
  final List<double> data;
  final Color lineColor;
  final double? baselineValue;
  final double? minVal;
  final double? maxVal;

  _HealthTimeSeriesPainter({
    required this.data,
    required this.lineColor,
    this.baselineValue,
    this.minVal,
    this.maxVal,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;

    final autoMin = data.reduce((a, b) => a < b ? a : b);
    final autoMax = data.reduce((a, b) => a > b ? a : b);
    final dMin = minVal ?? (autoMin * 0.95);
    final dMax = maxVal ?? (autoMax * 1.05);
    final range = (dMax - dMin == 0) ? 1.0 : (dMax - dMin);

    final paddingX = 12.0;
    final paddingY = 12.0;
    final usableW = size.width - paddingX * 2;
    final usableH = size.height - paddingY * 2;

    // Grid lines
    final gridPaint = Paint()
      ..color = AppColors.borderSubtle
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(paddingX, paddingY), Offset(size.width - paddingX, paddingY), gridPaint);
    canvas.drawLine(Offset(paddingX, size.height / 2), Offset(size.width - paddingX, size.height / 2), gridPaint);
    canvas.drawLine(Offset(paddingX, size.height - paddingY), Offset(size.width - paddingX, size.height - paddingY), gridPaint);

    // Baseline reference dashed line
    if (baselineValue != null) {
      final baseY = size.height - paddingY - ((baselineValue! - dMin) / range) * usableH;
      if (baseY >= paddingY && baseY <= size.height - paddingY) {
        final basePaint = Paint()
          ..color = AppColors.brandTealBright.withValues(alpha: 0.5)
          ..strokeWidth = 1.0;
        double startX = paddingX;
        while (startX < size.width - paddingX) {
          canvas.drawLine(Offset(startX, baseY), Offset(startX + 4, baseY), basePaint);
          startX += 8;
        }
      }
    }

    // Points
    final points = <Offset>[];
    for (int i = 0; i < data.length; i++) {
      final x = paddingX + (i / (data.length - 1)) * usableW;
      final y = size.height - paddingY - ((data[i] - dMin) / range) * usableH;
      points.add(Offset(x, y));
    }

    // Spline curve
    final path = Path();
    path.moveTo(points.first.dx, points.first.dy);
    for (int i = 0; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      final cx = (p0.dx + p1.dx) / 2;
      path.cubicTo(cx, p0.dy, cx, p1.dy, p1.dx, p1.dy);
    }

    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, linePaint);

    // Data dots
    final dotPaint = Paint()..color = lineColor;
    for (final pt in points) {
      canvas.drawCircle(pt, 3.0, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _HealthTimeSeriesPainter oldDelegate) {
    return oldDelegate.data != data || oldDelegate.lineColor != lineColor;
  }
}
