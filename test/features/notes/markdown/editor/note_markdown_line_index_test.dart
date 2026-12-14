import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_line_index.dart';

void main() {
  group('NoteMarkdownLineIndex', () {
    test('indexes LF, CRLF and trailing empty lines in UTF-16 offsets', () {
      const source = '👋\r\nمرحبا\n';
      final index = NoteMarkdownLineIndex.build(source);
      expect(index.lineCount, 3);
      expect(index.textOf(0), '👋');
      expect(index.textOf(1), 'مرحبا');
      expect(index.textOf(2), isEmpty);
      expect(index.lines[0].start, 0);
      expect(index.lines[0].contentEnd, 2);
      expect(index.lines[0].end, 4);
      expect(index.lineNumberAt(0), 0);
      expect(index.lineNumberAt(2), 0);
      expect(index.lineNumberAt(3), 0);
      expect(index.lineNumberAt(4), 1);
      expect(index.lineNumberAt(source.length), 2);
    });
    test('maps empty source and half-open ranges safely', () {
      final empty = NoteMarkdownLineIndex.build('');
      expect(empty.lineCount, 1);
      expect(empty.lineNumberAt(0), 0);
      expect(empty.linesForRange(0, 0), (first: 0, last: 0));
      final index = NoteMarkdownLineIndex.build('one\ntwo');
      expect(index.linesForRange(1, 4), (first: 0, last: 0));
      expect(index.linesForRange(4, 4), (first: 1, last: 1));
      expect(index.lineNumberAt(-20), 0);
      expect(index.lineNumberAt(500), 1);
    });
  });
  group('NoteMarkdownStructuralIndex', () {
    test('tracks fenced code until a compatible closing fence', () {
      const source = 'before\n~~~dart\n# not a heading\n~~~~\nafter';
      final index = NoteMarkdownStructuralIndex.build(source);
      expect(index.contexts[1].isFenceOpening, isTrue);
      expect(index.contexts[2].kind, NoteMarkdownLineKind.fencedCode);
      expect(index.contexts[3].isFenceClosing, isTrue);
      expect(index.contexts[4].kind, NoteMarkdownLineKind.paragraph);
    });
    test('classifies headings, nested quotes, callouts and list markers', () {
      const source =
          '# عنوان\n> اقتباس\n> > اقتباس متداخل\n'
          '> [!WARNING] انتبه\n  - عنصر\n    1. متداخل';
      final index = NoteMarkdownStructuralIndex.build(source);
      expect(index.contexts[0].kind, NoteMarkdownLineKind.heading);
      expect(index.contexts[1].kind, NoteMarkdownLineKind.blockquote);
      expect(index.contexts[2].quoteDepth, 2);
      expect(index.contexts[3].kind, NoteMarkdownLineKind.callout);
      expect(index.contexts[4].kind, NoteMarkdownLineKind.listItem);
      expect(index.contexts[4].listIndent, 2);
      expect(index.contexts[5].listMarker, '1.');
    });
    test('recognizes table candidates and Setext underlines', () {
      const source = 'Name | Value\n--- | ---\n\nSubtitle\n------';
      final index = NoteMarkdownStructuralIndex.build(source);
      expect(index.contexts[0].kind, NoteMarkdownLineKind.tableCandidate);
      expect(index.contexts[1].kind, NoteMarkdownLineKind.tableCandidate);
      expect(
        index.contexts[4].kind,
        NoteMarkdownLineKind.setextHeadingUnderline,
      );
    });
    test('does not classify fence-looking lines inside an open fence', () {
      final source =
          String.fromCharCodes([96, 96, 96]) + '\n> [!NOTE]\n- item\n';
      final index = NoteMarkdownStructuralIndex.build(source);
      expect(index.contexts[1].kind, NoteMarkdownLineKind.fencedCode);
      expect(index.contexts[2].kind, NoteMarkdownLineKind.fencedCode);
      expect(index.contexts[3].kind, NoteMarkdownLineKind.fencedCode);
      expect(index.contexts[3].isFenceClosing, isFalse);
    });
    test('chooses a conservative preceding block boundary', () {
      const source = 'first\ncontinued\n\n# next\nbody';
      final index = NoteMarkdownStructuralIndex.build(source);
      expect(index.safeBlockStartLine(1), 0);
      expect(index.safeBlockStartLine(4), 3);
    });

    test('tracks lazy and indented list continuations across blank lines', () {
      const source =
          '- first item\n\n  continuation paragraph\n'
          '  - nested item\n\n- sibling item\n\noutside';
      final index = NoteMarkdownStructuralIndex.build(source);
      expect(index.contexts[0].kind, NoteMarkdownLineKind.listItem);
      expect(index.contexts[1].isContextDependent, isTrue);
      expect(index.contexts[2].isContextDependent, isTrue);
      expect(index.contexts[3].kind, NoteMarkdownLineKind.listItem);
      expect(index.contexts[3].listIndent, 2);
      expect(index.requiresFullParse, isTrue);
      expect(index.safeBlockStartLine(2), 0);
    });

    test('tracks lazy blockquote continuation and nested quote depth', () {
      const source = '> outer\n> > nested\ncontinued quote paragraph\n\nend';
      final index = NoteMarkdownStructuralIndex.build(source);
      expect(index.contexts[0].quoteDepth, 1);
      expect(index.contexts[1].quoteDepth, 2);
      expect(index.contexts[2].isContextDependent, isTrue);
      expect(index.contexts[2].quoteDepth, 2);
      expect(index.requiresFullParse, isTrue);
    });

    test('marks math and multiline HTML as stateful contexts', () {
      const math = 'before\n\n\u0024\u0024\nx + y\n\u0024\u0024\n\nafter';
      final mathIndex = NoteMarkdownStructuralIndex.build(math);
      expect(mathIndex.contexts[2].isContextDependent, isTrue);
      expect(mathIndex.contexts[3].contextSignature, 'math:\u0024\u0024');
      expect(mathIndex.contexts[4].isContextDependent, isTrue);
      expect(mathIndex.requiresFullParse, isTrue);

      const html =
          'before\n\n<details>\n<summary>Title</summary>\n'
          'body\n</details>\n\nafter';
      final htmlIndex = NoteMarkdownStructuralIndex.build(html);
      expect(htmlIndex.contexts[2].kind, NoteMarkdownLineKind.htmlBlock);
      expect(htmlIndex.contexts[4].isContextDependent, isTrue);
      expect(htmlIndex.contexts[5].isContextDependent, isTrue);
      expect(htmlIndex.requiresFullParse, isTrue);
    });

    test('marks tables and fenced code as requiring parser state', () {
      const source =
          'before\n\n| a | b |\n| - | - |\n\n'
          '```dart\nfinal value = 1;\n```\n\nafter';
      final index = NoteMarkdownStructuralIndex.build(source);
      expect(index.contexts[2].kind, NoteMarkdownLineKind.tableCandidate);
      expect(index.contexts[5].isFenceOpening, isTrue);
      expect(index.contexts[6].isContextDependent, isTrue);
      expect(index.requiresFullParse, isTrue);
    });
  });
}
