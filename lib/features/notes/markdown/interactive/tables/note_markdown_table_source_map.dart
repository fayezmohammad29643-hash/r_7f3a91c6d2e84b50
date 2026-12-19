import '../../note_markdown_ast.dart';
import 'note_markdown_table_model.dart';

class NoteMarkdownTableCellSourceMap {
  const NoteMarkdownTableCellSourceMap({
    required this.node,
    required this.range,
    required this.syntaxRanges,
  });

  final NoteMarkdownNode node;
  final NoteMarkdownSourceRange range;
  final List<NoteMarkdownSourceRange> syntaxRanges;
}

class NoteMarkdownTableRowSourceMap {
  NoteMarkdownTableRowSourceMap({
    required this.node,
    required this.range,
    required List<NoteMarkdownTableCellSourceMap> cells,
  }) : cells = List.unmodifiable(cells);

  final NoteMarkdownNode node;
  final NoteMarkdownSourceRange range;
  final List<NoteMarkdownTableCellSourceMap> cells;
}

/// Immutable source-space mapping for one parsed table revision.
///
/// All offsets are Dart String offsets (UTF-16 code units), matching the
/// document controller and AST contracts.
class NoteMarkdownTableSourceMap {
  NoteMarkdownTableSourceMap({
    required this.tableRange,
    required this.sourceLength,
    required List<NoteMarkdownTableRowSourceMap> rows,
    this.separatorRange,
  }) : rows = List.unmodifiable(rows);

  final NoteMarkdownSourceRange tableRange;
  final int sourceLength;
  final List<NoteMarkdownTableRowSourceMap> rows;
  final NoteMarkdownSourceRange? separatorRange;

  bool contains(NoteMarkdownSourceRange range) =>
      range.start >= tableRange.start &&
      range.end <= tableLengthEnd &&
      range.end <= sourceLength;

  int get tableLengthEnd => tableRange.end;

  NoteMarkdownTableCellSourceMap? cellAt(int row, int column) {
    if (row < 0 || row >= rows.length) return null;
    final cells = rows[row].cells;
    if (column < 0 || column >= cells.length) return null;
    return cells[column];
  }

  static NoteMarkdownTableSourceMap fromModel(NoteMarkdownTableModel model) {
    return NoteMarkdownTableSourceMap(
      tableRange: model.sourceRange,
      sourceLength: model.source.length,
      separatorRange: model.separatorRange,
      rows: [
        for (final row in model.rows)
          NoteMarkdownTableRowSourceMap(
            node: row.node,
            range: row.sourceRange,
            cells: [
              for (final cell in row.cells)
                NoteMarkdownTableCellSourceMap(
                  node: cell.node,
                  range: cell.sourceRange,
                  syntaxRanges: cell.node.syntaxRanges,
                ),
            ],
          ),
      ],
    );
  }
}
