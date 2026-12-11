import 'package:flutter/widgets.dart';

/// Captures a normalized scroll location so it can be restored in another
/// renderer whose content height and viewport dimensions may differ.
class NoteModeScrollProgress {
  const NoteModeScrollProgress(this.fraction);

  final double fraction;

  static NoteModeScrollProgress? capture(ScrollController controller) {
    if (!controller.hasClients || controller.positions.length != 1) return null;
    final position = controller.position;
    if (!position.hasContentDimensions) return null;

    final minExtent = position.minScrollExtent;
    final maxExtent = position.maxScrollExtent;
    final pixels = position.pixels;
    final range = maxExtent - minExtent;
    if (!minExtent.isFinite || !maxExtent.isFinite || !pixels.isFinite || !range.isFinite) {
      return null;
    }
    if (range <= 0) return const NoteModeScrollProgress(0);
    final fraction = ((pixels - minExtent) / range)
        .clamp(0.0, 1.0)
        .toDouble();
    return NoteModeScrollProgress(fraction);
  }

  void restore(ScrollController controller) {
    if (!controller.hasClients || controller.positions.length != 1) return;
    final position = controller.position;
    if (!position.hasContentDimensions) return;

    final minExtent = position.minScrollExtent;
    final maxExtent = position.maxScrollExtent;
    final range = maxExtent - minExtent;
    if (!minExtent.isFinite || !maxExtent.isFinite || !range.isFinite) return;
    final safeFraction = fraction.isFinite
        ? fraction.clamp(0.0, 1.0).toDouble()
        : 0.0;
    final target = minExtent + range * safeFraction;
    controller.jumpTo(target.clamp(minExtent, maxExtent).toDouble());
  }
}
