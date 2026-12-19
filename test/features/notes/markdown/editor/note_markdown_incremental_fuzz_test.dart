// Fixed seeds keep fuzz failures reproducible across local and CI runs.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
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

  test(
    'seeded multi-line insertions, deletions and replacements preserve parity',
    () {
      const replacementBlocks = <String>[
        'inserted paragraph\nwith a second line',
        '# inserted heading\n\nparagraph below heading',
        '- parent item\n  - nested child\n- sibling item',
        '> quoted line\n> continued quote',
        '~~~dart\nfinal value = 42;\n~~~',
        '\$\$ \nx + y\n\$\$',
        '<details>\n<summary>generated</summary>\nbody\n</details>',
        '[^note]: generated footnote\n\nreference [^note]',
        'مرحبا 👋\nنص عربي مع 👨‍👩‍👧‍👦',
        '| left | right |\n| --- | --- |\n| a | b |',
        '~~~malformed fence\nstill open',
        'valid paragraph',
        '',
      ];

      List<int> lineStarts(String value) {
        final starts = <int>[0];
        for (var index = 0; index < value.length; index++) {
          if (value.codeUnitAt(index) == 10 && index + 1 < value.length) {
            starts.add(index + 1);
          }
        }
        return starts;
      }

      for (final seed in [13, 97, 20261214]) {
        final random = Random(seed);
        final separator = seed.isEven ? '\r\n' : '\n';
        var source = List<String>.generate(
          30,
          (index) => switch (index % 7) {
            0 => '## Multi-line section $index',
            1 => 'Paragraph $index with stable text.',
            2 => '- list $index\n  - nested $index',
            3 => '> quote $index\n> continuation $index',
            4 => 'Arabic رقم $index 👋',
            5 => '~~~text\ncode $index\n~~~',
            _ => '---',
          },
        ).join(separator);
        var document = engine.parse(source);

        for (var step = 0; step < 60; step++) {
          final starts = lineStarts(source);
          final lineCount = starts.length;
          final operation = random.nextInt(3);
          final firstLine = random.nextInt(lineCount);
          final block =
              replacementBlocks[random.nextInt(replacementBlocks.length)]
                  .replaceAll('\n', separator);

          late int start;
          late int end;
          late String inserted;
          if (operation == 0) {
            start = starts[firstLine];
            end = start;
            inserted = '$block$separator';
          } else {
            final remaining = lineCount - firstLine;
            final removedLines =
                1 + random.nextInt(remaining.clamp(1, 3).toInt());
            start = starts[firstLine];
            final afterLine = firstLine + removedLines;
            end = afterLine < lineCount ? starts[afterLine] : source.length;
            inserted = operation == 1 ? '' : '$block$separator';
          }

          final updatedSource = source.replaceRange(start, end, inserted);
          final incremental = engine.parse(
            updatedSource,
            previousDocument: document,
            previousEditRange: NoteMarkdownSourceRange(start, end),
            insertedLength: inserted.length,
          );
          expect(
            fingerprint(incremental),
            fingerprint(engine.parse(updatedSource)),
            reason:
                'seed=$seed step=$step operation=$operation '
                    'line=$firstLine replaced=' +
                (end - start).toString() +
                ' inserted=' +
                inserted.length.toString(),
          );
          source = updatedSource;
          document = incremental;
        }
      }
    },
  );

  test('CRLF, nested containers and malformed-to-valid transitions stay equivalent', () {
    final scenarios = <({String source, String target, String replacement})>[
      (
        source: 'Intro\r\n\r\n- parent\r\n  - nested\r\n\r\nTail',
        target: '  - nested',
        replacement: '  - nested updated\r\n    - deeper child',
      ),
      (
        source: 'Intro\r\n\r\n> quote\r\n> continuation\r\n\r\nTail',
        target: '> quote',
        replacement: 'plain paragraph\r\n\r\n> new quote',
      ),
      (
        source: 'Intro\r\n\r\n~~~dart\r\ncode\r\n~~~\r\n\r\nTail',
        target: '\r\n~~~\r\n\r\nTail',
        replacement: '\r\n~~\r\n\r\nTail',
      ),
      (
        source: 'Intro\r\n\r\n\$\$\r\nx + y\r\n\$\$\r\n\r\nTail',
        target: '\$\$',
        replacement: '',
      ),
      (
        source: 'Intro\r\n\r\n<details>\r\nbody\r\n</details>\r\n\r\nTail',
        target: '<details>',
        replacement: '<details>\r\n<summary>Title</summary>',
      ),
      (
        source: 'Intro\r\n\r\n~~~dart\r\nunterminated\r\n\r\nTail',
        target: '~~~dart',
        replacement: '~~~dart\r\nclosed below\r\n~~~',
      ),
    ];

    for (final scenario in scenarios) {
      final previous = engine.parse(scenario.source);
      final start = scenario.source.indexOf(scenario.target);
      final end = start + scenario.target.length;
      final updated = scenario.source.replaceRange(
        start,
        end,
        scenario.replacement,
      );
      final incremental = engine.parse(
        updated,
        previousDocument: previous,
        previousEditRange: NoteMarkdownSourceRange(start, end),
        insertedLength: scenario.replacement.length,
      );
      expect(
        fingerprint(incremental),
        fingerprint(engine.parse(updated)),
        reason: 'CRLF/context transition: ' + scenario.target,
      );
    }
  });

  test('separate-region edits remain equivalent through undo and redo', () {
    const initial =
        '## First\r\n\r\nFirst paragraph.\r\n\r\n'
        '## Middle\r\n\r\nMiddle paragraph.\r\n\r\n'
        '## Final\r\n\r\nFinal paragraph.';
    final controller = NoteMarkdownDocumentController(source: initial);
    addTearDown(controller.dispose);

    void verify(String reason) {
      expect(controller.state.document.source, controller.state.source);
      expect(
        fingerprint(controller.state.document),
        fingerprint(engine.parse(controller.state.source)),
        reason: reason,
      );
    }

    final edits = <({String target, String replacement})>[
      (target: 'First paragraph.', replacement: '**First paragraph updated.**'),
      (target: 'Middle', replacement: 'Middle renamed'),
      (target: 'Final paragraph.', replacement: '- final item\n- second item'),
    ];
    for (final edit in edits) {
      final before = controller.state;
      final start = before.source.indexOf(edit.target);
      controller.apply(
        NoteEditTransaction(
          from: start,
          to: start + edit.target.length,
          insert: edit.replacement,
          expectedRevision: before.revision,
        ),
      );
      verify('multi-region edit ' + edit.target);
    }

    final editedSource = controller.state.source;
    expect(controller.undo(), isTrue);
    verify('undo after multi-region edits');
    expect(controller.state.source, isNot(editedSource));
    expect(controller.redo(), isTrue);
    verify('redo after multi-region edits');
    expect(controller.state.source, editedSource);
  });
}
