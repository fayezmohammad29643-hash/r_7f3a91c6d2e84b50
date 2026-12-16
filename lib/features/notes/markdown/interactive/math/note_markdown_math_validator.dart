import 'package:flutter_math_fork/flutter_math.dart'
    show ParseException, TexParserSettings;
import 'package:flutter_math_fork/tex.dart' show TexParser;

import 'note_markdown_math_diagnostic.dart';

enum NoteMarkdownMathValidationStatus { valid, empty, invalid }

class NoteMarkdownMathValidationResult {
  const NoteMarkdownMathValidationResult({
    required this.status,
    this.diagnostic,
  });

  final NoteMarkdownMathValidationStatus status;
  final NoteMarkdownMathDiagnostic? diagnostic;

  bool get isValid => status == NoteMarkdownMathValidationStatus.valid;
}

/// Validates TeX with the same parser family used by the renderer.
///
/// This validates parser acceptance only. It does not claim that every
/// accepted expression can be built by Flutter's renderer on every platform.
class NoteMarkdownMathValidator {
  const NoteMarkdownMathValidator();

  NoteMarkdownMathValidationResult validate(String latexSource) {
    if (latexSource.trim().isEmpty) {
      return const NoteMarkdownMathValidationResult(
        status: NoteMarkdownMathValidationStatus.empty,
        diagnostic: NoteMarkdownMathDiagnostic(
          kind: NoteMarkdownMathDiagnosticKind.empty,
          severity: NoteMarkdownMathDiagnosticSeverity.info,
          code: 'math-empty',
          message: 'Enter a TeX expression to preview this equation.',
        ),
      );
    }

    try {
      TexParser(latexSource, TexParserSettings()).parse();
      return const NoteMarkdownMathValidationResult(
        status: NoteMarkdownMathValidationStatus.valid,
      );
    } on ParseException catch (error) {
      return NoteMarkdownMathValidationResult(
        status: NoteMarkdownMathValidationStatus.invalid,
        diagnostic: NoteMarkdownMathDiagnostic(
          kind: NoteMarkdownMathDiagnosticKind.invalidTex,
          severity: NoteMarkdownMathDiagnosticSeverity.error,
          code: 'math-invalid-tex',
          message: error.messageWithType,
        ),
      );
    }
  }
}
