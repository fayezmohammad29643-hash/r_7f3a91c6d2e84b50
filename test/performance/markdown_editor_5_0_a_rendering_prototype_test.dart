import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _segmentCount = 608;
const _viewportSize = Size(400, 900);

List<String> _prototypeParagraphs() => List<String>.generate(
  _segmentCount,
  (index) =>
      'Paragraph $index contains enough stable Markdown-like text to wrap '
      'across a narrow phone viewport while preserving a repeatable segment.',
);

List<int> _measureMicros(
  void Function() operation, {
  int warmups = 2,
  int samples = 6,
}) {
  for (var index = 0; index < warmups; index++) {
    operation();
  }
  final values = <int>[];
  for (var index = 0; index < samples; index++) {
    final watch = Stopwatch()..start();
    operation();
    watch.stop();
    values.add(watch.elapsedMicroseconds);
  }
  return values;
}

Map<String, Object?> _distribution(List<int> values) {
  final sorted = List<int>.of(values)..sort();
  int percentile(double fraction) {
    final index = ((sorted.length - 1) * fraction).ceil();
    return sorted[index.clamp(0, sorted.length - 1).toInt()];
  }

  return <String, Object?>{
    'sample_count': sorted.length,
    'min_us': sorted.first,
    'p50_us': percentile(.50),
    'p95_us': percentile(.95),
    'max_us': sorted.last,
    'mean_us': (sorted.reduce((a, b) => a + b) / sorted.length).round(),
  };
}

Future<Map<String, Object?>> _measureScrollHost(
  WidgetTester tester, {
  required String name,
  required bool lazy,
  required List<String> paragraphs,
}) async {
  final scrollKey = ValueKey<String>('$name-scroll-host');
  final segmentFinder = find.byType(_PrototypeSegment);

  // Construct children only in the eager branch so the lazy branch's
  // creation and pump measurements are not charged for unused widgets.
  Widget page() {
    return MaterialApp(
      home: Scaffold(
        body: lazy
            ? CustomScrollView(
                key: scrollKey,
                scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                slivers: <Widget>[
                  SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => _PrototypeSegment(
                        index: index,
                        text: paragraphs[index],
                      ),
                      childCount: paragraphs.length,
                      addAutomaticKeepAlives: false,
                    ),
                  ),
                ],
              )
            : SingleChildScrollView(
                key: scrollKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (var index = 0; index < paragraphs.length; index++)
                      _PrototypeSegment(index: index, text: paragraphs[index]),
                  ],
                ),
              ),
      ),
    );
  }

  final watch = Stopwatch()..start();
  await tester.pumpWidget(page());
  watch.stop();
  expect(tester.takeException(), isNull, reason: '$name initial mount');

  final initialMountedSegments = segmentFinder.evaluate().length;
  final initialRenderObjects = tester.allRenderObjects.length;
  await tester.drag(find.byKey(scrollKey), const Offset(0, -20000));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: '$name after scroll');

  final afterScrollMountedSegments = segmentFinder.evaluate().length;
  final afterScrollRenderObjects = tester.allRenderObjects.length;
  final result = <String, Object?>{
    'host': name,
    'total_source_segments': paragraphs.length,
    'initial_pump_us': watch.elapsedMicroseconds,
    'initial_mounted_segments': initialMountedSegments,
    'initial_render_objects': initialRenderObjects,
    'mounted_segments_after_long_scroll': afterScrollMountedSegments,
    'render_objects_after_long_scroll': afterScrollRenderObjects,
    'scroll_host_type': lazy
        ? 'CustomScrollView + SliverList'
        : 'SingleChildScrollView + Column',
  };

  await tester.pumpWidget(const SizedBox.shrink());
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'compares eager and lazy viewport hosts without production editor semantics',
    (tester) async {
      tester.view.physicalSize = _viewportSize;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final paragraphs = _prototypeParagraphs();
      final eager = await _measureScrollHost(
        tester,
        name: 'eager_column',
        lazy: false,
        paragraphs: paragraphs,
      );
      final lazy = await _measureScrollHost(
        tester,
        name: 'lazy_sliver_list',
        lazy: true,
        paragraphs: paragraphs,
      );

      expect(eager['total_source_segments'], _segmentCount);
      expect(lazy['total_source_segments'], _segmentCount);
      expect(eager['initial_mounted_segments'], _segmentCount);
      expect(
        lazy['initial_mounted_segments'],
        lessThan(_segmentCount),
        reason: 'SliverList should mount only viewport/cache children',
      );
      expect(
        lazy['mounted_segments_after_long_scroll'],
        lessThan(_segmentCount),
      );

      // ignore: avoid_print
      print(
        'MARKDOWN_5_0_A_VIEWPORT_HOST_PROTOTYPE ' +
            jsonEncode(<String, Object?>{
              'runtime': 'Flutter widget-test VM; synthetic segment host only',
              'viewport_logical_size': <int>[400, 900],
              'segment_count': _segmentCount,
              'eager': eager,
              'lazy': lazy,
              'limits': <String>[
                'Segments are synthetic Text widgets, not production Markdown AST or interactive adapters.',
                'The probe compares viewport host mounting behavior only; it does not preserve editor state or IME ownership.',
                'No production renderer choice is made from this toy host comparison.',
              ],
            }),
      );
    },
  );

  testWidgets(
    'compares full-document and paragraph-window TextPainter feasibility',
    (tester) async {
      tester.view.physicalSize = _viewportSize;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const style = TextStyle(fontSize: 16, height: 1.5);
      final paragraphs = _prototypeParagraphs();
      final fullText = paragraphs.join('\n\n');
      final width = 364.0;
      var fullLineCount = 0;
      var segmentedLineCount = 0;

      final fullLayout = _measureMicros(() {
        final painter = TextPainter(
          text: TextSpan(text: fullText, style: style),
          textDirection: TextDirection.ltr,
        );
        painter.layout(maxWidth: width);
        fullLineCount = painter.computeLineMetrics().length;
        painter.dispose();
      });

      final segmentedLayout = _measureMicros(() {
        var lines = 0;
        for (final paragraph in paragraphs) {
          final painter = TextPainter(
            text: TextSpan(text: paragraph, style: style),
            textDirection: TextDirection.ltr,
          );
          painter.layout(maxWidth: width);
          lines += painter.computeLineMetrics().length;
          painter.dispose();
        }
        segmentedLineCount = lines;
      });

      expect(fullLineCount, greaterThan(0));
      expect(segmentedLineCount, greaterThan(0));
      // Paragraph-window layout omits blank-line spacing, so line counts are
      // reported as separate geometry observations rather than asserted equal.

      // ignore: avoid_print
      print(
        'MARKDOWN_5_0_A_TEXT_LAYOUT_PROTOTYPE ' +
            jsonEncode(<String, Object?>{
              'runtime': 'Flutter widget-test VM; fresh TextPainter per sample',
              'segment_count': paragraphs.length,
              'source_utf16_units': fullText.length,
              'layout_width_logical_px': width,
              'full_document_text_painter_us': _distribution(fullLayout),
              'paragraph_window_text_painters_us': _distribution(
                segmentedLayout,
              ),
              'full_document_line_count': fullLineCount,
              'sum_of_paragraph_window_line_counts': segmentedLineCount,
              'limits': <String>[
                'The prototype uses plain synthetic paragraphs; it does not apply Markdown decoration or hidden-syntax projection.',
                'Multiple TextPainters are not multiple editable fields and do not implement cross-window caret, selection, bidi, composition, or IME behavior.',
                'The comparison is a feasibility signal only, not a production text-layout implementation or acceptance threshold.',
              ],
            }),
      );
    },
  );
}

class _PrototypeSegment extends StatelessWidget {
  const _PrototypeSegment({required this.index, required this.text});

  final int index;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    key: ValueKey<int>(index),
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
    child: Text(text),
  );
}
