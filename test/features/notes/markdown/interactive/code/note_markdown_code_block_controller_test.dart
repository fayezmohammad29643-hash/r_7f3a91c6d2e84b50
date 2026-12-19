import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_code_block_controller.dart';
import 'package:observant/features/notes/markdown/interactive/core/note_markdown_interactive_error.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';

void main() {
  group('Code Block controller adapter', () {
    test('body edit uses shared transaction, undo and redo', () {
      const source = 'before\n~~~dart\nprint(1);\n~~~\nafter';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final adapter = NoteMarkdownCodeBlockController(document);
      final session = adapter.begin(findCode(document.state.document.blocks));
      final result = adapter.editBody(session: session, content: 'print(2);');
      expect(result.isApplied, isTrue);
      expect(document.state.source, 'before\n~~~dart\nprint(2);\n~~~\nafter');
      expect(
        document.state.lastTransaction?.origin,
        NoteEditOrigin.interactive,
      );
      expect(document.state.lastTransaction?.label, 'edit code block body');
      expect(document.undoDepth, 1);
      expect(document.undo(), isTrue);
      expect(document.state.source, source);
      expect(document.redo(), isTrue);
      expect(document.state.source, 'before\n~~~dart\nprint(2);\n~~~\nafter');
    });

    test('language change is a separate narrow transaction', () {
      const source = '~~~Dart title=x\nprint(1);\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final adapter = NoteMarkdownCodeBlockController(document);
      final session = adapter.begin(findCode(document.state.document.blocks));
      final result = adapter.changeLanguage(
        session: session,
        language: 'python',
      );
      expect(result.isApplied, isTrue);
      expect(document.state.source, '~~~python title=x\nprint(1);\n~~~');
      expect(
        document.state.lastTransaction?.label,
        'change code block language',
      );
    });

    test('stale sessions do not mutate source or history', () {
      const source = '~~~dart\nold\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final adapter = NoteMarkdownCodeBlockController(document);
      final session = adapter.begin(findCode(document.state.document.blocks));
      document.apply(
        NoteEditTransaction(
          from: source.length,
          to: source.length,
          insert: '!',
          expectedRevision: document.state.revision,
        ),
      );
      final before = document.state;
      final history = document.undoDepth;
      final result = adapter.editBody(session: session, content: 'stale');
      expect(result.isApplied, isFalse);
      expect(
        result.error?.code,
        NoteMarkdownInteractiveErrorCode.staleRevision,
      );
      expect(document.state.source, before.source);
      expect(document.state.revision, before.revision);
      expect(document.undoDepth, history);
    });

    test('rejects fence collision and active IME composition', () {
      const source = '~~~dart\nold\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final adapter = NoteMarkdownCodeBlockController(document);
      final session = adapter.begin(findCode(document.state.document.blocks));
      final before = document.state;
      final collision = adapter.editBody(
        session: session,
        content: 'safe\n~~~\nunsafe',
      );
      expect(collision.isApplied, isFalse);
      expect(
        collision.error?.code,
        NoteMarkdownInteractiveErrorCode.unsupported,
      );
      expect(document.state.source, before.source);
      expect(document.undoDepth, 0);

      document.updateSelection(
        document.state.selection,
        composingRange: const TextRange(start: 4, end: 6),
      );
      final composition = adapter.changeLanguage(
        session: session,
        language: 'python',
      );
      expect(composition.isApplied, isFalse);
      expect(
        composition.error?.code,
        NoteMarkdownInteractiveErrorCode.compositionActive,
      );
      expect(document.state.source, source);
      expect(document.undoDepth, 0);
    });

    test('rejects sessions after document reset', () {
      const source = '~~~dart\nold\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final adapter = NoteMarkdownCodeBlockController(document);
      final session = adapter.begin(findCode(document.state.document.blocks));
      document.reset('different source');
      final result = adapter.editBody(session: session, content: 'new');
      expect(result.isApplied, isFalse);
      expect(
        result.error?.code,
        NoteMarkdownInteractiveErrorCode.staleRevision,
      );
      expect(document.state.source, 'different source');
    });
  });
}

NoteMarkdownNode findCode(List<NoteMarkdownNode> nodes) {
  for (final node in nodes) {
    if (node.type == NoteMarkdownNodeType.codeBlock) return node;
    final nested = findCodeOrNull(node.children);
    if (nested != null) return nested;
  }
  throw StateError('Code block test fixture did not parse.');
}

NoteMarkdownNode? findCodeOrNull(List<NoteMarkdownNode> nodes) {
  for (final node in nodes) {
    if (node.type == NoteMarkdownNodeType.codeBlock) return node;
    final nested = findCodeOrNull(node.children);
    if (nested != null) return nested;
  }
  return null;
}
