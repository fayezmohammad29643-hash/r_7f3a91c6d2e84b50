import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/widgets/note_unified_editor.dart';

void main() {
  final createdAt = DateTime.utc(2026, 11, 23);

  testWidgets('auto-pairs an opening bracket in the unified editor', (tester) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    final block = NoteBlock(
      id: 'pairing-paragraph',
      pageId: 'pairing-page',
      type: 'paragraph',
      data: const {'text': 'hello'},
      orderIndex: 0,
      createdAt: createdAt,
      updatedAt: createdAt,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteUnifiedEditor(
            key: editorKey,
            pageId: 'pairing-page',
            blocks: [block],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final controller = editorKey.currentState!.controller;
    controller.replaceText(
      5,
      0,
      '(',
      const TextSelection.collapsed(offset: 6),
      ignoreFocus: true,
    );
    await tester.pump();

    expect(controller.document.toPlainText(), 'hello()\n');
    expect(controller.selection, const TextSelection.collapsed(offset: 6));
  });

  testWidgets('wraps the selected text and skips an existing closer', (tester) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    final block = NoteBlock(
      id: 'pairing-selection',
      pageId: 'pairing-page',
      type: 'paragraph',
      data: const {'text': 'selected'},
      orderIndex: 0,
      createdAt: createdAt,
      updatedAt: createdAt,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteUnifiedEditor(
            key: editorKey,
            pageId: 'pairing-page',
            blocks: [block],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final controller = editorKey.currentState!.controller;
    controller.replaceText(
      0,
      8,
      '(',
      const TextSelection.collapsed(offset: 1),
      ignoreFocus: true,
    );
    await tester.pump();

    expect(controller.document.toPlainText(), '(selected)\n');
    expect(controller.selection, const TextSelection.collapsed(offset: 9));

    // Typing ')' at the caret before the generated ')' should move over it.
    controller.replaceText(
      9,
      0,
      ')',
      const TextSelection.collapsed(offset: 10),
      ignoreFocus: true,
    );
    await tester.pump();

    expect(controller.document.toPlainText(), '(selected)\n');
    expect(controller.selection, const TextSelection.collapsed(offset: 10));
  });

  testWidgets('backspace removes both halves of an empty pair', (tester) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    final block = NoteBlock(
      id: 'pairing-backspace',
      pageId: 'pairing-page',
      type: 'paragraph',
      data: const {'text': '()'},
      orderIndex: 0,
      createdAt: createdAt,
      updatedAt: createdAt,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteUnifiedEditor(
            key: editorKey,
            pageId: 'pairing-page',
            blocks: [block],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final controller = editorKey.currentState!.controller;
    controller.replaceText(
      0,
      1,
      '',
      const TextSelection.collapsed(offset: 0),
      ignoreFocus: true,
    );
    await tester.pump();

    expect(controller.document.toPlainText(), '\n');
    expect(controller.selection, const TextSelection.collapsed(offset: 0));
  });
}
