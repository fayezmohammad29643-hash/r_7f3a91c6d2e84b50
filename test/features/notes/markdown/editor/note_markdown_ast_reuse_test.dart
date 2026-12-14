import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  const engine = NoteMarkdownEngine();

  NoteMarkdownNode blockContaining(
    NoteMarkdownDocument document,
    String value,
  ) {
    return document.blocks.firstWhere((node) => node.rawSource.contains(value));
  }

  NoteMarkdownNode? findNode(
    List<NoteMarkdownNode> nodes,
    bool Function(NoteMarkdownNode) predicate,
  ) {
    for (final node in nodes) {
      if (predicate(node)) return node;
      final nested = findNode(node.children, predicate);
      if (nested != null) return nested;
    }
    return null;
  }

  List<Object?> fingerprint(NoteMarkdownNode node) => [
    node.type.name,
    node.range.start,
    node.range.end,
    node.rawSource,
    node.text,
    node.label,
    node.destination,
    node.language,
    node.referenceId,
    node.anchorId,
    node.anchorRange == null
        ? null
        : [node.anchorRange!.start, node.anchorRange!.end],
    node.calloutType,
    node.title,
    node.ordered,
    node.checked,
    node.level,
    node.startNumber,
    node.isCollapsible,
    node.initiallyExpanded,
    node.alignment,
    node.stableId,
    node.parentStableId,
    node.syntaxRanges.map((range) => [range.start, range.end]).toList(),
    (node.attributes.entries.toList()
          ..sort((a, b) => a.key.compareTo(b.key)))
        .map((entry) => [entry.key, entry.value])
        .toList(),
    node.children.map(fingerprint).toList(),
  ];

  group('NoteMarkdownEngine AST reuse', () {
    test('reuses unchanged prefix and converged suffix block objects', () {
      const source = 'alpha\n\nbeta\n\ngamma\n\ndelta';
      const updated = 'alpha\n\nBETA\n\ngamma\n\ndelta';
      final before = engine.parse(source);
      final start = source.indexOf('beta');
      final after = engine.parse(
        updated,
        previousDocument: before,
        previousEditRange: NoteMarkdownSourceRange(start, start + 4),
        insertedLength: 4,
      );

      expect(
        identical(
          blockContaining(before, 'alpha'),
          blockContaining(after, 'alpha'),
        ),
        isTrue,
      );
      expect(
        identical(
          blockContaining(before, 'delta'),
          blockContaining(after, 'delta'),
        ),
        isTrue,
      );
    });

    test('reuses unchanged deep descendants when their parent changes', () {
      const source = 'before **stable** after';
      const updated = 'around **stable** after';
      final before = engine.parse(source);
      final oldEmphasis = findNode(
        before.blocks,
        (node) => node.type == NoteMarkdownNodeType.emphasis,
      )!;
      final oldStableText = findNode(
        oldEmphasis.children,
        (node) => node.type == NoteMarkdownNodeType.text &&
            node.text == 'stable',
      )!;

      final after = engine.parse(
        updated,
        previousDocument: before,
        previousEditRange: const NoteMarkdownSourceRange(0, 6),
        insertedLength: 6,
      );
      final newEmphasis = findNode(
        after.blocks,
        (node) => node.type == NoteMarkdownNodeType.emphasis,
      )!;
      final newStableText = findNode(
        newEmphasis.children,
        (node) => node.type == NoteMarkdownNodeType.text &&
            node.text == 'stable',
      )!;

      expect(identical(oldEmphasis, newEmphasis), isFalse);
      expect(oldEmphasis.stableId, newEmphasis.stableId);
      expect(oldEmphasis.parentStableId, isNot(newEmphasis.parentStableId));
      expect(identical(oldStableText, newStableText), isTrue);
      expect(newStableText.parentStableId, newEmphasis.stableId);
    });

    test('shifts reused suffix source ranges after a length-changing edit', () {
      const source = 'alpha\n\nbeta\n\ngamma\n\ndelta';
      const replacement = 'a much longer beta';
      const updated = 'alpha\n\na much longer beta\n\ngamma\n\ndelta';
      final before = engine.parse(source);
      final start = source.indexOf('beta');
      final oldSuffix = blockContaining(before, 'delta');
      final after = engine.parse(
        updated,
        previousDocument: before,
        previousEditRange: NoteMarkdownSourceRange(start, start + 4),
        insertedLength: replacement.length,
      );
      final newSuffix = blockContaining(after, 'delta');

      expect(identical(oldSuffix, newSuffix), isFalse);
      expect(newSuffix.stableId, oldSuffix.stableId);
      expect(
        newSuffix.range.start - oldSuffix.range.start,
        replacement.length - 4,
      );
      expect(newSuffix.range.end - oldSuffix.range.end, replacement.length - 4);
    });

    test(
      'keeps incremental result semantically equal to a fresh full parse',
      () {
        const source = 'alpha\n\nbeta\n\ngamma\n\ndelta';
        const updated = 'alpha\n\nBETA\n\ngamma\n\ndelta';
        final before = engine.parse(source);
        final start = source.indexOf('beta');
        final incremental = engine.parse(
          updated,
          previousDocument: before,
          previousEditRange: NoteMarkdownSourceRange(start, start + 4),
          insertedLength: 4,
        );
        final full = engine.parse(updated);

        expect(
          incremental.blocks.map(fingerprint).toList(),
          full.blocks.map(fingerprint).toList(),
        );
        expect(
          incremental.references
              .map(
                (reference) => [
                  reference.type.name,
                  reference.status.name,
                  reference.uri,
                  reference.targetId,
                  reference.range.start,
                  reference.range.end,
                ],
              )
              .toList(),
          full.references
              .map(
                (reference) => [
                  reference.type.name,
                  reference.status.name,
                  reference.uri,
                  reference.targetId,
                  reference.range.start,
                  reference.range.end,
                ],
              )
              .toList(),
        );
        expect(
          incremental.diagnostics
              .map(
                (diagnostic) => [
                  diagnostic.code,
                  diagnostic.range.start,
                  diagnostic.range.end,
                  diagnostic.isError,
                ],
              )
              .toList(),
          full.diagnostics
              .map(
                (diagnostic) => [
                  diagnostic.code,
                  diagnostic.range.start,
                  diagnostic.range.end,
                  diagnostic.isError,
                ],
              )
              .toList(),
        );
      },
    );

    test('does not reuse nodes when edit metadata is inconsistent', () {
      const source = 'alpha\n\nbeta\n\ngamma';
      const updated = 'alpha changed\n\nbeta\n\ngamma';
      final before = engine.parse(source);
      final after = engine.parse(
        updated,
        previousDocument: before,
        previousEditRange: const NoteMarkdownSourceRange(0, 0),
        insertedLength: 1,
      );

      expect(
        identical(
          blockContaining(before, 'beta'),
          blockContaining(after, 'beta'),
        ),
        isFalse,
      );
    });
  });
}
