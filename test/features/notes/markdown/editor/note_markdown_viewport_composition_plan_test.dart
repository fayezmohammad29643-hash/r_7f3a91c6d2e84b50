import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_viewport_composition_plan.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_viewport_layout_index.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';

const _source = r'''
# Before

Ordinary paragraph with inline math $x^2$.

| name | value |
| --- | --- |
| one | 1 |

> [!NOTE] A callout
> Callout body.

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

Final paragraph.
''';

NoteMarkdownViewportCompositionPlan _plan({
  String source = _source,
  int revision = 12,
}) {
  final document = const NoteMarkdownEngine().parse(source);
  final index = NoteMarkdownViewportLayoutIndex.fromDocument(
    document: document,
    revision: revision,
    estimateHeight: (_) => 48,
  );
  return NoteMarkdownViewportCompositionPlan.fromDocument(
    document: document,
    revision: revision,
    layoutIndex: index,
  );
}

void main() {
  group('NoteMarkdownViewportCompositionPlan', () {
    test('preserves every UTF-16 source unit exactly once and in order', () {
      final plan = _plan();

      expect(plan.reconstructedSource, _source);
      expect(plan.source, _source);
      expect(plan.entries, isNotEmpty);

      var cursor = 0;
      for (final entry in plan.entries) {
        expect(entry.sourceRange.start, cursor);
        expect(entry.sourceRange.end, greaterThan(cursor));
        expect(entry.revision, plan.revision);
        cursor = entry.sourceRange.end;
      }
      expect(cursor, _source.length);
    });

    test(
      'interleaves interactive block ownership with editable text ranges',
      () {
        final plan = _plan();

        expect(
          plan.interactiveEntries.map((entry) => entry.nodeType),
          containsAll([
            NoteMarkdownNodeType.table,
            NoteMarkdownNodeType.callout,
            NoteMarkdownNodeType.mathBlock,
            NoteMarkdownNodeType.mermaidBlock,
            NoteMarkdownNodeType.codeBlock,
          ]),
        );
        expect(
          plan.entries.map((entry) => entry.sourceRange.start),
          orderedEquals(
            plan.entries.map((entry) => entry.sourceRange.start).toList()
              ..sort(),
          ),
        );
        expect(plan.textFieldEntries, isNotEmpty);
        expect(plan.reconstructedSource, _source);
      },
    );

    test('keeps inline constructs inside the unified text ownership', () {
      final plan = _plan();

      final inlineMath = const NoteMarkdownEngine()
          .parse(_source)
          .blocks
          .expand((node) => node.children)
          .where((node) => node.type == NoteMarkdownNodeType.inlineMath);

      expect(inlineMath, isNotEmpty);
      expect(
        plan.interactiveEntries.map((entry) => entry.nodeType),
        isNot(contains(NoteMarkdownNodeType.inlineMath)),
      );
    });

    test('exposes an immutable ordered entry collection', () {
      final plan = _plan();

      expect(
        () => plan.entries.add(
          NoteMarkdownViewportCompositionEntry(
            kind: NoteMarkdownViewportCompositionKind.textField,
            sourceRange: const NoteMarkdownSourceRange(0, 1),
            revision: plan.revision,
          ),
        ),
        throwsUnsupportedError,
      );
    });

    test('rejects a layout index from a different revision', () {
      const source = 'A paragraph.';
      final document = const NoteMarkdownEngine().parse(source);
      final index = NoteMarkdownViewportLayoutIndex.fromDocument(
        document: document,
        revision: 3,
        estimateHeight: (_) => 30,
      );

      expect(
        () => NoteMarkdownViewportCompositionPlan.fromDocument(
          document: document,
          revision: 4,
          layoutIndex: index,
        ),
        throwsStateError,
      );
    });

    test('handles a document with no AST blocks without losing source', () {
      const source = '   \n';
      final plan = _plan(source: source);

      expect(plan.entries, hasLength(1));
      expect(
        plan.entries.single.kind,
        NoteMarkdownViewportCompositionKind.textField,
      );
      expect(plan.reconstructedSource, source);
    });
  });
}
