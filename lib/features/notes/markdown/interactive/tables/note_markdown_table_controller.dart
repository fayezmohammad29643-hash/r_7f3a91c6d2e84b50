import 'package:flutter/services.dart';

import '../../editor/note_markdown_document_controller.dart';
import '../../note_markdown_ast.dart';
import '../core/note_markdown_interactive_edit_result.dart';
import '../core/note_markdown_interactive_error.dart';
import '../core/note_markdown_interactive_helpers.dart';
import '../core/note_markdown_interactive_session.dart';
import 'note_markdown_table_model.dart';
import 'note_markdown_table_operations.dart';
import 'note_markdown_table_parser.dart';

class NoteMarkdownTableController {
  NoteMarkdownTableController({
    required this.documentController,
    this.parser = const NoteMarkdownTableParser(),
  });

  final NoteMarkdownDocumentController documentController;
  final NoteMarkdownTableParser parser;

  NoteMarkdownTableModel? resolve(NoteMarkdownNode table) {
    final result = parser.parse(documentController.state.document, table);
    return result.isSuccess ? result.model : null;
  }

  bool selectCell(NoteMarkdownTableModel model, {required int row, required int column}) {
    if (documentController.state.source != model.source ||
        row < 0 || row >= model.rowCount ||
        column < 0 || column >= model.columnCount) return false;
    final range = model.rows[row].cells[column].sourceRange;
    documentController.updateSelection(
      TextSelection(baseOffset: range.start, extentOffset: range.end),
    );
    return true;
  }

  NoteMarkdownInteractiveEditResult replaceCell(
    NoteMarkdownNode table,
    NoteMarkdownTableModel model, {
    required int row,
    required int column,
    required String replacement,
  }) {
    if (!_isCurrent(model)) return _staleResult();
    if (row < 0 || row >= model.rowCount ||
        column < 0 || column >= model.columnCount) {
      return _unsupported('The selected table cell no longer exists.');
    }
    final cell = model.rows[row].cells[column];
    return NoteMarkdownInteractiveHelpers.commit(
      controller: documentController,
      session: _begin(table),
      range: cell.sourceRange,
      expectedSource: cell.source,
      replacement: replacement,
      selectionAfter: TextSelection.collapsed(
        offset: cell.sourceRange.start + replacement.length,
      ),
      label: 'edit table cell',
    );
  }

  NoteMarkdownInteractiveEditResult addRow(
    NoteMarkdownNode table,
    NoteMarkdownTableModel model, {
    required int afterRow,
  }) => _replaceTable(
    table, model,
    NoteMarkdownTableOperations.addRow(model, afterRow: afterRow),
    'add table row',
  );

  NoteMarkdownInteractiveEditResult deleteRow(
    NoteMarkdownNode table,
    NoteMarkdownTableModel model, {
    required int row,
  }) => _replaceTable(
    table, model,
    NoteMarkdownTableOperations.deleteRow(model, row: row),
    'delete table row',
  );

  NoteMarkdownInteractiveEditResult addColumn(
    NoteMarkdownNode table,
    NoteMarkdownTableModel model, {
    required int afterColumn,
  }) => _replaceTable(
    table, model,
    NoteMarkdownTableOperations.addColumn(model, afterColumn: afterColumn),
    'add table column',
  );

  NoteMarkdownInteractiveEditResult deleteColumn(
    NoteMarkdownNode table,
    NoteMarkdownTableModel model, {
    required int column,
  }) => _replaceTable(
    table, model,
    NoteMarkdownTableOperations.deleteColumn(model, column: column),
    'delete table column',
  );

  NoteMarkdownInteractiveEditResult setColumnAlignment(
    NoteMarkdownNode table,
    NoteMarkdownTableModel model, {
    required int column,
    required NoteMarkdownTableAlignment alignment,
  }) => _replaceTable(
    table, model,
    NoteMarkdownTableOperations.setColumnAlignment(
      model, column: column, alignment: alignment,
    ),
    'change table column alignment',
  );

  NoteMarkdownInteractiveSession _begin(NoteMarkdownNode table) =>
      NoteMarkdownInteractiveHelpers.beginSession(
        state: documentController.state,
        node: table,
      );

  NoteMarkdownInteractiveEditResult _replaceTable(
    NoteMarkdownNode table,
    NoteMarkdownTableModel model,
    String replacement,
    String label,
  ) {
    if (!_isCurrent(model)) return _staleResult();
    final range = model.sourceRange;
    return NoteMarkdownInteractiveHelpers.commit(
      controller: documentController,
      session: _begin(table),
      range: range,
      expectedSource: model.source.substring(range.start, range.end),
      replacement: replacement,
      selectionAfter: TextSelection.collapsed(
        offset: range.start + replacement.length,
      ),
      label: label,
    );
  }

  bool _isCurrent(NoteMarkdownTableModel model) =>
      documentController.state.source == model.source &&
      model.sourceRange.end <= documentController.state.source.length;

  NoteMarkdownInteractiveEditResult _staleResult() =>
      NoteMarkdownInteractiveEditResult.rejected(
        NoteMarkdownInteractiveError(
          code: NoteMarkdownInteractiveErrorCode.staleRevision,
          message: 'The table belongs to an older document revision.',
          actualRevision: documentController.state.revision,
        ),
      );

  NoteMarkdownInteractiveEditResult _unsupported(String message) =>
      NoteMarkdownInteractiveEditResult.rejected(
        NoteMarkdownInteractiveError(
          code: NoteMarkdownInteractiveErrorCode.unsupported,
          message: message,
        ),
      );
}
