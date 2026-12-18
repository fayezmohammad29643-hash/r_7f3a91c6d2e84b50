import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/callouts/note_markdown_editable_callout.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_editable_code_block.dart';
import 'package:observant/features/notes/markdown/interactive/math/note_markdown_editable_math.dart';
import 'package:observant/features/notes/markdown/interactive/mermaid/note_markdown_editable_mermaid.dart';
import 'package:observant/features/notes/markdown/interactive/tables/note_markdown_editable_table.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

const _longViewportInteractiveFixture = r'''
# Phase 5 viewport baseline

A paragraph before interactive blocks.

| name | value |
| --- | --- |
| old | 1 |

> [!NOTE] Callout
> Callout body.

Inline math $x^2$.

$$
\frac{a}{b}
$$

~~~mermaid
flowchart TD
  A --> B
~~~

~~~dart
void main() {}
~~~
''';

const _singleTable = r'''
| name | value |
| --- | --- |
| Observant | 1 |
''';

const _singleCallout = r'''
> [!NOTE] Feasibility probe
> A single callout used to isolate the current adapter footprint.
''';

const _singleMath = r'''
Inline $x^2 + y^2$ and a display equation:

$$
\frac{a+b}{c+d}
$$
''';

const _singleMermaid = r'''
~~~mermaid
flowchart TD
  A[Start] --> B[Render]
  B --> C[End]
~~~
''';

const _singleCode = r'''
~~~dart title=feasibility.dart
void main() {
  print('render feasibility');
}
~~~
''';

String _longViewportSource() =>
    List<String>.generate(
      600,
      (index) => 'Paragraph $index with ordinary text and **bold Markdown**.',
    ).join('\n\n') +
    '\n\n' +
    _longViewportInteractiveFixture;

String _arabicMixedSource() =>
    '# اختبار تخطيط عربي ومختلط\n\n' +
    List<String>.generate(
      120,
      (index) =>
          'فقرة عربية رقم $index تحتوي على نص مختلط English و**تنسيق عريض** '
          'ورمز 😀 ورابط [Observant](https://example.com/$index).',
    ).join('\n\n');

String _interactiveDenseSource() {
  final buffer = StringBuffer('# Interactive rendering feasibility\n\n');
  for (var section = 0; section < 3; section++) {
    buffer.writeln('## Section $section — محتوى عربي mixed English');
    buffer.writeln(
      'فقرة عربية مع رابط [مرجعي](observant://note/page_$section) '
      'ونص مختلط للاختبار والقياس.',
    );
    buffer.writeln();
    buffer.writeln('| الاسم | الوصف | القيمة |');
    buffer.writeln('| --- | --- | ---: |');
    for (var row = 0; row < 8; row++) {
      buffer.writeln('| عنصر $row | وصف $section-$row | ${row * 17} |');
    }
    buffer.writeln();
    buffer.writeln('> [!NOTE] تنبيه عربي $section');
    buffer.writeln('> محتوى متعدد الأسطر مع English وUnicode 😀.');
    buffer.writeln();
    buffer.writeln(r'Inline math $\sum_{i=1}^{20} x_i^2$.');
    buffer.writeln();
    buffer.writeln(r'$$');
    buffer.writeln(r'\int_{0}^{1} \frac{x^2 + 1}{1+x^4}\,dx');
    buffer.writeln(r'$$');
    buffer.writeln();
    buffer.writeln('~~~mermaid');
    buffer.writeln('flowchart TD');
    buffer.writeln('  A$section["العقدة A"] --> B$section["العقدة B"]');
    buffer.writeln('~~~');
    buffer.writeln();
    buffer.writeln('~~~dart title=stress-$section');
    for (var line = 0; line < 40; line++) {
      buffer.writeln('final value$line = $line; // code body $section');
    }
    buffer.writeln('~~~');
    buffer.writeln();
  }
  return buffer.toString();
}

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
  if (values.isEmpty) {
    return const <String, Object?>{
      'sample_count': 0,
      'min_us': null,
      'p50_us': null,
      'p95_us': null,
      'max_us': null,
      'mean_us': null,
    };
  }
  final sorted = List<int>.of(values)..sort();
  int percentile(double fraction) {
    final index = ((sorted.length - 1) * fraction).ceil();
    return sorted[index.clamp(0, sorted.length - 1).toInt()];
  }

  final total = sorted.fold<int>(0, (sum, value) => sum + value);
  return <String, Object?>{
    'sample_count': sorted.length,
    'min_us': sorted.first,
    'p50_us': percentile(.50),
    'p95_us': percentile(.95),
    'max_us': sorted.last,
    'mean_us': (total / sorted.length).round(),
  };
}

Future<Map<String, Object?>> _measureEditorWorkload(
  WidgetTester tester, {
  required String name,
  required String source,
}) async {
  final document = NoteMarkdownDocumentController(source: source);
  final focusNode = FocusNode();
  final layoutSamples = <int>[];

  Widget harness() => MaterialApp(
    home: Scaffold(
      body: _LayoutTimingProbe(
        onLayout: layoutSamples.add,
        child: NoteMarkdownLiveEditor(
          source: document.state.source,
          selection: document.state.selection,
          composingRange: document.state.composingRange,
          focusNode: focusNode,
          onUndo: document.undo,
          onRedo: document.redo,
          inputFormatters: const [],
          onChanged: document.applyTextEditingValue,
          document: document.state.document,
          decorations: document.state.decorations,
          documentController: document,
          onDocumentChanged: () {},
        ),
      ),
    ),
  );

  final firstPumpWatch = Stopwatch()..start();
  await tester.pumpWidget(harness());
  firstPumpWatch.stop();
  expect(tester.takeException(), isNull, reason: '$name initial render');

  final probe = tester.renderObject<_RenderLayoutTimingProbe>(
    find.byType(_LayoutTimingProbe),
  );
  layoutSamples.clear();
  for (var index = 0; index < 6; index++) {
    probe.invalidateChildLayoutForMeasurement();
    await tester.pump();
  }
  expect(layoutSamples, isNotEmpty, reason: '$name layout probe did not run');

  final fieldFinder = find.byKey(
    const ValueKey<String>('note-markdown-content-field'),
  );
  expect(fieldFinder, findsOneWidget);
  final editableFinder = find.descendant(
    of: fieldFinder,
    matching: find.byType(EditableText),
  );
  expect(editableFinder, findsOneWidget);
  final editable = tester.widget<EditableText>(editableFinder);
  final editableContext = tester.element(editableFinder);
  final textField = tester.widget<TextField>(fieldFinder);
  final editorController = textField.controller!;

  final spanSamples = _measureMicros(() {
    editorController.buildTextSpan(
      context: editableContext,
      style: editable.style,
      withComposing: false,
    );
  });
  final projectedSpan = editorController.buildTextSpan(
    context: editableContext,
    style: editable.style,
    withComposing: false,
  );

  final textPainterSamples = <int>[];
  var laidOutLineCount = 0;
  final textDirection =
      editable.textDirection ?? Directionality.of(editableContext);
  final editorWidth = tester.getSize(editableFinder).width;
  for (var index = 0; index < 8; index++) {
    // Use a fresh TextPainter for each sample; otherwise its cached paragraph
    // layout would turn subsequent samples into cache-hit measurements.
    final painter = TextPainter(
      text: projectedSpan,
      textDirection: textDirection,
    );
    final watch = Stopwatch()..start();
    painter.layout(maxWidth: editorWidth);
    watch.stop();
    if (index >= 2) textPainterSamples.add(watch.elapsedMicroseconds);
    laidOutLineCount = painter.computeLineMetrics().length;
    painter.dispose();
  }

  final editableTextWidgets = tester
      .widgetList<EditableText>(find.byType(EditableText))
      .toList(growable: false);
  final renderObjects = tester.allRenderObjects.toList(growable: false);
  final record = <String, Object?>{
    'workload': name,
    'source_utf16_units': source.length,
    'display_utf16_units': editorController.text.length,
    'ast_top_level_blocks': document.state.document.blocks.length,
    'initial_pump_build_layout_paint_pipeline_us':
        firstPumpWatch.elapsedMicroseconds,
    'subtree_layout_only_proxy_us': _distribution(layoutSamples),
    'build_text_span_us': _distribution(spanSamples),
    'text_painter_full_projection_layout_us':
        _distribution(textPainterSamples),
    'text_painter_full_projection_line_count': laidOutLineCount,
    'text_painter_width_logical_px': editorWidth,
    'text_span_child_count': projectedSpan.children?.length ?? 0,
    'widget_count': tester.allWidgets.length,
    'render_object_count': renderObjects.length,
    'render_editable_count': renderObjects.whereType<RenderEditable>().length,
    'render_paragraph_count': renderObjects.whereType<RenderParagraph>().length,
    'editable_text_widget_count': editableTextWidgets.length,
    'editable_text_utf16_units_by_surface': editableTextWidgets
        .map((item) => item.controller.text.length)
        .toList(growable: false),
    'interactive_widget_counts': <String, int>{
      'tables': find.byType(NoteMarkdownEditableTable).evaluate().length,
      'callouts': find.byType(NoteMarkdownEditableCallout).evaluate().length,
      'math': find.byType(NoteMarkdownEditableMath).evaluate().length,
      'mermaid': find.byType(NoteMarkdownEditableMermaid).evaluate().length,
      'code': find.byType(NoteMarkdownEditableCodeBlock).evaluate().length,
    },
    'single_child_scroll_view_count':
        find.byType(SingleChildScrollView).evaluate().length,
  };

  expect(find.byType(TextField), findsOneWidget);
  expect(editorController.text, isNotEmpty);
  expect(projectedSpan.toPlainText(), editorController.text);
  expect(renderObjects, isNotEmpty);
  expect(laidOutLineCount, greaterThan(0));
  expect(tester.takeException(), isNull, reason: '$name layout probe');

  await tester.pumpWidget(const SizedBox.shrink());
  focusNode.dispose();
  document.dispose();
  return record;
}

Future<Map<String, Object?>> _measureIsolatedElementFootprint(
  WidgetTester tester, {
  required String name,
  required String source,
  required Type widgetType,
}) async {
  final document = NoteMarkdownDocumentController(source: source);
  final focusNode = FocusNode();
  final watch = Stopwatch()..start();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: NoteMarkdownLiveEditor(
          source: document.state.source,
          selection: document.state.selection,
          composingRange: document.state.composingRange,
          focusNode: focusNode,
          onUndo: document.undo,
          onRedo: document.redo,
          inputFormatters: const [],
          onChanged: document.applyTextEditingValue,
          document: document.state.document,
          decorations: document.state.decorations,
          documentController: document,
          onDocumentChanged: () {},
        ),
      ),
    ),
  );
  watch.stop();

  expect(tester.takeException(), isNull, reason: '$name isolated render');
  expect(find.byType(widgetType), findsOneWidget);
  final renderObjects = tester.allRenderObjects.toList(growable: false);
  final result = <String, Object?>{
    'element': name,
    'single_element_initial_pump_us': watch.elapsedMicroseconds,
    'widget_count': tester.allWidgets.length,
    'render_object_count': renderObjects.length,
    'render_paragraph_count': renderObjects.whereType<RenderParagraph>().length,
    'render_editable_count': renderObjects.whereType<RenderEditable>().length,
  };

  await tester.pumpWidget(const SizedBox.shrink());
  focusNode.dispose();
  document.dispose();
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'measures widget, render-object and full-text-layout layers independently',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final workloads = <(String, String)>[
        ('long_viewport_600_paragraphs', _longViewportSource()),
        ('arabic_rtl_and_mixed_direction', _arabicMixedSource()),
        ('interactive_dense', _interactiveDenseSource()),
      ];
      final records = <Map<String, Object?>>[];
      for (final workload in workloads) {
        records.add(
          await _measureEditorWorkload(
            tester,
            name: workload.$1,
            source: workload.$2,
          ),
        );
      }

      // The exact pre-virtualization fixture from the existing 5.6.A baseline
      // is retained so the structural result is comparable by source identity.
      expect(_longViewportSource().length, 34343);
      expect(records, hasLength(3));

      // ignore: avoid_print
      print(
        'MARKDOWN_RENDERING_FEASIBILITY_5_0_A ' +
            jsonEncode(<String, Object?>{
              'runtime':
                  'Flutter widget-test VM; runner-specific observational data',
              'warmup_iterations': 2,
              'measured_iterations': 6,
              'text_painter_measured_iterations': 6,
              'physical_device_measurement': false,
              'records': records,
              'interpretation_limits': <String>[
                'Initial pump wall time combines widget build, layout, paint scheduling and test binding work; it is not isolated Build or FrameTiming.',
                'The layout proxy times the current editor subtree performLayout pass only; it is not a device frame duration or raster measurement.',
                'TextPainter measures the complete projected TextSpan at the current test viewport width; it is an isolated layout probe, not the internal EditableText paragraph timing.',
                'No CPU or GPU process-memory measurement is made by this test.',
                'All measurements use synthetic fixtures and the test VM, not the target Android device.',
              ],
            }),
      );
    },
  );

  testWidgets(
    'records isolated render-tree footprints for each heavy Markdown adapter',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final cases = <(String, String, Type)>[
        ('table', _singleTable, NoteMarkdownEditableTable),
        ('callout', _singleCallout, NoteMarkdownEditableCallout),
        ('math_inline_and_block', _singleMath, NoteMarkdownEditableMath),
        ('mermaid', _singleMermaid, NoteMarkdownEditableMermaid),
        ('code', _singleCode, NoteMarkdownEditableCodeBlock),
      ];
      final records = <Map<String, Object?>>[];
      for (final item in cases) {
        records.add(
          await _measureIsolatedElementFootprint(
            tester,
            name: item.$1,
            source: item.$2,
            widgetType: item.$3,
          ),
        );
      }

      // ignore: avoid_print
      print(
        'MARKDOWN_HEAVY_ELEMENT_FOOTPRINT_5_0_A ' +
            jsonEncode(<String, Object?>{
              'runtime':
                  'Flutter widget-test VM; one structural observation per element',
              'records': records,
              'interpretation_limits': <String>[
                'Single-element pump times include the editor shell and are not directly comparable as production device latency.',
                'Render-object counts are structural only; they do not measure GPU cost or memory.',
              ],
            }),
      );
    },
  );
}

class _LayoutTimingProbe extends SingleChildRenderObjectWidget {
  const _LayoutTimingProbe({required this.onLayout, required super.child});

  final ValueChanged<int> onLayout;

  @override
  _RenderLayoutTimingProbe createRenderObject(BuildContext context) =>
      _RenderLayoutTimingProbe(onLayout);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderLayoutTimingProbe renderObject,
  ) {
    renderObject.onLayout = onLayout;
  }
}

class _RenderLayoutTimingProbe extends RenderProxyBox {
  _RenderLayoutTimingProbe(this.onLayout);

  ValueChanged<int> onLayout;

  void invalidateChildLayoutForMeasurement() {
    child?.markNeedsLayout();
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final watch = Stopwatch()..start();
    super.performLayout();
    watch.stop();
    onLayout(watch.elapsedMicroseconds);
  }
}
