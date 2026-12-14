import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  const engine = NoteMarkdownEngine();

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
    node.syntaxRanges.map((range) => [range.start, range.end]).toList(),
    node.attributes,
    node.children.map(fingerprint).toList(),
  ];

  List<Object?> documentFingerprint(NoteMarkdownDocument document) => [
    document.blocks.map(fingerprint).toList(),
    document.references
        .map(
          (reference) => [
            reference.type.name,
            reference.status.name,
            reference.uri,
            reference.targetId,
            reference.label,
            reference.range.start,
            reference.range.end,
            reference.anchorId,
            reference.isEmbed,
          ],
        )
        .toList(),
    document.diagnostics
        .map(
          (diagnostic) => [
            diagnostic.code,
            diagnostic.range.start,
            diagnostic.range.end,
            diagnostic.isError,
          ],
        )
        .toList(),
  ];

  test('window parse matches a fresh parse and retains shifted suffix identity', () {
    const source =
        'first paragraph\n\nsecond paragraph\n\n# stable heading\n\nlast block';
    const changed =
        'first paragraph\n\nA longer replacement paragraph\n\n# stable heading\n\nlast block';
    final before = engine.parse(source);
    final oldLast = before.blocks.last;
    final editStart = source.indexOf('second paragraph');
    final after = engine.parse(
      changed,
      previousDocument: before,
      previousEditRange: NoteMarkdownSourceRange(
        editStart,
        editStart + 'second paragraph'.length,
      ),
      insertedLength: 'A longer replacement paragraph'.length,
    );
    final full = engine.parse(changed);

    expect(documentFingerprint(after), documentFingerprint(full));
    expect(identical(after.blocks.last, oldLast), isFalse);
    expect(after.blocks.last.stableId, oldLast.stableId);
  });

  test('falls back safely for documents with reference definitions', () {
    const source =
        'before\n\n[ref]: https://example.com\n\n[link][ref]\n\nlast';
    const changed =
        'before edited\n\n[ref]: https://example.com\n\n[link][ref]\n\nlast';
    final before = engine.parse(source);
    final start = source.indexOf('before');
    final after = engine.parse(
      changed,
      previousDocument: before,
      previousEditRange: NoteMarkdownSourceRange(start, start + 6),
      insertedLength: 'before edited'.length,
    );
    final full = engine.parse(changed);

    expect(documentFingerprint(after), documentFingerprint(full));
  });

  test('supports multiline insertion while preserving exact UTF-16 ranges', () {
    const source = 'عنوان ثابت\n\nنص قديم\n\nنهاية 👋';
    const changed = 'عنوان ثابت\n\nنص جديد\nمع سطر إضافي\n\nنهاية 👋';
    final before = engine.parse(source);
    final start = source.indexOf('نص قديم');
    final after = engine.parse(
      changed,
      previousDocument: before,
      previousEditRange: NoteMarkdownSourceRange(
        start,
        start + 'نص قديم'.length,
      ),
      insertedLength: 'نص جديد\nمع سطر إضافي'.length,
    );
    final full = engine.parse(changed);

    expect(documentFingerprint(after), documentFingerprint(full));
  });
}
