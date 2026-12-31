import 'dart:convert';
import 'dart:ui' show FrameTiming;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:observant/features/quran/screens/mushaf_page_screen.dart';
import 'package:observant/features/quran/screens/quran_index_screen.dart';
import 'package:observant/features/settings/providers/settings_provider.dart';
import 'package:observant/main.dart' as app;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'records horizontal Mushaf page-turn frame timings on a real device',
    (tester) async {
      final frameTimings = <FrameTiming>[];
      void collectTimings(List<FrameTiming> timings) {
        frameTimings.addAll(timings);
      }

      binding.addTimingsCallback(collectTimings);
      addTearDown(() => binding.removeTimingsCallback(collectTimings));

      // Start from a deterministic navigation state; Quran assets and SQLite
      // still come from the real application bundle.
      SharedPreferences.setMockInitialValues({});
      app.main();

      await _pumpUntil(
        tester,
        () => find.byTooltip('القرآن الكريم').evaluate().isNotEmpty,
        description: 'Quran navigation tab',
      );
      await tester.tap(find.byTooltip('القرآن الكريم'));

      await _pumpUntil(
        tester,
        () => find.byType(QuranIndexScreen).evaluate().isNotEmpty &&
            find.textContaining('الفاتحة').evaluate().isNotEmpty,
        description: 'loaded Quran index',
      );

      final indexContext = tester.element(find.byType(QuranIndexScreen));
      await Provider.of<SettingsProvider>(
        indexContext,
        listen: false,
      ).setMushafDisplayMode('horizontal');

      await tester.ensureVisible(find.textContaining('الفاتحة').first);
      await tester.tap(find.textContaining('الفاتحة').first);

      await _pumpUntil(
        tester,
        () => find.byType(MushafPageScreen).evaluate().isNotEmpty &&
            find.byKey(const ValueKey('quran.horizontal.page_view'))
                .evaluate()
                .isNotEmpty,
        description: 'horizontal Mushaf page view',
      );

      const pageViewFinder = ValueKey('quran.horizontal.page_view');
      final viewFinder = find.byKey(pageViewFinder);
      final viewport = tester.getRect(viewFinder);
      expect(viewport.width, greaterThan(0));

      final perTurnBuildMicros = <int>[];
      final perTurnRasterMicros = <int>[];
      final perTurnTotalMicros = <int>[];
      var currentPage = 1;
      int? forwardDragSign;

      Future<int> turnTo(int targetPage, {required List<int> dragSigns}) async {
        for (final sign in dragSigns) {
          final firstFrameIndex = frameTimings.length;
          await tester.fling(
            viewFinder,
            Offset(sign * 360.0, 0),
            sign * 1400.0,
          );

          var reachedTarget = false;
          for (var frame = 0; frame < 90; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
            if (_isPageCentered(tester, viewFinder, targetPage)) {
              reachedTarget = true;
              break;
            }
          }
          if (!reachedTarget) continue;

          // Allow the engine to deliver the most recent FrameTiming batch.
          await tester.pump(const Duration(milliseconds: 32));
          final samples = frameTimings.skip(firstFrameIndex).toList();
          perTurnBuildMicros.addAll(
            samples.map((sample) => sample.buildDuration.inMicroseconds),
          );
          perTurnRasterMicros.addAll(
            samples.map((sample) => sample.rasterDuration.inMicroseconds),
          );
          perTurnTotalMicros.addAll(
            samples.map((sample) => sample.totalSpan.inMicroseconds),
          );
          return sign;
        }

        throw TestFailure(
          'Horizontal page view did not settle on page $targetPage.',
        );
      }

      // The first page is the opening page of Al-Fatihah. At the leading
      // boundary, the first drag direction that reaches page 2 identifies the
      // effective RTL/LTR direction for the remaining deterministic turns.
      forwardDragSign = await turnTo(2, dragSigns: const [1, -1]);
      currentPage = 2;

      for (var turn = 0; turn < 5; turn++) {
        await turnTo(
          currentPage + 1,
          dragSigns: [forwardDragSign],
        );
        currentPage++;
      }

      for (var turn = 0; turn < 6; turn++) {
        await turnTo(
          currentPage - 1,
          dragSigns: [-forwardDragSign],
        );
        currentPage--;
      }

      expect(
        perTurnBuildMicros,
        isNotEmpty,
        reason: 'No FrameTiming build samples were delivered; run this test on a profile-capable device.',
      );
      expect(
        perTurnRasterMicros,
        isNotEmpty,
        reason: 'No FrameTiming raster samples were delivered; run this test on a profile-capable device.',
      );

      final report = <String, Object?>{
        'scenario': 'horizontal_mushaf_page_turn',
        'viewport_width_logical_px': viewport.width.round(),
        'viewport_height_logical_px': viewport.height.round(),
        'device_pixel_ratio': tester.view.devicePixelRatio,
        'turns': 12,
        'build_frame_count': perTurnBuildMicros.length,
        'raster_frame_count': perTurnRasterMicros.length,
        'build_p50_ms': _percentileMs(perTurnBuildMicros, 0.50),
        'build_p95_ms': _percentileMs(perTurnBuildMicros, 0.95),
        'raster_p50_ms': _percentileMs(perTurnRasterMicros, 0.50),
        'raster_p95_ms': _percentileMs(perTurnRasterMicros, 0.95),
        'total_span_p50_ms': _percentileMs(perTurnTotalMicros, 0.50),
        'total_span_p95_ms': _percentileMs(perTurnTotalMicros, 0.95),
        'build_over_16_67ms': perTurnBuildMicros
            .where((duration) => duration > 16670)
            .length,
        'raster_over_16_67ms': perTurnRasterMicros
            .where((duration) => duration > 16670)
            .length,
      };

      // Frame timings are supplied by the engine in profile-capable runs.
      // Keep the functional page-turn assertions useful even on runners that
      // do not expose timing samples, while making missing measurements clear.
      debugPrint('QURAN_HORIZONTAL_BASELINE=${jsonEncode(report)}');
      expect(currentPage, 1);
    },
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String description,
}) async {
  for (var frame = 0; frame < 600; frame++) {
    if (condition()) return;
    await tester.pump(const Duration(milliseconds: 100));
  }
  throw TestFailure('Timed out waiting for $description.');
}

bool _isPageCentered(
  WidgetTester tester,
  Finder pageViewFinder,
  int pageNumber,
) {
  final pageFinder = find.byKey(
    ValueKey('quran.horizontal.page.$pageNumber'),
  );
  if (pageFinder.evaluate().isEmpty) return false;

  final viewport = tester.getRect(pageViewFinder);
  final page = tester.getRect(pageFinder);
  return page.overlaps(viewport) &&
      (page.center.dx - viewport.center.dx).abs() < 3;
}

double? _percentileMs(List<int> values, double percentile) {
  if (values.isEmpty) return null;
  final sorted = List<int>.of(values)..sort();
  final index = ((sorted.length - 1) * percentile).round();
  return sorted[index] / 1000;
}
