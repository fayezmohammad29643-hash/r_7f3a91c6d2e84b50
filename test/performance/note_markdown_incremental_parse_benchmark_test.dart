import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_line_index.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_reparse_planner.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  const engine = NoteMarkdownEngine();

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
        .map((item) => [
              item.type.name,
              item.status.name,
              item.uri,
              item.range.start,
              item.range.end,
            ])
        .toList(),
    document.diagnostics
        .map((item) => [
              item.code,
              item.range.start,
              item.range.end,
              item.isError,
            ])
        .toList(),
  ];

  double percentileMs(List<int> samples, double percentile) {
    final sorted = List<int>.of(samples)..sort();
    final index = ((sorted.length - 1) * percentile).round();
    return sorted[index] / 1000.0;
  }

  test('reports repeatable full-vs-incremental Markdown parse measurements', () {
    final source = List<String>.generate(
      180,
      (index) => '## Section $index\n\nParagraph $index contains stable Markdown text.',
    ).join('\n\n');
    final previous = engine.parse(source);
    const target = 'Paragraph 090';
    final start = source.indexOf(target);
    const replacement = 'Updated paragraph 090 with a longer value';
    final updated = source.replaceRange(start, start + target.length, replacement);
    final editRange = NoteMarkdownSourceRange(start, start + target.length);

    final plan = const NoteMarkdownReparsePlanner().plan(
      before: NoteMarkdownStructuralIndex.build(source),
      after: NoteMarkdownStructuralIndex.build(updated),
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
    expect(fingerprint(incremental), fingerprint(full));

    const warmups = 4;
    const samples = 20;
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
    for (var i = 0; i < samples; i++) {
      final incrementalWatch = Stopwatch()..start();
      final result = engine.parse(
        updated,
        previousDocument: previous,
        previousEditRange: editRange,
        insertedLength: replacement.length,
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

    final reusedTopLevelNodes = incremental.blocks
        .where(
          (node) => previous.blocks.any((oldNode) => identical(oldNode, node)),
        )
        .length;
    final report = {
      'benchmark': 'markdown_incremental_vs_full_parse',
      'source_utf16_units': source.length,
      'top_level_blocks': previous.blocks.length,
      'edit_utf16_units': editRange.end - editRange.start,
      'incremental_window_utf16_units': plan.newRange.end - plan.newRange.start,
      'incremental_window_fraction':
          (plan.newRange.end - plan.newRange.start) / updated.length,
      'converged': plan.converged,
      'reused_top_level_nodes': reusedTopLevelNodes,
      'warmup_iterations': warmups,
      'measured_iterations': samples,
      'incremental_p50_ms': percentileMs(incrementalSamples, 0.50),
      'incremental_p95_ms': percentileMs(incrementalSamples, 0.95),
      'full_p50_ms': percentileMs(fullSamples, 0.50),
      'full_p95_ms': percentileMs(fullSamples, 0.95),
      'p50_incremental_to_full_ratio':
          percentileMs(incrementalSamples, 0.50) /
          percentileMs(fullSamples, 0.50),
    };

    // Timings are runner-specific observations, not hard CI budgets.
    // ignore: avoid_print
    print('MARKDOWN_PARSE_BENCHMARK ${jsonEncode(report)}');
    expect(plan.newRange.start, greaterThanOrEqualTo(0));
    expect(plan.newRange.end, lessThanOrEqualTo(updated.length));
  });
}
