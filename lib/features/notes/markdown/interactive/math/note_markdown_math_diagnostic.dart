import '../../note_markdown_ast.dart';

enum NoteMarkdownMathDiagnosticKind {
  empty,
  invalidTex,
  unsupported,
  rendererFailure,
  malformedSource,
}

enum NoteMarkdownMathDiagnosticSeverity { info, warning, error }

/// A Math diagnostic that never invents source coordinates.
///
/// TeX parser exceptions in flutter_math_fork 0.7.4 expose a message but do
/// not provide a stable Markdown source offset. [range], [line], and [column]
/// therefore remain null unless a caller has an independently verified range.
class NoteMarkdownMathDiagnostic {
  const NoteMarkdownMathDiagnostic({
    required this.kind,
    required this.severity,
    required this.code,
    required this.message,
    this.range,
    this.line,
    this.column,
  });

  final NoteMarkdownMathDiagnosticKind kind;
  final NoteMarkdownMathDiagnosticSeverity severity;
  final String code;
  final String message;
  final NoteMarkdownSourceRange? range;
  final int? line;
  final int? column;

  bool get hasSourceLocation =>
      range != null || line != null || column != null;
}
