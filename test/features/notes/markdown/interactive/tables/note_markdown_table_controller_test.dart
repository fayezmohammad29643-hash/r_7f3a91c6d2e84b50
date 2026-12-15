import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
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
