import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_obsidian_syntax.dart';
import 'package:observant/features/notes/utils/note_markdown_extensions.dart';

void main() {
  group('NoteMarkdownExtensions', () {
    test('extracts a trailing anchor without changing the source text', () {
      final suffix = NoteMarkdownExtensions.parseAnchorSuffix(
        'A paragraph.\n\n^source-note',
      );
      expect(suffix, isNotNull);
      expect(suffix!.id, 'source-note');
      expect(suffix.content, 'A paragraph.');
    });

    test(
      'does not interpret a caret ID inside a fenced code block as an anchor',
      () {
        expect(
          NoteMarkdownExtensions.parseAnchorSuffix('```text\n^sample\n```'),
          isNull,
        );
      },
    );

    test(
      'does not interpret a caret ID after a code fence hidden in a comment',
      () {
        expect(
          NoteMarkdownExtensions.parseAnchorSuffix('%%\n```text\n%%\n^sample'),
          isNotNull,
        );
      },
    );

    test('does not interpret a caret ID inside an unclosed block comment as an anchor', () {
      expect(
        NoteMarkdownExtensions.parseAnchorSuffix(
          'paragraph\n%% still hidden\n^sample',
        ),
        isNull,
      );
    });

    test('parses footnote definitions and indented continuation lines', () {
      final definition = NoteMarkdownExtensions.parseFootnoteDefinition(
        '[^source]: First line\n  continued line\n\n  final line',
      );
      expect(definition, isNotNull);
      expect(definition!.id, 'source');
      expect(definition.text, 'First line\ncontinued line\n\nfinal line');
      expect(definition.consumedLines, 4);
    });

    test('parses footnotes from a pre-split line buffer at an offset', () {
      const lines = [
        'preceding paragraph',
        '[^source]: First line',
        '  continued line',
        '',
        '  final line',
        'following paragraph',
      ];

      final definition = NoteMarkdownExtensions.parseFootnoteDefinitionAt(
        lines,
        1,
      );

      expect(definition, isNotNull);
      expect(definition!.id, 'source');
      expect(definition.text, 'First line\ncontinued line\n\nfinal line');
      expect(definition.consumedLines, 4);
      expect(lines[1 + definition.consumedLines], 'following paragraph');
      expect(
        NoteMarkdownExtensions.parseFootnoteDefinitionAt(lines, 6),
        isNull,
      );
    });

    test(
      'removes closed comments but preserves line breaks and fenced code',
      () {
        const source =
            'before %%hidden\ncomment%% after\n```text\n%%literal%%\n```';
        final result = NoteMarkdownExtensions.stripComments(source);
        expect(result.hasUnclosedComment, isFalse);
        expect(
          result.text.replaceAll('\u200B', ''),
          'before \n after\n```text\n%%literal%%\n```',
        );
        expect(result.text.length, source.length);
      },
    );

    test('reports an unclosed comment and hides the remainder', () {
      final result = NoteMarkdownExtensions.stripComments('visible %%hidden');
      expect(result.text.replaceAll('\u200B', ''), 'visible ');
      expect(result.text.length, 'visible %%hidden'.length);
      expect(result.hasUnclosedComment, isTrue);
    });

    test('keeps comments literal inside code and escaped delimiters', () {
      const source = r'`%%literal%%` \%%escaped\%% and %%hidden%% visible';
      final result = NoteMarkdownExtensions.stripComments(source);
      expect(result.hasUnclosedComment, isFalse);
      expect(
        result.text.replaceAll('\u200B', ''),
        r'`%%literal%%` \%%escaped\%% and  visible',
      );
    });

    test('does not treat escaped backticks as escaping a code-span closer', () {
      const source = r'`code\` outside` %%hidden%% visible';
      final result = NoteMarkdownExtensions.stripComments(source);
      expect(result.hasUnclosedComment, isFalse);
      expect(
        result.text.replaceAll('\u200B', ''),
        r'`code\` outside`  visible',
      );
    });

    test('does not let code fences or backticks inside comments change comment state', () {
      const source =
          'before %% comment with `unmatched\n'
          '```text\n%% still hidden\n```\nend %% after';
      final result = NoteMarkdownExtensions.stripComments(source);
      expect(result.hasUnclosedComment, isFalse);
      expect(
        result.text.replaceAll('\u200B', '').replaceAll('\n', ''),
        'before  after',
      );
    });

    test('treats an unmatched fence inside a comment as comment text', () {
      const source = '%% note\n```md\n%%\n[[visible page]]';
      final result = NoteMarkdownExtensions.stripComments(source);
      expect(result.hasUnclosedComment, isFalse);
      expect(result.text.replaceAll('\u200B', ''), '\n\n\n[[visible page]]');
    });

    test('does not let an unmatched inline backtick hide later comments', () {
      const source = 'literal ` unmatched %%private%% visible';
      final result = NoteMarkdownExtensions.stripComments(source);
      expect(result.hasUnclosedComment, isFalse);
      expect(
        result.text.replaceAll('\u200B', ''),
        'literal ` unmatched  visible',
      );
    });

    test(
      'does not let a fake fence inside a comment hide later wiki links',
      () {
        const source = '%% note\n```md\n%%\n[[visible page]]';
        final codeRanges = NoteMarkdownExtensions.codeRanges(source);
        expect(
          NoteMarkdownExtensions.isOffsetInsideCodeRanges(
            codeRanges,
            source.indexOf('[[visible'),
          ),
          isFalse,
        );
        expect(
          NoteObsidianSyntax.extractWikiLinks(source)
              .map((link) => link.target),
          ['visible page'],
        );
        expect(NoteObsidianSyntax.extractTags(source), isEmpty);
      },
    );

    test('does not expose footnotes inside comments', () {
      const source = 'visible [^real] %% [^hidden] and ^[private] %%';
      final tokens = NoteMarkdownExtensions.extractInlineFootnotes(source);
      expect(tokens, hasLength(1));
      expect(tokens.single.content, 'real');
    });

    test('extracts inline footnotes and references but ignores inline and fenced code', () {
      const source =
          'Claim [^source] and inline ^[details] plus `[^code]`.\n'
          '```md\n[^fenced]: hidden\n^[also-hidden]\n```';
      final tokens = NoteMarkdownExtensions.extractInlineFootnotes(source);
      expect(tokens, hasLength(2));
      expect(tokens[0].content, 'source');
      expect(tokens[0].isInline, isFalse);
      expect(tokens[1].content, 'details');
      expect(tokens[1].isInline, isTrue);
    });

    test(
      'does not let an unmatched inline backtick hide later WikiLinks or tags',
      () {
        const source = 'literal ` unmatched [[visible link]] #visible-tag';
        expect(
          NoteObsidianSyntax.extractWikiLinks(source)
              .map((link) => link.target),
          ['visible link'],
        );
        expect(NoteObsidianSyntax.extractTags(source), ['visible-tag']);
      },
    );

    test('treats a backslash before an inline-code closer as code content', () {
      const source = r'`code\` outside` [[visible]]';
      final ranges = NoteMarkdownExtensions.codeRanges(source);
      expect(
        NoteMarkdownExtensions.isOffsetInsideCodeRanges(
          ranges,
          source.indexOf('code'),
        ),
        isTrue,
      );
      expect(
        NoteMarkdownExtensions.isOffsetInsideCodeRanges(
          ranges,
          source.indexOf('outside'),
        ),
        isFalse,
      );
      expect(
        NoteObsidianSyntax.extractWikiLinks(source).map((link) => link.target),
        ['visible'],
      );
    });

    test('does not pair inline code delimiters across a fenced code block', () {
      const source =
          '`unclosed before fence\n```dart\n`inside fence`\n```\n[[visible link]]';
      expect(NoteMarkdownExtensions.codeRanges(source), hasLength(1));
    });
  });
}
