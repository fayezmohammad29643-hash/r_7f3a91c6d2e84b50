import '../../note_markdown_ast.dart';
import 'note_markdown_table_model.dart';
import 'note_markdown_table_source_map.dart';

enum NoteMarkdownTableParseFailure {
  wrongNodeType,
  invalidTableRange,
  invalidRowStructure,
  invalidCellRange,
  inconsistentColumnCount,
  unsupportedMultilineRow,
  invalidSeparator,
}

class NoteMarkdownTableParseResult {
  const NoteMarkdownTableParseResult._({
    this.model,
    this.sourceMap,
    this.failure,
  });

  const NoteMarkdownTableParseResult.success(
    NoteMarkdownTableModel model,
    NoteMarkdownTableSourceMap sourceMap,
  ) : this._(model: model, sourceMap: sourceMap);

  const NoteMarkdownTableParseResult.failure(
    NoteMarkdownTableParseFailure failure,
  ) : this._(failure: failure);

  final NoteMarkdownTableModel? model;
  final NoteMarkdownTableSourceMap? sourceMap;
  final NoteMarkdownTableParseFailure? failure;

  bool get isSuccess => model != null && sourceMap != null;
}

/// Projects the engine's existing table AST into a validated, source-backed
/// table model. It never reparses Markdown or mutates the canonical source.
class NoteMarkdownTableParser {
  const NoteMarkdownTableParser();

  NoteMarkdownTableParseResult parse(
    NoteMarkdownDocument document,
    NoteMarkdownNode table,
  ) {
    if (table.type != NoteMarkdownNodeType.table) {
      return const NoteMarkdownTableParseResult.failure(
        NoteMarkdownTableParseFailure.wrongNodeType,
      );
    }
    final source = document.source;
    final tableRange = table.range;
    if (!_inBounds(tableRange, source.length) ||
        tableRange.length == 0 ||
        (table.rawSource.isNotEmpty &&
            table.rawSource !=
                source.substring(tableRange.start, tableRange.end))) {
      return const NoteMarkdownTableParseResult.failure(
        NoteMarkdownTableParseFailure.invalidTableRange,
      );
    }

    final isHtml = source
        .substring(tableRange.start, tableRange.end)
        .trimLeft()
        .toLowerCase()
        .startsWith('<table');
    final astRows = <NoteMarkdownNode>[];
    _collectRows(table, astRows);
    if (astRows.isEmpty) {
      return const NoteMarkdownTableParseResult.failure(
        NoteMarkdownTableParseFailure.invalidRowStructure,
      );
    }

    final separator = isHtml ? null : _findSeparator(source, tableRange);
    if (!isHtml && separator == null) {
      return const NoteMarkdownTableParseResult.failure(
        NoteMarkdownTableParseFailure.invalidSeparator,
      );
    }
    final separatorCells = separator == null
        ? const <_CellSpan>[]
        : _splitRow(source, separator);
    if (!isHtml && separatorCells.isEmpty) {
      return const NoteMarkdownTableParseResult.failure(
        NoteMarkdownTableParseFailure.invalidSeparator,
      );
    }

    final columns = isHtml
        ? astRows.first.children.length
        : separatorCells.length;
    if (columns == 0) {
      return const NoteMarkdownTableParseResult.failure(
        NoteMarkdownTableParseFailure.invalidRowStructure,
      );
    }
    final alignments = isHtml
        ? List<NoteMarkdownTableAlignment>.filled(
            columns,
            NoteMarkdownTableAlignment.defaultAlignment,
          )
        : separatorCells.map(_alignment).toList(growable: false);

    final rows = <NoteMarkdownTableRowModel>[];
    for (var rowIndex = 0; rowIndex < astRows.length; rowIndex++) {
      final row = astRows[rowIndex];
      if (row.type != NoteMarkdownNodeType.tableRow ||
          !_inBounds(row.range, source.length) ||
          row.range.start < tableRange.start ||
          row.range.end > tableRange.end ||
          row.children.isEmpty) {
        return const NoteMarkdownTableParseResult.failure(
          NoteMarkdownTableParseFailure.invalidRowStructure,
        );
      }
      if (row.children.length != columns) {
        return const NoteMarkdownTableParseResult.failure(
          NoteMarkdownTableParseFailure.inconsistentColumnCount,
        );
      }

      final cells = <NoteMarkdownTableCellModel>[];
      for (var column = 0; column < columns; column++) {
        final cell = row.children[column];
        if (cell.type != NoteMarkdownNodeType.tableCell ||
            !_inBounds(cell.range, source.length) ||
            cell.range.start < row.range.start ||
            cell.range.end > row.range.end) {
          return const NoteMarkdownTableParseResult.failure(
            NoteMarkdownTableParseFailure.invalidCellRange,
          );
        }
        final cellRange = isHtml ? _htmlCellContentRange(cell) : cell.range;
        if (!_inBounds(cellRange, source.length) ||
            cellRange.start < cell.range.start ||
            cellRange.end > cell.range.end) {
          return const NoteMarkdownTableParseResult.failure(
            NoteMarkdownTableParseFailure.invalidCellRange,
          );
        }
        final cellSource = source.substring(cellRange.start, cellRange.end);
        if (!isHtml &&
            cell.rawSource.isNotEmpty &&
            cell.rawSource !=
                source.substring(cell.range.start, cell.range.end)) {
          return const NoteMarkdownTableParseResult.failure(
            NoteMarkdownTableParseFailure.invalidCellRange,
          );
        }
        cells.add(
          NoteMarkdownTableCellModel(
            node: cell,
            sourceRange: cellRange,
            source: cellSource,
            alignment: isHtml
                ? _alignmentFromName(cell.alignment)
                : alignments[column],
            isHeader:
                cell.attributes['header'] == 'true' ||
                (!isHtml && rowIndex == 0),
          ),
        );
      }
      rows.add(
        NoteMarkdownTableRowModel(
          node: row,
          sourceRange: row.range,
          cells: cells,
          isHeader: cells.any((cell) => cell.isHeader),
        ),
      );
    }

    if (!isHtml) {
      final physicalRows = _lines(
        source,
        tableRange,
      ).where((line) => line.range != separator).toList(growable: false);
      if (physicalRows.length != astRows.length) {
        return const NoteMarkdownTableParseResult.failure(
          NoteMarkdownTableParseFailure.unsupportedMultilineRow,
        );
      }
      for (final line in physicalRows) {
        if (_splitRow(source, line.range).length != columns) {
          return const NoteMarkdownTableParseResult.failure(
            NoteMarkdownTableParseFailure.inconsistentColumnCount,
          );
        }
      }
    }

    final model = NoteMarkdownTableModel(
      node: table,
      source: source,
      sourceKind: isHtml
          ? NoteMarkdownTableSourceKind.html
          : NoteMarkdownTableSourceKind.markdown,
      sourceRange: tableRange,
      rows: rows,
      columnAlignments: alignments,
      separatorRange: separator,
    );
    return NoteMarkdownTableParseResult.success(
      model,
      NoteMarkdownTableSourceMap.fromModel(model),
    );
  }

  NoteMarkdownSourceRange _htmlCellContentRange(NoteMarkdownNode cell) {
    final syntax =
        cell.syntaxRanges
            .where(
              (range) =>
                  range.start >= cell.range.start &&
                  range.end <= cell.range.end,
            )
            .toList(growable: false)
          ..sort((a, b) => a.start.compareTo(b.start));
    if (syntax.length < 2 ||
        syntax.first.start != cell.range.start ||
        syntax.last.end != cell.range.end) {
      return cell.range;
    }
    return NoteMarkdownSourceRange(syntax.first.end, syntax.last.start);
  }

  void _collectRows(NoteMarkdownNode node, List<NoteMarkdownNode> result) {
    for (final child in node.children) {
      if (child.type == NoteMarkdownNodeType.tableRow) {
        result.add(child);
      } else if (child.type == NoteMarkdownNodeType.unknown) {
        _collectRows(child, result);
      }
    }
  }

  NoteMarkdownSourceRange? _findSeparator(
    String source,
    NoteMarkdownSourceRange tableRange,
  ) {
    for (final line in _lines(source, tableRange)) {
      final cells = _splitRow(source, line.range);
      if (cells.isNotEmpty &&
          cells.every((cell) => RegExp(r'^:?-{3,}:?
        return line.range;
      }
    }
    return null;
  }

  List<_LineSpan> _lines(String source, NoteMarkdownSourceRange range) {
    final result = <_LineSpan>[];
    var cursor = range.start;
    while (cursor < range.end) {
      final newline = source.indexOf('\n', cursor);
      final end = newline < 0 || newline >= range.end ? range.end : newline;
      var contentEnd = end;
      if (contentEnd > cursor && source.codeUnitAt(contentEnd - 1) == 13) {
        contentEnd--;
      }
      if (source.substring(cursor, contentEnd).trim().isNotEmpty) {
        result.add(_LineSpan(NoteMarkdownSourceRange(cursor, contentEnd)));
      }
      cursor = end + 1;
    }
    return result;
  }

  /// Respects escaped pipes and matching backtick code spans; never uses
  /// String.split('|') for Markdown table tokenization.
  List<_CellSpan> _splitRow(String source, NoteMarkdownSourceRange line) {
    var start = line.start;
    var end = line.end;
    while (start < end && _space(source.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _space(source.codeUnitAt(end - 1))) {
      end--;
    }
    if (start < end && source.codeUnitAt(start) == 124) {
      start++;
    }
    if (end > start &&
        source.codeUnitAt(end - 1) == 124 &&
        !_escaped(source, end - 1)) {
      end--;
    }

    final result = <_CellSpan>[];
    var cellStart = start;
    var cursor = start;
    var codeTicks = 0;
    while (cursor < end) {
      final unit = source.codeUnitAt(cursor);
      if (unit == 96 && !_escaped(source, cursor)) {
        var tickEnd = cursor + 1;
        while (tickEnd < end && source.codeUnitAt(tickEnd) == 96) {
          tickEnd++;
        }
        final run = tickEnd - cursor;
        if (codeTicks == 0) {
          codeTicks = run;
        } else if (run == codeTicks) {
          codeTicks = 0;
        }
        cursor = tickEnd;
        continue;
      }
      if (unit == 124 && codeTicks == 0 && !_escaped(source, cursor)) {
        result.add(_trim(source, cellStart, cursor));
        cellStart = cursor + 1;
      }
      cursor++;
    }
    result.add(_trim(source, cellStart, end));
    return result;
  }

  _CellSpan _trim(String source, int start, int end) {
    while (start < end && _space(source.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _space(source.codeUnitAt(end - 1))) {
      end--;
    }
    return _CellSpan(
      NoteMarkdownSourceRange(start, end),
      source.substring(start, end),
    );
  }

  bool _escaped(String source, int offset) {
    var slashes = 0;
    for (var i = offset - 1; i >= 0 && source.codeUnitAt(i) == 92; i--) {
      slashes++;
    }
    return slashes.isOdd;
  }

  bool _space(int unit) => unit == 32 || unit == 9 || unit == 13;

  bool _inBounds(NoteMarkdownSourceRange range, int length) =>
      range.start >= 0 && range.end >= range.start && range.end <= length;

  NoteMarkdownTableAlignment _alignment(_CellSpan cell) {
    if (cell.text.startsWith(':') && cell.text.endsWith(':')) {
      return NoteMarkdownTableAlignment.center;
    }
    if (cell.text.endsWith(':')) return NoteMarkdownTableAlignment.right;
    if (cell.text.startsWith(':')) return NoteMarkdownTableAlignment.left;
    return NoteMarkdownTableAlignment.defaultAlignment;
  }

  NoteMarkdownTableAlignment _alignmentFromName(String value) {
    switch (value) {
      case 'left':
        return NoteMarkdownTableAlignment.left;
      case 'center':
        return NoteMarkdownTableAlignment.center;
      case 'right':
        return NoteMarkdownTableAlignment.right;
      default:
        return NoteMarkdownTableAlignment.defaultAlignment;
    }
  }
}

class _LineSpan {
  const _LineSpan(this.range);
  final NoteMarkdownSourceRange range;
}

class _CellSpan {
  const _CellSpan(this.range, this.text);
  final NoteMarkdownSourceRange range;
  final String text;
}
).hasMatch(cell.text))) {
        return line.range;
      }
    }
    return null;
  }

  List<_LineSpan> _lines(String source, NoteMarkdownSourceRange range) {
    final result = <_LineSpan>[];
    var cursor = range.start;
    while (cursor < range.end) {
      final newline = source.indexOf('\n', cursor);
      final end = newline < 0 || newline >= range.end ? range.end : newline;
      var contentEnd = end;
      if (contentEnd > cursor && source.codeUnitAt(contentEnd - 1) == 13) {
        contentEnd--;
      }
      if (source.substring(cursor, contentEnd).trim().isNotEmpty) {
        result.add(_LineSpan(NoteMarkdownSourceRange(cursor, contentEnd)));
      }
      cursor = end + 1;
    }
    return result;
  }

  /// Respects escaped pipes and matching backtick code spans; never uses
  /// String.split('|') for Markdown table tokenization.
  List<_CellSpan> _splitRow(String source, NoteMarkdownSourceRange line) {
    var start = line.start;
    var end = line.end;
    while (start < end && _space(source.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _space(source.codeUnitAt(end - 1))) {
      end--;
    }
    if (start < end && source.codeUnitAt(start) == 124) {
      start++;
    }
    if (end > start &&
        source.codeUnitAt(end - 1) == 124 &&
        !_escaped(source, end - 1)) {
      end--;
    }

    final result = <_CellSpan>[];
    var cellStart = start;
    var cursor = start;
    var codeTicks = 0;
    while (cursor < end) {
      final unit = source.codeUnitAt(cursor);
      if (unit == 96 && !_escaped(source, cursor)) {
        var tickEnd = cursor + 1;
        while (tickEnd < end && source.codeUnitAt(tickEnd) == 96) {
          tickEnd++;
        }
        final run = tickEnd - cursor;
        if (codeTicks == 0) {
          codeTicks = run;
        } else if (run == codeTicks) {
          codeTicks = 0;
        }
        cursor = tickEnd;
        continue;
      }
      if (unit == 124 && codeTicks == 0 && !_escaped(source, cursor)) {
        result.add(_trim(source, cellStart, cursor));
        cellStart = cursor + 1;
      }
      cursor++;
    }
    result.add(_trim(source, cellStart, end));
    return result;
  }

  _CellSpan _trim(String source, int start, int end) {
    while (start < end && _space(source.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _space(source.codeUnitAt(end - 1))) {
      end--;
    }
    return _CellSpan(
      NoteMarkdownSourceRange(start, end),
      source.substring(start, end),
    );
  }

  bool _escaped(String source, int offset) {
    var slashes = 0;
    for (var i = offset - 1; i >= 0 && source.codeUnitAt(i) == 92; i--) {
      slashes++;
    }
    return slashes.isOdd;
  }

  bool _space(int unit) => unit == 32 || unit == 9 || unit == 13;

  bool _inBounds(NoteMarkdownSourceRange range, int length) =>
      range.start >= 0 && range.end >= range.start && range.end <= length;

  NoteMarkdownTableAlignment _alignment(_CellSpan cell) {
    if (cell.text.startsWith(':') && cell.text.endsWith(':')) {
      return NoteMarkdownTableAlignment.center;
    }
    if (cell.text.endsWith(':')) return NoteMarkdownTableAlignment.right;
    if (cell.text.startsWith(':')) return NoteMarkdownTableAlignment.left;
    return NoteMarkdownTableAlignment.defaultAlignment;
  }

  NoteMarkdownTableAlignment _alignmentFromName(String value) {
    switch (value) {
      case 'left':
        return NoteMarkdownTableAlignment.left;
      case 'center':
        return NoteMarkdownTableAlignment.center;
      case 'right':
        return NoteMarkdownTableAlignment.right;
      default:
        return NoteMarkdownTableAlignment.defaultAlignment;
    }
  }
}

class _LineSpan {
  const _LineSpan(this.range);
  final NoteMarkdownSourceRange range;
}

class _CellSpan {
  const _CellSpan(this.range, this.text);
  final NoteMarkdownSourceRange range;
  final String text;
}
