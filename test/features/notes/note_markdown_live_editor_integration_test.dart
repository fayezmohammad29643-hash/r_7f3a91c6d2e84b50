import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

void main() {
  testWidgets(
    'routes Arabic IME edits through the document controller and refreshes '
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
      final field = tester.widget<TextField>(fieldFinder);
      final activeController = field.controller!;

      // Model a platform composing update over the Arabic word while the
      // active block still contains Markdown source and a joined emoji.
      activeController.value = TextEditingValue(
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

      // IME commit keeps the source and selection but clears composition.
      activeController.value = TextEditingValue(
        text: edited,
        selection: const TextSelection.collapsed(offset: 5),
      );
      await tester.pump();
      expect(document.state.source, edited);
      expect(document.state.composingRange, TextRange.empty);
      expect(document.state.revision, 1);
    },
  );
}
