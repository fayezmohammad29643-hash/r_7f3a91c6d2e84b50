import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_line_index.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_reparse_planner.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';

void main() {
  const planner = NoteMarkdownReparsePlanner();

  NoteMarkdownReparsePlan plan(
    String oldSource,
    String newSource, {
    required int editStart,
    required int editEnd,
    required int insertedLength,
  }) {
    return planner.plan(
      before: NoteMarkdownStructuralIndex.build(oldSource),
      after: NoteMarkdownStructuralIndex.build(newSource),
      editRange: NoteMarkdownSourceRange(editStart, editEnd),
      insertedLength: insertedLength,
    );
  }

  group('NoteMarkdownReparsePlanner', () {
    test('converges at an unchanged blank block boundary', () {
      const before = 'alpha\ncontinued\n\n# stable\nbody\n\nlast';
      const after = 'alpha changed\ncontinued\n\n# stable\nbody\n\nlast';
      final result = plan(
        before,
        after,
        editStart: 5,
        editEnd: 5,
        insertedLength: 8,
      );
      expect(result.converged, isTrue);
      expect(result.boundariesVerified, isTrue);
      expect(result.startBoundaryVerified, isTrue);
      expect(result.endBoundaryVerified, isTrue);
      expect(result.requiresReparseToEnd, isFalse);
      expect(result.oldRange.start, 0);
      expect(result.newRange.start, 0);
      expect(result.newRange.end, lessThan(after.length));
      expect(after.substring(result.newRange.end), contains('last'));
    });

    test('extends through suffix when removing a closing code fence', () {
      const before = 'before\n\n\x60\x60\x60dart\ncode\n\x60\x60\x60\n\nend';
      const after = 'before\n\n\x60\x60\x60dart\ncode\n\nend';
      final edit = before.indexOf('\n\x60\x60\x60\n');
      final result = plan(
        before,
        after,
        editStart: edit,
        editEnd: edit + 5,
        insertedLength: 0,
      );
      expect(result.converged, isFalse);
      expect(result.startBoundaryVerified, isFalse);
      expect(result.boundariesVerified, isFalse);
      expect(result.endBoundaryVerified, isTrue);
      expect(result.requiresReparseToEnd, isTrue);
      expect(result.newRange.end, after.length);
    });

    test('maps convergence offsets after a multiline insertion', () {
      const before = 'one\n\ntwo\nbody\n\nthree\nlast';
      const after = 'one\ninserted\nlines\n\ntwo\nbody\n\nthree\nlast';
      final result = plan(
        before,
        after,
        editStart: 4,
        editEnd: 4,
        insertedLength: 15,
      );
      expect(result.converged, isTrue);
      expect(result.newRange.end, greaterThan(result.oldRange.end));
      expect(after.substring(result.newRange.end), contains('last'));
    });

    test('falls back to EOF when structural context never converges', () {
      const before = 'start\n\nparagraph\n\nend';
      const after = '\x60\x60\x60\nstart\n\nparagraph\n\nend';
      final result = plan(
        before,
        after,
        editStart: 0,
        editEnd: 0,
        insertedLength: 4,
      );
      expect(result.converged, isFalse);
      expect(result.newRange.end, after.length);
    });

    test('keeps Arabic and supplementary Unicode offsets in UTF-16 units', () {
      const before = 'عنوان 👋\n\nنص ثابت\n\nنهاية';
      const after = 'عنوان مرحبا 👋\n\nنص ثابت\n\nنهاية';
      final result = plan(
        before,
        after,
        editStart: 6,
        editEnd: 6,
        insertedLength: 6,
      );
      expect(result.converged, isTrue);
      expect(result.newRange.end, lessThan(after.length));
    });

    test('does not claim convergence for context-dependent list documents', () {
      const before = '- item\n  continuation\n\nstable\nbody\n\nlast';
      const after = '- item changed\n  continuation\n\nstable\nbody\n\nlast';
      final result = plan(
        before,
        after,
        editStart: 6,
        editEnd: 6,
        insertedLength: 8,
      );
      expect(result.converged, isFalse);
      expect(result.boundariesVerified, isTrue);
      expect(result.startBoundaryVerified, isTrue);
      expect(result.endBoundaryVerified, isTrue);
      expect(result.newRange.end, after.length);
      expect(
        NoteMarkdownStructuralIndex.build(before).requiresFullParse,
        isTrue,
      );
    });

    test('rejects a reparse entry that begins inside a new list container', () {
      const before = 'Intro\n\nparagraph\n\nTail';
      const after = 'Intro\n\n- item\n  lazy continuation\n\nTail';
      final result = plan(
        before,
        after,
        editStart: 7,
        editEnd: 16,
        insertedLength: 26,
      );
      expect(result.startBoundaryVerified, isFalse);
      expect(result.converged, isFalse);
      expect(result.boundariesVerified, isFalse);
      expect(result.newRange.end, after.length);
    });

    test('does not converge across a newly introduced blank-line list continuation', () {
      const before = 'Intro\n\nparagraph\n\nTail';
      const after = 'Intro\n\n- item\n\n  lazy continuation\n\nTail';
      final result = plan(
        before,
        after,
        editStart: 7,
        editEnd: 16,
        insertedLength: 27,
      );
      expect(result.converged, isFalse);
      expect(result.startBoundaryVerified, isFalse);
      expect(result.boundariesVerified, isFalse);
      expect(result.newRange.end, after.length);
    });

    test('reports EOF when no unchanged suffix exists', () {
      const before = 'old';
      const after = 'new text';
      final result = plan(
        before,
        after,
        editStart: 0,
        editEnd: 3,
        insertedLength: 8,
      );
      expect(result.converged, isFalse);
      expect(result.newRange, NoteMarkdownSourceRange(0, after.length));
    });
  });
}
