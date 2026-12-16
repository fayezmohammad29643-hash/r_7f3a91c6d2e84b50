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
  const source =
      'before\n\n~~~mermaid title=demo\nflowchart TD\n  A --> B\n~~~\n\nafter';

  testWidgets(
    'live editor commits one Mermaid body transaction with shared undo and redo',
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
      expect(find.byKey(const ValueKey('mermaid-source-field')), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edit-mermaid')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('mermaid-source-field')),
        'flowchart TD\n  A --> C',
      );
      await tester.pumpAndSettle();

      expect(controller.state.source, source);
      expect(controller.undoDepth, 0);

      await tester.tap(find.byKey(const ValueKey('commit-mermaid')));
      await tester.pumpAndSettle();
      expect(
        controller.state.source,
        contains('~~~mermaid title=demo\nflowchart TD\n  A --> C\n~~~'),
      );
      expect(
        controller.state.lastTransaction?.origin,
        NoteEditOrigin.interactive,
      );
      expect(controller.state.lastTransaction?.label, 'edit-mermaid');
      expect(controller.undoDepth, 1);
      expect(find.byKey(const ValueKey('mermaid-source-field')), findsNothing);

      expect(controller.undo(), isTrue);
      await tester.pumpAndSettle();
      expect(controller.state.source, source);
      expect(controller.redoDepth, 1);

      expect(controller.redo(), isTrue);
      await tester.pumpAndSettle();
      expect(controller.state.source, contains('A --> C'));
      expect(controller.undoDepth, 1);
      controller.dispose();
    },
  );

  testWidgets(
    'a source revision change invalidates an open Mermaid draft before commit',
    (tester) async {
      final controller = NoteMarkdownDocumentController(source: source);
      final focusNode = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(editorHost(controller, focusNode));
      await tester.tap(find.byKey(const ValueKey('edit-mermaid')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('mermaid-source-field')),
        'flowchart TD\n  A --> STALE',
      );
      await tester.pumpAndSettle();
      expect(controller.state.source, source);

      final current = controller.state;
      controller.apply(
        NoteEditTransaction(
          from: current.source.length,
          to: current.source.length,
          insert: '\nexternal edit',
          expectedRevision: current.revision,
          origin: NoteEditOrigin.interactive,
          label: 'external-edit',
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.state.source, endsWith('\nexternal edit'));
      expect(controller.state.source, contains('A --> B'));
      expect(controller.state.source, isNot(contains('A --> STALE')));
      expect(find.byKey(const ValueKey('mermaid-source-field')), findsNothing);
      expect(find.byKey(const ValueKey('edit-mermaid')), findsOneWidget);
      expect(controller.undoDepth, 1);
      controller.dispose();
    },
  );
}
