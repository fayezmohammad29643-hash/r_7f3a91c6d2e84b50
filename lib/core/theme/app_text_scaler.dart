import 'package:flutter/widgets.dart';

/// Makes the device text scaler available to Quran text that must keep its
/// user-selected size, even while the rest of the app is capped.
class AppTextScalerScope extends InheritedWidget {
  const AppTextScalerScope({
    required this.platformTextScaler,
    required super.child,
    super.key,
  });

  final TextScaler platformTextScaler;

  static TextScaler platformOf(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<AppTextScalerScope>();
    return scope?.platformTextScaler ?? MediaQuery.textScalerOf(context);
  }

  @override
  bool updateShouldNotify(AppTextScalerScope oldWidget) {
    return platformTextScaler != oldWidget.platformTextScaler;
  }
}

/// Applies an absolute 15 logical-pixel ceiling to application UI text.
/// Unlike a scale-factor clamp, this also limits explicitly oversized
/// TextStyles while preserving smaller text and the platform's scaling curve.
class CappedAppTextScaler extends TextScaler {
  const CappedAppTextScaler({
    required this.base,
    this.maxFontSize = 15.0,
  });

  final TextScaler base;
  final double maxFontSize;

  @override
  double scale(double fontSize) {
    final scaled = base.scale(fontSize);
    return scaled > maxFontSize ? maxFontSize : scaled;
  }

  @override
  double get textScaleFactor => base.scale(1.0);

  @override
  bool operator ==(Object other) {
    return other is CappedAppTextScaler &&
        other.base == base &&
        other.maxFontSize == maxFontSize;
  }

  @override
  int get hashCode => Object.hash(base, maxFontSize);
}
