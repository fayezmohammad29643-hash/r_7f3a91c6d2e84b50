import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

const _source = '''
# مستند وصول

فقرة عربية [رابط داخلي](observant://note/page_42) مع English.

| الاسم | القيمة |
| --- | --- |
| القديم | ١ |

> [!NOTE] تنبيه عربي
> محتوى التنبيه.

معادلة \$x^2 + 1\$.

\$\$
\\frac{a}{b}
\$\$

~~~mermaid
flowchart TD
  A --> B
~~~

~~~dart
void main() {
  print('hello');
}
~~~
''';

void main() {
  testWidgets(
    'names the unified editor and exposes table cell coordinates and selection',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final document = NoteMarkdownDocumentController(source: _source);
      final focusNode = FocusNode();

      try {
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
                inputFormatters: const [],
                documentController: document,
                onUndo: () {},
                onRedo: () {},
                onChanged: (_) {},
                onDocumentChanged: () {},
              ),
            ),
          ),
        );

        expect(find.bySemanticsLabel('Markdown note content'), findsOneWidget);
        expect(find.byTooltip('Edit table'), findsOneWidget);
        expect(find.byTooltip('Edit callout'), findsOneWidget);
        expect(find.byKey(const ValueKey('edit-code-block')), findsOneWidget);
        expect(find.byKey(const ValueKey('edit-mermaid')), findsOneWidget);

        await tester.tap(find.byTooltip('Edit table'));
        await tester.pump();

        final cell = find.bySemanticsLabel('Row 2, column 1: القديم');
        expect(cell, findsOneWidget);
        final cellData = tester.getSemantics(cell).getSemanticsData();
        expect(cellData.flagsCollection.isButton, isTrue);
        expect(
          cellData.flagsCollection.isSelected.toString(),
          'Tristate.isFalse',
        );

        await tester.tap(cell);
        await tester.pump();
        expect(focusNode.hasFocus, isTrue);

        final selectedCellData = tester.getSemantics(cell).getSemanticsData();
        expect(
          selectedCellData.flagsCollection.isSelected.toString(),
          'Tristate.isTrue',
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        focusNode.dispose();
        document.dispose();
        semantics.dispose();
      }
    },
  );
}
