import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_editable_code_block.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';

void main() {
  group('NoteMarkdownEditableCodeBlock', () {
    testWidgets('keeps drafts transient until explicit body commit', (
      tester,
    ) async {
      const source = 'before\n```dart\nprint(1);\n```\nafter';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final node = document.state.document.blocks.firstWhere(
        (item) => item.type == NoteMarkdownNodeType.codeBlock,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NoteMarkdownEditableCodeBlock(
              node: node,
              documentController: document,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey<String>('edit-code-block')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('code-block-body-field')),
        'print(2);',
      );
      expect(document.state.source, source);
      expect(document.undoDepth, 0);

      await tester.tap(find.byKey(const ValueKey<String>('apply-code-body')));
      await tester.pumpAndSettle();
      expect(document.state.source, 'before\n```dart\nprint(2);\n```\nafter');
      expect(document.undoDepth, 1);
      expect(document.undo(), isTrue);
      expect(document.state.source, source);
    });

    testWidgets('cancel discards draft without changing source or history', (
      tester,
    ) async {
      const source = '```python\nprint("hello")\n```';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final node = document.state.document.blocks.firstWhere(
        (item) => item.type == NoteMarkdownNodeType.codeBlock,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NoteMarkdownEditableCodeBlock(
              node: node,
              documentController: document,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey<String>('edit-code-block')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('code-block-body-field')),
        'discard me',
      );
      await tester.tap(find.byKey(const ValueKey<String>('cancel-code-block')));
      await tester.pumpAndSettle();

      expect(document.state.source, source);
      expect(document.undoDepth, 0);
      expect(
        find.byKey(const ValueKey<String>('code-block-body-field')),
        findsNothing,
      );
    });

    testWidgets('language edit is an independent shared transaction', (
      tester,
    ) async {
      const source = '```dart title=demo\nprint(1);\n```';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final node = document.state.document.blocks.firstWhere(
        (item) => item.type == NoteMarkdownNodeType.codeBlock,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NoteMarkdownEditableCodeBlock(
              node: node,
              documentController: document,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey<String>('edit-code-block')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('code-block-language-field')),
        'python',
      );
      expect(document.state.source, source);
      await tester.tap(
        find.byKey(const ValueKey<String>('apply-code-language')),
      );
      await tester.pumpAndSettle();

      expect(document.state.source, '```python title=demo\nprint(1);\n```');
      expect(document.undoDepth, 1);
      expect(
        document.state.lastTransaction?.label,
        'change code block language',
      );
    });
  });
}
