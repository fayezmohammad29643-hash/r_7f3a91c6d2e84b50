import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/callouts/note_markdown_callout_controller.dart';
import 'package:observant/features/notes/markdown/interactive/callouts/note_markdown_callout_parser.dart';
import 'package:observant/features/notes/markdown/interactive/callouts/note_markdown_callout_serializer.dart';
import 'package:observant/features/notes/markdown/interactive/core/note_markdown_interactive_error.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';

void main() {
  group('Markdown callout source model', () {
    late NoteMarkdownDocumentController documentController;

    setUp(() {
      documentController = NoteMarkdownDocumentController(
        source:
            'Before\n\n> [!WARNING]- Review this\n'
            '> First **bold** line\n'
            '> Second line with inline code\n\n'
            'After',
      );
    });

    tearDown(() => documentController.dispose());

    NoteMarkdownNode findCallout() {
      NoteMarkdownNode? visit(List<NoteMarkdownNode> nodes) {
        for (final node in nodes) {
          if (node.type == NoteMarkdownNodeType.callout) return node;
          final child = visit(node.children);
          if (child != null) return child;
        }
        return null;
      }

      final node = visit(documentController.state.document.blocks);
      if (node == null) throw StateError('Expected a callout AST node.');
      return node;
    }

    test('maps element, type, title, body lines and quote prefixes', () {
      final model = NoteMarkdownCalloutParser.parse(
        state: documentController.state,
        node: findCallout(),
      );

      expect(model.calloutType, 'WARNING');
      expect(model.title, 'Review this');
      expect(model.isCollapsible, isTrue);
      expect(model.initiallyExpanded, isFalse);
      expect(model.body, 'First **bold** line\nSecond line with inline code');
      expect(
        documentController.state.source.substring(
          model.typeRange.start,
          model.typeRange.end,
        ),
        'WARNING',
      );
      expect(
        documentController.state.source.substring(
          model.titleRange.start,
          model.titleRange.end,
        ),
        'Review this',
      );
      expect(model.bodyLines, hasLength(2));
      expect(model.bodyLines.first.prefix, '> ');
      expect(
        documentController.state.source.substring(
          model.bodyLines.first.contentRange.start,
          model.bodyLines.first.contentRange.end,
        ),
        'First **bold** line',
      );
    });

    test(
      'preserves original syntax and Markdown body when only title changes',
      () {
        final model = NoteMarkdownCalloutParser.parse(
          state: documentController.state,
          node: findCallout(),
        );

        expect(
          NoteMarkdownCalloutSerializer.serialize(
            model,
            title: 'Updated title',
          ),
          '> [!WARNING]- Updated title\n'
          '> First **bold** line\n'
          '> Second line with inline code',
        );
      },
    );

    test('preserves callout type and fold marker when only body changes', () {
      final model = NoteMarkdownCalloutParser.parse(
        state: documentController.state,
        node: findCallout(),
      );

      expect(
        NoteMarkdownCalloutSerializer.serialize(
          model,
          body: 'Changed **Markdown**\n- nested list\n> nested quote',
        ),
        '> [!WARNING]- Review this\n'
        '> Changed **Markdown**\n'
        '> - nested list\n'
        '> > nested quote',
      );
    });

    test('preserves unedited title whitespace during body and type edits', () {
      documentController.reset(
        '> [!WARNING]   Review this  \n'
        '> Existing body',
      );
      final model = NoteMarkdownCalloutParser.parse(
        state: documentController.state,
        node: findCallout(),
      );

      expect(
        NoteMarkdownCalloutSerializer.serialize(
          model,
          body: 'Updated body',
        ),
        '> [!WARNING]   Review this  \n'
        '> Updated body',
      );
      expect(
        NoteMarkdownCalloutSerializer.serialize(
          model,
          calloutType: 'TIP',
        ),
        '> [!TIP]   Review this  \n'
        '> Existing body',
      );
    });

    test('handles empty body and a previously title-less callout', () {
      documentController.reset('> [!NOTE]\n> Existing body');
      var model = NoteMarkdownCalloutParser.parse(
        state: documentController.state,
        node: findCallout(),
      );

      expect(
        NoteMarkdownCalloutSerializer.serialize(model, body: ''),
        '> [!NOTE]\n',
      );

      documentController.reset('> [!TIP]\n> Body');
      model = NoteMarkdownCalloutParser.parse(
        state: documentController.state,
        node: findCallout(),
      );

      expect(
        NoteMarkdownCalloutSerializer.serialize(model, title: 'New title'),
        '> [!TIP] New title\n> Body',
      );
    });

    test('retains unknown types and nested Markdown literally', () {
      documentController.reset(
        '> [!FUTURE_KIND]+ Custom\n'
        '> ```unknown\n'
        '> raw <unsupported> content\n'
        '> ```\n'
        '> > [!WARNING] Nested\n'
        '> > Nested body',
      );
      final model = NoteMarkdownCalloutParser.parse(
        state: documentController.state,
        node: findCallout(),
      );

      expect(model.calloutType, 'FUTURE_KIND');
      expect(NoteMarkdownCalloutSerializer.serialize(model), model.rawSource);
    });

    test('commits updates through shared transactions and undo/redo', () {
      final callout = NoteMarkdownCalloutController.fromCurrentNode(
        documentController: documentController,
        node: findCallout(),
      );
      final result = callout.updateTitle('Transactional title');

      expect(result.isApplied, isTrue);
      expect(
        documentController.state.source,
        contains('> [!WARNING]- Transactional title'),
      );
      expect(documentController.state.revision, 1);
      expect(documentController.undoDepth, 1);
      expect(documentController.undo(), isTrue);
      expect(documentController.state.source, contains('Review this'));
      expect(documentController.redo(), isTrue);
      expect(documentController.state.source, contains('Transactional title'));
    });

    test('rejects a stale callout session without changing history', () {
      final callout = NoteMarkdownCalloutController.fromCurrentNode(
        documentController: documentController,
        node: findCallout(),
      );
      documentController.apply(
        NoteEditTransaction(
          from: documentController.state.source.length,
          to: documentController.state.source.length,
          insert: '!',
          expectedRevision: documentController.state.revision,
        ),
      );
      final before = documentController.state;
      final undoDepth = documentController.undoDepth;

      final result = callout.updateBody('stale body');

      expect(result.isApplied, isFalse);
      expect(
        result.error?.code,
        NoteMarkdownInteractiveErrorCode.staleRevision,
      );
      expect(documentController.state.source, before.source);
      expect(documentController.state.revision, before.revision);
      expect(documentController.undoDepth, undoDepth);
    });

    test('rejects unsafe type and multiline title', () {
      final model = NoteMarkdownCalloutParser.parse(
        state: documentController.state,
        node: findCallout(),
      );

      expect(
        () => NoteMarkdownCalloutSerializer.serialize(
          model,
          calloutType: 'bad] > injected',
        ),
        throwsFormatException,
      );
      expect(
        () => NoteMarkdownCalloutSerializer.serialize(
          model,
          title: 'first\n> [!WARNING] injected',
        ),
        throwsFormatException,
      );
    });

    test('does not absorb adjacent source when serialized', () {
      final model = NoteMarkdownCalloutParser.parse(
        state: documentController.state,
        node: findCallout(),
      );
      final replacement = NoteMarkdownCalloutSerializer.serialize(
        model,
        title: 'Only this callout changes',
      );
      final nextSource = documentController.state.source.replaceRange(
        model.sourceRange.start,
        model.sourceRange.end,
        replacement,
      );

      expect(nextSource, startsWith('Before\n\n'));
      expect(nextSource, endsWith('\n\nAfter'));
    });
  });
}
