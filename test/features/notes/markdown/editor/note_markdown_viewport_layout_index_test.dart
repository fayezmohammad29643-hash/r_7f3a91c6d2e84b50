import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_viewport_layout_index.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';

void main() {
  group('NoteMarkdownViewportLayoutIndex', () {
    test(
      'builds ordered source-backed records with document-local identity',
      () {
        const source = '# عنوان\\n\\nفقرة عربية 👩‍👩‍👧‍👦.\\n\\nآخر سطر.';
        final document = const NoteMarkdownEngine().parse(source);
        final index = NoteMarkdownViewportLayoutIndex.fromDocument(
          document: document,
          revision: 7,
          estimateHeight: (_) => 40,
        );

        expect(index.segments, isNotEmpty);
        expect(
          index.segments.map((item) => item.order),
          orderedEquals(
            List<int>.generate(index.segments.length, (value) => value),
          ),
        );
        for (final segment in index.segments) {
          expect(segment.revision, 7);
          expect(segment.stableId, isNotEmpty);
          expect(segment.fingerprint, hasLength(64));
          expect(segment.sourceRange.end, lessThanOrEqualTo(source.length));
          expect(
            source.substring(
              segment.sourceRange.start,
              segment.sourceRange.end,
            ),
            isNotEmpty,
          );
        }
      },
    );

    test('selects visible, prefetch and boundary-crossing segments', () {
      const source = 'one\n\ntwo\n\nthree\n\nfour';
      final document = const NoteMarkdownEngine().parse(source);
      final index = NoteMarkdownViewportLayoutIndex.fromDocument(
        document: document,
        revision: 1,
        estimateHeight: (_) => 100,
      );

      final result = index.query(
        scrollOffset: 90,
        viewportExtent: 30,
        prefetchMargin: 100,
      );

      expect(result.visible.map((item) => item.order), contains(0));
      expect(result.visible.map((item) => item.order), contains(1));
      expect(result.prefetched, isNotEmpty);
      expect(
        result.candidates.map((item) => item.order).toList(),
        orderedEquals(
          result.candidates.map((item) => item.order).toList()..sort(),
        ),
      );
    });

    test('pins caret, selection and composing ranges outside the viewport', () {
      const source = 'first\n\nsecond\n\nthird\nfourth';
      final document = const NoteMarkdownEngine().parse(source);
      final index = NoteMarkdownViewportLayoutIndex.fromDocument(
        document: document,
        revision: 4,
        estimateHeight: (_) => 50,
      );
      final second = index.segments[1];
      final last = index.segments.last;

      final result = index.query(
        scrollOffset: 0,
        viewportExtent: 20,
        caretOffset: last.sourceRange.start,
        selectionRange: NoteMarkdownSourceRange(
          second.sourceRange.start,
          second.sourceRange.end,
        ),
        composingRange: NoteMarkdownSourceRange(
          last.sourceRange.start,
          last.sourceRange.end,
        ),
      );

      expect(
        result.pinned.map((item) => item.stableId),
        contains(second.stableId),
      );
      expect(
        result.pinned.map((item) => item.stableId),
        contains(last.stableId),
      );
      expect(
        result.pinReasons[second.stableId],
        contains(NoteMarkdownViewportPinReason.selection),
      );
      expect(
        result.pinReasons[last.stableId],
        containsAll([
          NoteMarkdownViewportPinReason.caret,
          NoteMarkdownViewportPinReason.composing,
        ]),
      );
      expect(result.candidates.map((item) => item.order), contains(last.order));
    });

    test('reflows later segments after unknown height becomes measured', () {
      const source = 'first\n\nsecond\n\nthird';
      final document = const NoteMarkdownEngine().parse(source);
      final index = NoteMarkdownViewportLayoutIndex.fromDocument(
        document: document,
        revision: 2,
        estimateHeight: (_) => 30,
      );
      final thirdBefore = index.segments[2].top;

      final measured = index.withMeasuredHeight(
        stableId: index.segments[0].stableId,
        expectedRevision: 2,
        height: 75,
      );

      expect(index.segments[0].isMeasured, isFalse);
      expect(measured.segments[0].actualHeight, 75);
      expect(measured.segments[2].top, thirdBefore + 45);
      expect(measured.revision, 2);
    });

    test('rejects stale measurements and invalid viewport geometry', () {
      const source = 'first\n\nsecond';
      final document = const NoteMarkdownEngine().parse(source);
      final index = NoteMarkdownViewportLayoutIndex.fromDocument(
        document: document,
        revision: 3,
        estimateHeight: (_) => 30,
      );

      expect(
        () => index.withMeasuredHeight(
          stableId: index.segments.first.stableId,
          expectedRevision: 2,
          height: 60,
        ),
        throwsStateError,
      );
      expect(
        () => index.query(scrollOffset: 0, viewportExtent: 0),
        throwsArgumentError,
      );
      expect(
        () => index.withMeasuredHeight(
          stableId: index.segments.first.stableId,
          expectedRevision: 3,
          height: double.infinity,
        ),
        throwsArgumentError,
      );
    });

    test('maps source offsets using UTF-16 half-open ranges', () {
      const source = 'العربية 👩‍👩‍👧‍👦\n\nEnglish';
      final document = const NoteMarkdownEngine().parse(source);
      final index = NoteMarkdownViewportLayoutIndex.fromDocument(
        document: document,
        revision: 9,
        estimateHeight: (_) => 20,
      );
      final first = index.segments.first;
      final location = index.locateSourceOffset(first.sourceRange.start);

      expect(location, isNotNull);
      expect(location!.segment.stableId, first.stableId);
      expect(location.offsetInSegment, 0);
      expect(index.locateSourceOffset(source.length), isNotNull);
    });
  });
}
