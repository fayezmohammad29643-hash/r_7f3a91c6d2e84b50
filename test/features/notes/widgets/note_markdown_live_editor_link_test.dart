import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

void main() {
  Future<void> pumpEditor(
    WidgetTester tester, {
    required NoteMarkdownDocumentController document,
    required FocusNode focusNode,
    required ValueChanged<NoteMarkdownReference> onOpenReference,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteMarkdownLiveEditor(
            source: document.state.source,
            document: document.state.document,
            decorations: document.state.decorations,
            selection: document.state.selection,
            composingRange: document.state.composingRange,
            focusNode: focusNode,
            onUndo: () {},
            onRedo: () {},
            inputFormatters: const [],
            onChanged: (_) {},
            onOpenReference: onOpenReference,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('tapping a live-preview link opens its source reference', (
    tester,
  ) async {
    const source = '[Open](https://example.com)';
    final document = NoteMarkdownDocumentController(source: source);
    final focusNode = FocusNode();
    NoteMarkdownReference? opened;
    addTearDown(() {
      focusNode.dispose();
      document.dispose();
    });

    await pumpEditor(
      tester,
      document: document,
      focusNode: focusNode,
      onOpenReference: (reference) => opened = reference,
    );

    final field = find.byKey(
      const ValueKey<String>('note-markdown-content-field'),
    );
    final topLeft = tester.getTopLeft(field);
    await tester.tapAt(topLeft + const Offset(34, 14));
    await tester.pump();

    expect(opened, isNotNull);
    expect(opened!.type, NoteMarkdownReferenceType.externalLink);
    expect(opened!.uri, 'https://example.com');
    expect(document.state.source, source);
    expect(document.state.revision, 0);
  });

  testWidgets('tapping a Wiki link opens its parsed reference', (
    tester,
  ) async {
    const source = '[[My Note|Open note]]';
    final document = NoteMarkdownDocumentController(source: source);
    final focusNode = FocusNode();
    NoteMarkdownReference? opened;

    await pumpEditor(
      tester,
      document: document,
      focusNode: focusNode,
      onOpenReference: (reference) => opened = reference,
    );

    final field = find.byKey(
      const ValueKey<String>('note-markdown-content-field'),
    );
    final topLeft = tester.getTopLeft(field);
    await tester.tapAt(topLeft + const Offset(45, 14));
    await tester.pump();

    expect(opened, isNotNull);
    expect(opened!.type, NoteMarkdownReferenceType.legacyWikiLink);
    expect(opened!.targetId, 'My Note');
    expect(document.state.source, source);

    await tester.pumpWidget(const SizedBox.shrink());
    focusNode.dispose();
    document.dispose();
  });

  testWidgets('code spans do not activate embedded Markdown-looking text', (
    tester,
  ) async {
    const source = '`[Open](https://example.com)`';
    final document = NoteMarkdownDocumentController(source: source);
    final focusNode = FocusNode();
    NoteMarkdownReference? opened;
    addTearDown(() {
      focusNode.dispose();
      document.dispose();
    });

    await pumpEditor(
      tester,
      document: document,
      focusNode: focusNode,
      onOpenReference: (reference) => opened = reference,
    );

    final field = find.byKey(
      const ValueKey<String>('note-markdown-content-field'),
    );
    final topLeft = tester.getTopLeft(field);
    await tester.tapAt(topLeft + const Offset(34, 14));
    await tester.pump();

    expect(opened, isNull);
    expect(document.state.source, source);
  });
}
