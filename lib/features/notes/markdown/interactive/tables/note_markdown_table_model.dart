import '../../note_markdown_ast.dart';

enum NoteMarkdownTableAlignment { defaultAlignment, left, center, right }

enum NoteMarkdownTableSourceKind { markdown, html }

class NoteMarkdownTableCellModel {
  const NoteMarkdownTableCellModel({
    required this.node,
    required this.sourceRange,
    required this.source,
    required this.alignment,
    required this.isHeader,
  });

  final NoteMarkdownNode node;
  final NoteMarkdownSourceRange sourceRange;
  final String source;
  final NoteMarkdownTableAlignment alignment;
  final bool isHeader;
}

class NoteMarkdownTableRowModel {
  NoteMarkdownTableRowModel({
    required this.node,
    required this.sourceRange,
    required List<NoteMarkdownTableCellModel> cells,
    required this.isHeader,
  }) : cells = List.unmodifiable(cells);

  final NoteMarkdownNode node;
  final NoteMarkdownSourceRange sourceRange;
  final List<NoteMarkdownTableCellModel> cells;
  final bool isHeader;
}

class NoteMarkdownTableModel {
  NoteMarkdownTableModel({
    required this.node,
    required this.source,
    required this.sourceKind,
    required this.sourceRange,
    required List<NoteMarkdownTableRowModel> rows,
    required List<NoteMarkdownTableAlignment> columnAlignments,
    this.separatorRange,
  }) : rows = List.unmodifiable(rows),
       columnAlignments = List.unmodifiable(columnAlignments);

  final NoteMarkdownNode node;
  final String source;
  final NoteMarkdownTableSourceKind sourceKind;
  final NoteMarkdownSourceRange sourceRange;
  final List<NoteMarkdownTableRowModel> rows;
  final List<NoteMarkdownTableAlignment> columnAlignments;
  final NoteMarkdownSourceRange? separatorRange;

  int get columnCount => columnAlignments.length;
  int get rowCount => rows.length;
  bool get hasHeader => rows.isNotEmpty && rows.first.isHeader;
}
