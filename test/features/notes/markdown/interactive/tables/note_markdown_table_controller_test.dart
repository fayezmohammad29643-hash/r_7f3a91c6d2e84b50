import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/core/note_markdown_interactive_edit_result.dart';
import 'package:observant/features/notes/markdown/interactive/tables/note_markdown_editable_table.dart';
import 'package:observant/features/notes/markdown/interactive/tables/note_markdown_table_controller.dart';
import 'package:observant/features/notes/markdown/interactive/tables/note_markdown_table_model.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';

void main() {
  const source = 'before\n| Name | Value |\n| --- | ---: |\n| A | 1 |\n\nafter';
  late NoteMarkdownDocumentController document;
  late NoteMarkdownTableController tables;

  setUp(() {
    document = NoteMarkdownDocumentController(
      source: source,
      selection: const TextSelection.collapsed(offset: 0),
    );
    tables = NoteMarkdownTableController(documentController: document);
  });

  tearDown(() => document.dispose());

  NoteMarkdownNode currentTable() => document.state.document.blocks.singleWhere(
    (node) => node.type == NoteMarkdownNodeType.table,
  );

  NoteMarkdownTableModel currentModel() => tables.resolve(currentTable())!;

  testWidgets(
    'interactive table expands, selects mapped cells and applies row actions',
    (tester) async {
      final tableDocument = NoteMarkdownDocumentController(
        source: '| Name | Value |\n| --- | --- |\n| A | 1 |',
      );
      addTearDown(tableDocument.dispose);
      final tableController = NoteMarkdownTableController(
        documentController: tableDocument,
      );
      final tableNode = tableDocument.state.document.blocks.single;
      final tableModel = tableController.resolve(tableNode)!;
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);
      var documentChanged = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                NoteMarkdownEditableTable(
                  table: tableNode,
                  model: tableModel,
                  tableController: tableController,
                  documentController: tableDocument,
                  documentFocusNode: focusNode,
                  onDocumentChanged: () => documentChanged = true,
                ),
                TextField(focusNode: focusNode),
              ],
            ),
          ),
        ),
      );

      expect(find.byType(Table), findsNothing);
      await tester.tap(find.byTooltip('Edit table'));
      await tester.pump();
      expect(find.byType(Table), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('interactive-table-cell-1-1')),
      );
      await tester.pump();
      final selectedCell = tableModel.rows[1].cells[1].sourceRange;
      expect(tableDocument.state.selection.start, selectedCell.start);
      expect(tableDocument.state.selection.end, selectedCell.end);
      expect(focusNode.hasFocus, isTrue);

      await tester.tap(find.text('Add row below'));
      await tester.pump();
      expect(tableDocument.state.source, contains('|  |  |'));
      expect(documentChanged, isTrue);
    },
  );

  test('cell replacement is a single revision-bound transaction', () {
    final result = tables.replaceCell(
      currentTable(),
      currentModel(),
      row: 1,
      column: 1,
      replacement: '٢',
    );

    expect(result.isApplied, isTrue);
    expect(document.state.source, contains('| A | ٢ |'));
    expect(document.state.lastTransaction?.label, 'edit table cell');
    expect(document.undoDepth, 1);
    expect(document.state.selection.extentOffset, greaterThan(0));
  });

  test('row and column operations preserve content outside the table', () {
    expect(
      tables.addRow(currentTable(), currentModel(), afterRow: 1).isApplied,
      isTrue,
    );
    expect(document.state.source.startsWith('before\n'), isTrue);
    expect(document.state.source.endsWith('\nafter'), isTrue);
    expect(document.state.source, contains('| A | 1 |'));
    expect(document.state.source, contains('|  |  |'));

    expect(
      tables
          .addColumn(currentTable(), currentModel(), afterColumn: 0)
          .isApplied,
      isTrue,
    );
    expect(document.state.source, contains('| Name |  | Value |'));
    expect(document.state.source, contains('| --- | --- | ---: |'));
  });

  test('rows can be inserted before and after the active body row', () {
    expect(
      tables
          .addRowBefore(currentTable(), currentModel(), beforeRow: 1)
          .isApplied,
      isTrue,
    );
    expect(document.state.source, contains('|  |  |\n| A | 1 |'));
    expect(
      tables.addRow(currentTable(), currentModel(), afterRow: 2).isApplied,
      isTrue,
    );
    expect(document.state.source, contains('|  |  |\n| A | 1 |\n|  |  |'));
  });

  test('Tab and Shift+Tab move selection between source-mapped cells', () {
    final current = currentModel();
    expect(tables.selectCell(current, row: 1, column: 0), isTrue);
    expect(tables.moveSelection(backwards: false), isTrue);
    final secondCell = currentModel().rows[1].cells[1].sourceRange;
    expect(document.state.selection.start, secondCell.start);
    expect(document.state.selection.end, secondCell.end);
    expect(tables.moveSelection(backwards: true), isTrue);
    final firstCell = currentModel().rows[1].cells[0].sourceRange;
    expect(document.state.selection.start, firstCell.start);
    expect(document.state.selection.end, firstCell.end);
  });

  test('deleting body rows and columns preserves the remaining table', () {
    final deletionDocument = NoteMarkdownDocumentController(
      source: 'before\n| Name | Value |\n| --- | ---: |\n| A | 1 |\n| B | 2 |\n\nafter',
    );
    addTearDown(deletionDocument.dispose);
    final controller = NoteMarkdownTableController(
      documentController: deletionDocument,
    );
    NoteMarkdownNode tableNode() => deletionDocument.state.document.blocks
        .singleWhere((node) => node.type == NoteMarkdownNodeType.table);

    expect(
      controller
          .deleteRow(tableNode(), controller.resolve(tableNode())!, row: 1)
          .isApplied,
      isTrue,
    );
    expect(deletionDocument.state.source, isNot(contains('| A | 1 |')));
    expect(deletionDocument.state.source, contains('| B | 2 |'));

    final currentTable = tableNode();
    final currentModel = controller.resolve(currentTable)!;
    expect(
      controller.deleteColumn(currentTable, currentModel, column: 1).isApplied,
      isTrue,
    );
    expect(deletionDocument.state.source, contains('| Name |\n| --- |\n| B |'));
    expect(deletionDocument.state.source, startsWith('before\n'));
    expect(deletionDocument.state.source, endsWith('\n\nafter'));
  });

  test('column alignment updates the selected separator column', () {
    final result = tables.setColumnAlignment(
      currentTable(),
      currentModel(),
      column: 0,
      alignment: NoteMarkdownTableAlignment.center,
    );

    expect(result.isApplied, isTrue);
    expect(document.state.source, contains('| :---: | ---: |'));
    expect(document.state.source, contains('| A | 1 |'));
  });

  test('deleting the last column is rejected without source mutation', () {
    final oneColumn = NoteMarkdownDocumentController(
      source: '| Only |\n| --- |\n| value |',
    );
    addTearDown(oneColumn.dispose);
    final tableController = NoteMarkdownTableController(
      documentController: oneColumn,
    );
    final node = oneColumn.state.document.blocks.single;
    final before = oneColumn.state.source;

    expect(
      () => tableController.deleteColumn(
        node,
        tableController.resolve(node)!,
        column: 0,
      ),
      throwsStateError,
    );
    expect(oneColumn.state.source, before);
  });

  test('undo and redo restore structural operations exactly', () {
    final original = document.state.source;
    expect(
      tables.addRow(currentTable(), currentModel(), afterRow: 1).isApplied,
      isTrue,
    );
    final edited = document.state.source;

    expect(document.undo(), isTrue);
    expect(document.state.source, original);
    expect(document.redo(), isTrue);
    expect(document.state.source, edited);
  });

  test('cancel restores source and history', () {
    document.apply(
      NoteEditTransaction(
        from: 0,
        to: 0,
        insert: 'prior ',
        expectedRevision: document.state.revision,
      ),
    );
    expect(document.undo(), isTrue);
    final original = document.state.source;
    final undoDepth = document.undoDepth;
    final redoDepth = document.redoDepth;
    final checkpoint = document.createCheckpoint();

    document.apply(
      NoteEditTransaction(
        from: 0,
        to: 0,
        insert: 'temporary ',
        expectedRevision: document.state.revision,
      ),
    );
    document.apply(
      NoteEditTransaction(
        from: 0,
        to: 0,
        insert: 'draft ',
        expectedRevision: document.state.revision,
      ),
    );
    expect(document.state.source, isNot(original));

    document.rollbackToCheckpoint(checkpoint);

    expect(document.state.source, original);
    expect(document.undoDepth, undoDepth);
    expect(document.redoDepth, redoDepth);
    expect(document.redo(), isTrue);
    expect(document.state.source, startsWith('prior '));
  });

  test('checkpoint restores history after source revert', () {
    final original = document.state.source;
    final undoDepth = document.undoDepth;
    final redoDepth = document.redoDepth;
    final checkpoint = document.createCheckpoint();

    document.apply(
      NoteEditTransaction(
        from: 0,
        to: 0,
        insert: 'temporary ',
        expectedRevision: document.state.revision,
      ),
    );
    expect(document.undo(), isTrue);
    expect(document.state.source, original);
    expect(document.redoDepth, redoDepth + 1);

    document.rollbackToCheckpoint(checkpoint);

    expect(document.state.source, original);
    expect(document.undoDepth, undoDepth);
    expect(document.redoDepth, redoDepth);
  });

  test('cell serializer safely retains pipes, code spans and line breaks', () {
    final original = document.state.source;
    final slash = String.fromCharCode(92);
    const codeSpan = '`x|y`';
    final replacement = 'left | right\nمرحبا $codeSpan';
    final result = tables.replaceCell(
      currentTable(),
      currentModel(),
      row: 1,
      column: 1,
      replacement: replacement,
    );

    expect(result.isApplied, isTrue);
    final serializedCell = 'left ${slash}| right<br>مرحبا $codeSpan';
    expect(document.state.source, contains(serializedCell));

    final modelAfterEdit = currentModel();
    expect(modelAfterEdit.rowCount, 2);
    expect(modelAfterEdit.columnCount, 2);
    expect(modelAfterEdit.rows[1].cells[1].source, serializedCell);
    expect(
      modelAfterEdit.rows[1].cells[1].node.children.any(
        (node) => node.type == NoteMarkdownNodeType.hardBreak,
      ),
      isTrue,
    );

    expect(document.undo(), isTrue);
    expect(document.state.source, original);
    expect(document.redo(), isTrue);
    expect(document.state.source, contains(serializedCell));
  });
  test('unified text edits serialize the active cell and map the caret', () {
    final original = document.state.source;
    final model = currentModel();
    expect(tables.selectCell(model, row: 1, column: 1), isTrue);
    final previousValue = TextEditingValue(
      text: document.state.source,
      selection: document.state.selection,
    );
    const replacement = 'left | right\nمرحبا 👋 `code|span`';
    final rawNextSource = previousValue.text.replaceRange(
      previousValue.selection.start,
      previousValue.selection.end,
      replacement,
    );
    final rawNextValue = TextEditingValue(
      text: rawNextSource,
      selection: TextSelection.collapsed(
        offset: previousValue.selection.start + replacement.length,
      ),
    );

    final serializedValue = tables.serializeCellTextEditingValue(
      previousValue: previousValue,
      nextValue: rawNextValue,
    );

    expect(serializedValue, isNotNull);
    final normalizedValue = serializedValue!;
    final expectedCell =
        'left ${String.fromCharCode(92)}| right<br>'
        'مرحبا 👋 `code|span`';
    expect(normalizedValue.text, contains(expectedCell));
    final currentCell = currentModel().rows[1].cells[1].sourceRange;
    expect(
      normalizedValue.selection.extentOffset,
      currentCell.start + expectedCell.length,
    );

    document.applyTextEditingValue(normalizedValue);
    expect(document.state.source, contains(expectedCell));
    expect(document.state.source.startsWith('before\n'), isTrue);
    expect(document.state.source.endsWith('\nafter'), isTrue);
    expect(currentModel().rowCount, 2);
    expect(currentModel().columnCount, 2);

    expect(document.undo(), isTrue);
    expect(document.state.source, original);
    expect(document.redo(), isTrue);
    expect(document.state.source, contains(expectedCell));
  });

  test(
    'cell input serialization defers IME composition and outside-cell edits',
    () {
      final model = currentModel();
      expect(tables.selectCell(model, row: 1, column: 1), isTrue);
      final previousValue = TextEditingValue(
        text: document.state.source,
        selection: document.state.selection,
      );
      const replacement = '|';
      final rawText = previousValue.text.replaceRange(
        previousValue.selection.start,
        previousValue.selection.end,
        replacement,
      );
      final composingValue = TextEditingValue(
        text: rawText,
        selection: TextSelection.collapsed(
          offset: previousValue.selection.start + 1,
        ),
        composing: TextRange(
          start: previousValue.selection.start,
          end: previousValue.selection.start + 1,
        ),
      );
      expect(
        tables.serializeCellTextEditingValue(
          previousValue: previousValue,
          nextValue: composingValue,
        ),
        isNull,
      );

      document.updateSelection(const TextSelection.collapsed(offset: 0));
      final outsidePrevious = TextEditingValue(
        text: document.state.source,
        selection: document.state.selection,
      );
      final outsideNext = TextEditingValue(
        text: 'prefix ${outsidePrevious.text}',
        selection: const TextSelection.collapsed(offset: 7),
      );
      expect(
        tables.serializeCellTextEditingValue(
          previousValue: outsidePrevious,
          nextValue: outsideNext,
        ),
        isNull,
      );
    },
  );

  test('structural serialization preserves CRLF and original cell syntax', () {
    const crlfSource =
        'before\r\n'
        '| الاسم | الوصف |\r\n'
        '| :--- | :---: |\r\n'
        r'| قيمة\|أ | `x|y` |'
        '\r\n'
        '\r\n'
        'after';
    final crlfDocument = NoteMarkdownDocumentController(source: crlfSource);
    addTearDown(crlfDocument.dispose);
    final controller = NoteMarkdownTableController(
      documentController: crlfDocument,
    );
    NoteMarkdownNode node() => crlfDocument.state.document.blocks.singleWhere(
      (item) => item.type == NoteMarkdownNodeType.table,
    );
    final table = node();
    final model = controller.resolve(table)!;

    final result = controller.addRow(table, model, afterRow: 1);

    expect(result.isApplied, isTrue);
    final updated = crlfDocument.state.source;
    expect(updated, contains(r'قيمة\|أ'));
    expect(updated, contains(r'`x|y`'));
    expect(updated, contains('\r\n|  |  |'));
    expect(updated.replaceAll('\r\n', ''), isNot(contains('\n')));
    expect(updated.startsWith('before\r\n'), isTrue);
    expect(updated.endsWith('\r\n\r\nafter'), isTrue);
  });

  test('repeated cell edits create ordered shared undo and redo entries', () {
    final original = document.state.source;
    expect(
      tables
          .replaceCell(
            currentTable(),
            currentModel(),
            row: 1,
            column: 1,
            replacement: '2',
          )
          .isApplied,
      isTrue,
    );
    final firstEdit = document.state.source;
    expect(
      tables
          .replaceCell(
            currentTable(),
            currentModel(),
            row: 1,
            column: 1,
            replacement: '3',
          )
          .isApplied,
      isTrue,
    );
    final secondEdit = document.state.source;

    expect(document.undo(), isTrue);
    expect(document.state.source, firstEdit);
    expect(document.undo(), isTrue);
    expect(document.state.source, original);
    expect(document.redo(), isTrue);
    expect(document.state.source, firstEdit);
    expect(document.redo(), isTrue);
    expect(document.state.source, secondEdit);
  });

  test('every table operation participates in document undo and redo', () {
    final operations = <String, NoteMarkdownInteractiveEditResult Function()>{
      'cell replacement': () => tables.replaceCell(
        currentTable(),
        currentModel(),
        row: 1,
        column: 1,
        replacement: '9',
      ),
      'row insertion after': () =>
          tables.addRow(currentTable(), currentModel(), afterRow: 1),
      'row insertion before': () =>
          tables.addRowBefore(currentTable(), currentModel(), beforeRow: 1),
      'row deletion': () =>
          tables.deleteRow(currentTable(), currentModel(), row: 1),
      'column insertion': () =>
          tables.addColumn(currentTable(), currentModel(), afterColumn: 0),
      'column deletion': () =>
          tables.deleteColumn(currentTable(), currentModel(), column: 1),
      'column alignment': () => tables.setColumnAlignment(
        currentTable(),
        currentModel(),
        column: 0,
        alignment: NoteMarkdownTableAlignment.center,
      ),
    };

    for (final entry in operations.entries) {
      final original = document.state.source;
      final result = entry.value();
      expect(result.isApplied, isTrue, reason: entry.key);
      final edited = document.state.source;
      expect(edited, isNot(original), reason: entry.key);

      expect(document.undo(), isTrue, reason: entry.key);
      expect(document.state.source, original, reason: entry.key);
      expect(document.redo(), isTrue, reason: entry.key);
      expect(document.state.source, edited, reason: entry.key);

      expect(document.undo(), isTrue, reason: entry.key);
    }
  });

  test('table changes leave long-document neighbours byte-for-byte intact', () {
    final prefix = [
      '# Long document',
      for (var index = 0; index < 120; index++)
        'Paragraph $index contains Arabic مرحباً and mixed content.',
      '',
    ].join('\n');
    const tableSource = '| Item | Value |\n| --- | ---: |\n| A | 1 |';
    const suffix =
        '\n\n> [!NOTE] Keep this callout\n'
        '> Neighbouring content must remain unchanged.\n\n'
        '![attachment](observant-attachment://attachment-123)\n\n'
        '<details>\n<summary>Keep toggle</summary>\n'
        'Toggle body must remain intact.\n</details>';
    final source = '$prefix$tableSource$suffix';
    final longDocument = NoteMarkdownDocumentController(source: source);
    addTearDown(longDocument.dispose);
    final controller = NoteMarkdownTableController(
      documentController: longDocument,
    );
    NoteMarkdownNode node() => longDocument.state.document.blocks.singleWhere(
      (item) => item.type == NoteMarkdownNodeType.table,
    );
    final table = node();
    final model = controller.resolve(table)!;
    final prefixBefore = source.substring(0, model.sourceRange.start);
    final suffixBefore = source.substring(model.sourceRange.end);

    final result = controller.addColumn(table, model, afterColumn: 0);

    expect(result.isApplied, isTrue);
    final updated = longDocument.state.source;
    final updatedTable = controller.resolve(node())!;
    expect(updated.substring(0, updatedTable.sourceRange.start), prefixBefore);
    expect(updated.substring(updatedTable.sourceRange.end), suffixBefore);
    expect(updated, contains('Paragraph 119'));
    expect(updated, contains('observant-attachment://attachment-123'));
    expect(updated, contains('<summary>Keep toggle</summary>'));
  });

  test('stale table models cannot overwrite a newer document revision', () {
    final oldNode = currentTable();
    final oldModel = currentModel();
    document.apply(
      NoteEditTransaction(
        from: 0,
        to: 0,
        insert: 'new ',
        expectedRevision: document.state.revision,
      ),
    );

    final result = tables.replaceCell(
      oldNode,
      oldModel,
      row: 1,
      column: 1,
      replacement: 'unsafe',
    );

    expect(result.isApplied, isFalse);
    expect(document.state.source, startsWith('new before'));
  });
}
