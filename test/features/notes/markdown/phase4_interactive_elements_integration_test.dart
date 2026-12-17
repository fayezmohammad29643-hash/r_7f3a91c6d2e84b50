import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/callouts/note_markdown_callout_controller.dart';
import 'package:observant/features/notes/markdown/interactive/core/note_markdown_interactive_error.dart';
import 'package:observant/features/notes/markdown/interactive/core/note_markdown_interactive_helpers.dart';
import 'package:observant/features/notes/markdown/interactive/callouts/note_markdown_editable_callout.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_editable_code_block.dart';
import 'package:observant/features/notes/markdown/interactive/math/note_markdown_editable_math.dart';
import 'package:observant/features/notes/markdown/interactive/math/note_markdown_math_model.dart';
import 'package:observant/features/notes/markdown/interactive/math/note_markdown_math_validator.dart';
import 'package:observant/features/notes/markdown/interactive/mermaid/note_markdown_editable_mermaid.dart';
import 'package:observant/features/notes/markdown/interactive/mermaid/note_markdown_mermaid_model.dart';
import 'package:observant/features/notes/markdown/interactive/mermaid/note_markdown_mermaid_validator.dart';
import 'package:observant/features/notes/markdown/interactive/tables/note_markdown_table_controller.dart';
import 'package:observant/features/notes/markdown/interactive/tables/note_markdown_table_parser.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

NoteMarkdownNode _findNode(
  List<NoteMarkdownNode> nodes,
  NoteMarkdownNodeType type,
) {
  for (final node in nodes) {
    if (node.type == type) return node;
    try {
      return _findNode(node.children, type);
    } on StateError {
      // Continue through sibling branches.
    }
  }
  throw StateError('No $type node found.');
}

const _source = r'''
# اختبار تكامل عناصر Markdown

فقرة عربية قبل العناصر وبعدها. [ملاحظة داخلية](observant://note/page_42).

| الاسم | القيمة |
| --- | --- |
| القديم | ١ |

> [!NOTE] تنبيه
> محتوى قديم
> سطر إضافي

معادلة داخل النص $x^2$.

$$
\frac{a}{b}
$$

~~~mermaid title=demo
flowchart TD
  A --> B
~~~

~~~dart title=demo
void main() {
  print('old');
}
~~~

<details open>
<summary>Toggle محفوظ</summary>

محتوى Toggle يجب ألا يتغير.
</details>

![مرفق](observant-attachment://attachment_1)
''';

Widget _editorHost(
  NoteMarkdownDocumentController controller,
  FocusNode focusNode, {
  void Function(NoteMarkdownReference reference)? onOpenReference,
}) {
  return MaterialApp(
    home: Scaffold(
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final state = controller.state;
          return NoteMarkdownLiveEditor(
            source: state.source,
            document: state.document,
            decorations: state.decorations,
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
            documentController: controller,
            onDocumentChanged: () {},
            onOpenReference: onOpenReference,
          );
        },
      ),
    ),
  );
}

void _expectDocumentIntegrity(NoteMarkdownDocumentController controller) {
  final state = controller.state;
  expect(state.document.source, state.source);

  void visit(List<NoteMarkdownNode> nodes) {
    for (final node in nodes) {
      expect(node.range.start, greaterThanOrEqualTo(0));
      expect(node.range.end, greaterThanOrEqualTo(node.range.start));
      expect(node.range.end, lessThanOrEqualTo(state.source.length));
      visit(node.children);
    }
  }

  visit(state.document.blocks);
  for (final reference in state.document.references) {
    expect(reference.range.start, greaterThanOrEqualTo(0));
    expect(reference.range.end, greaterThanOrEqualTo(reference.range.start));
    expect(reference.range.end, lessThanOrEqualTo(state.source.length));
  }
}

void main() {
  testWidgets(
    'all Phase 4 editors share one canonical document and global history',
    (tester) async {
      final document = NoteMarkdownDocumentController(source: _source);
      final focusNode = FocusNode();
      addTearDown(document.dispose);
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(_editorHost(document, focusNode));

      expect(find.byType(NoteMarkdownLiveEditor), findsOneWidget);
      expect(
        find.byKey(const ValueKey('note-markdown-content-field')),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byType(NoteMarkdownEditableCallout), findsOneWidget);
      expect(find.byType(NoteMarkdownEditableMath), findsNWidgets(2));
      expect(find.byType(NoteMarkdownEditableMermaid), findsOneWidget);
      expect(find.byType(NoteMarkdownEditableCodeBlock), findsOneWidget);
      expect(find.byTooltip('Edit table'), findsOneWidget);

      // Table cell selection and replacement use the shared document controller.
      await tester.tap(find.byTooltip('Edit table'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('interactive-table-cell-1-1')),
      );
      await tester.pump();

      final tableNode = document.state.document.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.table,
      );
      final tableParse = const NoteMarkdownTableParser().parse(
        document.state.document,
        tableNode,
      );
      expect(tableParse.isSuccess, isTrue);
      final tables = NoteMarkdownTableController(documentController: document);
      expect(
        tables
            .replaceCell(
              tableNode,
              tableParse.model!,
              row: 1,
              column: 1,
              replacement: '٢',
            )
            .isApplied,
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(document.state.source, contains('| القديم | ٢ |'));
      _expectDocumentIntegrity(document);

      // Callout controller edits the current AST node via the shared transaction API.
      final calloutNode = document.state.document.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.callout,
      );
      final calloutController = NoteMarkdownCalloutController.fromCurrentNode(
        documentController: document,
        node: calloutNode,
      );
      final calloutResult = calloutController.update(
        calloutType: 'NOTE',
        title: 'تنبيه',
        body: 'تم تحديث التنبيه **بنجاح**',
      );
      expect(calloutResult.isApplied, isTrue);
      await tester.pumpAndSettle();
      expect(document.state.source, contains('> تم تحديث التنبيه **بنجاح**'));
      _expectDocumentIntegrity(document);

      // Math replacement uses the exact AST content range and current revision.
      var state = document.state;
      final inlineMathNode = _findNode(
        state.document.blocks,
        NoteMarkdownNodeType.inlineMath,
      );
      final mathModel = NoteMarkdownMathModel.tryFromNode(
        source: state.source,
        revision: state.revision,
        node: inlineMathNode,
      )!;
      document.apply(
        NoteEditTransaction(
          from: mathModel.contentRange.start,
          to: mathModel.contentRange.end,
          insert: 'x^3',
          selectionAfter: TextSelection.collapsed(
            offset: mathModel.contentRange.start + 'x^3'.length,
          ),
          origin: NoteEditOrigin.interactive,
          expectedRevision: mathModel.revision,
          label: 'edit-math',
        ),
      );
      await tester.pumpAndSettle();
      expect(document.state.source, contains(r'$x^3$'));
      _expectDocumentIntegrity(document);

      // Block math is edited through its own AST content range as well.
      state = document.state;
      final blockMathNode = _findNode(
        state.document.blocks,
        NoteMarkdownNodeType.mathBlock,
      );
      final blockMathModel = NoteMarkdownMathModel.tryFromNode(
        source: state.source,
        revision: state.revision,
        node: blockMathNode,
      )!;
      const updatedBlockMath = r'\frac{c}{d}';
      document.apply(
        NoteEditTransaction(
          from: blockMathModel.contentRange.start,
          to: blockMathModel.contentRange.end,
          insert: updatedBlockMath,
          selectionAfter: TextSelection.collapsed(
            offset:
                blockMathModel.contentRange.start + updatedBlockMath.length,
          ),
          origin: NoteEditOrigin.interactive,
          expectedRevision: blockMathModel.revision,
          label: 'edit-block-math',
        ),
      );
      await tester.pumpAndSettle();
      expect(document.state.source, contains(updatedBlockMath));
      _expectDocumentIntegrity(document);

      // Mermaid replacement preserves its fence through a revision-bound range.
      state = document.state;
      final mermaidNode = _findNode(
        state.document.blocks,
        NoteMarkdownNodeType.mermaidBlock,
      );
      final mermaidModel = NoteMarkdownMermaidModel.tryFromNode(
        source: state.source,
        revision: state.revision,
        node: mermaidNode,
      )!;
      expect(mermaidModel.mermaidSource, contains('A --> B'));
      const updatedMermaid = 'flowchart TD\n  A --> C\n';
      document.apply(
        NoteEditTransaction(
          from: mermaidModel.contentRange.start,
          to: mermaidModel.contentRange.end,
          insert: updatedMermaid,
          selectionAfter: TextSelection.collapsed(
            offset: mermaidModel.contentRange.start + updatedMermaid.length,
          ),
          origin: NoteEditOrigin.interactive,
          expectedRevision: mermaidModel.revision,
          label: 'edit-mermaid',
        ),
      );
      await tester.pumpAndSettle();
      expect(document.state.source, contains('A --> C'));
      _expectDocumentIntegrity(document);
      expect(document.state.source, isNot(contains('A --> B')));
      expect(document.state.source, contains('~~~dart title=demo'));
      expect(find.byType(NoteMarkdownEditableCodeBlock), findsOneWidget);

      // Code body editing returns to the one document-wide Live Editor field.
      await tester.tap(find.byKey(const ValueKey('edit-code-block')));
      await tester.pumpAndSettle();
      final editorField = find.byKey(
        const ValueKey('note-markdown-content-field'),
      );
      final editingController = tester
          .widget<TextField>(editorField)
          .controller!;
      final displaySource = editingController.text;
      const previousCode = "print('old');";
      const nextCode = "print('new');";
      final codeStart = displaySource.indexOf(previousCode);
      expect(codeStart, greaterThanOrEqualTo(0));
      final nextDisplaySource = displaySource.replaceRange(
        codeStart,
        codeStart + previousCode.length,
        nextCode,
      );
      editingController.value = TextEditingValue(
        text: nextDisplaySource,
        selection: TextSelection.collapsed(offset: codeStart + nextCode.length),
      );
      await tester.pumpAndSettle();
      expect(document.state.source, contains(nextCode));
      _expectDocumentIntegrity(document);

      final completedSource = document.state.source;
      final expectedSource = _source
          .replaceFirst('| القديم | ١ |', '| القديم | ٢ |')
          .replaceFirst(
            '> محتوى قديم\n> سطر إضافي\n',
            '> تم تحديث التنبيه **بنجاح**\n',
          )
          .replaceFirst(r'$x^2$', r'$x^3$')
          .replaceFirst(r'\frac{a}{b}', r'\frac{c}{d}')
          .replaceFirst('A --> B', 'A --> C')
          .replaceFirst("print('old');", "print('new');");
      expect(completedSource, expectedSource);
      expect(document.state.document.source, completedSource);
      _expectDocumentIntegrity(document);
      expect(
        completedSource,
        contains('[ملاحظة داخلية](observant://note/page_42)'),
      );
      expect(
        completedSource,
        contains('<details open>\n<summary>Toggle محفوظ</summary>'),
      );
      expect(
        completedSource,
        contains('![مرفق](observant-attachment://attachment_1)'),
      );

      // Every successful element edit participates in the same document history.
      var undoCount = 0;
      while (document.undo()) {
        undoCount++;
        await tester.pump();
      }
      expect(undoCount, greaterThanOrEqualTo(5));
      expect(document.state.source, _source);
      expect(document.state.document.source, _source);
      _expectDocumentIntegrity(document);

      var redoCount = 0;
      while (document.redo()) {
        redoCount++;
        await tester.pump();
      }
      expect(redoCount, undoCount);
      expect(document.state.source, completedSource);
      expect(document.state.document.source, completedSource);
      expect(find.byType(NoteMarkdownLiveEditor), findsOneWidget);
    },
  );

  testWidgets(
    'internal link activation resolves the source reference without editing',
    (tester) async {
      final document = NoteMarkdownDocumentController(source: _source);
      final focusNode = FocusNode();
      final opened = <NoteMarkdownReference>[];
      addTearDown(document.dispose);
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _editorHost(document, focusNode, onOpenReference: opened.add),
      );
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('note-markdown-content-field')),
      );
      final textController = field.controller!;
      final labelOffset = textController.text.indexOf('ملاحظة داخلية');
      expect(labelOffset, greaterThanOrEqualTo(0));
      textController.selection = TextSelection.collapsed(
        offset: labelOffset + 2,
      );
      focusNode.requestFocus();
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(opened, hasLength(1));
      expect(opened.single.type, NoteMarkdownReferenceType.note);
      expect(opened.single.targetId, 'page_42');
      expect(document.state.source, _source);
      expect(document.state.revision, 0);
      expect(document.undoDepth, 0);
    },
  );

  test(
    'stale interactive sessions cannot overwrite deleted or adjacent targets',
    () {
      const source = '''# Header

> [!NOTE] Callout
> Body

Tail sentinel.''';
      final controller = NoteMarkdownDocumentController(source: source);
      addTearDown(controller.dispose);

      final callout = controller.state.document.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.callout,
      );
      final session = NoteMarkdownInteractiveHelpers.beginSession(
        state: controller.state,
        node: callout,
      );
      final tailStart = controller.state.source.indexOf('Tail sentinel.');
      controller.apply(
        NoteEditTransaction(
          from: tailStart,
          to: tailStart + 'Tail sentinel.'.length,
          insert: 'Tail changed.',
          expectedRevision: controller.state.revision,
          origin: NoteEditOrigin.typing,
          label: 'edit-adjacent-tail',
        ),
      );
      final afterAdjacentEdit = controller.state.source;
      final historyAfterAdjacentEdit = controller.undoDepth;

      final staleAdjacent = NoteMarkdownInteractiveHelpers.commit(
        controller: controller,
        session: session,
        replacement: '> [!NOTE] Stale overwrite\n> Must not be inserted',
        label: 'stale-callout-after-adjacent-edit',
      );
      expect(staleAdjacent.isApplied, isFalse);
      expect(
        staleAdjacent.error?.code,
        NoteMarkdownInteractiveErrorCode.staleRevision,
      );
      expect(controller.state.source, afterAdjacentEdit);
      expect(controller.undoDepth, historyAfterAdjacentEdit);
      expect(controller.state.document.source, afterAdjacentEdit);

      final deleteController = NoteMarkdownDocumentController(source: source);
      addTearDown(deleteController.dispose);
      final target = deleteController.state.document.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.callout,
      );
      final deletedSession = NoteMarkdownInteractiveHelpers.beginSession(
        state: deleteController.state,
        node: target,
      );
      deleteController.apply(
        NoteEditTransaction(
          from: target.range.start,
          to: target.range.end,
          insert: '',
          expectedRevision: deleteController.state.revision,
          origin: NoteEditOrigin.interactive,
          label: 'delete-callout',
        ),
      );
      final afterDelete = deleteController.state.source;
      final historyAfterDelete = deleteController.undoDepth;

      final staleDeleted = NoteMarkdownInteractiveHelpers.commit(
        controller: deleteController,
        session: deletedSession,
        replacement: '> [!NOTE] Recreated stale target\n> Must not return',
        label: 'stale-callout-after-delete',
      );
      expect(staleDeleted.isApplied, isFalse);
      expect(
        staleDeleted.error?.code,
        NoteMarkdownInteractiveErrorCode.staleRevision,
      );
      expect(deleteController.state.source, afterDelete);
      expect(deleteController.undoDepth, historyAfterDelete);
      expect(deleteController.state.document.source, afterDelete);
    },
  );

  test('invalid structured drafts fail closed without mutating the composite document', () {
    final controller = NoteMarkdownDocumentController(source: _source);
    addTearDown(controller.dispose);
    final before = controller.state;

    final calloutNode = before.document.blocks.singleWhere(
      (node) => node.type == NoteMarkdownNodeType.callout,
    );
    final calloutController = NoteMarkdownCalloutController.fromCurrentNode(
      documentController: controller,
      node: calloutNode,
    );
    expect(
      () => calloutController.update(calloutType: 'invalid type'),
      throwsFormatException,
    );

    const mathValidator = NoteMarkdownMathValidator();
    final invalidMath = mathValidator.validate(r'\frac{');
    expect(invalidMath.status, NoteMarkdownMathValidationStatus.invalid);

    final mermaidNode = before.document.blocks.singleWhere(
      (node) => node.type == NoteMarkdownNodeType.mermaidBlock,
    );
    final mermaidModel = NoteMarkdownMermaidModel.tryFromNode(
      source: before.source,
      revision: before.revision,
      node: mermaidNode,
    )!;
    final mermaidValidator = NoteMarkdownMermaidValidator(
      supportedDiagramTypes: const {'flowchart'},
      syntaxValidator: (_) => false,
    );
    final invalidMermaid = mermaidValidator.validate(mermaidModel);
    expect(invalidMermaid.status, NoteMarkdownMermaidValidationStatus.invalid);
    final unsafeMermaid = mermaidValidator.validateSource(
      'flowchart TD\n  A --> B\n  click A "javascript:alert(1)"',
      range: mermaidModel.sourceRange,
    );
    expect(unsafeMermaid.status, NoteMarkdownMermaidValidationStatus.unsafe);

    expect(controller.state.source, before.source);
    expect(controller.state.document.source, before.source);
    expect(controller.state.revision, before.revision);
    expect(controller.undoDepth, before.undoDepth);
  });

  test('active IME composition blocks an interactive edit atomically', () {
    final controller = NoteMarkdownDocumentController(
      source: '> [!NOTE] Arabic\\n> مرحبا',
    );
    addTearDown(controller.dispose);
    final callout = controller.state.document.blocks.singleWhere(
      (node) => node.type == NoteMarkdownNodeType.callout,
    );
    controller.updateSelection(
      const TextSelection.collapsed(offset: 10),
      composingRange: const TextRange(start: 10, end: 12),
    );
    final before = controller.state;
    final session = NoteMarkdownInteractiveHelpers.beginSession(
      state: before,
      node: callout,
    );

    final result = NoteMarkdownInteractiveHelpers.commit(
      controller: controller,
      session: session,
      replacement: '> [!TIP] Should not apply\\n> Composition must remain',
      label: 'composition-conflict',
    );

    expect(result.isApplied, isFalse);
    expect(
      result.error?.code,
      NoteMarkdownInteractiveErrorCode.compositionActive,
    );
    expect(controller.state.source, before.source);
    expect(controller.state.revision, before.revision);
    expect(controller.state.composingRange, before.composingRange);
    expect(controller.undoDepth, before.undoDepth);
  });

  testWidgets('Phase 4 action controls expose accessible labels', (
    tester,
  ) async {
    final document = NoteMarkdownDocumentController(source: _source);
    final focusNode = FocusNode();
    addTearDown(document.dispose);
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(_editorHost(document, focusNode));

    expect(find.byTooltip('Edit table'), findsOneWidget);
    expect(find.byTooltip('Edit callout'), findsOneWidget);
    expect(find.byTooltip('نسخ الشيفرة'), findsOneWidget);
    expect(find.byTooltip('تغيير لغة الشيفرة'), findsOneWidget);
  });
}
, r'$x^3          .replaceFirst('A --> B', 'A --> C')
          .replaceFirst("print('old');", "print('new');");
      expect(completedSource, expectedSource);
      expect(document.state.document.source, completedSource);
      _expectDocumentIntegrity(document);
      expect(
        completedSource,
        contains('[ملاحظة داخلية](observant://note/page_42)'),
      );
      expect(
        completedSource,
        contains('<details open>\n<summary>Toggle محفوظ</summary>'),
      );
      expect(
        completedSource,
        contains('![مرفق](observant-attachment://attachment_1)'),
      );

      // Every successful element edit participates in the same document history.
      var undoCount = 0;
      while (document.undo()) {
        undoCount++;
        await tester.pump();
      }
      expect(undoCount, greaterThanOrEqualTo(5));
      expect(document.state.source, _source);
      expect(document.state.document.source, _source);
      _expectDocumentIntegrity(document);

      var redoCount = 0;
      while (document.redo()) {
        redoCount++;
        await tester.pump();
      }
      expect(redoCount, undoCount);
      expect(document.state.source, completedSource);
      expect(document.state.document.source, completedSource);
      expect(find.byType(NoteMarkdownLiveEditor), findsOneWidget);
    },
  );

  testWidgets(
    'internal link activation resolves the source reference without editing',
    (tester) async {
      final document = NoteMarkdownDocumentController(source: _source);
      final focusNode = FocusNode();
      final opened = <NoteMarkdownReference>[];
      addTearDown(document.dispose);
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _editorHost(document, focusNode, onOpenReference: opened.add),
      );
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('note-markdown-content-field')),
      );
      final textController = field.controller!;
      final labelOffset = textController.text.indexOf('ملاحظة داخلية');
      expect(labelOffset, greaterThanOrEqualTo(0));
      textController.selection = TextSelection.collapsed(
        offset: labelOffset + 2,
      );
      focusNode.requestFocus();
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(opened, hasLength(1));
      expect(opened.single.type, NoteMarkdownReferenceType.note);
      expect(opened.single.targetId, 'page_42');
      expect(document.state.source, _source);
      expect(document.state.revision, 0);
      expect(document.undoDepth, 0);
    },
  );

  test(
    'stale interactive sessions cannot overwrite deleted or adjacent targets',
    () {
      const source = '''# Header

> [!NOTE] Callout
> Body

Tail sentinel.''';
      final controller = NoteMarkdownDocumentController(source: source);
      addTearDown(controller.dispose);

      final callout = controller.state.document.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.callout,
      );
      final session = NoteMarkdownInteractiveHelpers.beginSession(
        state: controller.state,
        node: callout,
      );
      final tailStart = controller.state.source.indexOf('Tail sentinel.');
      controller.apply(
        NoteEditTransaction(
          from: tailStart,
          to: tailStart + 'Tail sentinel.'.length,
          insert: 'Tail changed.',
          expectedRevision: controller.state.revision,
          origin: NoteEditOrigin.typing,
          label: 'edit-adjacent-tail',
        ),
      );
      final afterAdjacentEdit = controller.state.source;
      final historyAfterAdjacentEdit = controller.undoDepth;

      final staleAdjacent = NoteMarkdownInteractiveHelpers.commit(
        controller: controller,
        session: session,
        replacement: '> [!NOTE] Stale overwrite\n> Must not be inserted',
        label: 'stale-callout-after-adjacent-edit',
      );
      expect(staleAdjacent.isApplied, isFalse);
      expect(
        staleAdjacent.error?.code,
        NoteMarkdownInteractiveErrorCode.staleRevision,
      );
      expect(controller.state.source, afterAdjacentEdit);
      expect(controller.undoDepth, historyAfterAdjacentEdit);
      expect(controller.state.document.source, afterAdjacentEdit);

      final deleteController = NoteMarkdownDocumentController(source: source);
      addTearDown(deleteController.dispose);
      final target = deleteController.state.document.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.callout,
      );
      final deletedSession = NoteMarkdownInteractiveHelpers.beginSession(
        state: deleteController.state,
        node: target,
      );
      deleteController.apply(
        NoteEditTransaction(
          from: target.range.start,
          to: target.range.end,
          insert: '',
          expectedRevision: deleteController.state.revision,
          origin: NoteEditOrigin.interactive,
          label: 'delete-callout',
        ),
      );
      final afterDelete = deleteController.state.source;
      final historyAfterDelete = deleteController.undoDepth;

      final staleDeleted = NoteMarkdownInteractiveHelpers.commit(
        controller: deleteController,
        session: deletedSession,
        replacement: '> [!NOTE] Recreated stale target\n> Must not return',
        label: 'stale-callout-after-delete',
      );
      expect(staleDeleted.isApplied, isFalse);
      expect(
        staleDeleted.error?.code,
        NoteMarkdownInteractiveErrorCode.staleRevision,
      );
      expect(deleteController.state.source, afterDelete);
      expect(deleteController.undoDepth, historyAfterDelete);
      expect(deleteController.state.document.source, afterDelete);
    },
  );

  test('invalid structured drafts fail closed without mutating the composite document', () {
    final controller = NoteMarkdownDocumentController(source: _source);
    addTearDown(controller.dispose);
    final before = controller.state;

    final calloutNode = before.document.blocks.singleWhere(
      (node) => node.type == NoteMarkdownNodeType.callout,
    );
    final calloutController = NoteMarkdownCalloutController.fromCurrentNode(
      documentController: controller,
      node: calloutNode,
    );
    expect(
      () => calloutController.update(calloutType: 'invalid type'),
      throwsFormatException,
    );

    const mathValidator = NoteMarkdownMathValidator();
    final invalidMath = mathValidator.validate(r'\frac{');
    expect(invalidMath.status, NoteMarkdownMathValidationStatus.invalid);

    final mermaidNode = before.document.blocks.singleWhere(
      (node) => node.type == NoteMarkdownNodeType.mermaidBlock,
    );
    final mermaidModel = NoteMarkdownMermaidModel.tryFromNode(
      source: before.source,
      revision: before.revision,
      node: mermaidNode,
    )!;
    final mermaidValidator = NoteMarkdownMermaidValidator(
      supportedDiagramTypes: const {'flowchart'},
      syntaxValidator: (_) => false,
    );
    final invalidMermaid = mermaidValidator.validate(mermaidModel);
    expect(invalidMermaid.status, NoteMarkdownMermaidValidationStatus.invalid);
    final unsafeMermaid = mermaidValidator.validateSource(
      'flowchart TD\n  A --> B\n  click A "javascript:alert(1)"',
      range: mermaidModel.sourceRange,
    );
    expect(unsafeMermaid.status, NoteMarkdownMermaidValidationStatus.unsafe);

    expect(controller.state.source, before.source);
    expect(controller.state.document.source, before.source);
    expect(controller.state.revision, before.revision);
    expect(controller.undoDepth, before.undoDepth);
  });

  test('active IME composition blocks an interactive edit atomically', () {
    final controller = NoteMarkdownDocumentController(
      source: '> [!NOTE] Arabic\\n> مرحبا',
    );
    addTearDown(controller.dispose);
    final callout = controller.state.document.blocks.singleWhere(
      (node) => node.type == NoteMarkdownNodeType.callout,
    );
    controller.updateSelection(
      const TextSelection.collapsed(offset: 10),
      composingRange: const TextRange(start: 10, end: 12),
    );
    final before = controller.state;
    final session = NoteMarkdownInteractiveHelpers.beginSession(
      state: before,
      node: callout,
    );

    final result = NoteMarkdownInteractiveHelpers.commit(
      controller: controller,
      session: session,
      replacement: '> [!TIP] Should not apply\\n> Composition must remain',
      label: 'composition-conflict',
    );

    expect(result.isApplied, isFalse);
    expect(
      result.error?.code,
      NoteMarkdownInteractiveErrorCode.compositionActive,
    );
    expect(controller.state.source, before.source);
    expect(controller.state.revision, before.revision);
    expect(controller.state.composingRange, before.composingRange);
    expect(controller.undoDepth, before.undoDepth);
  });

  testWidgets('Phase 4 action controls expose accessible labels', (
    tester,
  ) async {
    final document = NoteMarkdownDocumentController(source: _source);
    final focusNode = FocusNode();
    addTearDown(document.dispose);
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(_editorHost(document, focusNode));

    expect(find.byTooltip('Edit table'), findsOneWidget);
    expect(find.byTooltip('Edit callout'), findsOneWidget);
    expect(find.byTooltip('نسخ الشيفرة'), findsOneWidget);
    expect(find.byTooltip('تغيير لغة الشيفرة'), findsOneWidget);
  });
}
)
          .replaceFirst(r'\\frac{a}{b}', r'\\frac{c}{d}')
          .replaceFirst('A --> B', 'A --> C')
          .replaceFirst("print('old');", "print('new');");
      expect(completedSource, expectedSource);
      expect(document.state.document.source, completedSource);
      _expectDocumentIntegrity(document);
      expect(
        completedSource,
        contains('[ملاحظة داخلية](observant://note/page_42)'),
      );
      expect(
        completedSource,
        contains('<details open>\n<summary>Toggle محفوظ</summary>'),
      );
      expect(
        completedSource,
        contains('![مرفق](observant-attachment://attachment_1)'),
      );

      // Every successful element edit participates in the same document history.
      var undoCount = 0;
      while (document.undo()) {
        undoCount++;
        await tester.pump();
      }
      expect(undoCount, greaterThanOrEqualTo(5));
      expect(document.state.source, _source);
      expect(document.state.document.source, _source);
      _expectDocumentIntegrity(document);

      var redoCount = 0;
      while (document.redo()) {
        redoCount++;
        await tester.pump();
      }
      expect(redoCount, undoCount);
      expect(document.state.source, completedSource);
      expect(document.state.document.source, completedSource);
      expect(find.byType(NoteMarkdownLiveEditor), findsOneWidget);
    },
  );

  testWidgets(
    'internal link activation resolves the source reference without editing',
    (tester) async {
      final document = NoteMarkdownDocumentController(source: _source);
      final focusNode = FocusNode();
      final opened = <NoteMarkdownReference>[];
      addTearDown(document.dispose);
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _editorHost(document, focusNode, onOpenReference: opened.add),
      );
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('note-markdown-content-field')),
      );
      final textController = field.controller!;
      final labelOffset = textController.text.indexOf('ملاحظة داخلية');
      expect(labelOffset, greaterThanOrEqualTo(0));
      textController.selection = TextSelection.collapsed(
        offset: labelOffset + 2,
      );
      focusNode.requestFocus();
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(opened, hasLength(1));
      expect(opened.single.type, NoteMarkdownReferenceType.note);
      expect(opened.single.targetId, 'page_42');
      expect(document.state.source, _source);
      expect(document.state.revision, 0);
      expect(document.undoDepth, 0);
    },
  );

  test(
    'stale interactive sessions cannot overwrite deleted or adjacent targets',
    () {
      const source = '''# Header

> [!NOTE] Callout
> Body

Tail sentinel.''';
      final controller = NoteMarkdownDocumentController(source: source);
      addTearDown(controller.dispose);

      final callout = controller.state.document.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.callout,
      );
      final session = NoteMarkdownInteractiveHelpers.beginSession(
        state: controller.state,
        node: callout,
      );
      final tailStart = controller.state.source.indexOf('Tail sentinel.');
      controller.apply(
        NoteEditTransaction(
          from: tailStart,
          to: tailStart + 'Tail sentinel.'.length,
          insert: 'Tail changed.',
          expectedRevision: controller.state.revision,
          origin: NoteEditOrigin.typing,
          label: 'edit-adjacent-tail',
        ),
      );
      final afterAdjacentEdit = controller.state.source;
      final historyAfterAdjacentEdit = controller.undoDepth;

      final staleAdjacent = NoteMarkdownInteractiveHelpers.commit(
        controller: controller,
        session: session,
        replacement: '> [!NOTE] Stale overwrite\n> Must not be inserted',
        label: 'stale-callout-after-adjacent-edit',
      );
      expect(staleAdjacent.isApplied, isFalse);
      expect(
        staleAdjacent.error?.code,
        NoteMarkdownInteractiveErrorCode.staleRevision,
      );
      expect(controller.state.source, afterAdjacentEdit);
      expect(controller.undoDepth, historyAfterAdjacentEdit);
      expect(controller.state.document.source, afterAdjacentEdit);

      final deleteController = NoteMarkdownDocumentController(source: source);
      addTearDown(deleteController.dispose);
      final target = deleteController.state.document.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.callout,
      );
      final deletedSession = NoteMarkdownInteractiveHelpers.beginSession(
        state: deleteController.state,
        node: target,
      );
      deleteController.apply(
        NoteEditTransaction(
          from: target.range.start,
          to: target.range.end,
          insert: '',
          expectedRevision: deleteController.state.revision,
          origin: NoteEditOrigin.interactive,
          label: 'delete-callout',
        ),
      );
      final afterDelete = deleteController.state.source;
      final historyAfterDelete = deleteController.undoDepth;

      final staleDeleted = NoteMarkdownInteractiveHelpers.commit(
        controller: deleteController,
        session: deletedSession,
        replacement: '> [!NOTE] Recreated stale target\n> Must not return',
        label: 'stale-callout-after-delete',
      );
      expect(staleDeleted.isApplied, isFalse);
      expect(
        staleDeleted.error?.code,
        NoteMarkdownInteractiveErrorCode.staleRevision,
      );
      expect(deleteController.state.source, afterDelete);
      expect(deleteController.undoDepth, historyAfterDelete);
      expect(deleteController.state.document.source, afterDelete);
    },
  );

  test('invalid structured drafts fail closed without mutating the composite document', () {
    final controller = NoteMarkdownDocumentController(source: _source);
    addTearDown(controller.dispose);
    final before = controller.state;

    final calloutNode = before.document.blocks.singleWhere(
      (node) => node.type == NoteMarkdownNodeType.callout,
    );
    final calloutController = NoteMarkdownCalloutController.fromCurrentNode(
      documentController: controller,
      node: calloutNode,
    );
    expect(
      () => calloutController.update(calloutType: 'invalid type'),
      throwsFormatException,
    );

    const mathValidator = NoteMarkdownMathValidator();
    final invalidMath = mathValidator.validate(r'\frac{');
    expect(invalidMath.status, NoteMarkdownMathValidationStatus.invalid);

    final mermaidNode = before.document.blocks.singleWhere(
      (node) => node.type == NoteMarkdownNodeType.mermaidBlock,
    );
    final mermaidModel = NoteMarkdownMermaidModel.tryFromNode(
      source: before.source,
      revision: before.revision,
      node: mermaidNode,
    )!;
    final mermaidValidator = NoteMarkdownMermaidValidator(
      supportedDiagramTypes: const {'flowchart'},
      syntaxValidator: (_) => false,
    );
    final invalidMermaid = mermaidValidator.validate(mermaidModel);
    expect(invalidMermaid.status, NoteMarkdownMermaidValidationStatus.invalid);
    final unsafeMermaid = mermaidValidator.validateSource(
      'flowchart TD\n  A --> B\n  click A "javascript:alert(1)"',
      range: mermaidModel.sourceRange,
    );
    expect(unsafeMermaid.status, NoteMarkdownMermaidValidationStatus.unsafe);

    expect(controller.state.source, before.source);
    expect(controller.state.document.source, before.source);
    expect(controller.state.revision, before.revision);
    expect(controller.undoDepth, before.undoDepth);
  });

  test('active IME composition blocks an interactive edit atomically', () {
    final controller = NoteMarkdownDocumentController(
      source: '> [!NOTE] Arabic\\n> مرحبا',
    );
    addTearDown(controller.dispose);
    final callout = controller.state.document.blocks.singleWhere(
      (node) => node.type == NoteMarkdownNodeType.callout,
    );
    controller.updateSelection(
      const TextSelection.collapsed(offset: 10),
      composingRange: const TextRange(start: 10, end: 12),
    );
    final before = controller.state;
    final session = NoteMarkdownInteractiveHelpers.beginSession(
      state: before,
      node: callout,
    );

    final result = NoteMarkdownInteractiveHelpers.commit(
      controller: controller,
      session: session,
      replacement: '> [!TIP] Should not apply\\n> Composition must remain',
      label: 'composition-conflict',
    );

    expect(result.isApplied, isFalse);
    expect(
      result.error?.code,
      NoteMarkdownInteractiveErrorCode.compositionActive,
    );
    expect(controller.state.source, before.source);
    expect(controller.state.revision, before.revision);
    expect(controller.state.composingRange, before.composingRange);
    expect(controller.undoDepth, before.undoDepth);
  });

  testWidgets('Phase 4 action controls expose accessible labels', (
    tester,
  ) async {
    final document = NoteMarkdownDocumentController(source: _source);
    final focusNode = FocusNode();
    addTearDown(document.dispose);
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(_editorHost(document, focusNode));

    expect(find.byTooltip('Edit table'), findsOneWidget);
    expect(find.byTooltip('Edit callout'), findsOneWidget);
    expect(find.byTooltip('نسخ الشيفرة'), findsOneWidget);
    expect(find.byTooltip('تغيير لغة الشيفرة'), findsOneWidget);
  });
}
