import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_line_index.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_reparse_planner.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  const engine = NoteMarkdownEngine();
  const warmups = 2;
  const samples = 8;

  List<Object?> nodeFingerprint(NoteMarkdownNode node) => [
    node.type.name,
    node.range.start,
    node.range.end,
    node.rawSource,
    node.text,
    node.label,
    node.destination,
    node.language,
    node.referenceId,
    node.attributes,
    node.syntaxRanges.map((range) => [range.start, range.end]).toList(),
    node.children.map(nodeFingerprint).toList(),
  ];

  List<Object?> fingerprint(NoteMarkdownDocument document) => [
    document.source,
    document.blocks.map(nodeFingerprint).toList(),
    document.references
        .map(
          (item) => [
            item.type.name,
            item.status.name,
            item.uri,
            item.range.start,
            item.range.end,
            item.anchorId,
            item.isEmbed,
          ],
        )
        .toList(),
    document.diagnostics
        .map(
          (item) => [
            item.code,
            item.message,
            item.range.start,
            item.range.end,
            item.isError,
          ],
        )
        .toList(),
  ];

  double percentileMs(List<int> samples, double percentile) {
    final sorted = List<int>.of(samples)..sort();
    final index = ((sorted.length - 1) * percentile).round();
    return sorted[index] / 1000.0;
  }

  String buildDocument(int sections, {bool complex = false}) {
    final blocks = <String>[];
    for (var index = 0; index < sections; index++) {
      blocks.add('## Section $index');
      blocks.add(
        'Paragraph $index contains stable Markdown text with a link to [docs](https://example.com/$index).',
      );
      if (complex && index % 8 == 0) {
        blocks.add('- parent item $index\n  - nested item\n    - deeper item');
        blocks.add('> quoted context\n> second quoted line');
        blocks.add('| key | value |\n| --- | --- |\n| item | $index |');
      }
    }
    if (complex) {
      blocks.add(
        '<details>\n<summary>Extra</summary>\n\nNested **content**.\n\n</details>',
      );
      blocks.add(r'$$' + '\n' + 'x^2 + y^2' + '\n' + r'$$');
      blocks.add('[^global]: a document-wide footnote');
    }
    return blocks.join('\n\n');
  }

  Map<String, Object?> runCase({
    required String size,
    required String source,
    required String position,
    required String editKind,
    required bool forcedFallback,
  }) {
    final previous = engine.parse(source);
    final targetSection = switch (position) {
      'beginning' => 0,
      'middle' => (source.split('## Section ').length - 1) ~/ 2,
      _ => source.split('## Section ').length - 2,
    };
    final target = 'Paragraph $targetSection';
    final start = source.indexOf(target);
    if (start < 0)
      throw StateError('Could not locate benchmark edit target: $target');
    final replacement = editKind == 'structural'
        ? '- Updated item $targetSection\n  - nested updated item'
        : 'Revised paragraph $targetSection with inline **emphasis**';
    final updated = source.replaceRange(
      start,
      start + target.length,
      replacement,
    );
    final editRange = NoteMarkdownSourceRange(start, start + target.length);
    final before = NoteMarkdownStructuralIndex.build(source);
    final after = NoteMarkdownStructuralIndex.build(updated);
    final plan = const NoteMarkdownReparsePlanner().plan(
      before: before,
      after: after,
      editRange: editRange,
      insertedLength: replacement.length,
    );

    final incremental = engine.parse(
      updated,
      previousDocument: previous,
      previousEditRange: editRange,
      insertedLength: replacement.length,
    );
    final full = engine.parse(updated);
    expect(
      fingerprint(incremental),
      fingerprint(full),
      reason: '$size/$position/$editKind differential equivalence',
    );

    for (var i = 0; i < warmups; i++) {
      engine.parse(
        updated,
        previousDocument: previous,
        previousEditRange: editRange,
        insertedLength: replacement.length,
      );
      engine.parse(updated);
    }
    final incrementalSamples = <int>[];
    final fullSamples = <int>[];
    final metrics = NoteMarkdownParseMetrics();
    for (var i = 0; i < samples; i++) {
      final incrementalWatch = Stopwatch()..start();
      final result = engine.parse(
        updated,
        previousDocument: previous,
        previousEditRange: editRange,
        insertedLength: replacement.length,
        metrics: metrics,
      );
      incrementalWatch.stop();
      expect(fingerprint(result), fingerprint(full));
      incrementalSamples.add(incrementalWatch.elapsedMicroseconds);

      final fullWatch = Stopwatch()..start();
      final fullResult = engine.parse(updated);
      fullWatch.stop();
      expect(fingerprint(fullResult), fingerprint(full));
      fullSamples.add(fullWatch.elapsedMicroseconds);
    }

    final reused = incremental.blocks
        .where(
          (node) => previous.blocks.any((oldNode) => identical(oldNode, node)),
        )
        .length;
    final fullP50 = percentileMs(fullSamples, .50);
    final incrementalP50 = percentileMs(incrementalSamples, .50);
    return {
      'size': size,
      'position': position,
      'edit_kind': editKind,
      'forced_fallback': forcedFallback,
      'engine_path': metrics.path,
      'fallback_reason': metrics.fallbackReason,
      'source_utf16_units': source.length,
      'updated_utf16_units': updated.length,
      'old_top_level_nodes': previous.blocks.length,
      'new_top_level_nodes': incremental.blocks.length,
      'planned_parse_window_utf16_units':
          plan.newRange.end - plan.newRange.start,
      'planned_parse_window_fraction': updated.isEmpty
          ? 0
          : (plan.newRange.end - plan.newRange.start) / updated.length,
      'semantic_parser_input_utf16_units':
          metrics.semanticParserInputUtf16Units,
      'source_span_parser_input_utf16_units':
          metrics.sourceSpanParserInputUtf16Units,
      'total_parser_input_utf16_units': metrics.totalParserInputUtf16Units,
      'semantic_parser_invocations': metrics.semanticParserInvocations,
      'source_span_parser_invocations': metrics.sourceSpanParserInvocations,
      'semantic_parser_micros': metrics.semanticParserMicros,
      'source_span_parser_micros': metrics.sourceSpanParserMicros,
      'indexing_micros': metrics.indexingMicros,
      'planning_micros': metrics.planningMicros,
      'derived_and_reconciliation_micros':
          metrics.derivedAndReconciliationMicros,
      'engine_parse_input_fraction': updated.isEmpty
          ? 0
          : metrics.semanticParserInputUtf16Units / updated.length,
      'planner_converged': plan.converged,
      'planner_examined_line_pairs': plan.examinedLinePairs,
      'reused_top_level_nodes': reused,
      'reused_recursive_nodes': metrics.reusedNodeCount,
      'rebuilt_recursive_nodes': metrics.rebuiltNodeCount,
      'incremental_p50_ms': incrementalP50,
      'incremental_p95_ms': percentileMs(incrementalSamples, .95),
      'full_p50_ms': fullP50,
      'full_p95_ms': percentileMs(fullSamples, .95),
      'incremental_to_full_p50_ratio': fullP50 == 0
          ? null
          : incrementalP50 / fullP50,
      'incremental_p50_delta_ms': incrementalP50 - fullP50,
    };
  }

  test('reports a deterministic size, edit-position, edit-kind and fallback matrix', () {
    final reports = <Map<String, Object?>>[];
    final sizes = <String, int>{
      'small': 12,
      'medium': 80,
      'large': 360,
      'complex': 100,
    };
    for (final entry in sizes.entries) {
      final source = buildDocument(
        entry.value,
        complex: entry.key == 'complex',
      );
      for (final position in ['beginning', 'middle', 'end']) {
        for (final editKind in ['inline', 'structural']) {
          reports.add(
            runCase(
              size: entry.key,
              source: source,
              position: position,
              editKind: editKind,
              forcedFallback: entry.key == 'complex',
            ),
          );
        }
      }
    }

    // A definition anywhere in the document intentionally exercises the
    // conservative document-wide dependency guard, even when editing elsewhere.
    final fallbackSource =
        buildDocument(80) + '\n\n[^global]: shared definition';
    reports.add(
      runCase(
        size: 'fallback-reference-heavy',
        source: fallbackSource,
        position: 'middle',
        editKind: 'inline',
        forcedFallback: true,
      ),
    );

    expect(reports, hasLength(25));
    expect(
      reports.every((item) => (item['source_utf16_units'] as int) > 0),
      isTrue,
    );
    expect(
      reports.where((item) => item['forced_fallback'] == true),
      hasLength(7),
    );
    expect(
      reports
          .where((item) => item['forced_fallback'] == true)
          .every((item) => item['engine_path'] == 'full'),
      isTrue,
      reason: 'forced-fallback scenarios must be confirmed by engine instrumentation',
    );
    expect(
      reports.every(
        (item) =>
            (item['semantic_parser_invocations'] as int) > 0 &&
            (item['source_span_parser_invocations'] as int) > 0,
      ),
      isTrue,
    );
    // Measurements are observations, never brittle wall-clock CI thresholds.
    // ignore: avoid_print
    print(
      'MARKDOWN_PARSE_BENCHMARK_MATRIX ' +
          jsonEncode({
            'warmup_iterations': warmups,
            'measured_iterations': samples,
            'partial_cases': reports
                .where((item) => item['engine_path'] == 'partial')
                .length,
            'fallback_cases': reports
                .where((item) => item['engine_path'] == 'full')
                .length,
            'fallback_ratio':
                reports.where((item) => item['engine_path'] == 'full').length /
                reports.length,
            'runtime': 'Dart VM Stopwatch; runner-specific; no performance budget asserted',
            'cases': reports,
          }),
    );
  });
}
