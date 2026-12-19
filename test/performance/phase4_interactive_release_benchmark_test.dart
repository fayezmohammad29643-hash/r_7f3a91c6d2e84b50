import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/callouts/note_markdown_editable_callout.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_editable_code_block.dart';
import 'package:observant/features/notes/markdown/interactive/math/note_markdown_editable_math.dart';
import 'package:observant/features/notes/markdown/interactive/mermaid/note_markdown_editable_mermaid.dart';
import 'package:observant/features/notes/markdown/interactive/tables/note_markdown_editable_table.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

String _buildStressDocument({int repetitions = 3}) {
  final out = StringBuffer('# Phase 4 interactive release workload\n\n');
  for (var section = 0; section < repetitions; section++) {
    out.writeln('## Section $section — محتوى عربي mixed English');
    out.writeln(
      'فقرة عربية مع رابط [مرجعي](observant://note/page_$section) '
      'ونص مختلط للاختبار والقياس.',
    );
    out.writeln();
    out.writeln('| الاسم | الوصف | القيمة | الحالة |');
    out.writeln('| --- | --- | ---: | :---: |');
    for (var row = 0; row < 8; row++) {
      out.writeln(
        '| عنصر $row | وصف طويل نسبيًا للاختبار $section-$row | '
        '${row * 17} | نشط |',
      );
    }
    out.writeln();
    out.writeln('> [!NOTE] تنبيه عربي $section');
    out.writeln('> محتوى متعدد الأسطر مع English وUnicode 😀.');
    out.writeln('> يجب ألا يتغير المصدر المجاور أثناء التحرير.');
    out.writeln();
    out.writeln(
      'معادلة داخلية طويلة '
      r'$ \sum_{i=1}^{40} \frac{x_i^2 + \alpha_i}{1 + \beta_i} $',
    );
    out.writeln();
    out.writeln(r'$$');
    out.writeln(
      r'\int_{0}^{1} \frac{x^2 + 1}{\sqrt{1+x^4}}\,dx '
      r'= \sum_{n=1}^{40} \frac{a_n}{b_n}',
    );
    out.writeln(r'$$');
    out.writeln();
    out.writeln('~~~mermaid');
    out.writeln('flowchart TD');
    for (var node = 0; node < 24; node++) {
      out.writeln('  N${node}["العقدة $node"]');
      if (node > 0) out.writeln('  N${node - 1} --> N$node');
    }
    out.writeln('~~~');
    out.writeln();
    out.writeln('~~~dart title=stress-$section');
    for (var line = 0; line < 140; line++) {
      out.writeln('final value$line = $line; // long code body $section');
    }
    out.writeln('~~~');
    out.writeln();
  }
  return out.toString();
}

double _percentileMs(List<int> values, double percentile) {
  final sorted = List<int>.of(values)..sort();
  final index = ((sorted.length - 1) * percentile).round();
  return sorted[index] / 1000;
}

Map<String, double> _stats(List<int> values) => {
  'p50_ms': _percentileMs(values, .50),
  'p95_ms': _percentileMs(values, .95),
};

void main() {
  testWidgets(
    'measures parse and live-editor build for a large Phase 4 interactive document',
    (tester) async {
      const warmups = 1;
      const samples = 4;
      final source = _buildStressDocument();
      final engine = const NoteMarkdownEngine();
      final parseSamples = <int>[];

      for (var index = 0; index < warmups + samples; index++) {
        final watch = Stopwatch()..start();
        final document = engine.parse(source);
        watch.stop();
        if (index >= warmups) parseSamples.add(watch.elapsedMicroseconds);
        expect(document.source, source);
        expect(document.blocks, isNotEmpty);
      }

      final buildSamples = <int>[];
      int? tableCount;
      int? calloutCount;
      int? mathCount;
      int? mermaidCount;
      int? codeCount;

      for (var index = 0; index < warmups + samples; index++) {
        final controller = NoteMarkdownDocumentController(source: source);
        final focusNode = FocusNode();
        final watch = Stopwatch()..start();
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey<String>('phase4-release-$index'),
            home: Scaffold(
              body: NoteMarkdownLiveEditor(
                source: controller.state.source,
                document: controller.state.document,
                decorations: controller.state.decorations,
                selection: controller.state.selection,
                composingRange: controller.state.composingRange,
                focusNode: focusNode,
                inputFormatters: const [],
                documentController: controller,
                onUndo: () {},
                onRedo: () {},
                onChanged: (_) {},
                onDocumentChanged: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        watch.stop();

        if (index >= warmups) buildSamples.add(watch.elapsedMicroseconds);
        tableCount = find.byType(NoteMarkdownEditableTable).evaluate().length;
        calloutCount = find
            .byType(NoteMarkdownEditableCallout)
            .evaluate()
            .length;
        mathCount = find.byType(NoteMarkdownEditableMath).evaluate().length;
        mermaidCount = find
            .byType(NoteMarkdownEditableMermaid)
            .evaluate()
            .length;
        codeCount = find
            .byType(NoteMarkdownEditableCodeBlock)
            .evaluate()
            .length;
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        focusNode.dispose();
        controller.dispose();
      }

      expect(tableCount, 3);
      expect(calloutCount, 3);
      expect(mathCount, 6);
      expect(mermaidCount, 3);
      expect(codeCount, 3);

      // Record observations, not flaky wall-clock thresholds. Device budgets
      // must be established from profile/release measurements on target phones.
      // ignore: avoid_print
      print(
        'PHASE4_INTERACTIVE_RELEASE_BENCHMARK ' +
            jsonEncode({
              'warmup_iterations': warmups,
              'measured_iterations': samples,
              'runtime':
                  'Flutter widget-test VM; runner-specific; observational only',
              'source_utf16_units': source.length,
              'parsed_top_level_nodes': engine.parse(source).blocks.length,
              'interactive_element_counts': {
                'tables': tableCount,
                'callouts': calloutCount,
                'math_inline_and_block': mathCount,
                'mermaid': mermaidCount,
                'code_blocks': codeCount,
              },
              'parse': _stats(parseSamples),
              'live_editor_initial_build_and_first_frame': _stats(buildSamples),
            }),
      );
    },
  );
}
