import 'package:flutter/material.dart';

import '../constants/app_colors.dart';

/// Paints a repeated schedule pattern over the full bounds of its child.
/// The preview and the schedule use this same painter to stay visually aligned.
class SchedulePatternBackground extends StatelessWidget {
  const SchedulePatternBackground({
    super.key,
    required this.layout,
    required this.spacing,
    required this.contrast,
    required this.color,
    required this.child,
  });

  final String layout;
  final double spacing;
  final double contrast;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _SchedulePatternPainter(
          layout: layout,
          spacing: spacing,
          contrast: contrast,
          color: color,
        ),
        child: child,
      );
}

/// Compact pattern separator used inside the task editor.
class ConfigurableLineDivider extends StatelessWidget {
  const ConfigurableLineDivider({
    super.key,
    required this.useDots,
    this.layout,
    this.spacing = 14,
    this.contrast = 0.65,
    this.color = AppColors.borderLight,
  });

  final bool useDots;
  final String? layout;
  final double spacing;
  final double contrast;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: spacing,
        width: double.infinity,
        child: CustomPaint(
          painter: _SchedulePatternPainter(
            layout: layout ?? (useDots ? 'dots' : 'lines'),
            spacing: spacing,
            contrast: contrast,
            color: color,
          ),
        ),
      );
}

class _SchedulePatternPainter extends CustomPainter {
  const _SchedulePatternPainter({
    required this.layout,
    required this.spacing,
    required this.contrast,
    required this.color,
  });

  final String layout;
  final double spacing;
  final double contrast;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || spacing <= 0) return;

    final paint = Paint()
      ..color = color.withValues(alpha: contrast.clamp(0.1, 1.0).toDouble())
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke;
    final offset = spacing / 2;

    if (layout == 'lines') {
      for (double y = offset; y < size.height; y += spacing) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      }
      return;
    }

    if (layout == 'grid') {
      for (double x = offset; x < size.width; x += spacing) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      }
      for (double y = offset; y < size.height; y += spacing) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      }
      return;
    }

    final dotPaint = Paint()
      ..color = paint.color
      ..style = PaintingStyle.fill;
    for (double y = offset; y < size.height; y += spacing) {
      for (double x = offset; x < size.width; x += spacing) {
        canvas.drawCircle(Offset(x, y), 1.15, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SchedulePatternPainter oldDelegate) =>
      oldDelegate.layout != layout ||
      oldDelegate.spacing != spacing ||
      oldDelegate.contrast != contrast ||
      oldDelegate.color != color;
}
