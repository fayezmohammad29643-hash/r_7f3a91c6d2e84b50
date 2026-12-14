import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

void main() {
  testWidgets(
    'routes Arabic IME edits through document transactions and refreshes '
    'the source/display position map',
    (tester) async {
      const original = 'مرحب **عالم** 👩🏽‍💻';
      const edited = 'مرحبا **عالم** 👩🏽‍💻';
      final document = NoteMarkdownDocumentController(source: original);
      final focusNode = FocusNode();
      addTearDown(document.dispose);
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatedBuilder(
              animation: document,
              builder: (context, _) => NoteMarkdownLiveEditor(
                source: document.state.source,
                selection: document.state.selection,
                composingRange: document.state.composingRange,
                focusNode: focusNode,
                onUndo: document.undo,
                onRedo: document.redo,
                inputFormatters: const [],
                onChanged: (value) => document.applyTextEditingValue(
                  value,
                  origin: NoteEditOrigin.typing,
                ),
              ),
            ),
          ),
        ),
      );

      final fieldFinder = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      expect(fieldFinder, findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      final controller = tester.widget<TextField>(fieldFinder).controller!;
      expect(controller.text, original);

      controller.value = TextEditingValue(
        text: edited,
        selection: const TextSelection.collapsed(offset: 5),
        composing: const TextRange(start: 0, end: 5),
      );
      await tester.pump();

      expect(document.state.source, edited);
      expect(document.state.selection.extentOffset, 5);
      expect(document.state.composingRange, const TextRange(start: 0, end: 5));
      expect(document.state.lastTransaction?.origin, NoteEditOrigin.typing);
      expect(document.state.positionMap.displayText, 'مرحبا عالم 👩🏽‍💻');

      final sourceLabelOffset = edited.indexOf('عالم');
      final displayLabelOffset = document.state.positionMap.displayText.indexOf(
        'عالم',
      );
      expect(
        document.state.positionMap.sourceToDisplay(sourceLabelOffset),
        displayLabelOffset,
      );
      expect(
        document.state.positionMap.displayToSource(displayLabelOffset),
        edited.indexOf('**عالم**') + 2,
      );

      controller.value = TextEditingValue(
        text: edited,
        selection: const TextSelection.collapsed(offset: 5),
      );
      await tester.pump();
      expect(document.state.source, edited);
      expect(document.state.composingRange, TextRange.empty);
      expect(document.state.revision, 1);
      expect(
        tester.widget<TextField>(fieldFinder).controller,
        same(controller),
      );
    },
  );

  testWidgets(
    'maintains one global editing controller across multi-block edits, '
    'external replacements, and selection movement',
    (tester) async {
      const original = '# Heading\n\nFirst paragraph.\n\nSecond **block**.';
      const editedSource =
          '# Heading\n\nFirst paragraph.\n\nSecond **edited**.';
      const replacement =
          '# Restored\n\nReplacement first.\n\nReplacement **second**.';
      final secondStart = original.indexOf('Second');
      final document = NoteMarkdownDocumentController(
        source: original,
        selection: TextSelection.collapsed(offset: original.length),
      );
      final focusNode = FocusNode();
      addTearDown(document.dispose);
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatedBuilder(
              animation: document,
              builder: (context, _) => NoteMarkdownLiveEditor(
                source: document.state.source,
                selection: document.state.selection,
                composingRange: document.state.composingRange,
                focusNode: focusNode,
                onUndo: document.undo,
                onRedo: document.redo,
                inputFormatters: const [],
                onChanged: document.applyTextEditingValue,
              ),
            ),
          ),
        ),
      );

      final fieldFinder = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      expect(find.byType(TextField), findsOneWidget);
      final controller = tester.widget<TextField>(fieldFinder).controller!;
      expect(controller.text, original);
      expect(controller.selection.extentOffset, original.length);

      controller.value = TextEditingValue(
        text: editedSource,
        selection: const TextSelection.collapsed(offset: secondStart + 13),
        composing: TextRange(
          start: secondStart + 9,
          end: secondStart + 15,
        ),
      );
      await tester.pump();

      expect(document.state.source, editedSource);
      expect(document.state.selection.extentOffset, secondStart + 13);
      expect(
        document.state.composingRange,
        TextRange(start: secondStart + 9, end: secondStart + 15),
      );
      expect(document.state.revision, 1);
      expect(
        tester.widget<TextField>(fieldFinder).controller,
        same(controller),
      );
      expect(controller.text, editedSource);

      document.reset(
        replacement,
        selection: TextSelection.collapsed(offset: replacement.length),
      );
      await tester.pump();
      expect(controller.text, replacement);
      expect(
        tester.widget<TextField>(fieldFinder).controller,
        same(controller),
      );

      final firstParagraph = replacement.indexOf('Replacement first');
      document.updateSelection(
        TextSelection.collapsed(offset: firstParagraph),
      );
      await tester.pump();
      expect(controller.selection.extentOffset, firstParagraph);
      expect(controller.text, replacement);
      expect(find.byType(TextField), findsOneWidget);
    },
  );

  testWidgets(
    'source selection and composing ranges stay in global UTF-16 offsets',
    (tester) async {
      const source = 'العربية **bold**\\n\\n👩‍👩‍👧‍👦 text';
      final document = NoteMarkdownDocumentController(
        source: source,
        selection: TextSelection.collapsed(offset: source.indexOf('bold') + 2),
      );
      final focusNode = FocusNode();
      addTearDown(document.dispose);
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatedBuilder(
              animation: document,
              builder: (context, _) => NoteMarkdownLiveEditor(
                source: document.state.source,
                selection: document.state.selection,
                composingRange: document.state.composingRange,
                focusNode: focusNode,
                onUndo: document.undo,
                onRedo: document.redo,
                inputFormatters: const [],
                onChanged: document.applyTextEditingValue,
              ),
            ),
          ),
        ),
      );

      final field = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
      );
      expect(field.textDirection, isNotNull);
      expect(field.controller!.text, source);
      expect(
        field.controller!.selection.extentOffset,
        source.indexOf('bold') + 2,
      );
    },
  );
}
}
