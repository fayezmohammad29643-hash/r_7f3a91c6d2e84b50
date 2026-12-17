import 'package:flutter/material.dart';

import '../../editor/note_markdown_document_controller.dart';
import '../../note_markdown_ast.dart';
import '../core/note_markdown_interactive_edit_result.dart';
import 'note_markdown_table_cell_editor.dart';
import 'note_markdown_table_controller.dart';
import 'note_markdown_table_model.dart';

/// Interactive table controls embedded in the unified live Markdown editor.
///
/// Selecting a cell moves selection in the editor's single document-wide
/// TextField. Cell and structural changes use the shared document controller.
class NoteMarkdownEditableTable extends StatefulWidget {
  const NoteMarkdownEditableTable({
    super.key,
    required this.table,
    required this.model,
    required this.tableController,
    required this.documentController,
    required this.documentFocusNode,
    required this.onDocumentChanged,
  });

  final NoteMarkdownNode table;
  final NoteMarkdownTableModel model;
  final NoteMarkdownTableController tableController;
  final NoteMarkdownDocumentController documentController;
  final FocusNode documentFocusNode;
  final VoidCallback onDocumentChanged;

  @override
  State<NoteMarkdownEditableTable> createState() =>
      _NoteMarkdownEditableTableState();
}

class _NoteMarkdownEditableTableState extends State<NoteMarkdownEditableTable> {
  int? _editingRow;
  int? _editingColumn;
  bool _expanded = false;
  late String _baselineSource;
  NoteMarkdownDocumentCheckpoint? _checkpoint;

  bool get _isEditing => _editingRow != null && _editingColumn != null;

  @override
  void initState() {
    super.initState();
    _baselineSource = widget.documentController.state.source;
  }

  @override
  void didUpdateWidget(covariant NoteMarkdownEditableTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isEditing) {
      final selection = widget.documentController.state.selection;
      var nextRow = -1;
      var nextColumn = -1;
      for (var row = 0; row < widget.model.rowCount; row++) {
        for (var column = 0; column < widget.model.columnCount; column++) {
          final range = widget.model.rows[row].cells[column].sourceRange;
          final matches = selection.isCollapsed
              ? selection.extentOffset >= range.start &&
                    selection.extentOffset <= range.end
              : selection.start < range.end && selection.end > range.start;
          if (matches) {
            nextRow = row;
            nextColumn = column;
            break;
          }
        }
        if (nextRow >= 0) break;
      }
      if (nextRow >= 0) {
        _editingRow = nextRow;
        _editingColumn = nextColumn;
      } else {
        _editingRow = null;
        _editingColumn = null;
        _checkpoint = null;
      }
    }
  }

  bool _selected(int row, int column) {
    final selection = widget.documentController.state.selection;
    final range = widget.model.rows[row].cells[column].sourceRange;
    if (selection.isCollapsed) {
      return selection.extentOffset >= range.start &&
          selection.extentOffset <= range.end;
    }
    return selection.start < range.end && selection.end > range.start;
  }

  void _beginEditing(int row, int column) {
    if (!_isEditing) {
      _baselineSource = widget.documentController.state.source;
      _checkpoint = widget.documentController.createCheckpoint();
    }
    if (!widget.tableController.selectCell(
      widget.model,
      row: row,
      column: column,
    )) {
      return;
    }
    setState(() {
      _editingRow = row;
      _editingColumn = column;
      _expanded = true;
    });
    widget.documentFocusNode.requestFocus();
  }

  void _finishEditing() {
    if (!_isEditing) return;
    _checkpoint = null;
    setState(() {
      _editingRow = null;
      _editingColumn = null;
    });
  }

  void _cancelEditing() {
    final controller = widget.documentController;
    final changed = controller.state.source != _baselineSource;
    final checkpoint = _checkpoint;
    if (checkpoint != null) {
      controller.rollbackToCheckpoint(checkpoint);
    }
    _checkpoint = null;
    _finishEditing();
    if (changed) widget.onDocumentChanged();
  }

  void _apply(NoteMarkdownInteractiveEditResult result) {
    if (!result.isApplied && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.error?.message ?? 'The table edit was rejected.',
          ),
        ),
      );
    }
    if (result.isApplied) {
      _baselineSource = widget.documentController.state.source;
      _finishEditing();
      widget.onDocumentChanged();
    }
  }

  int get _activeRow => _editingRow ?? (widget.model.rowCount > 1 ? 1 : 0);
  int get _activeColumn => _editingColumn ?? 0;

  bool get _canChangeStructure =>
      widget.model.sourceKind == NoteMarkdownTableSourceKind.markdown;

  String _cellSemanticsLabel(int row, int column) {
    final cell = widget.model.rows[row].cells[column];
    final header = cell.isHeader ? ', header' : '';
    final value = cell.source.isEmpty ? 'empty' : cell.source;
    return 'Row ${row + 1}, column ${column + 1}$header: $value';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final model = widget.model;
    return Card(
      key: ValueKey<String>('interactive-table-${model.sourceRange.start}'),
      margin: const EdgeInsetsDirectional.fromSTEB(12, 6, 12, 10),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.table_chart_outlined, size: 19),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Interactive table · ${model.rowCount} × ${model.columnCount}',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (_isEditing) ...[
                  IconButton(
                    tooltip: 'Cancel cell editing',
                    onPressed: _cancelEditing,
                    icon: const Icon(Icons.close_rounded),
                  ),
                  IconButton(
                    tooltip: 'Finish cell editing',
                    onPressed: _finishEditing,
                    icon: const Icon(Icons.check_rounded),
                  ),
                ],
                IconButton(
                  tooltip: _expanded ? 'Collapse table editor' : 'Edit table',
                  onPressed: () => setState(() => _expanded = !_expanded),
                  icon: Icon(
                    _expanded ? Icons.expand_less : Icons.edit_outlined,
                  ),
                ),
              ],
            ),
            if (_expanded) ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Table(
                  defaultColumnWidth: const IntrinsicColumnWidth(),
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  children: [
                    for (var row = 0; row < model.rowCount; row++)
                      TableRow(
                        children: [
                          for (
                            var column = 0;
                            column < model.columnCount;
                            column++
                          )
                            NoteMarkdownTableCellEditor(
                              key: ValueKey<String>(
                                'interactive-table-cell-$row-$column',
                              ),
                              cell: model.rows[row].cells[column],
                              isSelected: _selected(row, column),
                              semanticsLabel: _cellSemanticsLabel(
                                row,
                                column,
                              ),
                              onSelect: () => _beginEditing(row, column),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              if (_isEditing)
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: Text(
                    'Edit the selected cell in the Markdown field. '
                    'Changes are recorded in document history.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (_canChangeStructure) ...[
                const Divider(height: 18),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    _action(
                      icon: Icons.vertical_align_top,
                      label: 'Add row above',
                      onPressed: _activeRow == 0
                          ? null
                          : () => _apply(
                              widget.tableController.addRowBefore(
                                widget.table,
                                model,
                                beforeRow: _activeRow,
                              ),
                            ),
                    ),
                    _action(
                      icon: Icons.vertical_align_bottom,
                      label: 'Add row below',
                      onPressed: () => _apply(
                        widget.tableController.addRow(
                          widget.table,
                          model,
                          afterRow: _activeRow,
                        ),
                      ),
                    ),
                    _action(
                      icon: Icons.remove_circle_outline,
                      label: 'Delete row',
                      onPressed: model.rowCount <= 1 || _activeRow == 0
                          ? null
                          : () => _apply(
                              widget.tableController.deleteRow(
                                widget.table,
                                model,
                                row: _activeRow,
                              ),
                            ),
                    ),
                    _action(
                      icon: Icons.view_column_outlined,
                      label: 'Add column',
                      onPressed: () => _apply(
                        widget.tableController.addColumn(
                          widget.table,
                          model,
                          afterColumn: _activeColumn,
                        ),
                      ),
                    ),
                    _action(
                      icon: Icons.delete_outline,
                      label: 'Delete column',
                      onPressed: model.columnCount <= 1
                          ? null
                          : () => _apply(
                              widget.tableController.deleteColumn(
                                widget.table,
                                model,
                                column: _activeColumn,
                              ),
                            ),
                    ),
                    PopupMenuButton<NoteMarkdownTableAlignment>(
                      tooltip: 'Column alignment',
                      onSelected: (alignment) => _apply(
                        widget.tableController.setColumnAlignment(
                          widget.table,
                          model,
                          column: _activeColumn,
                          alignment: alignment,
                        ),
                      ),
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: NoteMarkdownTableAlignment.defaultAlignment,
                          child: Text('Default alignment'),
                        ),
                        PopupMenuItem(
                          value: NoteMarkdownTableAlignment.left,
                          child: Text('Align left'),
                        ),
                        PopupMenuItem(
                          value: NoteMarkdownTableAlignment.center,
                          child: Text('Align center'),
                        ),
                        PopupMenuItem(
                          value: NoteMarkdownTableAlignment.right,
                          child: Text('Align right'),
                        ),
                      ],
                      child: const Chip(
                        avatar: Icon(Icons.align_horizontal_left, size: 17),
                        label: Text('Alignment'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _action({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
  }) => TextButton.icon(
    onPressed: onPressed,
    icon: Icon(icon, size: 17),
    label: Text(label),
  );
}
