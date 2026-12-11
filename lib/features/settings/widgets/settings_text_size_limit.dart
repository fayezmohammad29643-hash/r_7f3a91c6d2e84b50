import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Keeps rendered typography in settings screens at or below 15 logical px.
/// Smaller text still respects the user's accessibility text scaling.
class SettingsTextSizeLimit extends StatelessWidget {
  const SettingsTextSizeLimit({super.key, required this.child});

  final Widget child;
  static const double maxFontSize = 15;

  TextStyle? _capStyle(TextStyle? style) {
    if (style == null) return null;
    final size = style.fontSize ?? 14;
    return style.copyWith(fontSize: math.min(size, maxFontSize).toDouble());
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final currentTheme = Theme.of(context);
    final textTheme = currentTheme.textTheme;
    final cappedTextTheme = textTheme.copyWith(
      displayLarge: _capStyle(textTheme.displayLarge),
      displayMedium: _capStyle(textTheme.displayMedium),
      displaySmall: _capStyle(textTheme.displaySmall),
      headlineLarge: _capStyle(textTheme.headlineLarge),
      headlineMedium: _capStyle(textTheme.headlineMedium),
      headlineSmall: _capStyle(textTheme.headlineSmall),
      titleLarge: _capStyle(textTheme.titleLarge),
      titleMedium: _capStyle(textTheme.titleMedium),
      titleSmall: _capStyle(textTheme.titleSmall),
      bodyLarge: _capStyle(textTheme.bodyLarge),
      bodyMedium: _capStyle(textTheme.bodyMedium),
      bodySmall: _capStyle(textTheme.bodySmall),
      labelLarge: _capStyle(textTheme.labelLarge),
      labelMedium: _capStyle(textTheme.labelMedium),
      labelSmall: _capStyle(textTheme.labelSmall),
    );

    return Theme(
      data: currentTheme.copyWith(textTheme: cappedTextTheme),
      child: MediaQuery(
        data: media.copyWith(
          textScaler: _CappedTextScaler(
            parent: media.textScaler,
            maxFontSize: maxFontSize,
          ),
        ),
        child: child,
      ),
    );
  }
}

class _CappedTextScaler extends TextScaler {
  const _CappedTextScaler({required this.parent, required this.maxFontSize});

  final TextScaler parent;
  final double maxFontSize;

  @override
  double scale(double fontSize) => math.min(parent.scale(fontSize), maxFontSize).toDouble();

  // TextScaler still requires this deprecated compatibility getter in Flutter 3.47.x.
  // Keep the underlying system estimate; the actual per-size cap is enforced by scale().
  @override
  double get textScaleFactor => parent.scale(1.0);

  @override
  bool operator ==(Object other) =>
      other is _CappedTextScaler &&
      other.parent == parent &&
      other.maxFontSize == maxFontSize;

  @override
  int get hashCode => Object.hash(parent, maxFontSize);
}
