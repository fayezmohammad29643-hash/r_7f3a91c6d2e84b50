import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/interactive/math/note_markdown_math_diagnostic.dart';
import 'package:observant/features/notes/markdown/interactive/math/note_markdown_math_validator.dart';

void main() {
  const validator = NoteMarkdownMathValidator();

  group('NoteMarkdownMathValidator', () {
    test('accepts a TeX expression supported by the parser', () {
      final result = validator.validate(r'\frac{a+b}{c}');

      expect(result.status, NoteMarkdownMathValidationStatus.valid);
      expect(result.isValid, isTrue);
      expect(result.diagnostic, isNull);
    });

    test('reports an empty draft without treating it as invalid TeX', () {
      final result = validator.validate('  \n  ');

      expect(result.status, NoteMarkdownMathValidationStatus.empty);
      expect(result.diagnostic!.kind, NoteMarkdownMathDiagnosticKind.empty);
      expect(
        result.diagnostic!.severity,
        NoteMarkdownMathDiagnosticSeverity.info,
      );
    });

    test('reports parser errors without inventing source coordinates', () {
      final result = validator.validate(r'\frac{');

      expect(result.status, NoteMarkdownMathValidationStatus.invalid);
      expect(
        result.diagnostic!.kind,
        NoteMarkdownMathDiagnosticKind.invalidTex,
      );
      expect(result.diagnostic!.code, 'math-invalid-tex');
      expect(result.diagnostic!.message, isNotEmpty);
      expect(result.diagnostic!.range, isNull);
      expect(result.diagnostic!.line, isNull);
      expect(result.diagnostic!.column, isNull);
      expect(result.diagnostic!.hasSourceLocation, isFalse);
    });
  });
}
