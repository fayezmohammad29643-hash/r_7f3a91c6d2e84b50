import 'note_markdown_table_model.dart';

abstract final class NoteMarkdownTableOperations {
  static String addRow(NoteMarkdownTableModel model, {required int afterRow}) {
    _requirePipeTable(model);
    final rows = _matrix(model);
    final index = afterRow.clamp(0, rows.length - 1).toInt() + 1;
    rows.insert(index, List<String>.filled(model.columnCount, ''));
    return _serialize(rows, model.columnAlignments);
  }

  static String addRowBefore(
    NoteMarkdownTableModel model, {
    required int beforeRow,
  }) {
    _requirePipeTable(model);
    final rows = _matrix(model);
    // Keep the existing header at index zero; "above header" means the first
    // body row, immediately after the required header/separator pair.
    final index = beforeRow.clamp(1, rows.length).toInt();
    rows.insert(index, List<String>.filled(model.columnCount, ''));
    return _serialize(rows, model.columnAlignments);
  }

  static String deleteRow(NoteMarkdownTableModel model, {required int row}) {
    _requirePipeTable(model);
    if (row <= 0 || row >= model.rowCount) {
      throw ArgumentError.value(
        row,
        'row',
        'The header row cannot be deleted.',
      );
    }
    final rows = _matrix(model)..removeAt(row);
    return _serialize(rows, model.columnAlignments);
  }

  static String addColumn(
    NoteMarkdownTableModel model, {
    required int afterColumn,
  }) {
    _requirePipeTable(model);
    final rows = _matrix(model);
    final index = afterColumn.clamp(0, model.columnCount - 1).toInt() + 1;
    for (final row in rows) {
      row.insert(index, '');
    }
    final alignments = model.columnAlignments.toList()
      ..insert(index, NoteMarkdownTableAlignment.defaultAlignment);
    return _serialize(rows, alignments);
  }

  static String deleteColumn(
    NoteMarkdownTableModel model, {
    required int column,
  }) {
    _requirePipeTable(model);
    if (model.columnCount <= 1) {
      throw StateError('A Markdown table must retain at least one column.');
    }
    if (column < 0 || column >= model.columnCount) {
      throw RangeError.index(column, model.columnAlignments, 'column');
    }
    final rows = _matrix(model);
    for (final row in rows) {
      row.removeAt(column);
    }
    final alignments = model.columnAlignments.toList()..removeAt(column);
    return _serialize(rows, alignments);
  }

  static String setColumnAlignment(
    NoteMarkdownTableModel model, {
    required int column,
    required NoteMarkdownTableAlignment alignment,
  }) {
    _requirePipeTable(model);
    if (column < 0 || column >= model.columnCount) {
      throw RangeError.index(column, model.columnAlignments, 'column');
    }
    final alignments = model.columnAlignments.toList()..[column] = alignment;
    return _serialize(_matrix(model), alignments);
  }

  static List<List<String>> _matrix(NoteMarkdownTableModel model) => model.rows
      .map((row) => row.cells.map((cell) => cell.source).toList())
      .toList();

  static String _serialize(
    List<List<String>> rows,
    List<NoteMarkdownTableAlignment> alignments,
  ) {
    if (rows.isEmpty ||
        alignments.isEmpty ||
        rows.any((row) => row.length != alignments.length)) {
      throw StateError('A table requires a header and equal-width rows.');
    }
    final separator = <String>[
      for (final alignment in alignments)
        switch (alignment) {
          NoteMarkdownTableAlignment.left => ':---',
          NoteMarkdownTableAlignment.center => ':---:',
          NoteMarkdownTableAlignment.right => '---:',
          NoteMarkdownTableAlignment.defaultAlignment => '---',
        },
    ];
    return [
      _row(rows.first),
      _row(separator),
      ...rows.skip(1).map(_row),
    ].join('\n');
  }

  static String _row(List<String> cells) => '| ${cells.join(' | ')} |';

  static void _requirePipeTable(NoteMarkdownTableModel model) {
    if (model.sourceKind != NoteMarkdownTableSourceKind.markdown) {
      throw UnsupportedError(
        'Structural editing is not supported for HTML tables.',
      );
    }
    if (model.rows.isEmpty || model.columnCount == 0) {
      throw StateError('The table model is structurally empty.');
    }
  }
}
