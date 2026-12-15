import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

void main() {
  testWidgets(
    'keeps sequential Arabic IME composition inside bold source and history',
    (tester) async {
      const source = 'قبل **مرحبا بكم** وبعد English';
      final boldCaret = source.indexOf('بكم');
      final document = NoteMarkdownDocumentController(
        source: source,
        selection: TextSelection.collapsed(offset: boldCaret),
      );
      final focusNode = FocusNode();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        focusNode.dispose();
        document.dispose();
      });

      Widget buildHarness() => MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => NoteMarkdownLiveEditor(
              source: document.state.source,
              selection: document.state.selection,
              composingRange: document.state.composingRange,
              focusNode: focusNode,
              inputFormatters: const [],
              document: document.state.document,
              decorations: document.state.decorations,
              onUndo: () {
                document.undo();
                setState(() {});
              },
              onRedo: () {
                document.redo();
                setState(() {});
              },
              onChanged: (value) {
                document.applyTextEditingValue(value);
                setState(() {});
              },
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildHarness());
      final field = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      await tester.tap(field);
      await tester.pump();

      final editingController = tester.widget<TextField>(field).controller!;
      final originalFocusNode = tester.widget<TextField>(field).focusNode;
      expect(editingController.text, source);
      expect(focusNode.hasFocus, isTrue);

      final firstText = source.replaceRange(boldCaret, boldCaret, 'جميعاً');
      final firstComposition = TextRange(
        start: boldCaret,
        end: boldCaret + 'جميعاً'.length,
      );
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: firstText,
          selection: TextSelection.collapsed(offset: firstComposition.end),
          composing: firstComposition,
        ),
      );
      await tester.pump();

      expect(document.state.source, firstText);
      expect(document.state.composingRange, firstComposition);
      expect(
        tester.widget<TextField>(field).controller,
        same(editingController),
      );
      expect(
        tester.widget<TextField>(field).focusNode,
        same(originalFocusNode),
      );

      final secondText = source.replaceRange(boldCaret, boldCaret, 'جميعاً ');
      final secondComposition = TextRange(
        start: boldCaret,
        end: boldCaret + 'جميعاً '.length,
      );
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: secondText,
          selection: TextSelection.collapsed(offset: secondComposition.end),
          composing: secondComposition,
        ),
      );
      await tester.pump();

      expect(document.state.source, secondText);
      expect(document.state.composingRange, secondComposition);
      expect(document.state.source, 'قبل **مرحبا جميعاً بكم** وبعد English');

      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: secondText,
          selection: TextSelection.collapsed(offset: secondComposition.end),
          composing: TextRange.empty,
        ),
      );
      await tester.pump();

      expect(document.state.source, secondText);
      expect(document.state.composingRange, TextRange.empty);
      expect(document.state.source.split('بكم').length - 1, 1);

      expect(document.undo(), isTrue);
      expect(document.state.source, source);
      expect(document.redo(), isTrue);
      expect(document.state.source, secondText);
    },
  );

  testWidgets(
    'maps mixed Arabic and English replacement and emoji composition once',
    (tester) async {
      const source = 'مرحبا English **نص عريض**';
      final selection = TextSelection(
        baseOffset: source.indexOf('English'),
        extentOffset: source.indexOf('English') + 'English'.length,
      );
      final document = NoteMarkdownDocumentController(
        source: source,
        selection: selection,
      );
      final focusNode = FocusNode();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        focusNode.dispose();
        document.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => NoteMarkdownLiveEditor(
                source: document.state.source,
                selection: document.state.selection,
                composingRange: document.state.composingRange,
                focusNode: focusNode,
                inputFormatters: const [],
                document: document.state.document,
                decorations: document.state.decorations,
                onUndo: () {
                  document.undo();
                  setState(() {});
                },
                onRedo: () {
                  document.redo();
                  setState(() {});
                },
                onChanged: (value) {
                  document.applyTextEditingValue(value);
                  setState(() {});
                },
              ),
            ),
          ),
        ),
      );

      final field = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      await tester.tap(field);
      await tester.pump();
      final controller = tester.widget<TextField>(field).controller!;

      const correctedDisplay = 'مرحبا corrected نص عريض';
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: correctedDisplay,
          selection: TextSelection.collapsed(offset: correctedDisplay.length),
        ),
      );
      await tester.pump();
      const correctedSource = 'مرحبا corrected **نص عريض**';
      expect(document.state.source, correctedSource);

      const withEmojiDisplay = 'مرحبا corrected 😀 نص عريض';
      final emojiStart = withEmojiDisplay.indexOf('😀');
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: withEmojiDisplay,
          selection: TextSelection.collapsed(offset: emojiStart + '😀'.length),
          composing: TextRange(
            start: emojiStart,
            end: emojiStart + '😀'.length,
          ),
        ),
      );
      await tester.pump();

      const withEmojiSource = 'مرحبا corrected 😀 **نص عريض**';
      expect(document.state.source, withEmojiSource);
      expect(
        document.state.composingRange,
        TextRange(start: emojiStart, end: emojiStart + 2),
      );
      expect(tester.widget<TextField>(field).controller, same(controller));

      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: withEmojiDisplay,
          selection: TextSelection.collapsed(offset: withEmojiDisplay.length),
          composing: TextRange.empty,
        ),
      );
      await tester.pump();

      expect(document.state.source, withEmojiSource);
      expect(document.state.composingRange, TextRange.empty);
      expect(document.undo(), isTrue);
      expect(document.state.source, correctedSource);
      expect(document.redo(), isTrue);
      expect(document.state.source, withEmojiSource);
    },
  );
}
