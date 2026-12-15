import 'package:characters/characters.dart';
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
import 'note_markdown_table_serializer.dart';

class NoteMarkdownTableController {
  NoteMarkdownTableController({
    required this.documentController,
    this.parser = const NoteMarkdownTableParser(),
    this.serializer = const NoteMarkdownTableSerializer(),
  });

  final NoteMarkdownDocumentController documentController;
  final NoteMarkdownTableParser parser;
  final NoteMarkdownTableSerializer serializer;

  NoteMarkdownTableModel? resolve(NoteMarkdownNode table) {
    final result = parser.parse(documentController.state.document, table);
    return result.isSuccess ? result.model : null;
  }

  bool selectCell(
    NoteMarkdownTableModel model, {
    required int row,
    required int column,
  }) {
    if (documentController.state.source != model.source ||
        row < 0 ||
        row >= model.rowCount ||
        column < 0 ||
        column >= model.columnCount) {
      return false;
    }
    final cell = model.rows[row].cells[column];
    if (model.sourceKind == NoteMarkdownTableSourceKind.html &&
        cell.sourceRange == cell.node.range) {
      return false;
    }
    final range = cell.sourceRange;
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
    if (row < 0 ||
        row >= model.rowCount ||
        column < 0 ||
        column >= model.columnCount) {
      return _unsupported('The selected table cell no longer exists.');
    }
    final cell = model.rows[row].cells[column];
    if (model.sourceKind == NoteMarkdownTableSourceKind.html &&
        cell.sourceRange == cell.node.range) {
      return _unsupported(
        'This HTML cell has no safe content-only source range.',
      );
    }
    final serializedReplacement =
        model.sourceKind == NoteMarkdownTableSourceKind.markdown
        ? serializer.serializeCellContent(replacement)
        : replacement;
    return NoteMarkdownInteractiveHelpers.commit(
      controller: documentController,
      session: _begin(table),
      range: cell.sourceRange,
      expectedSource: cell.source,
      replacement: serializedReplacement,
      selectionAfter: TextSelection.collapsed(
        offset: cell.sourceRange.start + serializedReplacement.length,
      ),
      label: 'edit table cell',
    );
  }

  NoteMarkdownInteractiveEditResult addRow(
    NoteMarkdownNode table,
    NoteMarkdownTableModel model, {
    required int afterRow,
  }) => _replaceTable(
    table,
    model,
    NoteMarkdownTableOperations.addRow(model, afterRow: afterRow),
    'add table row',
  );

  NoteMarkdownInteractiveEditResult addRowBefore(
    NoteMarkdownNode table,
    NoteMarkdownTableModel model, {
    required int beforeRow,
  }) => _replaceTable(
    table,
    model,
    NoteMarkdownTableOperations.addRowBefore(model, beforeRow: beforeRow),
    'add table row before',
  );

  NoteMarkdownInteractiveEditResult deleteRow(
    NoteMarkdownNode table,
    NoteMarkdownTableModel model, {
    required int row,
  }) => _replaceTable(
    table,
    model,
    NoteMarkdownTableOperations.deleteRow(model, row: row),
    'delete table row',
  );

  NoteMarkdownInteractiveEditResult addColumn(
    NoteMarkdownNode table,
    NoteMarkdownTableModel model, {
    required int afterColumn,
  }) => _replaceTable(
    table,
    model,
    NoteMarkdownTableOperations.addColumn(model, afterColumn: afterColumn),
    'add table column',
  );

  NoteMarkdownInteractiveEditResult deleteColumn(
    NoteMarkdownNode table,
    NoteMarkdownTableModel model, {
    required int column,
  }) => _replaceTable(
    table,
    model,
    NoteMarkdownTableOperations.deleteColumn(model, column: column),
    'delete table column',
  );

  NoteMarkdownInteractiveEditResult setColumnAlignment(
    NoteMarkdownNode table,
    NoteMarkdownTableModel model, {
    required int column,
    required NoteMarkdownTableAlignment alignment,
  }) => _replaceTable(
    table,
    model,
    NoteMarkdownTableOperations.setColumnAlignment(
      model,
      column: column,
      alignment: alignment,
    ),
    'change table column alignment',
  );

  /// Normalizes text entered through the unified document TextField when
  /// the complete edit is contained in the currently selected Markdown cell.
  ///
  /// This keeps the one TextField and its IME/history behavior while ensuring
  /// literal pipes and pasted newlines remain inside the selected cell. A null
  /// result means the edit is outside a pipe-table cell or is still composing.
  TextEditingValue? serializeCellTextEditingValue({
    required TextEditingValue previousValue,
    required TextEditingValue nextValue,
  }) {
    final state = documentController.state;
    if (state.source != previousValue.text ||
        previousValue.text == nextValue.text ||
        !previousValue.selection.isValid ||
        !nextValue.selection.isValid ||
        _hasComposition(previousValue.composing) ||
        _hasComposition(nextValue.composing) ||
        _hasComposition(state.composingRange)) {
      return null;
    }

    final active = _cellAtSelection(previousValue.selection);
    if (active == null ||
        active.model.sourceKind != NoteMarkdownTableSourceKind.markdown) {
      return null;
    }
    final range = active.cell.sourceRange;
    if (previousValue.selection.start < range.start ||
        previousValue.selection.end > range.end) {
      return null;
    }

    final edit = _minimalEdit(previousValue.text, nextValue.text);
    if (edit.from < range.start || edit.to > range.end) return null;

    final replacement = nextValue.text.substring(edit.newFrom, edit.newTo);
    final nextCellSource = active.cell.source.replaceRange(
      edit.from - range.start,
      edit.to - range.start,
      replacement,
    );
    final serialized = serializer.serializeCellContentWithOffsets(
      nextCellSource,
    );
    if (serialized.source == nextCellSource) return null;

    final nextSource = previousValue.text.replaceRange(
      range.start,
      range.end,
      serialized.source,
    );
    final nextCellEnd = range.start + nextCellSource.length;
    if (nextValue.selection.start < range.start ||
        nextValue.selection.end > nextCellEnd) {
      return null;
    }

    final selection = TextSelection(
      baseOffset:
          range.start +
          serialized.mapOffset(nextValue.selection.baseOffset - range.start),
      extentOffset:
          range.start +
          serialized.mapOffset(nextValue.selection.extentOffset - range.start),
      affinity: nextValue.selection.affinity,
      isDirectional: nextValue.selection.isDirectional,
    );
    return TextEditingValue(
      text: nextSource,
      selection: selection,
      composing: TextRange.empty,
    );
  }

  bool get hasSelectedCell => _activeCell() != null;

  bool moveSelection({required bool backwards}) {
    final active = _activeCell();
    if (active == null) return false;
    final count = active.model.rowCount * active.model.columnCount;
    final current = active.row * active.model.columnCount + active.column;
    final next = current + (backwards ? -1 : 1);
    if (next < 0 || next >= count) return false;
    return selectCell(
      active.model,
      row: next ~/ active.model.columnCount,
      column: next % active.model.columnCount,
    );
  }

  ({NoteMarkdownTableModel model, int row, int column})? _activeCell() {
    final state = documentController.state;
    final selection = state.selection;
    ({NoteMarkdownTableModel model, int row, int column})? found;
    void visit(List<NoteMarkdownNode> nodes) {
      for (final node in nodes) {
        if (found != null) return;
        if (node.type == NoteMarkdownNodeType.table) {
          final model = resolve(node);
          if (model != null) {
            for (var row = 0; row < model.rowCount; row++) {
              for (var column = 0; column < model.columnCount; column++) {
                final range = model.rows[row].cells[column].sourceRange;
                final matches = selection.isCollapsed
                    ? selection.extentOffset >= range.start &&
                          selection.extentOffset <= range.end
                    : selection.start < range.end &&
                          selection.end > range.start;
                if (matches) {
                  found = (model: model, row: row, column: column);
                  return;
                }
              }
            }
          }
        }
        visit(node.children);
      }
    }

    visit(state.document.blocks);
    return found;
  }

  ({NoteMarkdownTableModel model, NoteMarkdownTableCellModel cell})?
  _cellAtSelection(TextSelection selection) {
    ({NoteMarkdownTableModel model, NoteMarkdownTableCellModel cell})? found;
    void visit(List<NoteMarkdownNode> nodes) {
      for (final node in nodes) {
        if (found != null) return;
        if (node.type == NoteMarkdownNodeType.table) {
          final model = resolve(node);
          if (model != null) {
            for (final row in model.rows) {
              for (final cell in row.cells) {
                final range = cell.sourceRange;
                final matches = selection.isCollapsed
                    ? selection.extentOffset >= range.start &&
                          selection.extentOffset <= range.end
                    : selection.start >= range.start &&
                          selection.end <= range.end;
                if (matches) {
                  found = (model: model, cell: cell);
                  return;
                }
              }
            }
          }
        }
        visit(node.children);
      }
    }

    visit(documentController.state.document.blocks);
    return found;
  }

  _NoteMarkdownTableTextEdit _minimalEdit(String oldSource, String newSource) {
    final oldClusters = oldSource.characters.toList(growable: false);
    final newClusters = newSource.characters.toList(growable: false);
    var prefix = 0;
    while (prefix < oldClusters.length &&
        prefix < newClusters.length &&
        oldClusters[prefix] == newClusters[prefix]) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < oldClusters.length - prefix &&
        suffix < newClusters.length - prefix &&
        oldClusters[oldClusters.length - suffix - 1] ==
            newClusters[newClusters.length - suffix - 1]) {
      suffix++;
    }

    int clusterOffset(List<String> clusters, int count) {
      var offset = 0;
      for (var index = 0; index < count; index++) {
        offset += clusters[index].length;
      }
      return offset;
    }

    return _NoteMarkdownTableTextEdit(
      from: clusterOffset(oldClusters, prefix),
      to: clusterOffset(oldClusters, oldClusters.length - suffix),
      newFrom: clusterOffset(newClusters, prefix),
      newTo: clusterOffset(newClusters, newClusters.length - suffix),
    );
  }

  bool _hasComposition(TextRange range) => range.isValid && !range.isCollapsed;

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

class _NoteMarkdownTableTextEdit {
  const _NoteMarkdownTableTextEdit({
    required this.from,
    required this.to,
    required this.newFrom,
    required this.newTo,
  });

  final int from;
  final int to;
  final int newFrom;
  final int newTo;
}
