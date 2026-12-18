import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/tables/note_markdown_editable_table.dart';
import 'package:observant/features/notes/markdown/interactive/callouts/note_markdown_editable_callout.dart';
import 'package:observant/features/notes/markdown/interactive/math/note_markdown_editable_math.dart';
import 'package:observant/features/notes/markdown/interactive/mermaid/note_markdown_editable_mermaid.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_editable_code_block.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

const _interactiveFixture = r'''
# Phase 5 viewport baseline

A paragraph before interactive blocks.

| name | value |
| --- | --- |
| old | 1 |

> [!NOTE] Callout
> Callout body.

Inline math $x^2$.

$$
\frac{a}{b}
$$

~~~mermaid
flowchart TD
  A --> B
~~~

~~~dart
void main() {}
~~~
''';

String _largeSource() =>
    List<String>.generate(
      600,
      (index) => 'Paragraph $index with ordinary text and **bold Markdown**.',
    ).join('\n\n') +
    '\n\n' +
    _interactiveFixture;

void main() {
  testWidgets('captures the pre-virtualization Live Editor widget baseline', (
    tester,
  ) async {
    final source = _largeSource();
    final document = NoteMarkdownDocumentController(source: source);
    final focusNode = FocusNode();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      document.dispose();
      focusNode.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteMarkdownLiveEditor(
            source: document.state.source,
            selection: document.state.selection,
            composingRange: document.state.composingRange,
            focusNode: focusNode,
            onUndo: document.undo,
            onRedo: document.redo,
            inputFormatters: const [],
            onChanged: document.applyTextEditingValue,
            document: document.state.document,
            decorations: document.state.decorations,
            documentController: document,
            onDocumentChanged: () {},
          ),
        ),
      ),
    );

    final blocks = document.state.document.blocks;
    final editableField = find.byKey(
      const ValueKey<String>('note-markdown-content-field'),
    );
    final visibleTextController = tester
        .widget<TextField>(editableField)
        .controller!;

    expect(blocks.length, greaterThan(600));
    expect(find.byType(NoteMarkdownLiveEditor), findsOneWidget);
    expect(editableField, findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(visibleTextController.text, contains('Paragraph 599'));
    expect(document.state.source, source);

    // All supported interactive editor widgets are present immediately,
    // including blocks placed after hundreds of ordinary paragraphs.
    expect(find.byType(NoteMarkdownEditableTable), findsOneWidget);
    expect(find.byType(NoteMarkdownEditableCallout), findsOneWidget);
    expect(find.byType(NoteMarkdownEditableMath), findsNWidgets(2));
    expect(find.byType(NoteMarkdownEditableMermaid), findsOneWidget);
    expect(find.byType(NoteMarkdownEditableCodeBlock), findsOneWidget);

    final interactiveWidgetCount =
        find.byType(NoteMarkdownEditableTable).evaluate().length +
        find.byType(NoteMarkdownEditableCallout).evaluate().length +
        find.byType(NoteMarkdownEditableMath).evaluate().length +
        find.byType(NoteMarkdownEditableMermaid).evaluate().length +
        find.byType(NoteMarkdownEditableCodeBlock).evaluate().length;
    final editableTextWidgets = tester
        .widgetList<EditableText>(find.byType(EditableText))
        .toList(growable: false);
    final renderObjects = tester.allRenderObjects.toList(growable: false);
    final renderEditableCount = renderObjects
        .whereType<RenderEditable>()
        .length;
    final renderParagraphCount = renderObjects
        .whereType<RenderParagraph>()
        .length;
    final editableTextUtf16Units = editableTextWidgets
        .map((editable) => editable.controller.text.length)
        .toList(growable: false);

    expect(editableTextWidgets, isNotEmpty);
    expect(renderObjects, isNotEmpty);
    expect(renderEditableCount, greaterThanOrEqualTo(1));

    // ignore: avoid_print
    print(
      'MARKDOWN_VIEWPORT_BASELINE ' +
          jsonEncode({
            'source_utf16_units': source.length,
            'ast_top_level_blocks': blocks.length,
            'editable_text_fields': find.byType(TextField).evaluate().length,
            'editable_text_widgets': editableTextWidgets.length,
            'editable_text_utf16_units_by_surface': editableTextUtf16Units,
            'render_object_count': renderObjects.length,
            'render_editable_count': renderEditableCount,
            'render_paragraph_count': renderParagraphCount,
            'interactive_widgets_mounted': interactiveWidgetCount,
            'interactive_table_widgets': find
                .byType(NoteMarkdownEditableTable)
                .evaluate()
                .length,
            'interactive_callout_widgets': find
                .byType(NoteMarkdownEditableCallout)
                .evaluate()
                .length,
            'interactive_math_widgets': find
                .byType(NoteMarkdownEditableMath)
                .evaluate()
                .length,
            'interactive_mermaid_widgets': find
                .byType(NoteMarkdownEditableMermaid)
                .evaluate()
                .length,
            'interactive_code_widgets': find
                .byType(NoteMarkdownEditableCodeBlock)
                .evaluate()
                .length,
            'scroll_views': find
                .byType(SingleChildScrollView)
                .evaluate()
                .length,
          }),
    );

    // This fixture records the existing structure, not a performance budget.
    expect(find.byType(SingleChildScrollView), findsWidgets);
    expect(find.byType(Column), findsWidgets);
  });
}
