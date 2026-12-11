/// Helpers for the structured table data stored inside a note block's
/// existing `data_json` column. No database migration is required.
class NoteTableModel {
  NoteTableModel._();

  static const int minRows = 2;
  static const int minColumns = 2;
  // Clipboard imports need to preserve ordinary spreadsheet-sized ranges.
  // The table remains intentionally bounded to avoid unbounded widget trees.
  static const int maxRows = 100;
  static const int maxColumns = 20;

  static List<List<String>> empty({int rows = 3, int columns = 3}) {
    final rowCount = rows.clamp(minRows, maxRows).toInt();
    final columnCount = columns.clamp(minColumns, maxColumns).toInt();
    return List<List<String>>.generate(
      rowCount,
      (_) => List<String>.filled(columnCount, ''),
      growable: true,
    );
  }

  /// Normalizes untrusted or legacy JSON into a rectangular, bounded table.
  static List<List<String>> normalize(Object? raw) {
    if (raw is! List || raw.isEmpty) return empty();

    final sourceRows = raw.whereType<List>().take(maxRows).toList(growable: false);
    if (sourceRows.isEmpty) return empty();
    final columnCount = sourceRows
        .map((row) => row.length)
        .fold<int>(minColumns, (current, length) => current > length ? current : length)
        .clamp(minColumns, maxColumns)
        .toInt();
    final rowCount = sourceRows.length.clamp(minRows, maxRows).toInt();

    return List<List<String>>.generate(rowCount, (rowIndex) {
      final source = rowIndex < sourceRows.length ? sourceRows[rowIndex] : const [];
      return List<String>.generate(columnCount, (columnIndex) {
        if (columnIndex >= source.length) return '';
        final value = source[columnIndex];
        return value == null ? '' : value.toString();
      });
    }, growable: true);
  }

  static List<List<String>> addRow(List<List<String>> rows) =>
      insertRow(rows, normalize(rows).length);

  static List<List<String>> insertRow(List<List<String>> rows, int index) {
    final next = _copyAndNormalize(rows);
    if (next.length >= maxRows) return next;
    final safeIndex = index.clamp(0, next.length).toInt();
    next.insert(safeIndex, List<String>.filled(next.first.length, ''));
    return next;
  }

  static List<List<String>> removeLastRow(List<List<String>> rows) {
    final next = _copyAndNormalize(rows);
    if (next.length > minRows) next.removeLast();
    return next;
  }

  static List<List<String>> removeRowAt(List<List<String>> rows, int index) {
    final next = _copyAndNormalize(rows);
    if (next.length > minRows && index >= 0 && index < next.length) {
      next.removeAt(index);
    }
    return next;
  }

  static List<List<String>> moveRow(List<List<String>> rows, int from, int to) {
    final next = _copyAndNormalize(rows);
    if (from < 0 || from >= next.length || to < 0 || to >= next.length || from == to) {
      return next;
    }
    final row = next.removeAt(from);
    next.insert(to, row);
    return next;
  }

  static List<List<String>> addColumn(List<List<String>> rows) =>
      insertColumn(rows, _copyAndNormalize(rows).first.length);

  static List<List<String>> insertColumn(List<List<String>> rows, int index) {
    final next = _copyAndNormalize(rows);
    if (next.first.length >= maxColumns) return next;
    final safeIndex = index.clamp(0, next.first.length).toInt();
    for (final row in next) {
      row.insert(safeIndex, '');
    }
    return next;
  }

  static List<List<String>> removeLastColumn(List<List<String>> rows) {
    final next = _copyAndNormalize(rows);
    if (next.first.length > minColumns) {
      for (final row in next) {
        row.removeLast();
      }
    }
    return next;
  }

  static List<List<String>> removeColumnAt(List<List<String>> rows, int index) {
    final next = _copyAndNormalize(rows);
    if (next.first.length > minColumns && index >= 0 && index < next.first.length) {
      for (final row in next) {
        row.removeAt(index);
      }
    }
    return next;
  }

  static List<List<String>> moveColumn(List<List<String>> rows, int from, int to) {
    final next = _copyAndNormalize(rows);
    if (from < 0 || from >= next.first.length ||
        to < 0 || to >= next.first.length || from == to) {
      return next;
    }
    for (final row in next) {
      final cell = row.removeAt(from);
      row.insert(to, cell);
    }
    return next;
  }

  static List<List<String>> _copyAndNormalize(List<List<String>> rows) =>
      normalize(rows);
}
