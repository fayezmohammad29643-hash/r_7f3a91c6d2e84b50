import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';

import 'package:observant/features/quran/models/quran_horizontal_typography.dart';

void main() {
  group('QuranHorizontalTypography', () {
    test('uses one shared design font size for every horizontal page', () {
      // The policy has no page-number input: every page uses the same base.
      expect(QuranHorizontalTypography.designFontSize, 12.0);
      expect(QuranHorizontalTypography.ayahMarkerScale, 1.16);
      expect(QuranHorizontalTypography.designCanvasSize, const Size(345, 550));
      expect(QuranHorizontalTypography.lineContentWidth, 327.0);
      expect(
        QuranHorizontalTypography.lineContentWidth,
        lessThan(QuranHorizontalTypography.designCanvasSize.width),
      );
    });

    test('fits the whole canvas to a narrow phone viewport uniformly', () {
      final scale = QuranHorizontalTypography.scaleToFit(
        const Size(240, 500),
      );

      expect(scale, closeTo(240 / 345, 0.000001));
      expect(
        QuranHorizontalTypography.designCanvasSize.width * scale,
        closeTo(240, 0.000001),
      );
      expect(
        QuranHorizontalTypography.designCanvasSize.height * scale,
        closeTo(550 * (240 / 345), 0.000001),
      );
    });

    test('uses viewport height as the limiting dimension on a wide viewport', () {
      final scale = QuranHorizontalTypography.scaleToFit(
        const Size(800, 500),
      );

      expect(scale, closeTo(500 / 550, 0.000001));
      expect(
        QuranHorizontalTypography.designCanvasSize.width * scale,
        lessThan(800),
      );
      expect(
        QuranHorizontalTypography.designCanvasSize.height * scale,
        closeTo(500, 0.000001),
      );
    });

    test('scales up proportionally on larger viewports', () {
      expect(
        QuranHorizontalTypography.scaleToFit(const Size(690, 1100)),
        2.0,
      );
    });

    test('keeps every page uniform while adapting effective size to the device', () {
      const compactViewport = Size(360, 800);
      const largeViewport = Size(720, 1200);

      final compactSize = QuranHorizontalTypography.designFontSize *
          QuranHorizontalTypography.scaleToFit(compactViewport);
      final largeSize = QuranHorizontalTypography.designFontSize *
          QuranHorizontalTypography.scaleToFit(largeViewport);

      expect(compactSize, lessThan(largeSize));
      // The design font size itself does not depend on a page index.
      expect(QuranHorizontalTypography.designFontSize, 12.0);
    });

    group('historical verse-line alignment exceptions', () {
      test('centers every verse line on the first two Mushaf pages', () {
        expect(
          QuranHorizontalTypography.shouldCenterVerseLine(
            pageNumber: 1,
            isShortSurahEnding: false,
          ),
          isTrue,
        );
        expect(
          QuranHorizontalTypography.shouldCenterVerseLine(
            pageNumber: 2,
            isShortSurahEnding: false,
          ),
          isTrue,
        );
        expect(
          QuranHorizontalTypography.shouldCenterVerseLine(
            pageNumber: 3,
            isShortSurahEnding: false,
          ),
          isFalse,
        );
      });

      test('centers the final line of a short surah only on its end page', () {
        expect(
          QuranHorizontalTypography.isShortSurahEndingLine(
            pageNumber: 604,
            surahNumber: 114,
            surahEndPage: 604,
            isLastLineInSurah: true,
            isPenultimateLineInSurah: false,
            currentLineWordCount: 4,
            finalLineWordCount: 7,
          ),
          isTrue,
        );
        expect(
          QuranHorizontalTypography.isShortSurahEndingLine(
            pageNumber: 603,
            surahNumber: 114,
            surahEndPage: 604,
            isLastLineInSurah: true,
            isPenultimateLineInSurah: false,
            currentLineWordCount: 4,
            finalLineWordCount: 7,
          ),
          isFalse,
        );
      });

      test('centers the penultimate line only when both ending lines qualify', () {
        expect(
          QuranHorizontalTypography.isShortSurahEndingLine(
            pageNumber: 604,
            surahNumber: 114,
            surahEndPage: 604,
            isLastLineInSurah: false,
            isPenultimateLineInSurah: true,
            currentLineWordCount: 7,
            finalLineWordCount: 6,
          ),
          isTrue,
        );
        expect(
          QuranHorizontalTypography.isShortSurahEndingLine(
            pageNumber: 604,
            surahNumber: 114,
            surahEndPage: 604,
            isLastLineInSurah: false,
            isPenultimateLineInSurah: true,
            currentLineWordCount: 8,
            finalLineWordCount: 6,
          ),
          isFalse,
        );
      });

      test('does not center either ending line when the final line exceeds seven words', () {
        expect(
          QuranHorizontalTypography.isShortSurahEndingLine(
            pageNumber: 604,
            surahNumber: 114,
            surahEndPage: 604,
            isLastLineInSurah: true,
            isPenultimateLineInSurah: false,
            currentLineWordCount: 8,
            finalLineWordCount: 8,
          ),
          isFalse,
        );
        expect(
          QuranHorizontalTypography.isShortSurahEndingLine(
            pageNumber: 604,
            surahNumber: 114,
            surahEndPage: 604,
            isLastLineInSurah: false,
            isPenultimateLineInSurah: true,
            currentLineWordCount: 7,
            finalLineWordCount: 8,
          ),
          isFalse,
        );
      });

      test('does not apply the short-surah exception before surah 78', () {
        expect(
          QuranHorizontalTypography.isShortSurahEndingLine(
            pageNumber: 50,
            surahNumber: 77,
            surahEndPage: 50,
            isLastLineInSurah: true,
            isPenultimateLineInSurah: false,
            currentLineWordCount: 3,
            finalLineWordCount: 3,
          ),
          isFalse,
        );
      });
    });

    test('returns a safe scale for invalid or unconstrained dimensions', () {
      expect(
        QuranHorizontalTypography.scaleToFit(
          const Size(double.infinity, 500),
        ),
        1.0,
      );
      expect(
        QuranHorizontalTypography.scaleToFit(const Size(0, 500)),
        1.0,
      );
    });
  });
}
