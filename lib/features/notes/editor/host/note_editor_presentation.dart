import 'package:flutter/material.dart';

/// Bounded, serializable presentation contract for the local CodeMirror page.
///
/// The Flutter host owns application theme, locale, text scaling and viewport
/// metrics. JavaScript receives only these primitive values; it never receives
/// arbitrary CSS, HTML, paths, or platform objects.
class NoteEditorPresentation {
  const NoteEditorPresentation({
    required this.brightness,
    required this.languageTag,
    required this.fallbackDirection,
    required this.fontSize,
    required this.lineHeight,
    required this.fontFamily,
    required this.surface,
    required this.foreground,
    required this.muted,
    required this.accent,
    required this.border,
    required this.selectionBackground,
    required this.activeLineBackground,
    required this.gutterBackground,
    required this.gutterForeground,
    required this.cursor,
    required this.viewportWidth,
    required this.viewportHeight,
    required this.devicePixelRatio,
    required this.safeAreaTop,
    required this.safeAreaBottom,
    required this.keyboardInsetBottom,
    required this.keyboardVisible,
  });

  static const defaults = NoteEditorPresentation(
    brightness: 'light',
    languageTag: 'en',
    fallbackDirection: 'ltr',
    fontSize: 16,
    lineHeight: 1.65,
    fontFamily: 'monospace',
    surface: '#FFFFFF',
    foreground: '#202124',
    muted: '#5F6368',
    accent: '#3659A9',
    border: '#DADCE0',
    selectionBackground: '#DCE7FF',
    activeLineBackground: '#F5F7FA',
    gutterBackground: '#F8F9FA',
    gutterForeground: '#6B7280',
    cursor: '#202124',
    viewportWidth: 0,
    viewportHeight: 0,
    devicePixelRatio: 1,
    safeAreaTop: 0,
    safeAreaBottom: 0,
    keyboardInsetBottom: 0,
    keyboardVisible: false,
  );

  final String brightness;
  final String languageTag;
  final String fallbackDirection;
  final double fontSize;
  final double lineHeight;
  final String fontFamily;
  final String surface;
  final String foreground;
  final String muted;
  final String accent;
  final String border;
  final String selectionBackground;
  final String activeLineBackground;
  final String gutterBackground;
  final String gutterForeground;
  final String cursor;
  final double viewportWidth;
  final double viewportHeight;
  final double devicePixelRatio;
  final double safeAreaTop;
  final double safeAreaBottom;
  final double keyboardInsetBottom;
  final bool keyboardVisible;

  /// Creates a presentation snapshot from Flutter's inherited UI settings.
  ///
  /// [viewportWidth] and [viewportHeight] should be the actual bounded
  /// editor-surface constraints when available. They are logical pixels.
  factory NoteEditorPresentation.fromContext(
    BuildContext context, {
    double? viewportWidth,
    double? viewportHeight,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final media = MediaQuery.of(context);
    final direction = Directionality.maybeOf(context) ?? TextDirection.ltr;
    final locale = Localizations.maybeLocaleOf(context);
    final languageTag =
        locale?.toLanguageTag() ??
        (direction == TextDirection.rtl ? 'ar' : 'en');

    final selection = Color.alphaBlend(
      colors.primary.withValues(alpha: .24),
      colors.surface,
    );
    final activeLine = Color.alphaBlend(
      colors.onSurface.withValues(alpha: .045),
      colors.surface,
    );

    return NoteEditorPresentation(
      brightness: theme.brightness == Brightness.dark ? 'dark' : 'light',
      languageTag: languageTag,
      fallbackDirection: direction == TextDirection.rtl ? 'rtl' : 'ltr',
      fontSize: _bounded(
        media.textScaler.scale(16),
        minimum: 14,
        maximum: 32,
        fallback: 16,
      ),
      lineHeight: 1.65,
      fontFamily: 'monospace',
      surface: _colorHex(colors.surface),
      foreground: _colorHex(colors.onSurface),
      muted: _colorHex(colors.onSurfaceVariant),
      accent: _colorHex(colors.primary),
      border: _colorHex(colors.outlineVariant),
      selectionBackground: _colorHex(selection),
      activeLineBackground: _colorHex(activeLine),
      gutterBackground: _colorHex(colors.surfaceContainerHighest),
      gutterForeground: _colorHex(colors.onSurfaceVariant),
      cursor: _colorHex(colors.primary),
      viewportWidth: _bounded(
        viewportWidth ?? media.size.width,
        minimum: 0,
        maximum: 4096,
      ),
      viewportHeight: _bounded(
        viewportHeight ?? media.size.height,
        minimum: 0,
        maximum: 8192,
      ),
      devicePixelRatio: _bounded(
        media.devicePixelRatio,
        minimum: .5,
        maximum: 8,
        fallback: 1,
      ),
      safeAreaTop: _bounded(media.viewPadding.top, minimum: 0, maximum: 512),
      safeAreaBottom: _bounded(
        media.viewPadding.bottom,
        minimum: 0,
        maximum: 512,
      ),
      keyboardInsetBottom: _bounded(
        media.viewInsets.bottom,
        minimum: 0,
        maximum: 2048,
      ),
      keyboardVisible: media.viewInsets.bottom > 0,
    );
  }

  bool get isValid {
    final safeTag = RegExp(r'^[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*
    final safeColor = RegExp(r'^#[0-9A-Fa-f]{6}$');
    final colors = [
      surface,
      foreground,
      muted,
      accent,
      border,
      selectionBackground,
      activeLineBackground,
      gutterBackground,
      gutterForeground,
      cursor,
    ];

    return (brightness == 'light' || brightness == 'dark') &&
        safeTag &&
        languageTag.length <= 35 &&
        (fallbackDirection == 'ltr' || fallbackDirection == 'rtl') &&
        fontSize.isFinite &&
        fontSize >= 12 &&
        fontSize <= 32 &&
        lineHeight.isFinite &&
        lineHeight >= 1.2 &&
        lineHeight <= 2.2 &&
        (fontFamily == 'system' || fontFamily == 'monospace') &&
        colors.every((value) => safeColor.hasMatch(value)) &&
        viewportWidth.isFinite &&
        viewportWidth >= 0 &&
        viewportWidth <= 4096 &&
        viewportHeight.isFinite &&
        viewportHeight >= 0 &&
        viewportHeight <= 8192 &&
        devicePixelRatio.isFinite &&
        devicePixelRatio >= .5 &&
        devicePixelRatio <= 8 &&
        safeAreaTop.isFinite &&
        safeAreaTop >= 0 &&
        safeAreaTop <= 512 &&
        safeAreaBottom.isFinite &&
        safeAreaBottom >= 0 &&
        safeAreaBottom <= 512 &&
        keyboardInsetBottom.isFinite &&
        keyboardInsetBottom >= 0 &&
        keyboardInsetBottom <= 2048;
  }

  Map<String, Object> toJson() {
    if (!isValid) throw ArgumentError.value(this, 'presentation');
    return {
      'brightness': brightness,
      'languageTag': languageTag,
      'fallbackDirection': fallbackDirection,
      'fontSize': fontSize,
      'lineHeight': lineHeight,
      'fontFamily': fontFamily,
      'surface': surface,
      'foreground': foreground,
      'muted': muted,
      'accent': accent,
      'border': border,
      'selectionBackground': selectionBackground,
      'activeLineBackground': activeLineBackground,
      'gutterBackground': gutterBackground,
      'gutterForeground': gutterForeground,
      'cursor': cursor,
      'viewportWidth': viewportWidth,
      'viewportHeight': viewportHeight,
      'devicePixelRatio': devicePixelRatio,
      'safeAreaTop': safeAreaTop,
      'safeAreaBottom': safeAreaBottom,
      'keyboardInsetBottom': keyboardInsetBottom,
      'keyboardVisible': keyboardVisible,
    };
  }

  static double _bounded(
    double value, {
    required double minimum,
    required double maximum,
    double fallback = 0,
  }) {
    if (!value.isFinite) return fallback;
    return value.clamp(minimum, maximum).toDouble();
  }

  static String _colorHex(Color color) {
    final rgb = color.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0')}';
  }

  @override
  bool operator ==(Object other) =>
      other is NoteEditorPresentation &&
      brightness == other.brightness &&
      languageTag == other.languageTag &&
      fallbackDirection == other.fallbackDirection &&
      fontSize == other.fontSize &&
      lineHeight == other.lineHeight &&
      fontFamily == other.fontFamily &&
      surface == other.surface &&
      foreground == other.foreground &&
      muted == other.muted &&
      accent == other.accent &&
      border == other.border &&
      selectionBackground == other.selectionBackground &&
      activeLineBackground == other.activeLineBackground &&
      gutterBackground == other.gutterBackground &&
      gutterForeground == other.gutterForeground &&
      cursor == other.cursor &&
      viewportWidth == other.viewportWidth &&
      viewportHeight == other.viewportHeight &&
      devicePixelRatio == other.devicePixelRatio &&
      safeAreaTop == other.safeAreaTop &&
      safeAreaBottom == other.safeAreaBottom &&
      keyboardInsetBottom == other.keyboardInsetBottom &&
      keyboardVisible == other.keyboardVisible;

  @override
  int get hashCode => Object.hashAll([
    brightness,
    languageTag,
    fallbackDirection,
    fontSize,
    lineHeight,
    fontFamily,
    surface,
    foreground,
    muted,
    accent,
    border,
    selectionBackground,
    activeLineBackground,
    gutterBackground,
    gutterForeground,
    cursor,
    viewportWidth,
    viewportHeight,
    devicePixelRatio,
    safeAreaTop,
    safeAreaBottom,
    keyboardInsetBottom,
    keyboardVisible,
  ]);
}
)
        .hasMatch(languageTag);
    final safeColor = RegExp(r'^#[0-9A-Fa-f]{6}$');
    final colors = [
      surface,
      foreground,
      muted,
      accent,
      border,
      selectionBackground,
      activeLineBackground,
      gutterBackground,
      gutterForeground,
      cursor,
    ];

    return (brightness == 'light' || brightness == 'dark') &&
        safeTag &&
        languageTag.length <= 35 &&
        (fallbackDirection == 'ltr' || fallbackDirection == 'rtl') &&
        fontSize.isFinite &&
        fontSize >= 12 &&
        fontSize <= 32 &&
        lineHeight.isFinite &&
        lineHeight >= 1.2 &&
        lineHeight <= 2.2 &&
        (fontFamily == 'system' || fontFamily == 'monospace') &&
        colors.every((value) => safeColor.hasMatch(value)) &&
        viewportWidth.isFinite &&
        viewportWidth >= 0 &&
        viewportWidth <= 4096 &&
        viewportHeight.isFinite &&
        viewportHeight >= 0 &&
        viewportHeight <= 8192 &&
        devicePixelRatio.isFinite &&
        devicePixelRatio >= .5 &&
        devicePixelRatio <= 8 &&
        safeAreaTop.isFinite &&
        safeAreaTop >= 0 &&
        safeAreaTop <= 512 &&
        safeAreaBottom.isFinite &&
        safeAreaBottom >= 0 &&
        safeAreaBottom <= 512 &&
        keyboardInsetBottom.isFinite &&
        keyboardInsetBottom >= 0 &&
        keyboardInsetBottom <= 2048;
  }

  Map<String, Object> toJson() {
    if (!isValid) throw ArgumentError.value(this, 'presentation');
    return {
      'brightness': brightness,
      'languageTag': languageTag,
      'fallbackDirection': fallbackDirection,
      'fontSize': fontSize,
      'lineHeight': lineHeight,
      'fontFamily': fontFamily,
      'surface': surface,
      'foreground': foreground,
      'muted': muted,
      'accent': accent,
      'border': border,
      'selectionBackground': selectionBackground,
      'activeLineBackground': activeLineBackground,
      'gutterBackground': gutterBackground,
      'gutterForeground': gutterForeground,
      'cursor': cursor,
      'viewportWidth': viewportWidth,
      'viewportHeight': viewportHeight,
      'devicePixelRatio': devicePixelRatio,
      'safeAreaTop': safeAreaTop,
      'safeAreaBottom': safeAreaBottom,
      'keyboardInsetBottom': keyboardInsetBottom,
      'keyboardVisible': keyboardVisible,
    };
  }

  static double _bounded(
    double value, {
    required double minimum,
    required double maximum,
    double fallback = 0,
  }) {
    if (!value.isFinite) return fallback;
    return value.clamp(minimum, maximum).toDouble();
  }

  static String _colorHex(Color color) {
    final rgb = color.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0')}';
  }

  @override
  bool operator ==(Object other) =>
      other is NoteEditorPresentation &&
      brightness == other.brightness &&
      languageTag == other.languageTag &&
      fallbackDirection == other.fallbackDirection &&
      fontSize == other.fontSize &&
      lineHeight == other.lineHeight &&
      fontFamily == other.fontFamily &&
      surface == other.surface &&
      foreground == other.foreground &&
      muted == other.muted &&
      accent == other.accent &&
      border == other.border &&
      selectionBackground == other.selectionBackground &&
      activeLineBackground == other.activeLineBackground &&
      gutterBackground == other.gutterBackground &&
      gutterForeground == other.gutterForeground &&
      cursor == other.cursor &&
      viewportWidth == other.viewportWidth &&
      viewportHeight == other.viewportHeight &&
      devicePixelRatio == other.devicePixelRatio &&
      safeAreaTop == other.safeAreaTop &&
      safeAreaBottom == other.safeAreaBottom &&
      keyboardInsetBottom == other.keyboardInsetBottom &&
      keyboardVisible == other.keyboardVisible;

  @override
  int get hashCode => Object.hashAll([
    brightness,
    languageTag,
    fallbackDirection,
    fontSize,
    lineHeight,
    fontFamily,
    surface,
    foreground,
    muted,
    accent,
    border,
    selectionBackground,
    activeLineBackground,
    gutterBackground,
    gutterForeground,
    cursor,
    viewportWidth,
    viewportHeight,
    devicePixelRatio,
    safeAreaTop,
    safeAreaBottom,
    keyboardInsetBottom,
    keyboardVisible,
  ]);
}
