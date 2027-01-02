import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/core/constants/app_colors.dart';
import 'package:observant/features/quran/widgets/quran_range_dialog.dart';

void main() {
  testWidgets(
    'range and verse controls show small labels above each control on mobile',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: QuranRangeDialog(
              totalVerses: 286,
              surahName: 'Al-Baqarah',
              palette: AppColors.palettes.first,
              isAr: false,
              isArabicDigits: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Verse'), findsOneWidget);
      expect(find.text('Range'), findsOneWidget);
      expect(find.byTooltip('Increase repeat'), findsNWidgets(2));
      expect(find.byTooltip('Decrease repeat'), findsNWidgets(2));

      final verseLabel = tester.getTopLeft(find.text('Verse'));
      final rangeLabel = tester.getTopLeft(find.text('Range'));
      final decreaseButtons = find.byTooltip('Decrease repeat');
      final increaseButtons = find.byTooltip('Increase repeat');
      final verseControl = tester.getTopLeft(decreaseButtons.first);
      final rangeControl = tester.getTopLeft(decreaseButtons.last);
      final verseGroupCenter =
          (tester.getCenter(decreaseButtons.first).dx +
                  tester.getCenter(increaseButtons.first).dx) /
              2;
      final rangeGroupCenter =
          (tester.getCenter(decreaseButtons.last).dx +
                  tester.getCenter(increaseButtons.last).dx) /
              2;

      expect(verseLabel.dy, lessThan(verseControl.dy));
      expect(rangeLabel.dy, lessThan(rangeControl.dy));
      expect(tester.getCenter(find.text('Verse')).dx, closeTo(verseGroupCenter, 8));
      expect(tester.getCenter(find.text('Range')).dx, closeTo(rangeGroupCenter, 8));
      expect(tester.takeException(), isNull);
    },
  );
}
