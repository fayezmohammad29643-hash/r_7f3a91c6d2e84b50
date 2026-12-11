import 'dart:math' as math;
import 'dart:ui' show Offset;

/// Pure, non-destructive transforms for an image embed inside a note.
/// The original image file is never rewritten; only these display values are
/// returned to the Markdown-backed editor for its current image source.
class NoteImageTransform {
  const NoteImageTransform._();

  static const double minWidth = 80;
  static const double defaultWidth = 320;
  static const double maxPersistedWidth = 1600;

  static double scaledWidth({
    required double startingWidth,
    required double scale,
    double min = minWidth,
    double max = maxPersistedWidth,
  }) {
    final safeScale = scale.isFinite && scale > 0 ? scale : 1.0;
    final safeStart = startingWidth.isFinite ? startingWidth : defaultWidth;
    final safeMin = math.max(1.0, min);
    final safeMax = math.max(safeMin, max);
    return (safeStart * safeScale).clamp(safeMin, safeMax).toDouble();
  }

  static double rotatedAngle({
    required double startingAngle,
    required double rotationDelta,
  }) {
    final start = startingAngle.isFinite ? startingAngle : 0.0;
    final delta = rotationDelta.isFinite ? rotationDelta : 0.0;
    final fullTurn = math.pi * 2;
    final value = (start + delta + math.pi) % fullTurn;
    return (value - math.pi).toDouble();
  }

  static Offset clampedOffset({
    required Offset offset,
    required double maxHorizontal,
    double maxVertical = 240,
  }) {
    final horizontalLimit = maxHorizontal.isFinite
        ? math.max(0.0, maxHorizontal)
        : 0.0;
    final verticalLimit = maxVertical.isFinite
        ? math.max(0.0, maxVertical)
        : 0.0;
    return Offset(
      (offset.dx.isFinite ? offset.dx : 0.0)
          .clamp(-horizontalLimit, horizontalLimit)
          .toDouble(),
      (offset.dy.isFinite ? offset.dy : 0.0)
          .clamp(-verticalLimit, verticalLimit)
          .toDouble(),
    );
  }

  static Map<String, dynamic> applyToData({
    required Map<String, dynamic> original,
    required double width,
    required double rotation,
    double? offsetX,
    double? offsetY,
  }) {
    final safeWidth = scaledWidth(startingWidth: width, scale: 1);
    final savedOffset = clampedOffset(
      offset: Offset(
        offsetX ?? _asDouble(original['canvas_offset_x']),
        offsetY ?? _asDouble(original['canvas_offset_y']),
      ),
      maxHorizontal: math.max(0.0, safeWidth - minWidth),
    );
    return <String, dynamic>{
      ...original,
      'canvas_width': safeWidth,
      'canvas_rotation': rotatedAngle(
        startingAngle: rotation,
        rotationDelta: 0,
      ),
      'canvas_offset_x': savedOffset.dx,
      'canvas_offset_y': savedOffset.dy,
    };
  }

  static double _asDouble(Object? value) {
    if (value is num && value.isFinite) return value.toDouble();
    return 0;
  }
}
