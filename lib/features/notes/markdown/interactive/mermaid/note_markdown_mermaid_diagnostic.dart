import '../../note_markdown_ast.dart';

enum NoteMarkdownMermaidDiagnosticKind {
  empty,
  unsafeSource,
  invalidSyntax,
  unsupportedDiagramType,
  malformedSource,
}

enum NoteMarkdownMermaidDiagnosticSeverity { info, warning, error }

/// A content-free Mermaid diagnostic tied only to a verified Markdown range.
///
/// Parser exceptions are intentionally not copied into [message]: dependency
/// errors may include source excerpts. This model never invents line/column
/// coordinates that the active parser does not expose.
class NoteMarkdownMermaidDiagnostic {
  const NoteMarkdownMermaidDiagnostic({
    required this.kind,
    required this.severity,
    required this.code,
    required this.message,
    this.range,
  });

  final NoteMarkdownMermaidDiagnosticKind kind;
  final NoteMarkdownMermaidDiagnosticSeverity severity;
  final String code;
  final String message;
  final NoteMarkdownSourceRange? range;

  bool get hasSourceLocation => range != null;
}
