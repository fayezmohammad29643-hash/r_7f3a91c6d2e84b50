import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/core/note_markdown_interactive_error.dart';
import 'package:observant/features/notes/markdown/interactive/core/note_markdown_interactive_helpers.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  group('NoteMarkdownInteractiveHelpers', () {
    late NoteMarkdownDocumentController controller;

    setUp(() {
      controller = NoteMarkdownDocumentController(source: 'A **bold** word.');
    });

    tearDown(() => controller.dispose());

    NoteMarkdownNode findNode(NoteMarkdownNodeType type) {
      NoteMarkdownNode? visit(List<NoteMarkdownNode> nodes) {
        for (final node in nodes) {
          if (node.type == type) return node;
          final child = visit(node.children);
          if (child != null) return child;
        }
        return null;
      }

      return visit(controller.state.document.blocks)!;
    }

    test('commits through one controller transaction and shared undo/redo', () {
      final session = NoteMarkdownInteractiveHelpers.beginSession(
        state: controller.state,
        node: findNode(NoteMarkdownNodeType.strong),
      );

      final result = NoteMarkdownInteractiveHelpers.commit(
        controller: controller,
        session: session,
        replacement: '**bright**',
        label: 'edit strong text',
      );

      expect(result.isApplied, isTrue);
      expect(result.state, same(controller.state));
      expect(controller.state.source, 'A **bright** word.');
      expect(controller.state.revision, 1);
      expect(
        controller.state.lastTransaction?.origin,
        NoteEditOrigin.interactive,
      );
      expect(controller.undoDepth, 1);
      expect(controller.undo(), isTrue);
      expect(controller.state.source, 'A **bold** word.');
      expect(controller.redo(), isTrue);
      expect(controller.state.source, 'A **bright** word.');
    });

    test(
      'rejects stale sessions without changing source, selection or history',
      () {
        final session = NoteMarkdownInteractiveHelpers.beginSession(
          state: controller.state,
          node: findNode(NoteMarkdownNodeType.strong),
        );
        controller.apply(
          NoteEditTransaction(
            from: controller.state.source.length,
            to: controller.state.source.length,
            insert: '!',
            expectedRevision: controller.state.revision,
          ),
        );
        final before = controller.state;
        final undoDepth = controller.undoDepth;
        final redoDepth = controller.redoDepth;

        final result = NoteMarkdownInteractiveHelpers.commit(
          controller: controller,
          session: session,
          replacement: '**stale**',
        );

        expect(result.isApplied, isFalse);
        expect(
          result.error?.code,
          NoteMarkdownInteractiveErrorCode.staleRevision,
        );
        expect(controller.state.source, before.source);
        expect(controller.state.revision, before.revision);
        expect(controller.state.selection, before.selection);
        expect(controller.undoDepth, undoDepth);
        expect(controller.redoDepth, redoDepth);
      },
    );

    test('rejects sessions after document reset', () {
      final session = NoteMarkdownInteractiveHelpers.beginSession(
        state: controller.state,
        node: findNode(NoteMarkdownNodeType.strong),
      );
      controller.reset('A different document.');

      final result = NoteMarkdownInteractiveHelpers.commit(
        controller: controller,
        session: session,
        replacement: 'unsafe stale replacement',
      );

      expect(
        result.error?.code,
        NoteMarkdownInteractiveErrorCode.staleRevision,
      );
      expect(controller.state.source, 'A different document.');
      expect(controller.undoDepth, 0);
      expect(controller.redoDepth, 0);
    });

    test('rejects ranges outside the selected element', () {
      final node = findNode(NoteMarkdownNodeType.strong);
      final session = NoteMarkdownInteractiveHelpers.beginSession(
        state: controller.state,
        node: node,
      );
      final before = controller.state;

      final result = NoteMarkdownInteractiveHelpers.commit(
        controller: controller,
        session: session,
        range: NoteMarkdownSourceRange(
          session.element.sourceRange.start - 1,
          node.range.end,
        ),
        replacement: 'invalid',
      );

      expect(result.error?.code, NoteMarkdownInteractiveErrorCode.invalidRange);
      expect(controller.state.source, before.source);
      expect(controller.state.revision, before.revision);
      expect(controller.undoDepth, 0);
    });

    test('rejects mismatched subrange preconditions', () {
      final node = findNode(NoteMarkdownNodeType.strong);
      final session = NoteMarkdownInteractiveHelpers.beginSession(
        state: controller.state,
        node: node,
      );
      final range = NoteMarkdownSourceRange(
        node.range.start,
        node.range.start + 2,
      );

      final result = NoteMarkdownInteractiveHelpers.commit(
        controller: controller,
        session: session,
        range: range,
        expectedSource: 'xx',
        replacement: '__',
      );

      expect(
        result.error?.code,
        NoteMarkdownInteractiveErrorCode.sourceMismatch,
      );
      expect(controller.state.source, 'A **bold** word.');
      expect(controller.undoDepth, 0);
    });

    test('does not commit while an IME composition is active', () {
      final session = NoteMarkdownInteractiveHelpers.beginSession(
        state: controller.state,
        node: findNode(NoteMarkdownNodeType.strong),
      );
      controller.updateSelection(
        const TextSelection.collapsed(offset: 4),
        composingRange: const TextRange(start: 3, end: 7),
      );
      final before = controller.state;

      final result = NoteMarkdownInteractiveHelpers.commit(
        controller: controller,
        session: session,
        replacement: '**changed**',
      );

      expect(
        result.error?.code,
        NoteMarkdownInteractiveErrorCode.compositionActive,
      );
      expect(controller.state.source, before.source);
      expect(controller.state.revision, before.revision);
      expect(controller.undoDepth, before.undoDepth);
      expect(controller.redoDepth, before.redoDepth);
    });

    test('expands a partial grapheme range before replacing source', () {
      controller.reset('👩🏽‍💻');
      final paragraph = findNode(NoteMarkdownNodeType.paragraph);
      final session = NoteMarkdownInteractiveHelpers.beginSession(
        state: controller.state,
        node: paragraph,
      );

      final result = NoteMarkdownInteractiveHelpers.commit(
        controller: controller,
        session: session,
        range: const NoteMarkdownSourceRange(1, 2),
        replacement: 'X',
      );

      expect(result.isApplied, isTrue);
      expect(controller.state.source, 'X');
      expect(controller.undo(), isTrue);
      expect(controller.state.source, '👩🏽‍💻');
    });

    test('keeps controller state and history unchanged when parsing fails', () {
      final engine = _FailingMarkdownEngine();
      final failingController = NoteMarkdownDocumentController(
        source: 'A **bold** word.',
        engine: engine,
      );
      addTearDown(failingController.dispose);
      NoteMarkdownNode? findStrong(List<NoteMarkdownNode> nodes) {
        for (final node in nodes) {
          if (node.type == NoteMarkdownNodeType.strong) return node;
          final child = findStrong(node.children);
          if (child != null) return child;
        }
        return null;
      }

      final session = NoteMarkdownInteractiveHelpers.beginSession(
        state: failingController.state,
        node: findStrong(failingController.state.document.blocks)!,
      );
      final before = failingController.state;
      engine.failNextParse = true;

      final result = NoteMarkdownInteractiveHelpers.commit(
        controller: failingController,
        session: session,
        replacement: '**changed**',
      );

      expect(
        result.error?.code,
        NoteMarkdownInteractiveErrorCode.transactionFailed,
      );
      expect(failingController.state, same(before));
      expect(failingController.state.source, before.source);
      expect(failingController.state.revision, before.revision);
      expect(failingController.undoDepth, 0);
      expect(failingController.redoDepth, 0);
    });

    test('preserves a valid reversed source selection after replacement', () {
      final node = findNode(NoteMarkdownNodeType.strong);
      final session = NoteMarkdownInteractiveHelpers.beginSession(
        state: controller.state,
        node: node,
      );
      final sourceAfter = 'A **bold** word.';
      final start = sourceAfter.indexOf('bold');
      final result = NoteMarkdownInteractiveHelpers.commit(
        controller: controller,
        session: session,
        replacement: '**bold**',
        selectionAfter: TextSelection(
          baseOffset: start + 4,
          extentOffset: start,
          affinity: TextAffinity.upstream,
          isDirectional: true,
        ),
      );

      expect(result.isApplied, isTrue);
      expect(controller.state.selection.baseOffset, start + 4);
      expect(controller.state.selection.extentOffset, start);
      expect(controller.state.selection.isDirectional, isTrue);
      expect(controller.state.selection.affinity, TextAffinity.upstream);
    });
  });
}

class _FailingMarkdownEngine extends NoteMarkdownEngine {
  bool failNextParse = false;

  @override
  NoteMarkdownDocument parse(
    String contentMd, {
    NoteMarkdownDocument? previousDocument,
    NoteMarkdownSourceRange? previousEditRange,
    int? insertedLength,
    NoteMarkdownParseMetrics? metrics,
  }) {
    if (failNextParse) {
      failNextParse = false;
      throw StateError('Synthetic parser failure.');
    }
    return super.parse(
      contentMd,
      previousDocument: previousDocument,
      previousEditRange: previousEditRange,
      insertedLength: insertedLength,
      metrics: metrics,
    );
  }
}
