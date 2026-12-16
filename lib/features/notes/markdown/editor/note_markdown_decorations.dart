import '../note_markdown_ast.dart';

enum NoteMarkdownDecorationKind {
  heading,
  unorderedList,
  orderedList,
  listItem,
  strong,
  emphasis,
  strikethrough,
  inlineCode,
  link,
  image,
  codeBlock,
  mathBlock,
  codeFence,
  blockQuote,
  callout,
  table,
  comment,
  inlineMath,
  highlight,
  otherSyntax,
}

/// A source-space decoration. Syntax decorations identify delimiters that a
/// later editor surface may hide; semantic decorations describe formatted
/// content. Neither kind changes the canonical Markdown source.
class NoteMarkdownDecoration {
  const NoteMarkdownDecoration({
    required this.kind,
    required this.range,
    required this.nodeStableId,
    this.isSyntax = false,
    this.level = 0,
  });

  final NoteMarkdownDecorationKind kind;
  final NoteMarkdownSourceRange range;
  final String nodeStableId;
  final bool isSyntax;
  final int level;
}

class NoteMarkdownDecorations {
  NoteMarkdownDecorations._(List<NoteMarkdownDecoration> values)
    : values = List<NoteMarkdownDecoration>.unmodifiable(values),
      hiddenSyntaxRanges = List<NoteMarkdownSourceRange>.unmodifiable([
        for (final decoration in values)
          if (decoration.isSyntax) decoration.range,
      ]);

  factory NoteMarkdownDecorations.fromDocument(NoteMarkdownDocument document) {
    final values = <NoteMarkdownDecoration>[];

    void visit(NoteMarkdownNode node) {
      final kind = _kindFor(node.type);
      if (kind != null && node.range.length > 0) {
        values.add(
          NoteMarkdownDecoration(
            kind: kind,
            range: node.range,
            nodeStableId: node.stableId,
            level: node.level,
          ),
        );
      }
      final syntaxKind = kind ?? NoteMarkdownDecorationKind.otherSyntax;
      for (final range in node.syntaxRanges) {
        values.add(
          NoteMarkdownDecoration(
            kind: syntaxKind,
            range: range,
            nodeStableId: node.stableId,
            isSyntax: true,
          ),
        );
      }
      for (final child in node.children) {
        visit(child);
      }
    }

    for (final block in document.blocks) {
      visit(block);
    }

    values.sort((a, b) {
      final byStart = a.range.start.compareTo(b.range.start);
      if (byStart != 0) return byStart;
      if (a.isSyntax != b.isSyntax) return a.isSyntax ? -1 : 1;
      return a.range.end.compareTo(b.range.end);
    });
    return NoteMarkdownDecorations._(values);
  }

  final List<NoteMarkdownDecoration> values;

  final List<NoteMarkdownSourceRange> hiddenSyntaxRanges;

  List<NoteMarkdownDecoration> intersecting(
    NoteMarkdownSourceRange range, {
    bool includeSyntax = false,
  }) {
    return [
      for (final decoration in values)
        if ((includeSyntax || !decoration.isSyntax) &&
            decoration.range.overlaps(range))
          decoration,
    ];
  }

  List<NoteMarkdownDecoration> activeAt(int sourceOffset) => [
    for (final decoration in values)
      if (!decoration.isSyntax &&
          decoration.range.start <= sourceOffset &&
          sourceOffset <= decoration.range.end)
        decoration,
  ];

  static NoteMarkdownDecorationKind? _kindFor(NoteMarkdownNodeType type) {
    return switch (type) {
      NoteMarkdownNodeType.heading => NoteMarkdownDecorationKind.heading,
      NoteMarkdownNodeType.unorderedList =>
        NoteMarkdownDecorationKind.unorderedList,
      NoteMarkdownNodeType.orderedList =>
        NoteMarkdownDecorationKind.orderedList,
      NoteMarkdownNodeType.listItem => NoteMarkdownDecorationKind.listItem,
      NoteMarkdownNodeType.strong => NoteMarkdownDecorationKind.strong,
      NoteMarkdownNodeType.emphasis => NoteMarkdownDecorationKind.emphasis,
      NoteMarkdownNodeType.strikethrough =>
        NoteMarkdownDecorationKind.strikethrough,
      NoteMarkdownNodeType.inlineCode => NoteMarkdownDecorationKind.inlineCode,
      NoteMarkdownNodeType.link => NoteMarkdownDecorationKind.link,
      NoteMarkdownNodeType.image => NoteMarkdownDecorationKind.image,
      NoteMarkdownNodeType.codeBlock => NoteMarkdownDecorationKind.codeBlock,
      NoteMarkdownNodeType.mathBlock => NoteMarkdownDecorationKind.mathBlock,
      NoteMarkdownNodeType.blockquote => NoteMarkdownDecorationKind.blockQuote,
      NoteMarkdownNodeType.callout => NoteMarkdownDecorationKind.callout,
      NoteMarkdownNodeType.table => NoteMarkdownDecorationKind.table,
      NoteMarkdownNodeType.comment => NoteMarkdownDecorationKind.comment,
      NoteMarkdownNodeType.inlineMath => NoteMarkdownDecorationKind.inlineMath,
      NoteMarkdownNodeType.highlight => NoteMarkdownDecorationKind.highlight,
      _ => null,
    };
  }
}
