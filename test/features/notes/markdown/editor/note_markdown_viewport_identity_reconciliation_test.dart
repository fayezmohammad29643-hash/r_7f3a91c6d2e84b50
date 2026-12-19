import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_viewport_identity_reconciliation.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_viewport_layout_index.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  test('preserves unchanged stable identities and reports additions', () {
    const engine = NoteMarkdownEngine();
    final beforeDoc = engine.parse('first paragraph\n\nsecond paragraph');
    final afterDoc = engine.parse(
      'first paragraph\n\nsecond paragraph\n\nthird paragraph',
    );
    final before = NoteMarkdownViewportLayoutIndex.fromDocument(
      document: beforeDoc,
      revision: 1,
      layoutKey: 'width=320;scale=1',
      estimateHeight: (_) => 40,
    );
    final after = NoteMarkdownViewportLayoutIndex.fromDocument(
      document: afterDoc,
      revision: 2,
      layoutKey: 'width=320;scale=1',
      previousIndex: before,
      estimateHeight: (_) => 40,
    );
    final result = NoteMarkdownViewportIdentityReconciliation.between(
      previous: before,
      current: after,
    );
    expect(result.preservedIds, contains(before.segments.first.stableId));
    expect(result.addedIds, isNotEmpty);
    expect(result.removedIds, isEmpty);
  });

  test('does not carry measured geometry across changed layout keys', () {
    const engine = NoteMarkdownEngine();
    final doc = engine.parse('unchanged paragraph');
    final base = NoteMarkdownViewportLayoutIndex.fromDocument(
      document: doc,
      revision: 4,
      layoutKey: 'width=320',
      estimateHeight: (_) => 40,
    );
    final measured = base.withMeasuredHeight(
      stableId: base.segments.single.stableId,
      expectedRevision: 4,
      height: 72,
    );
    final next = NoteMarkdownViewportLayoutIndex.fromDocument(
      document: doc,
      revision: 5,
      layoutKey: 'width=360',
      previousIndex: measured,
      estimateHeight: (_) => 50,
    );
    expect(next.segments.single.actualHeight, isNull);
    final result = NoteMarkdownViewportIdentityReconciliation.between(
      previous: measured,
      current: next,
    );
    expect(result.preservedIds, contains(base.segments.single.stableId));
  });

  test('rejects same or backwards revision reconciliation', () {
    const engine = NoteMarkdownEngine();
    final doc = engine.parse('stable source');
    final previous = NoteMarkdownViewportLayoutIndex.fromDocument(
      document: doc,
      revision: 7,
      layoutKey: 'width=320;scale=1',
      estimateHeight: (_) => 40,
    );
    final sameRevision = NoteMarkdownViewportLayoutIndex.fromDocument(
      document: doc,
      revision: 7,
      layoutKey: 'width=320;scale=1',
      estimateHeight: (_) => 40,
    );
    final olderRevision = NoteMarkdownViewportLayoutIndex.fromDocument(
      document: doc,
      revision: 6,
      layoutKey: 'width=320;scale=1',
      estimateHeight: (_) => 40,
    );

    expect(
      () => NoteMarkdownViewportIdentityReconciliation.between(
        previous: previous,
        current: sameRevision,
      ),
      throwsArgumentError,
    );
    expect(
      () => NoteMarkdownViewportIdentityReconciliation.between(
        previous: previous,
        current: olderRevision,
      ),
      throwsArgumentError,
    );
  });

  test('reconciliation result collections are immutable snapshots', () {
    const engine = NoteMarkdownEngine();
    final beforeDoc = engine.parse('before');
    final afterDoc = engine.parse('before\n\nafter');
    final previous = NoteMarkdownViewportLayoutIndex.fromDocument(
      document: beforeDoc,
      revision: 2,
      layoutKey: 'layout-v1',
      estimateHeight: (_) => 40,
    );
    final current = NoteMarkdownViewportLayoutIndex.fromDocument(
      document: afterDoc,
      revision: 3,
      layoutKey: 'layout-v1',
      previousIndex: previous,
      estimateHeight: (_) => 40,
    );
    final result = NoteMarkdownViewportIdentityReconciliation.between(
      previous: previous,
      current: current,
    );

    expect(
      () => result.preservedIds.add('mutated'),
      throwsUnsupportedError,
    );
    expect(
      () => result.addedIds.add('mutated'),
      throwsUnsupportedError,
    );
    expect(
      () => result.removedIds.add('mutated'),
      throwsUnsupportedError,
    );
    expect(
      () => result.invalidatedIds.add('mutated'),
      throwsUnsupportedError,
    );
  });
}
