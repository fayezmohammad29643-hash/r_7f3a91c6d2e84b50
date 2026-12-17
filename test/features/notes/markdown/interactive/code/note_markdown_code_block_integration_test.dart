import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

Widget editorHost(
  NoteMarkdownDocumentController controller,
  FocusNode focusNode,
) => MaterialApp(
  home: Scaffold(
    body: AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final state = controller.state;
        return NoteMarkdownLiveEditor(
          source: state.source,
          selection: state.selection,
          composingRange: state.composingRange,
          focusNode: focusNode,
          onUndo: controller.undo,
          onRedo: controller.redo,
          inputFormatters: const [],
          onChanged: (value) => controller.applyTextEditingValue(
            value,
            origin: NoteEditOrigin.typing,
          ),
          document: state.document,
          decorations: state.decorations,
          documentController: controller,
        );
      },
    ),
  ),
);

void main() {
  const source = 'before\n\n```dart title=demo\nprint(1);\n```\n\nafter';

  testWidgets(
    'live editor exposes code block UI and commits through shared undo/redo',
    (tester) async {
      final controller = NoteMarkdownDocumentController(source: source);
      final focusNode = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(editorHost(controller, focusNode));
      expect(
        find.byKey(const ValueKey('note-markdown-content-field')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('edit-code-block')), findsOneWidget);
      expect(find.byKey(const ValueKey('code-block-body-field')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('edit-code-block')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('code-block-body-field')),
        'print(2);',
      );
      expect(controller.state.source, source);
      expect(controller.undoDepth, 0);

      await tester.tap(find.byKey(const ValueKey('apply-code-body')));
      await tester.pumpAndSettle();
      expect(
        controller.state.source,
        'before\n\n```dart title=demo\nprint(2);\n```\n\nafter',
      );
      expect(
        controller.state.lastTransaction?.origin,
        NoteEditOrigin.interactive,
      );
      expect(controller.state.lastTransaction?.label, 'edit code block body');
      expect(controller.undoDepth, 1);
      expect(find.byKey(const ValueKey('code-block-body-field')), findsNothing);

      expect(controller.undo(), isTrue);
      await tester.pumpAndSettle();
      expect(controller.state.source, source);
      expect(controller.redo(), isTrue);
      await tester.pumpAndSettle();
      expect(controller.state.source, contains('print(2);'));
    },
  );

  testWidgets('unsupported container code stays in the unified source field', (
    tester,
  ) async {
    const nested = '> ```dart\n> print(1);\n> ```';
    final controller = NoteMarkdownDocumentController(source: nested);
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(editorHost(controller, focusNode));
    expect(find.byKey(const ValueKey('edit-code-block')), findsNothing);
    expect(
      find.byKey(const ValueKey('note-markdown-content-field')),
      findsOneWidget,
    );
  });
}
