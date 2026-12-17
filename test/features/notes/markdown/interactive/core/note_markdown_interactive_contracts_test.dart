import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/core/note_markdown_interactive_error.dart';
import 'package:observant/features/notes/markdown/interactive/core/note_markdown_interactive_helpers.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';

void main() {
  group('shared interactive target contract', () {
    late NoteMarkdownDocumentController controller;

    setUp(() {
      controller = NoteMarkdownDocumentController(source: 'A **bold** word.');
    });

    tearDown(() => controller.dispose());

    NoteMarkdownNode currentStrong() {
      return controller.state.document.blocks
          .expand((node) => node.children)
          .singleWhere((node) => node.type == NoteMarkdownNodeType.strong);
    }

    test(
      'session requires the exact AST node owned by the current document',
      () {
        final current = currentStrong();
        final detachedCopy = current.copyWith();

        expect(identical(current, detachedCopy), isFalse);
        expect(detachedCopy.stableId, current.stableId);
        expect(detachedCopy.range, current.range);

        expect(
          () => NoteMarkdownInteractiveHelpers.beginSession(
            state: controller.state,
            node: detachedCopy,
          ),
          throwsA(
            isA<NoteMarkdownInteractiveError>().having(
              (error) => error.code,
              'code',
              NoteMarkdownInteractiveErrorCode.targetNotFound,
            ),
          ),
        );
      },
    );

    test(
      'a valid session captures the exact expanded source snapshot',
      () {
        final node = currentStrong();
        final session = NoteMarkdownInteractiveHelpers.beginSession(
          state: controller.state,
          node: node,
        );

        expect(session.revision, controller.state.revision);
        expect(session.element.nodeType, NoteMarkdownNodeType.strong);
        expect(
          controller.state.source.substring(
            session.element.sourceRange.start,
            session.element.sourceRange.end,
          ),
          '**bold**',
        );
        expect(session.selectionAtStart, controller.state.selection);
        expect(session.composingRangeAtStart, controller.state.composingRange);
      },
    );
  });
}
