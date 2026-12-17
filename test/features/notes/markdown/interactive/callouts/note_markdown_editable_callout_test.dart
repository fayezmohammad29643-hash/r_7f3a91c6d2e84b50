import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/callouts/note_markdown_editable_callout.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

void main() {
  const initialSource =
      'Before\n\n> [!NOTE] Original\n> Existing body\n\nAfter';

  late NoteMarkdownDocumentController documentController;

  setUp(() {
    documentController = NoteMarkdownDocumentController(source: initialSource);
  });

  tearDown(() => documentController.dispose());

  NoteMarkdownNode findCallout(NoteMarkdownDocumentState state) {
    NoteMarkdownNode? visit(List<NoteMarkdownNode> nodes) {
      for (final node in nodes) {
        if (node.type == NoteMarkdownNodeType.callout) return node;
        final child = visit(node.children);
        if (child != null) return child;
      }
      return null;
    }

    final node = visit(state.document.blocks);
    if (node == null) throw StateError('Expected a callout.');
    return node;
  }

  Widget buildSubject({TextDirection direction = TextDirection.ltr}) =>
      MaterialApp(
        home: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: ListenableBuilder(
              listenable: documentController,
              builder: (context, _) => SingleChildScrollView(
                child: NoteMarkdownEditableCallout(
                  key: const ValueKey<String>('callout-editor'),
                  node: findCallout(documentController.state),
                  documentController: documentController,
                ),
              ),
            ),
          ),
        ),
      );

  Future<void> openMenuAndSelect(WidgetTester tester, String item) async {
    await tester.tap(find.byKey(const ValueKey<String>('callout-edit-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  testWidgets('edits title and supported type in one document transaction', (
    tester,
  ) async {
    await tester.pumpWidget(buildSubject());
    expect(find.text('Existing body'), findsOneWidget);
    expect(find.text('After'), findsNothing);

    await openMenuAndSelect(tester, 'Edit title and type');
    await tester.enterText(
      find.byKey(const ValueKey<String>('callout-title-field')),
      'عنوان مهم',
    );
    await tester.tap(find.byKey(const ValueKey<String>('callout-type-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TIP').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('callout-save')));
    await tester.pumpAndSettle();

    expect(documentController.state.source, contains('> [!TIP] عنوان مهم'));
    expect(documentController.state.source, contains('> Existing body'));
    expect(documentController.state.source, endsWith('\n\nAfter'));
    expect(documentController.undoDepth, 1);
    expect(
      documentController.state.selection,
      TextSelection.collapsed(offset: documentController.state.source.length),
    );

    expect(documentController.undo(), isTrue);
    expect(documentController.state.source, initialSource);
    expect(
      documentController.state.selection,
      TextSelection.collapsed(offset: initialSource.length),
    );
    expect(documentController.redo(), isTrue);
    expect(documentController.state.source, contains('> [!TIP] عنوان مهم'));

    final reopened = NoteMarkdownDocumentController(
      source: documentController.state.source,
    );
    addTearDown(reopened.dispose);
    final reopenedCallout = findCallout(reopened.state);
    expect(reopenedCallout.calloutType, 'tip');
    expect(reopenedCallout.title, 'عنوان مهم');
  });

  testWidgets('edits multiline Markdown content and preserves adjacent text', (
    tester,
  ) async {
    await tester.pumpWidget(buildSubject());
    await openMenuAndSelect(tester, 'Edit content');

    await tester.enterText(
      find.byKey(const ValueKey<String>('callout-content-field')),
      'سطر **غامق**\n- عنصر جديد\n> اقتباس داخلي',
    );
    await tester.tap(find.byKey(const ValueKey<String>('callout-save')));
    await tester.pumpAndSettle();

    final source = documentController.state.source;
    expect(source, contains('> سطر **غامق**'));
    expect(source, contains('> - عنصر جديد'));
    expect(source, contains('> > اقتباس داخلي'));
    expect(source, endsWith('\n\nAfter'));
    expect(documentController.state.document.hasErrors, isFalse);
  });

  testWidgets('source editing can be cancelled without touching history', (
    tester,
  ) async {
    await tester.pumpWidget(buildSubject());
    await openMenuAndSelect(tester, 'Edit Markdown source');

    final field = find.byKey(const ValueKey<String>('callout-source-field'));
    await tester.enterText(field, 'Uncommitted **source**');
    await tester.tap(find.byKey(const ValueKey<String>('callout-cancel')));
    await tester.pumpAndSettle();

    expect(documentController.state.source, initialSource);
    expect(documentController.undoDepth, 0);
    expect(find.text('Existing body'), findsOneWidget);
  });

  testWidgets(
    'rejects a stale editing session after an external document edit',
    (tester) async {
      await tester.pumpWidget(buildSubject());
      await openMenuAndSelect(tester, 'Edit content');

      documentController.apply(
        NoteEditTransaction(
          from: documentController.state.source.length,
          to: documentController.state.source.length,
          insert: '\nExternal change',
          expectedRevision: documentController.state.revision,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('callout-edit-error')),
        findsOneWidget,
      );
      final save = tester.widget<FilledButton>(
        find.byKey(const ValueKey<String>('callout-save')),
      );
      expect(save.onPressed, isNull);
      expect(
        documentController.state.source,
        endsWith('\n\nAfter\nExternal change'),
      );
    },
  );

  testWidgets('uses directional layout for Arabic callout editing', (
    tester,
  ) async {
    await tester.pumpWidget(buildSubject(direction: TextDirection.rtl));
    await openMenuAndSelect(tester, 'Edit title and type');
    await tester.enterText(
      find.byKey(const ValueKey<String>('callout-title-field')),
      'ملاحظة عربية',
    );
    await tester.pump();
    final titleField = tester.widget<TextField>(
      find.byKey(const ValueKey<String>('callout-title-field')),
    );
    expect(titleField.textDirection, TextDirection.rtl);
    await tester.tap(find.byKey(const ValueKey<String>('callout-save')));
    await tester.pumpAndSettle();

    expect(documentController.state.source, contains('> [!NOTE] ملاحظة عربية'));
  });

  testWidgets('integrates callout editing into the unified live editor', (
    tester,
  ) async {
    final focusNode = FocusNode();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      focusNode.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: documentController,
            builder: (context, _) {
              final state = documentController.state;
              return NoteMarkdownLiveEditor(
                source: state.source,
                document: state.document,
                decorations: state.decorations,
                selection: state.selection,
                composingRange: state.composingRange,
                focusNode: focusNode,
                onUndo: documentController.undo,
                onRedo: documentController.redo,
                inputFormatters: const [],
                onChanged: (value) =>
                    documentController.applyTextEditingValue(value),
                documentController: documentController,
                onDocumentChanged: () {},
              );
            },
          ),
        ),
      ),
    );

    expect(
      find.byKey(const ValueKey<String>('callout-edit-menu')),
      findsOneWidget,
    );
    await openMenuAndSelect(tester, 'Edit content');
    await tester.enterText(
      find.byKey(const ValueKey<String>('callout-content-field')),
      'Integrated **callout** edit',
    );
    await tester.tap(find.byKey(const ValueKey<String>('callout-save')));
    await tester.pumpAndSettle();

    expect(
      documentController.state.source,
      contains('> Integrated **callout** edit'),
    );
    expect(documentController.state.source, endsWith('\n\nAfter'));
  });

  testWidgets(
    'exposes nested callouts as independent editable surfaces',
    (tester) async {
      documentController.reset(
        '> [!NOTE] Parent\n'
        '> Parent text\n'
        '> \n'
        '> > [!WARNING] Nested\n'
        '> > Nested body',
      );
      final focusNode = FocusNode();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        focusNode.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: documentController,
              builder: (context, _) {
                final state = documentController.state;
                return NoteMarkdownLiveEditor(
                  source: state.source,
                  document: state.document,
                  decorations: state.decorations,
                  selection: state.selection,
                  composingRange: state.composingRange,
                  focusNode: focusNode,
                  onUndo: documentController.undo,
                  onRedo: documentController.redo,
                  inputFormatters: const [],
                  onChanged: (value) =>
                      documentController.applyTextEditingValue(value),
                  documentController: documentController,
                  onDocumentChanged: () {},
                );
              },
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey<String>('callout-edit-menu')),
        findsNWidgets(2),
      );
      expect(documentController.state.source, contains('> > [!WARNING] Nested'));
      expect(documentController.state.source, contains('> > Nested body'));
    },
  );
}
