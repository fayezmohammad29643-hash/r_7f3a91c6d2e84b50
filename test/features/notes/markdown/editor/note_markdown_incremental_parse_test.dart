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

  List<Object?> documentFingerprint(NoteMarkdownDocument document) => [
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

  NoteMarkdownDocument applyAndVerifyEdit({
    required NoteMarkdownDocument previous,
    required int start,
    required int end,
    required String replacement,
    String? description,
  }) {
    expect(
      start,
      inInclusiveRange(0, previous.source.length),
      reason: description,
    );
    expect(
      end,
      inInclusiveRange(start, previous.source.length),
      reason: description,
    );
    final updatedSource = previous.source.replaceRange(start, end, replacement);
    final incremental = engine.parse(
      updatedSource,
      previousDocument: previous,
      previousEditRange: NoteMarkdownSourceRange(start, end),
      insertedLength: replacement.length,
    );
    expect(
      documentFingerprint(incremental),
      documentFingerprint(engine.parse(updatedSource)),
      reason: description ?? 'incremental parse must equal a fresh full parse',
    );
    return incremental;
  }

  test(
    'matches full parse across a sequence of edits to one evolving document',
    () {
      var document = engine.parse(
        'Introduction\n\nA paragraph.\n\n## Stable section\n\nFinal paragraph.',
      );
      var start = document.source.indexOf('A paragraph.');
      document = applyAndVerifyEdit(
        previous: document,
        start: start,
        end: start + 'A paragraph.'.length,
        replacement: 'A longer replacement paragraph.',
        description: 'length-changing paragraph replacement',
      );
      start = document.source.indexOf('Stable section');
      document = applyAndVerifyEdit(
        previous: document,
        start: start,
        end: start + 'Stable section'.length,
        replacement: 'Updated section',
        description: 'second edit after a previous incremental result',
      );
      start = document.source.indexOf('Final');
      document = applyAndVerifyEdit(
        previous: document,
        start: start,
        end: start + 'Final'.length,
        replacement: 'Last',
        description: 'third consecutive edit',
      );
      expect(document.source, contains('Last paragraph.'));
    },
  );

  test('uses safe full-parse semantics for container and multiline context', () {
    final scenarios = <({String source, String target, String replacement})>[
      (
        source: 'Intro\n\n- item\n  lazy continuation\n\nTail',
        target: 'lazy continuation',
        replacement: 'updated continuation',
      ),
      (
        source: 'Intro\n\n> quoted line\nlazy quote continuation\n\nTail',
        target: 'lazy quote continuation',
        replacement: 'updated quote continuation',
      ),
      (
        source: 'Intro\n\n\u0024\u0024\nx + y\n\u0024\u0024\n\nTail',
        target: 'x + y',
        replacement: 'x + y + z',
      ),
      (
        source: 'Intro\n\n<details>\n<summary>Title</summary>\nbody\n</details>\n\nTail',
        target: 'body',
        replacement: 'updated body',
      ),
      (
        source: 'Intro\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\nTail',
        target: '| 1 | 2 |',
        replacement: '| 3 | 4 |',
      ),
    ];
    for (final scenario in scenarios) {
      final before = engine.parse(scenario.source);
      final start = scenario.source.indexOf(scenario.target);
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + scenario.target.length,
        replacement: scenario.replacement,
        description: 'stateful context: ${scenario.target}',
      );
    }
  });

  test('matches full parse when edits change Markdown block structure', () {
    final scenarios = <({String source, String target, String replacement})>[
      (
        source: 'Intro\n\nA plain paragraph\n\nTail',
        target: 'A plain paragraph',
        replacement: '# A heading',
      ),
      (
        source: 'Intro\n\n- first item\n- second item\n\nTail',
        target: '- second item',
        replacement: '> second item',
      ),
      (
        source: 'Intro\n\n> quoted text\n\nTail',
        target: '> quoted text',
        replacement: '\x60\x60\x60text\nquoted text\n\x60\x60\x60',
      ),
      (
        source: 'Intro\n\n### Heading\n\nTail',
        target: '### Heading',
        replacement: 'Heading\n-------',
      ),
    ];
    for (final scenario in scenarios) {
      final before = engine.parse(scenario.source);
      final start = scenario.source.indexOf(scenario.target);
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + scenario.target.length,
        replacement: scenario.replacement,
        description: 'structural transition: ${scenario.target}',
      );
    }
  });

  test('matches full parse with Arabic, emoji and UTF-16 source ranges', () {
    const source = 'عنوان ثابت 👋\n\nنص قديم\n\nنهاية المستند 🌙';
    final before = engine.parse(source);
    final start = source.indexOf('نص قديم');
    final after = applyAndVerifyEdit(
      previous: before,
      start: start,
      end: start + 'نص قديم'.length,
      replacement: 'نص جديد 👨‍👩‍👧‍👦\nمع سطر إضافي',
      description: 'Arabic and supplementary Unicode insertion',
    );
    expect(after.source, contains('نص جديد'));
    expect(after.blocks.last.range.end, after.source.length);
  });

  test(
    'matches full parse for rich nodes, attributes, syntax and references',
    () {
      const source = '''
# Heading with *emphasis*

> [!NOTE] A callout
> quoted **content**

- [ ] task one
- [x] task two

| Name | Value |
| --- | --- |
| alpha | beta |

\x60\x60\x60dart
final answer = 42;
\x60\x60\x60

[[linked-note#section]]
[external](https://example.com)
''';
      final before = engine.parse(source);
      final start = source.indexOf('task one');
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + 'task one'.length,
        replacement: 'updated task',
        description: 'rich document differential fingerprint',
      );
    },
  );

  test('uses the authoritative full parse for reference definitions', () {
    const source =
        'before\n\n[ref]: https://example.com\n\n[link][ref]\n\nlast';
    final before = engine.parse(source);
    final start = source.indexOf('before');
    final incremental = applyAndVerifyEdit(
      previous: before,
      start: start,
      end: start + 'before'.length,
      replacement: 'before edited',
      description: 'cross-document reference definition fallback',
    );
    expect(incremental.references, isNotEmpty);
  });

  test(
    'falls back to full parse when edit metadata does not describe the change',
    () {
      const changed = 'alpha changed\n\nbeta\n\ngamma';
      final before = engine.parse('alpha\n\nbeta\n\ngamma');
      final incremental = engine.parse(
        changed,
        previousDocument: before,
        previousEditRange: const NoteMarkdownSourceRange(0, 0),
        insertedLength: 1,
      );
      expect(
        documentFingerprint(incremental),
        documentFingerprint(engine.parse(changed)),
      );
    },
  );
}
 + r'
        target: 'x + y',
        replacement: 'x + y + z',
      ),
      (
        source: 'Intro\n\n<details>\n<summary>Title</summary>\nbody\n</details>\n\nTail',
        target: 'body',
        replacement: 'updated body',
      ),
      (
        source: 'Intro\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\nTail',
        target: '| 1 | 2 |',
        replacement: '| 3 | 4 |',
      ),
    ];
    for (final scenario in scenarios) {
      final before = engine.parse(scenario.source);
      final start = scenario.source.indexOf(scenario.target);
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + scenario.target.length,
        replacement: scenario.replacement,
        description: 'stateful context: ${scenario.target}',
      );
    }
  });

  test('matches full parse when edits change Markdown block structure', () {
    final scenarios = <({String source, String target, String replacement})>[
      (
        source: 'Intro\n\nA plain paragraph\n\nTail',
        target: 'A plain paragraph',
        replacement: '# A heading',
      ),
      (
        source: 'Intro\n\n- first item\n- second item\n\nTail',
        target: '- second item',
        replacement: '> second item',
      ),
      (
        source: 'Intro\n\n> quoted text\n\nTail',
        target: '> quoted text',
        replacement: '\x60\x60\x60text\nquoted text\n\x60\x60\x60',
      ),
      (
        source: 'Intro\n\n### Heading\n\nTail',
        target: '### Heading',
        replacement: 'Heading\n-------',
      ),
    ];
    for (final scenario in scenarios) {
      final before = engine.parse(scenario.source);
      final start = scenario.source.indexOf(scenario.target);
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + scenario.target.length,
        replacement: scenario.replacement,
        description: 'structural transition: ${scenario.target}',
      );
    }
  });

  test('matches full parse with Arabic, emoji and UTF-16 source ranges', () {
    const source = 'عنوان ثابت 👋\n\nنص قديم\n\nنهاية المستند 🌙';
    final before = engine.parse(source);
    final start = source.indexOf('نص قديم');
    final after = applyAndVerifyEdit(
      previous: before,
      start: start,
      end: start + 'نص قديم'.length,
      replacement: 'نص جديد 👨‍👩‍👧‍👦\nمع سطر إضافي',
      description: 'Arabic and supplementary Unicode insertion',
    );
    expect(after.source, contains('نص جديد'));
    expect(after.blocks.last.range.end, after.source.length);
  });

  test(
    'matches full parse for rich nodes, attributes, syntax and references',
    () {
      const source = '''
# Heading with *emphasis*

> [!NOTE] A callout
> quoted **content**

- [ ] task one
- [x] task two

| Name | Value |
| --- | --- |
| alpha | beta |

\x60\x60\x60dart
final answer = 42;
\x60\x60\x60

[[linked-note#section]]
[external](https://example.com)
''';
      final before = engine.parse(source);
      final start = source.indexOf('task one');
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + 'task one'.length,
        replacement: 'updated task',
        description: 'rich document differential fingerprint',
      );
    },
  );

  test('uses the authoritative full parse for reference definitions', () {
    const source =
        'before\n\n[ref]: https://example.com\n\n[link][ref]\n\nlast';
    final before = engine.parse(source);
    final start = source.indexOf('before');
    final incremental = applyAndVerifyEdit(
      previous: before,
      start: start,
      end: start + 'before'.length,
      replacement: 'before edited',
      description: 'cross-document reference definition fallback',
    );
    expect(incremental.references, isNotEmpty);
  });

  test(
    'falls back to full parse when edit metadata does not describe the change',
    () {
      const changed = 'alpha changed\n\nbeta\n\ngamma';
      final before = engine.parse('alpha\n\nbeta\n\ngamma');
      final incremental = engine.parse(
        changed,
        previousDocument: before,
        previousEditRange: const NoteMarkdownSourceRange(0, 0),
        insertedLength: 1,
      );
      expect(
        documentFingerprint(incremental),
        documentFingerprint(engine.parse(changed)),
      );
    },
  );
}
 + '\nx + y\n' + r'
        target: 'x + y',
        replacement: 'x + y + z',
      ),
      (
        source: 'Intro\n\n<details>\n<summary>Title</summary>\nbody\n</details>\n\nTail',
        target: 'body',
        replacement: 'updated body',
      ),
      (
        source: 'Intro\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\nTail',
        target: '| 1 | 2 |',
        replacement: '| 3 | 4 |',
      ),
    ];
    for (final scenario in scenarios) {
      final before = engine.parse(scenario.source);
      final start = scenario.source.indexOf(scenario.target);
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + scenario.target.length,
        replacement: scenario.replacement,
        description: 'stateful context: ${scenario.target}',
      );
    }
  });

  test('matches full parse when edits change Markdown block structure', () {
    final scenarios = <({String source, String target, String replacement})>[
      (
        source: 'Intro\n\nA plain paragraph\n\nTail',
        target: 'A plain paragraph',
        replacement: '# A heading',
      ),
      (
        source: 'Intro\n\n- first item\n- second item\n\nTail',
        target: '- second item',
        replacement: '> second item',
      ),
      (
        source: 'Intro\n\n> quoted text\n\nTail',
        target: '> quoted text',
        replacement: '\x60\x60\x60text\nquoted text\n\x60\x60\x60',
      ),
      (
        source: 'Intro\n\n### Heading\n\nTail',
        target: '### Heading',
        replacement: 'Heading\n-------',
      ),
    ];
    for (final scenario in scenarios) {
      final before = engine.parse(scenario.source);
      final start = scenario.source.indexOf(scenario.target);
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + scenario.target.length,
        replacement: scenario.replacement,
        description: 'structural transition: ${scenario.target}',
      );
    }
  });

  test('matches full parse with Arabic, emoji and UTF-16 source ranges', () {
    const source = 'عنوان ثابت 👋\n\nنص قديم\n\nنهاية المستند 🌙';
    final before = engine.parse(source);
    final start = source.indexOf('نص قديم');
    final after = applyAndVerifyEdit(
      previous: before,
      start: start,
      end: start + 'نص قديم'.length,
      replacement: 'نص جديد 👨‍👩‍👧‍👦\nمع سطر إضافي',
      description: 'Arabic and supplementary Unicode insertion',
    );
    expect(after.source, contains('نص جديد'));
    expect(after.blocks.last.range.end, after.source.length);
  });

  test(
    'matches full parse for rich nodes, attributes, syntax and references',
    () {
      const source = '''
# Heading with *emphasis*

> [!NOTE] A callout
> quoted **content**

- [ ] task one
- [x] task two

| Name | Value |
| --- | --- |
| alpha | beta |

\x60\x60\x60dart
final answer = 42;
\x60\x60\x60

[[linked-note#section]]
[external](https://example.com)
''';
      final before = engine.parse(source);
      final start = source.indexOf('task one');
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + 'task one'.length,
        replacement: 'updated task',
        description: 'rich document differential fingerprint',
      );
    },
  );

  test('uses the authoritative full parse for reference definitions', () {
    const source =
        'before\n\n[ref]: https://example.com\n\n[link][ref]\n\nlast';
    final before = engine.parse(source);
    final start = source.indexOf('before');
    final incremental = applyAndVerifyEdit(
      previous: before,
      start: start,
      end: start + 'before'.length,
      replacement: 'before edited',
      description: 'cross-document reference definition fallback',
    );
    expect(incremental.references, isNotEmpty);
  });

  test(
    'falls back to full parse when edit metadata does not describe the change',
    () {
      const changed = 'alpha changed\n\nbeta\n\ngamma';
      final before = engine.parse('alpha\n\nbeta\n\ngamma');
      final incremental = engine.parse(
        changed,
        previousDocument: before,
        previousEditRange: const NoteMarkdownSourceRange(0, 0),
        insertedLength: 1,
      );
      expect(
        documentFingerprint(incremental),
        documentFingerprint(engine.parse(changed)),
      );
    },
  );
}
 + r'
        target: 'x + y',
        replacement: 'x + y + z',
      ),
      (
        source: 'Intro\n\n<details>\n<summary>Title</summary>\nbody\n</details>\n\nTail',
        target: 'body',
        replacement: 'updated body',
      ),
      (
        source: 'Intro\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\nTail',
        target: '| 1 | 2 |',
        replacement: '| 3 | 4 |',
      ),
    ];
    for (final scenario in scenarios) {
      final before = engine.parse(scenario.source);
      final start = scenario.source.indexOf(scenario.target);
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + scenario.target.length,
        replacement: scenario.replacement,
        description: 'stateful context: ${scenario.target}',
      );
    }
  });

  test('matches full parse when edits change Markdown block structure', () {
    final scenarios = <({String source, String target, String replacement})>[
      (
        source: 'Intro\n\nA plain paragraph\n\nTail',
        target: 'A plain paragraph',
        replacement: '# A heading',
      ),
      (
        source: 'Intro\n\n- first item\n- second item\n\nTail',
        target: '- second item',
        replacement: '> second item',
      ),
      (
        source: 'Intro\n\n> quoted text\n\nTail',
        target: '> quoted text',
        replacement: '\x60\x60\x60text\nquoted text\n\x60\x60\x60',
      ),
      (
        source: 'Intro\n\n### Heading\n\nTail',
        target: '### Heading',
        replacement: 'Heading\n-------',
      ),
    ];
    for (final scenario in scenarios) {
      final before = engine.parse(scenario.source);
      final start = scenario.source.indexOf(scenario.target);
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + scenario.target.length,
        replacement: scenario.replacement,
        description: 'structural transition: ${scenario.target}',
      );
    }
  });

  test('matches full parse with Arabic, emoji and UTF-16 source ranges', () {
    const source = 'عنوان ثابت 👋\n\nنص قديم\n\nنهاية المستند 🌙';
    final before = engine.parse(source);
    final start = source.indexOf('نص قديم');
    final after = applyAndVerifyEdit(
      previous: before,
      start: start,
      end: start + 'نص قديم'.length,
      replacement: 'نص جديد 👨‍👩‍👧‍👦\nمع سطر إضافي',
      description: 'Arabic and supplementary Unicode insertion',
    );
    expect(after.source, contains('نص جديد'));
    expect(after.blocks.last.range.end, after.source.length);
  });

  test(
    'matches full parse for rich nodes, attributes, syntax and references',
    () {
      const source = '''
# Heading with *emphasis*

> [!NOTE] A callout
> quoted **content**

- [ ] task one
- [x] task two

| Name | Value |
| --- | --- |
| alpha | beta |

\x60\x60\x60dart
final answer = 42;
\x60\x60\x60

[[linked-note#section]]
[external](https://example.com)
''';
      final before = engine.parse(source);
      final start = source.indexOf('task one');
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + 'task one'.length,
        replacement: 'updated task',
        description: 'rich document differential fingerprint',
      );
    },
  );

  test('uses the authoritative full parse for reference definitions', () {
    const source =
        'before\n\n[ref]: https://example.com\n\n[link][ref]\n\nlast';
    final before = engine.parse(source);
    final start = source.indexOf('before');
    final incremental = applyAndVerifyEdit(
      previous: before,
      start: start,
      end: start + 'before'.length,
      replacement: 'before edited',
      description: 'cross-document reference definition fallback',
    );
    expect(incremental.references, isNotEmpty);
  });

  test(
    'falls back to full parse when edit metadata does not describe the change',
    () {
      const changed = 'alpha changed\n\nbeta\n\ngamma';
      final before = engine.parse('alpha\n\nbeta\n\ngamma');
      final incremental = engine.parse(
        changed,
        previousDocument: before,
        previousEditRange: const NoteMarkdownSourceRange(0, 0),
        insertedLength: 1,
      );
      expect(
        documentFingerprint(incremental),
        documentFingerprint(engine.parse(changed)),
      );
    },
  );
}
 + '\n\nTail',
        target: 'x + y',
        replacement: 'x + y + z',
      ),
      (
        source: 'Intro\n\n<details>\n<summary>Title</summary>\nbody\n</details>\n\nTail',
        target: 'body',
        replacement: 'updated body',
      ),
      (
        source: 'Intro\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\nTail',
        target: '| 1 | 2 |',
        replacement: '| 3 | 4 |',
      ),
    ];
    for (final scenario in scenarios) {
      final before = engine.parse(scenario.source);
      final start = scenario.source.indexOf(scenario.target);
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + scenario.target.length,
        replacement: scenario.replacement,
        description: 'stateful context: ${scenario.target}',
      );
    }
  });

  test('matches full parse when edits change Markdown block structure', () {
    final scenarios = <({String source, String target, String replacement})>[
      (
        source: 'Intro\n\nA plain paragraph\n\nTail',
        target: 'A plain paragraph',
        replacement: '# A heading',
      ),
      (
        source: 'Intro\n\n- first item\n- second item\n\nTail',
        target: '- second item',
        replacement: '> second item',
      ),
      (
        source: 'Intro\n\n> quoted text\n\nTail',
        target: '> quoted text',
        replacement: '\x60\x60\x60text\nquoted text\n\x60\x60\x60',
      ),
      (
        source: 'Intro\n\n### Heading\n\nTail',
        target: '### Heading',
        replacement: 'Heading\n-------',
      ),
    ];
    for (final scenario in scenarios) {
      final before = engine.parse(scenario.source);
      final start = scenario.source.indexOf(scenario.target);
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + scenario.target.length,
        replacement: scenario.replacement,
        description: 'structural transition: ${scenario.target}',
      );
    }
  });

  test('matches full parse with Arabic, emoji and UTF-16 source ranges', () {
    const source = 'عنوان ثابت 👋\n\nنص قديم\n\nنهاية المستند 🌙';
    final before = engine.parse(source);
    final start = source.indexOf('نص قديم');
    final after = applyAndVerifyEdit(
      previous: before,
      start: start,
      end: start + 'نص قديم'.length,
      replacement: 'نص جديد 👨‍👩‍👧‍👦\nمع سطر إضافي',
      description: 'Arabic and supplementary Unicode insertion',
    );
    expect(after.source, contains('نص جديد'));
    expect(after.blocks.last.range.end, after.source.length);
  });

  test(
    'matches full parse for rich nodes, attributes, syntax and references',
    () {
      const source = '''
# Heading with *emphasis*

> [!NOTE] A callout
> quoted **content**

- [ ] task one
- [x] task two

| Name | Value |
| --- | --- |
| alpha | beta |

\x60\x60\x60dart
final answer = 42;
\x60\x60\x60

[[linked-note#section]]
[external](https://example.com)
''';
      final before = engine.parse(source);
      final start = source.indexOf('task one');
      applyAndVerifyEdit(
        previous: before,
        start: start,
        end: start + 'task one'.length,
        replacement: 'updated task',
        description: 'rich document differential fingerprint',
      );
    },
  );

  test('uses the authoritative full parse for reference definitions', () {
    const source =
        'before\n\n[ref]: https://example.com\n\n[link][ref]\n\nlast';
    final before = engine.parse(source);
    final start = source.indexOf('before');
    final incremental = applyAndVerifyEdit(
      previous: before,
      start: start,
      end: start + 'before'.length,
      replacement: 'before edited',
      description: 'cross-document reference definition fallback',
    );
    expect(incremental.references, isNotEmpty);
  });

  test(
    'falls back to full parse when edit metadata does not describe the change',
    () {
      const changed = 'alpha changed\n\nbeta\n\ngamma';
      final before = engine.parse('alpha\n\nbeta\n\ngamma');
      final incremental = engine.parse(
        changed,
        previousDocument: before,
        previousEditRange: const NoteMarkdownSourceRange(0, 0),
        insertedLength: 1,
      );
      expect(
        documentFingerprint(incremental),
        documentFingerprint(engine.parse(changed)),
      );
    },
  );
}
