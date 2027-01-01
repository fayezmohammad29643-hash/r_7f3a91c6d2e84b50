import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Typography contract for the horizontal Mushaf page canvas.
///
/// The font size is expressed in design-canvas units and is shared by every
/// page. The full 345x550 canvas is then uniformly fitted to the current
/// viewport, so the effective on-screen size adapts to each device without
/// changing from page to page.
class QuranHorizontalTypography {
  const QuranHorizontalTypography._();

  static const Size designCanvasSize = Size(345.0, 550.0);

  /// Full usable verse-line width inside the page's horizontal padding.
  static const double lineContentWidth = 327.0;

  /// Shared base size, selected below the narrowest sampled size in baseline 7.
  static const double designFontSize = 12.0;

  /// Ayah markers retain their deliberate visual emphasis.
  static const double ayahMarkerScale = 1.16;

  /// The opening two Mushaf pages retain their historical centered line layout.
  static const int centeredOpeningPageCount = 2;

  /// Short-surah ending alignment starts at An-Naba (surah 78).
  static const int firstShortSurahNumber = 78;

  /// The final line, and an eligible penultimate line, are centered at <= 7 words.
  static const int maxCenteredEndingLineWords = 7;

  static bool shouldCenterVerseLine({
    required int pageNumber,
    required bool isShortSurahEnding,
  }) =>
      pageNumber <= centeredOpeningPageCount || isShortSurahEnding;

  /// Mirrors the historical short-surah ending rule:
  /// the last line must be <= 7 words; the penultimate line is also centered
  /// only when it independently contains <= 7 words.
  static bool isShortSurahEndingLine({
    required int pageNumber,
    required int surahNumber,
    required int surahEndPage,
    required bool isLastLineInSurah,
    required bool isPenultimateLineInSurah,
    required int currentLineWordCount,
    required int finalLineWordCount,
  }) {
    if (surahNumber < firstShortSurahNumber ||
        pageNumber != surahEndPage ||
        finalLineWordCount > maxCenteredEndingLineWords) {
      return false;
    }

    return isLastLineInSurah ||
        (isPenultimateLineInSurah &&
            currentLineWordCount <= maxCenteredEndingLineWords);
  }

  /// Matches BoxFit.contain for the fixed design canvas.
  static double scaleToFit(Size viewport) {
    if (!viewport.width.isFinite ||
        !viewport.height.isFinite ||
        viewport.width <= 0 ||
        viewport.height <= 0) {
      return 1.0;
    }

    return math.min(
      viewport.width / designCanvasSize.width,
      viewport.height / designCanvasSize.height,
    ).toDouble();
  }
}
