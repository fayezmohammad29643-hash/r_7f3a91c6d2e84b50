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
    'code preview delegates body editing to the single shared TextField',
    (tester) async {
      final controller = NoteMarkdownDocumentController(source: source);
      final focusNode = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(editorHost(controller, focusNode));
      final field = find.byKey(const ValueKey('note-markdown-content-field'));
      expect(field, findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byKey(const ValueKey('edit-code-block')), findsOneWidget);
      expect(find.byKey(const ValueKey('code-block-body-field')), findsNothing);
      expect(
        find.byKey(const ValueKey('code-block-language-field')),
        findsNothing,
      );

      final editingController = tester.widget<TextField>(field).controller!;
      final focus = tester.widget<TextField>(field).focusNode;
      await tester.tap(find.byKey(const ValueKey('edit-code-block')));
      await tester.pumpAndSettle();

      final bodyStart = controller.state.source.indexOf('print(1);');
      expect(focusNode.hasFocus, isTrue);
      expect(focus, same(focusNode));
      expect(editingController.selection.start, bodyStart);
      expect(editingController.selection.end, bodyStart + 'print(1);\n'.length);
      expect(find.byType(TextField), findsOneWidget);

      final updatedSource = controller.state.source.replaceRange(
        bodyStart,
        bodyStart + 'print(1);\n'.length,
        'print(2);\n',
      );
      editingController.value = TextEditingValue(
        text: updatedSource,
        selection: TextSelection.collapsed(
          offset: bodyStart + 'print(2);'.length,
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.state.source, updatedSource);
      expect(controller.undoDepth, 1);
      expect(controller.state.lastTransaction?.origin, NoteEditOrigin.typing);
      expect(controller.undo(), isTrue);
      await tester.pumpAndSettle();
      expect(controller.state.source, source);
      expect(controller.redo(), isTrue);
      await tester.pumpAndSettle();
      expect(controller.state.source, updatedSource);
    },
  );

  testWidgets('language menu commits only the token through shared history', (
    tester,
  ) async {
    final controller = NoteMarkdownDocumentController(source: source);
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(editorHost(controller, focusNode));
    await tester.tap(find.byKey(const ValueKey('edit-code-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Python'));
    await tester.pumpAndSettle();

    expect(
      controller.state.source,
      'before\n\n```python title=demo\nprint(1);\n```\n\nafter',
    );
    expect(controller.undoDepth, 1);
    expect(
      controller.state.lastTransaction?.label,
      'change code block language',
    );
    expect(find.byType(TextField), findsOneWidget);
    expect(controller.undo(), isTrue);
    expect(controller.state.source, source);
    expect(controller.redo(), isTrue);
    expect(controller.state.source, contains('```python title=demo'));
  });

  testWidgets(
    'code body uses LTR direction and monospace in the shared field',
    (tester) async {
      const rtlSource = 'مقدمة\n\n```dart\nprint(1);\n```\n\nنهاية';
      final controller = NoteMarkdownDocumentController(source: rtlSource);
      final focusNode = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(editorHost(controller, focusNode));
      final fieldFinder = find.byKey(
        const ValueKey('note-markdown-content-field'),
      );
      expect(
        tester.widget<TextField>(fieldFinder).textDirection,
        TextDirection.rtl,
      );

      await tester.tap(find.byKey(const ValueKey('edit-code-block')));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(fieldFinder);
      expect(field.textDirection, TextDirection.ltr);
      expect(field.focusNode, same(focusNode));
      final editable = tester.widget<EditableText>(
        find.descendant(of: fieldFinder, matching: find.byType(EditableText)),
      );
      final span = editable.controller.buildTextSpan(
        context: tester.element(fieldFinder),
        style: editable.style,
        withComposing: false,
      );
      final codeSpan = _findTextSpan(span, 'print(1);');
      expect(codeSpan, isNotNull);
      expect(codeSpan!.style?.fontFamily, 'monospace');
      expect(find.byType(TextField), findsOneWidget);
    },
  );

  testWidgets('multiple code blocks share one field and select the chosen body', (
    tester,
  ) async {
    const multiSource =
        'مقدمة\n\n```dart\nprint(1);\n```\n\nوسط\n\n```python\nprint(2);\n```\n\nنهاية';
    final controller = NoteMarkdownDocumentController(source: multiSource);
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(editorHost(controller, focusNode));
    expect(find.byKey(const ValueKey('edit-code-block')), findsNWidgets(2));
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edit-code-block')).at(1));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('note-markdown-content-field')),
    );
    final bodyStart = multiSource.indexOf('print(2);');
    expect(field.controller!.selection.start, bodyStart);
    expect(field.controller!.selection.end, bodyStart + 'print(2);\n'.length);
    expect(field.focusNode, same(focusNode));
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('unsupported container code remains source-editable', (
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
    expect(find.byType(TextField), findsOneWidget);
  });
}

TextSpan? _findTextSpan(InlineSpan span, String text) {
  if (span is! TextSpan) return null;
  if (span.text?.contains(text) ?? false) return span;
  for (final child in span.children ?? const <InlineSpan>[]) {
    final found = _findTextSpan(child, text);
    if (found != null) return found;
  }
  return null;
}
