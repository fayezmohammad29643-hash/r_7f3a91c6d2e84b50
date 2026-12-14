// Fixed seeds keep fuzz failures reproducible across local and CI runs.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  const engine = NoteMarkdownEngine();

  Object? rangeFingerprint(NoteMarkdownSourceRange? range) =>
      range == null ? null : [range.start, range.end];

  List<Object?> nodeFingerprint(NoteMarkdownNode node) => [
    node.type.name,
    rangeFingerprint(node.range),
    node.rawSource,
    node.text,
    node.label,
    node.destination,
    node.language,
    node.referenceId,
    node.anchorId,
    rangeFingerprint(node.anchorRange),
    node.calloutType,
    node.title,
    node.ordered,
    node.checked,
    node.level,
    node.startNumber,
    node.isCollapsible,
    node.initiallyExpanded,
    node.alignment,
    node.syntaxRanges.map(rangeFingerprint).toList(),
    (node.attributes.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
        .map((entry) => [entry.key, entry.value])
        .toList(),
    node.children.map(nodeFingerprint).toList(),
  ];

  List<Object?> fingerprint(NoteMarkdownDocument document) => [
    document.source,
    document.blocks.map(nodeFingerprint).toList(),
    document.references
        .map(
          (reference) => [
            reference.type.name,
            reference.status.name,
            reference.uri,
            reference.targetId,
            reference.label,
            rangeFingerprint(reference.range),
            reference.anchorId,
            reference.isEmbed,
          ],
        )
        .toList(),
    document.diagnostics
        .map(
          (diagnostic) => [
            diagnostic.code,
            diagnostic.message,
            rangeFingerprint(diagnostic.range),
            diagnostic.isError,
          ],
        )
        .toList(),
  ];

  test('seeded Markdown edit fuzzing stays equivalent to authoritative parse', () {
    const replacements = <String>[
      'plain replacement',
      '# Generated heading',
      '## عنوان عربي',
      '> generated quote 👋',
      '- generated list item',
      '1. ordered item',
      '~~~dart',
      '~~~',
      '---',
      '| left | right |',
      '| --- | --- |',
      '[ref]: https://example.com',
      '[generated link][ref]',
      'A **bold** and _italic_ paragraph.',
      'نص عربي 👨‍👩‍👧‍👦 مع Unicode',
      '',
      '  - nested item',
      '> [!NOTE] Generated callout',
      '<details>',
      '</details>',
    ];

    for (final seed in [7, 41, 20261214]) {
      final random = Random(seed);
      var source = List<String>.generate(
        36,
        (index) => switch (index % 6) {
          0 => '## Section $index',
          1 => 'A paragraph for deterministic fuzz case $index.',
          2 => '- list item $index',
          3 => '> quote $index',
          4 => 'Arabic paragraph رقم $index 👋',
          _ => '---',
        },
      ).join('\n');
      var document = engine.parse(source);

      for (var step = 0; step < 45; step++) {
        final lines = source.split('\n');
        final starts = <int>[];
        var offset = 0;
        for (final line in lines) {
          starts.add(offset);
          offset += line.length + 1;
        }
        final lineIndex = random.nextInt(lines.length);
        final start = starts[lineIndex];
        final end = start + lines[lineIndex].length;
        final replacement = replacements[random.nextInt(replacements.length)];
        final updatedSource = source.replaceRange(start, end, replacement);
        final incremental = engine.parse(
          updatedSource,
          previousDocument: document,
          previousEditRange: NoteMarkdownSourceRange(start, end),
          insertedLength: replacement.length,
        );
        final full = engine.parse(updatedSource);

        expect(
          fingerprint(incremental),
          fingerprint(full),
          reason:
              'seed=$seed step=$step line=$lineIndex replacement=$replacement',
        );

        source = updatedSource;
        document = incremental;
      }
    }
  });

  test(
    'regression: fence, quote, list and reference boundary edits remain safe',
    () {
      final scenarios = <({String source, String target, String replacement})>[
        (
          source: 'before\n\n~~~dart\nfinal value = 1;\n~~~\n\nafter',
          target: '~~~',
          replacement: '',
        ),
        (
          source: 'before\n\n> quoted\n> continuation\n\nafter',
          target: '> quoted',
          replacement: 'quoted without marker',
        ),
        (
          source: 'before\n\n- first\n  - nested\n- last\n\nafter',
          target: '  - nested',
          replacement: '- promoted',
        ),
        (
          source: 'before\n\n[ref]: https://example.com\n\n[link][ref]',
          target: 'https://example.com',
          replacement: 'https://example.org',
        ),
      ];

      for (final scenario in scenarios) {
        final previous = engine.parse(scenario.source);
        final start = scenario.source.indexOf(scenario.target);
        final updated = scenario.source.replaceRange(
          start,
          start + scenario.target.length,
          scenario.replacement,
        );
        final incremental = engine.parse(
          updated,
          previousDocument: previous,
          previousEditRange: NoteMarkdownSourceRange(
            start,
            start + scenario.target.length,
          ),
          insertedLength: scenario.replacement.length,
        );
        expect(
          fingerprint(incremental),
          fingerprint(engine.parse(updated)),
          reason: 'regression: ${scenario.target}',
        );
      }
    },
  );
}
