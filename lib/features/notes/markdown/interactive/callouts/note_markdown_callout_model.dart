import '../../note_markdown_ast.dart';

/// A source-backed view of one parsed blockquote callout.
class NoteMarkdownCalloutModel {
  const NoteMarkdownCalloutModel({
    required this.sourceRange,
    required this.rawSource,
    required this.bodyRaw,
    required this.calloutType,
    required this.title,
    required this.isCollapsible,
    required this.initiallyExpanded,
    required this.headerRange,
    required this.typeRange,
    required this.titleRange,
    required this.bodyRange,
    required this.headerPrefix,
    required this.titleSeparator,
    required this.headerLineEnding,
    required this.bodyLines,
    required this.lineEnding,
    required this.hasFinalLineEnding,
  });

  final NoteMarkdownSourceRange sourceRange;
  final String rawSource;
  final String bodyRaw;
  final String calloutType;
  final String title;
  final bool isCollapsible;
  final bool initiallyExpanded;
  final NoteMarkdownSourceRange headerRange;
  final NoteMarkdownSourceRange typeRange;
  final NoteMarkdownSourceRange titleRange;
  final NoteMarkdownSourceRange bodyRange;
  final String headerPrefix;
  final String titleSeparator;
  final String headerLineEnding;
  final List<NoteMarkdownCalloutBodyLine> bodyLines;
  final String lineEnding;
  final bool hasFinalLineEnding;

  /// Markdown after removing only the outer callout quote prefix.
  String get body => bodyLines.map((line) => line.content).join('\n');
}

class NoteMarkdownCalloutBodyLine {
  const NoteMarkdownCalloutBodyLine({
    required this.lineRange,
    required this.prefixRange,
    required this.contentRange,
    required this.prefix,
    required this.content,
    required this.lineEnding,
  });

  final NoteMarkdownSourceRange lineRange;
  final NoteMarkdownSourceRange prefixRange;
  final NoteMarkdownSourceRange contentRange;
  final String prefix;
  final String content;
  final String lineEnding;
}
