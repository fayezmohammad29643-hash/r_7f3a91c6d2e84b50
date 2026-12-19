import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/interactive/mermaid/note_markdown_mermaid_model.dart';
import 'package:observant/features/notes/markdown/interactive/mermaid/note_markdown_mermaid_security.dart';
import 'package:observant/features/notes/markdown/interactive/mermaid/note_markdown_mermaid_validator.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  const engine = NoteMarkdownEngine();
  final supported = NoteMarkdownMermaidValidator.installedSupportedDiagramTypes;

  NoteMarkdownMermaidModel modelFor(String body) {
    final source = 'before\n\n```mermaid\n$body\n```\n\nafter';
    final document = engine.parse(source);
    final node = document.blocks.singleWhere(
      (item) => item.type == NoteMarkdownNodeType.mermaidBlock,
    );
    final model = NoteMarkdownMermaidModel.tryFromNode(
      source: source,
      revision: 7,
      node: node,
    );
    expect(model, isNotNull);
    return model!;
  }

  group('NoteMarkdownMermaidModel', () {
    test('captures exact block source, body, revision and source range', () {
      const body = 'flowchart TD\n  A --> B';
      final model = modelFor(body);

      expect(model.revision, 7);
      expect(model.language, 'mermaid');
      expect(model.mermaidSource.trim(), body);
      expect(model.sourceSnapshot, startsWith('```mermaid'));
      expect(
        model.isCurrent(
          source: 'before\n\n```mermaid\n$body\n```\n\nafter',
          revision: 7,
        ),
        isTrue,
      );
      expect(model.isCurrent(source: 'changed', revision: 7), isFalse);
      expect(
        model.isCurrent(source: model.sourceSnapshot, revision: 8),
        isFalse,
      );
    });

    test('rejects nodes that cannot be mapped to the exact source', () {
      final source = '```mermaid\nflowchart TD\n```';
      final node = engine.parse(source).blocks.single;
      final invalid = NoteMarkdownNode(
        type: NoteMarkdownNodeType.mermaidBlock,
        range: NoteMarkdownSourceRange(0, source.length + 1),
        stableId: 'stale',
        rawSource: source,
        text: 'flowchart TD',
      );

      expect(
        NoteMarkdownMermaidModel.tryFromNode(
          source: source,
          revision: 1,
          node: invalid,
        ),
        isNull,
      );
      expect(
        NoteMarkdownMermaidModel.tryFromNode(
          source: source,
          revision: 1,
          node: node.copyWith(stableId: ''),
        ),
        isNull,
      );
    });
  });

  group('NoteMarkdownMermaidValidator', () {
    NoteMarkdownMermaidValidator validator({
      bool Function(String source)? parse,
    }) => NoteMarkdownMermaidValidator(
      supportedDiagramTypes: supported,
      syntaxValidator: parse ?? (_) => true,
    );

    test('validates with the installed mermaid_core parser', () {
      final result = NoteMarkdownMermaidValidator.forInstalledRenderer()
          .validate(modelFor('flowchart TD\nA --> B'));

      expect(result.status, NoteMarkdownMermaidValidationStatus.valid);
      expect(result.diagramType, 'flowchart');
    });

    test('keeps flowchart arrows safe while rejecting HTML tags', () {
      expect(
        NoteMarkdownMermaidSecurity.isSafeSource('flowchart TD\nA --> B'),
        isTrue,
      );
      expect(
        NoteMarkdownMermaidSecurity.isSafeSource('<script>run()</script>'),
        isFalse,
      );
      expect(
        NoteMarkdownMermaidSecurity.isSafeSource('&lt;script&gt;'),
        isFalse,
      );
    });

    test('accepts a safe diagram accepted by the configured parser', () {
      final result = validator().validate(modelFor('flowchart TD\nA --> B'));

      expect(result.status, NoteMarkdownMermaidValidationStatus.valid);
      expect(result.isValid, isTrue);
      expect(result.mayRender, isTrue);
      expect(result.diagramType, 'flowchart');
      expect(result.diagnostic, isNull);
    });

    test('distinguishes empty source', () {
      final result = validator().validate(modelFor('  \n  '));

      expect(result.status, NoteMarkdownMermaidValidationStatus.empty);
      expect(result.diagnostic!.code, 'mermaid-empty');
    });

    test('blocks unsafe source before invoking the parser', () {
      var parserCalls = 0;
      final result = validator(
        parse: (_) {
          parserCalls++;
          return true;
        },
      ).validate(modelFor('flowchart TD\nA --> B\nclick A "https://bad.test"'));

      expect(result.status, NoteMarkdownMermaidValidationStatus.unsafe);
      expect(result.diagnostic!.code, 'mermaid-unsafe-source');
      expect(parserCalls, 0);
      expect(result.mayRender, isFalse);
    });

    test('reports unsupported diagram types without calling the parser', () {
      var parserCalls = 0;
      final result = validator(
        parse: (_) {
          parserCalls++;
          return true;
        },
      ).validate(modelFor('unknownDiagram\nA --> B'));

      expect(result.status, NoteMarkdownMermaidValidationStatus.unsupported);
      expect(result.diagnostic!.code, 'mermaid-unsupported-diagram-type');
      expect(parserCalls, 0);
    });

    test('reports a missing declaration as invalid', () {
      final result = validator().validate(modelFor('A --> B'));

      expect(result.status, NoteMarkdownMermaidValidationStatus.invalid);
      expect(result.diagnostic!.code, 'mermaid-missing-diagram-declaration');
    });

    test('reports parser rejection as invalid', () {
      final result = validator(parse: (_) => false)
          .validate(modelFor('flowchart TD\nA --> B'));

      expect(result.status, NoteMarkdownMermaidValidationStatus.invalid);
      expect(result.diagnostic!.code, 'mermaid-invalid-syntax');
      expect(result.mayRender, isFalse);
    });

    test('contains parser exceptions without exposing exception content', () {
      final result = validator(
        parse: (_) => throw StateError('sensitive diagram source'),
      ).validate(modelFor('flowchart TD\nA --> B'));

      expect(result.status, NoteMarkdownMermaidValidationStatus.invalid);
      expect(result.diagnostic!.code, 'mermaid-parser-failure');
      expect(result.diagnostic!.message, isNot(contains('sensitive')));
    });

    test('detects declarations after comments and YAML frontmatter', () {
      expect(
        NoteMarkdownMermaidValidator.detectDiagramType(
          '---\ntitle: Demo\n---\n%% comment\nsequenceDiagram\nA->>B: hi',
        ),
        'sequence',
      );
      expect(
        NoteMarkdownMermaidValidator.detectDiagramType(
          '%% comment\n\ngraph TD\nA --> B',
        ),
        'flowchart',
      );
    });

    test('recognizes Mermaid aliases used by the Markdown engine', () {
      expect(
        NoteMarkdownMermaidValidator.detectDiagramType(
          'stateDiagram-v2\n[*] --> A',
        ),
        'state',
      );
      expect(
        NoteMarkdownMermaidValidator.detectDiagramType(
          'C4Context\nPerson(a, "A")',
        ),
        'c4',
      );
    });
  });
}
