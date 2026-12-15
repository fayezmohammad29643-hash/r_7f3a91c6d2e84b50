import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_ast_reuse.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_decorations.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_live_preview_projection.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_position_map.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

void main() {
  const engine = NoteMarkdownEngine();
  const warmups = 2;
  const samples = 6;

  String buildSource(int targetUnits, {bool dense = false}) {
    final buffer = StringBuffer();
    var index = 0;
    while (buffer.length < targetUnits) {
      if (dense) {
        buffer.writeln(
          'Paragraph $index with **bold text**, *italic text*, ~~strike~~, '
          '`code`, and [a link](https://example.com/$index).',
        );
        buffer.writeln('- list item $index with **nested emphasis**');
      } else {
        buffer.writeln(
          'Paragraph $index contains ordinary Markdown text and a stable '
          'sentence for rendering performance measurement.',
        );
      }
      buffer.writeln();
      index++;
    }
    return buffer.toString();
  }

  double percentileMs(List<int> values, double percentile) {
    final sorted = List<int>.of(values)..sort();
    final index = ((sorted.length - 1) * percentile).round();
    return sorted[index] / 1000;
  }

  List<int> measure(void Function() operation) {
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

  Map<String, Object?> stats(List<int> values) => {
    'p50_ms': percentileMs(values, .50),
    'p95_ms': percentileMs(values, .95),
  };

  testWidgets('records rendering pipeline stage timings without CI budgets', (
    tester,
  ) async {
    final reports = <Map<String, Object?>>[];
    final cases = <String, (int, bool)>{
      'small': (2500, false),
      'medium': (15000, false),
      'large': (60000, false),
      'dense': (15000, true),
    };

    for (final entry in cases.entries) {
      final source = buildSource(entry.value.$1, dense: entry.value.$2);
      final document = engine.parse(source);
      final decorations = NoteMarkdownDecorations.fromDocument(document);
      final positionMap = NoteMarkdownPositionMap.fromDocument(
        document,
        decorations,
      );
      final selection = TextSelection.collapsed(offset: 0);
      final offsets = List<int>.generate(
        32,
        (index) =>
            (source.length * index ~/ 32).clamp(0, source.length).toInt(),
      );

      final previous = engine.parse(source);
      final editRange = NoteMarkdownSourceRange(
        source.length ~/ 2,
        source.length ~/ 2,
      );
      final edited = source.replaceRange(
        editRange.start,
        editRange.end,
        'x',
      );
      final fullEdited = engine.parse(edited);
      final astReuse = measure(
        () => NoteMarkdownAstReuse.reuseBlocks(
          oldSource: source,
          newSource: edited,
          oldBlocks: previous.blocks,
          newBlocks: fullEdited.blocks,
          editRange: editRange,
          insertedLength: 1,
        ),
      );
      final incremental = engine.parse(
        edited,
        previousDocument: previous,
        previousEditRange: editRange,
        insertedLength: 1,
      );
      final parse = measure(() => engine.parse(source));
      final decorationBuild = measure(
        () => NoteMarkdownDecorations.fromDocument(document),
      );
      final positionMapBuild = measure(
        () => NoteMarkdownPositionMap.fromDocument(document, decorations),
      );
      final projectionBuild = measure(
        () => NoteMarkdownLivePreviewProjection(
          document: document,
          decorations: decorations,
          selection: selection,
        ),
      );
      final positionLookups = measure(() {
        for (final offset in offsets) {
          final display = positionMap.sourceToDisplay(offset);
          positionMap.displayToSource(display);
        }
      });

      final changedSource = source + ' ';
      final controllerUpdate = measure(() {
        final controller = NoteMarkdownDocumentController(source: source);
        controller.applyTextEditingValue(
          TextEditingValue(
            text: changedSource,
            selection: TextSelection.collapsed(offset: changedSource.length),
          ),
        );
        controller.dispose();
      });

      final previousNodeIdentities = <NoteMarkdownNode>{};
      void collectPrevious(NoteMarkdownNode node) {
        previousNodeIdentities.add(node);
        for (final child in node.children) {
          collectPrevious(child);
        }
      }

      for (final block in previous.blocks) {
        collectPrevious(block);
      }
      var reusedNodes = 0;
      void countReused(NoteMarkdownNode node) {
        if (previousNodeIdentities.contains(node)) reusedNodes++;
        for (final child in node.children) {
          countReused(child);
        }
      }

      for (final block in incremental.blocks) {
        countReused(block);
      }

      Map<String, Object?> textSpanStats = {'status': 'not_measured'};
      Map<String, Object?> widgetUpdateStats = {'status': 'not_measured'};
      if (entry.key != 'large') {
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NoteMarkdownLiveEditor(
                source: source,
                selection: selection,
                focusNode: focusNode,
                onUndo: () {},
                onRedo: () {},
                inputFormatters: const [],
                onChanged: (_) {},
                document: document,
                decorations: decorations,
              ),
            ),
          ),
        );
        final editable = tester.widget<EditableText>(find.byType(EditableText));
        var controllerNotifications = 0;
        editable.controller.addListener(() => controllerNotifications++);
        final widgetUpdateTimes = <int>[];
        for (var index = 0; index < samples; index++) {
          final watch = Stopwatch()..start();
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: NoteMarkdownLiveEditor(
                  source: source,
                  selection: selection,
                  focusNode: focusNode,
                  onUndo: () {},
                  onRedo: () {},
                  inputFormatters: const [],
                  onChanged: (_) {},
                  document: document,
                  decorations: decorations,
                ),
              ),
            ),
          );
          watch.stop();
          widgetUpdateTimes.add(watch.elapsedMicroseconds);
        }
        widgetUpdateStats = {
          ...stats(widgetUpdateTimes),
          'measured_widget_updates': samples,
          'controller_value_notifications': controllerNotifications,
        };
        final context = tester.element(find.byType(EditableText));
        final spans = measure(() {
          editable.controller.buildTextSpan(
            context: context,
            style: editable.style,
            withComposing: false,
          );
        });
        final span = editable.controller.buildTextSpan(
          context: context,
          style: editable.style,
          withComposing: false,
        );
        textSpanStats = {
          ...stats(spans),
          'span_children': span.children?.length ?? 0,
        };
      }

      reports.add({
        'case': entry.key,
        'source_utf16_units': source.length,
        'ast_top_level_nodes': document.blocks.length,
        'decoration_count': decorations.values.length,
        'hidden_syntax_count': decorations.hiddenSyntaxRanges.length,
        'reused_ast_nodes_after_local_edit': reusedNodes,
        'decoration_instances_rebuilt_per_revision': decorations.values.length,
        'decoration_instances_reused': 0,
        'parse': stats(parse),
        'ast_reuse': stats(astReuse),
        'decorations': stats(decorationBuild),
        'position_map_build': stats(positionMapBuild),
        'position_map_64_offset_roundtrips': stats(positionLookups),
        'projection': stats(projectionBuild),
        'document_update_parse_plus_derived_state': stats(controllerUpdate),
        'build_text_span': textSpanStats,
        'unchanged_widget_update': widgetUpdateStats,
      });
    }

    // ignore: avoid_print
    print(
      'MARKDOWN_RENDER_PIPELINE_BENCHMARK ' +
          jsonEncode({
            'warmup_iterations': warmups,
            'measured_iterations': samples,
            'runtime': 'Flutter test VM; runner-specific; observational only',
            'cases': reports,
          }),
    );
  });
}
