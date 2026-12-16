import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/interactive/math/note_markdown_math_model.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

NoteMarkdownNode _findNode(
  List<NoteMarkdownNode> nodes,
  NoteMarkdownNodeType type,
) {
  for (final node in nodes) {
    if (node.type == type) return node;
    try {
      return _findNode(node.children, type);
    } on StateError {
      // Continue through sibling branches.
    }
  }
  throw StateError('Node \${type.name} was not found.');
}

void main() {
  const engine = NoteMarkdownEngine();

  group('NoteMarkdownMathModel', () {
    test('maps inline TeX and replaces only its body', () {
      const source = r'Before $x^2$ after';
      final document = engine.parse(source);
      final node = _findNode(
        document.blocks,
        NoteMarkdownNodeType.inlineMath,
      );
      final model = NoteMarkdownMathModel.tryFromNode(
        source: source,
        revision: 7,
        node: node,
      );

      expect(model, isNotNull);
      expect(model!.latexSource, 'x^2');
      expect(model.delimiterType, NoteMarkdownMathDelimiterType.inlineDollar);
      expect(
        model.replaceLatex(source, 'x^3', revision: 7),
        r'Before $x^3$ after',
      );
      expect(model.delimiterRanges, hasLength(2));
    });

    test('maps display math and preserves both delimiter lines', () {
      const source = 'Top\n\n\$\$\n\\frac{a}{b}\n\$\$\n\nBottom';
      final document = engine.parse(source);
      final node = _findNode(document.blocks, NoteMarkdownNodeType.mathBlock);
      final model = NoteMarkdownMathModel.tryFromNode(
        source: source,
        revision: 2,
        node: node,
      );

      expect(model, isNotNull);
      expect(model!.delimiterType, NoteMarkdownMathDelimiterType.displayDollar);
      expect(model.latexSource, '\\frac{a}{b}');
      expect(
        model.replaceLatex(source, 'x+y', revision: 2),
        'Top\n\n\$\$\nx+y\n\$\$\n\nBottom',
      );
    });

    test('maps fenced LaTeX and preserves its original language marker', () {
      final fence = String.fromCharCode(96) * 3;
      final closingFence = fence + String.fromCharCode(96);
      final source =
          '$fence'
          'latex\nx^2 + y^2\n$closingFence';
      final document = engine.parse(source);
      final node = _findNode(document.blocks, NoteMarkdownNodeType.mathBlock);
      final model = NoteMarkdownMathModel.tryFromNode(
        source: source,
        revision: 1,
        node: node,
      );

      expect(model, isNotNull);
      expect(model!.delimiterType, NoteMarkdownMathDelimiterType.fenced);
      expect(model.language, 'latex');
      expect(
        model.replaceLatex(source, 'x^3', revision: 1),
        '$fence'
        'latex\nx^3\n$closingFence',
      );
    });

    test('rejects stale revisions and changed source slices', () {
      const source = r'$x^2$';
      final document = engine.parse(source);
      final node = _findNode(document.blocks, NoteMarkdownNodeType.inlineMath);
      final model = NoteMarkdownMathModel.tryFromNode(
        source: source,
        revision: 4,
        node: node,
      )!;

      expect(model.isCurrent(source: source, revision: 4), isTrue);
      expect(
        () => model.replaceLatex(source, 'x^3', revision: 5),
        throwsStateError,
      );
      expect(model.isCurrent(source: source, revision: 5), isFalse);
      expect(model.isCurrent(source: r'$x^3$', revision: 4), isFalse);
    });
  });
}
