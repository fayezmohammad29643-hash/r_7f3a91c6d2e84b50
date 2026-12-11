import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_clipboard_import_parser.dart';

void main() {
  group('NoteClipboardImportParser', () {
    test('transfers large Markdown parses through an isolate-safe payload', () async {
      final source = List<String>.generate(
        1200,
        (index) => '## Section $index',
      ).join('\n');

      final payload = await compute<Map<String, Object?>, Map<String, Object?>>(
        parseNoteClipboardImportInIsolate,
        {
          'plain_text': source,
          'page_id': 'page-1',
        },
        debugLabel: 'test-note-clipboard-parse',
      );
      final result = NoteClipboardImportResult.fromTransferPayload(payload);

      expect(result.kind, NoteClipboardImportKind.markdown);
      expect(result.blocks, hasLength(1200));
      expect(result.blocks.first.type, 'heading');
      expect(result.blocks.last.data['text'], 'Section 1199');
    });

    test('converts a Markdown pipe table to a structured table block', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
| الوقت | النشاط |
|:------|:------:|
| 07:30 | الإفطار |
| 08:00 | الرياضة |
| 09:00 | الدراسة |
''',
      );

      expect(result.kind, NoteClipboardImportKind.markdownTable);
      expect(result.blocks, hasLength(1));
      expect(result.blocks.single.type, 'table');
      expect(result.blocks.single.data['table_rows'], [
        ['الوقت', 'النشاط'],
        ['07:30', 'الإفطار'],
        ['08:00', 'الرياضة'],
        ['09:00', 'الدراسة'],
      ]);
      expect(result.blocks.single.data['table_alignments'], ['left', 'center']);
      expect(result.blocks.single.data['table_has_header'], isTrue);
    });

    test('converts tab-separated spreadsheet clipboard content', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'Name\tAge\nAli\t20\nSara\t22',
      );

      expect(result.kind, NoteClipboardImportKind.tabSeparatedTable);
      expect(result.blocks.single.type, 'table');
      expect(result.blocks.single.data['table_rows'], [
        ['Name', 'Age'],
        ['Ali', '20'],
        ['Sara', '22'],
      ]);
      expect(result.blocks.single.data['table_has_header'], isFalse);
    });

    test('parses quoted CSV values containing commas and newlines', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'Name,Description\nAli,"Books, pens"\nSara,"First line\nSecond line"',
      );

      expect(result.kind, NoteClipboardImportKind.commaSeparatedTable);
      expect(result.blocks.single.data['table_rows'], [
        ['Name', 'Description'],
        ['Ali', 'Books, pens'],
        ['Sara', 'First line\nSecond line'],
      ]);
    });

    test('imports HTML tables copied from spreadsheet or document apps', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'Name\tValue\nAlpha\t1',
        html: '''
<html><body><table><tr><th>Name</th><th>Value</th></tr>
<tr><td>Alpha</td><td>1</td></tr></table></body></html>
''',
      );

      expect(result.kind, NoteClipboardImportKind.htmlTable);
      expect(result.blocks.single.type, 'table');
      expect(result.blocks.single.data['table_rows'], [
        ['Name', 'Value'],
        ['Alpha', '1'],
      ]);
      expect(result.blocks.single.data['table_has_header'], isTrue);
    });

    test('preserves fenced code and its language', () {
      const source = '''
```dart
void main() {
  print('Hello');
}
```
''';
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: source,
      );

      expect(result.kind, NoteClipboardImportKind.fencedCode);
      expect(result.blocks.single.type, 'code');
      expect(result.blocks.single.data['code_language'], 'dart');
      expect(result.blocks.single.data['text'], "void main() {\n  print('Hello');\n}");
    });

    test('keeps fenced HTML source as code instead of importing its table', () {
      const source = '''
```html
<table>
  <tr><td>one</td><td>two</td></tr>
</table>
```
''';
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: source,
      );

      expect(result.kind, NoteClipboardImportKind.fencedCode);
      expect(result.blocks.single.type, 'code');
      expect(result.blocks.single.data['code_language'], 'html');
      expect(result.blocks.single.data['text'], contains('<table>'));
    });

    test('keeps fenced CSV and TSV as language-labelled code blocks', () {
      final csv = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
```csv
name,category,priority,status
Knowledge,Research,High,Active
Editor,Development,High,Active
```
''',
      );
      final tsv = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '```tsv\nالاسم\tالتصنيف\nالمعرفة\tبحث\n```',
      );

      expect(csv.blocks.single.type, 'code');
      expect(csv.blocks.single.data['code_language'], 'csv');
      expect(csv.blocks.single.data['text'], contains('Knowledge,Research'));
      expect(tsv.blocks.single.type, 'code');
      expect(tsv.blocks.single.data['code_language'], 'tsv');
      expect(tsv.blocks.single.data['text'], contains('المعرفة\tبحث'));
    });

    test('imports unfenced CSV and TSV clipboard data as editable tables', () {
      final csv = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'name,category\nKnowledge,Research\nEditor,Development',
      );
      final tsv = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'الاسم\tالتصنيف\nالمعرفة\tبحث\nالمحرر\tتطوير',
      );

      expect(csv.blocks.single.type, 'table');
      expect(csv.blocks.single.data['table_rows'], [
        ['name', 'category'],
        ['Knowledge', 'Research'],
        ['Editor', 'Development'],
      ]);
      expect(tsv.blocks.single.type, 'table');
      expect(tsv.blocks.single.data['table_rows'], [
        ['الاسم', 'التصنيف'],
        ['المعرفة', 'بحث'],
        ['المحرر', 'تطوير'],
      ]);
    });

    test('keeps fenced HTML as source code and separates horizontal rules', () {
      final html = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '```html\n<h1>Knowledge</h1>\n<table></table>\n```',
      );
      final separated = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'Before\n\n---\n\nAfter',
      );

      expect(html.blocks.single.type, 'code');
      expect(html.blocks.single.data['code_language'], 'html');
      expect(html.blocks.single.data['text'], contains('<h1>Knowledge</h1>'));
      expect(separated.blocks.map((block) => block.type), [
        'paragraph',
        'divider',
        'paragraph',
      ]);
    });

    test('asks before treating an unfenced code-looking paste as code', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: "void main() {\n  print('Hello');\n}",
      );

      expect(result.kind, NoteClipboardImportKind.detectedCode);
      expect(result.requiresCodeConfirmation, isTrue);
      expect(result.blocks.single.type, 'code');
      expect(result.blocks.single.data['code_language'], 'dart');
    });

    test('converts Markdown headings, lists, quotes and inline marks', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
## عنوان
- **مهم**
> اقتباس
''',
      );

      expect(result.kind, NoteClipboardImportKind.markdown);
      expect(result.blocks.map((block) => block.type), ['heading', 'bullet', 'quote']);
      expect(result.blocks[0].data['level'], 2);
      expect(result.blocks[1].data['text'], 'مهم');
      expect(result.blocks[1].data['marks'], isNotEmpty);
    });

    test('keeps footnote continuation lines separate from the next paragraph', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'Before\n[^source]: First line\n  continued line\n\nAfter',
      );

      expect(result.blocks.map((block) => block.type), [
        'paragraph',
        'footnote_definition',
        'paragraph',
      ]);
      expect(result.blocks[1].data['footnote_id'], 'source');
      expect(result.blocks[1].data['text'], 'First line\ncontinued line');
      expect(result.blocks[2].data['text'], 'After');
    });

    test('converts Obsidian callouts and retains their fold state', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '> [!WARNING]- انتبه\n> نص التحذير',
      );

      expect(result.blocks.single.type, 'callout');
      expect(result.blocks.single.data['callout_type'], 'warning');
      expect(result.blocks.single.data['callout_title'], 'انتبه');
      expect(result.blocks.single.data['callout_foldable'], isTrue);
      expect(result.blocks.single.data['collapsed'], isTrue);
      expect(result.blocks.single.data['text'], 'نص التحذير');
    });

    test('keeps adjacent callouts as separate structured blocks', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
> [!WARNING] Heads up
> Warning body
> [!TIP] Helpful
> Tip body
''',
      );

      expect(result.blocks, hasLength(2));
      expect(result.blocks.map((block) => block.type), ['callout', 'callout']);
      expect(result.blocks.map((block) => block.data['callout_type']), ['warning', 'tip']);
      expect(result.blocks.map((block) => block.data['callout_title']), ['Heads up', 'Helpful']);
      expect(result.blocks.map((block) => block.data['text']), ['Warning body', 'Tip body']);
    });

    test('preserves Markdown heading levels from H1 through H6', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
# المستوى الأول
## المستوى الثاني
### المستوى الثالث
#### المستوى الرابع
##### المستوى الخامس
###### المستوى السادس
''',
      );

      expect(result.blocks, hasLength(6));
      expect(result.blocks.map((block) => block.type), everyElement(equals('heading')));
      expect(
        result.blocks.map((block) => block.data['level']),
        [1, 2, 3, 4, 5, 6],
      );
    });

    test('preserves all six heading levels as distinct metadata', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '# H1\n## H2\n### H3\n#### H4\n##### H5\n###### H6',
      );

      expect(result.blocks.map((block) => block.data['level']), [1, 2, 3, 4, 5, 6]);
      expect(result.blocks.every((block) => block.type == 'heading'), isTrue);
    });

    test('converts HTML heading elements to their original levels', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'عنوان أول عنوان ثان عنوان ثالث',
        html: '<h1>عنوان أول</h1><h2>عنوان ثان</h2><h3>عنوان ثالث</h3>',
      );

      expect(result.blocks.map((block) => block.type), everyElement(equals('heading')));
      expect(
        result.blocks.map((block) => block.data['level']),
        [1, 2, 3],
      );
    });

    test('preserves nested Markdown list hierarchy', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
- عنصر رئيسي
  - عنصر فرعي
    - عنصر فرعي أعمق
1. خطوة رئيسية
  1. خطوة فرعية
''',
      );

      expect(result.blocks.map((block) => block.type), [
        'bullet', 'bullet', 'bullet', 'numbered', 'numbered',
      ]);
      expect(result.blocks.map((block) => block.data['indent']), [null, 1, 2, null, 1]);
    });

    test('turns quoted blank lines into progressively nested blockquotes', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
> First quote
>
> Second quote
>
> Third quote
''',
      );

      expect(result.blocks.map((block) => block.type), ['quote', 'quote', 'quote']);
      expect(result.blocks.map((block) => block.data['indent']), [null, 1, 2]);
    });

    test('preserves nested HTML list hierarchy from rich clipboard HTML', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'Parent Child',
        html: '<ul><li>Parent<ul><li>Child</li></ul></li></ul>',
      );

      expect(result.blocks.map((block) => block.type), ['bullet', 'bullet']);
      expect(result.blocks.map((block) => block.data['text']), ['Parent', 'Child']);
      expect(result.blocks.map((block) => block.data['indent']), [null, 1]);
    });

    test('prefers structured Markdown source when clipboard HTML is flattened', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
```mermaid
flowchart TD
  A[Start] --> B[Finish]
```
''',
        html: '<div>flowchart TD A[Start] --&gt; B[Finish]</div>',
      );

      expect(result.blocks, hasLength(1));
      expect(result.blocks.single.type, 'diagram');
      expect(result.blocks.single.data['source'], contains('flowchart TD'));
    });

    test('imports display math as a dedicated editable math block', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: r'''
المعادلة الشهيرة:
$$
E = mc^2
$$
''',
      );

      expect(result.blocks.map((block) => block.type), ['paragraph', 'math']);
      expect(result.blocks.last.data['latex'], 'E = mc^2');
      expect(result.blocks.last.data['display'], isTrue);
    });

    test('imports the benchmark heading-prefixed long display-math fence', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: r'''
اختبار المعادلات الطويلة:
# $$
\int_a^b f(x),dx
F(b)-F(a)
$$
''',
      );

      expect(result.blocks.map((block) => block.type), ['paragraph', 'math']);
      expect(result.blocks.last.data['latex'], contains(r'\int_a^b f(x),dx'));
      expect(result.blocks.last.data['latex'], contains('F(b)-F(a)'));
    });

    test('parses inline math and Obsidian superscript/subscript shorthand', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: r'E = mc^2; H~2~O; formula $A=\pi r^2$',
      );

      expect(result.blocks, hasLength(1));
      final paragraph = result.blocks.single;
      expect(paragraph.type, 'paragraph');
      expect(paragraph.data['text'], contains(r'$A=\pi r^2$'));
      final marks = paragraph.data['marks'] as List;
      expect(marks.any((mark) => mark['script'] == 'super'), isTrue);
      expect(marks.any((mark) => mark['script'] == 'sub'), isTrue);
    });

    test('imports standalone wiki links and note/section embeds', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
[[إدارة المشاريع]]
![[إدارة المشاريع]]
![[إدارة المشاريع#خطة التنفيذ]]
''',
      );

      expect(result.blocks.map((block) => block.type), [
        'page_link',
        'note_embed',
        'note_embed',
      ]);
      expect(result.blocks.map((block) => block.data['target_page_title']),
          everyElement('إدارة المشاريع'));
      expect(result.blocks[2].data['wiki_heading'], 'خطة التنفيذ');
      expect(result.blocks.every((block) => block.data['target_page_id'] == ''), isTrue);
    });

    test('imports inline wiki links and tags without changing their visible text', () {
      const source = '[[إدارة المشاريع|قاعدة المعرفة]] and #مشاريع';
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: source,
      );

      expect(result.blocks, hasLength(1));
      expect(result.blocks.single.data['text'], source);
    });

    test('preserves special characters and backslashes inside inline code', () {
      const source = r'''# @ \ / ' " & < > { } [ ] ( ) * ^ % $''';
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '`$source`',
      );

      expect(result.blocks.single.data['text'], source);
      final marks = result.blocks.single.data['marks'] as List;
      expect(marks.single['inline_code'], isTrue);
    });

    test('preserves ordinary backslashes in prose while unescaping Markdown punctuation', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: r'**Path:** C:\temp\notes and escaped \*asterisks\*',
      );

      expect(result.blocks.single.data['text'], r'Path: C:\temp\notes and escaped *asterisks*');
    });

    test('keeps right, center, and left table alignment as physical values', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
| Right | Center | Left |
| ---: | :---: | :--- |
| 100 | 200 | 300 |
''',
      );

      expect(result.blocks.single.data['table_alignments'], ['right', 'center', 'left']);
    });

    test('recognizes common Mermaid diagram families without a language label', () {
      const sources = [
        '```mermaid\nsequenceDiagram\n  User->>Editor: Type\n```',
        '```mermaid\nerDiagram\n  USER ||--o{ NOTE : creates\n```',
        '```mermaid\ngantt\n  title Roadmap\n  task :a1, 2026-11-01, 5d\n```',
        '```mermaid\nmindmap\n  root((Knowledge))\n    Notes\n```',
      ];
      final expectedKinds = ['sequence', 'er', 'gantt', 'mindmap'];

      for (var index = 0; index < sources.length; index++) {
        final result = NoteClipboardImportParser.parse(
          pageId: 'page-1',
          plainText: sources[index],
        );
        expect(result.blocks, hasLength(1), reason: sources[index]);
        expect(result.blocks.single.type, 'diagram', reason: sources[index]);
        expect(
          result.blocks.single.data['diagram_kind'],
          expectedKinds[index],
          reason: sources[index],
        );
      }
    });

    test('imports Mermaid flowcharts and charts as visual document blocks', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
```mermaid
flowchart TD
  A[Start] --> B[Finish]
```
```mermaid
xychart-beta
  x-axis [A, B]
  y-axis 0 --> 100
  bar [20, 40]
```
''',
      );

      expect(result.blocks.map((block) => block.type), ['diagram', 'chart']);
      expect(result.blocks.first.data['diagram_kind'], 'flowchart');
      expect(result.blocks.first.data['source'], contains('A[Start]'));
      expect(result.blocks.last.data['source'], contains('xychart-beta'));
    });

    test('imports document YAML frontmatter before the note body', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
---
title: Knowledge Base
status: in-progress
priority: high
tags:
  - research
  - development
---
# Introduction
Body text.
''',
      );

      expect(result.blocks.first.type, 'properties');
      final properties = result.blocks.first.data['properties'] as Map;
      expect(properties['title'], 'Knowledge Base');
      expect(properties['status'], 'in-progress');
      expect(properties['priority'], 'high');
      expect(properties['tags'], ['research', 'development']);
      expect(result.blocks[1].type, 'heading');
      expect(result.blocks[1].data['level'], 1);
      expect(result.blocks[2].type, 'paragraph');
    });

    test('does not misread Markdown horizontal-rule sections as YAML properties', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
---
## 20. اختبار الروابط الخارجية
- [Flutter](https://flutter.dev)
- [Dart](https://dart.dev)
---
## 21. قسم لاحق
''',
      );

      expect(result.blocks.any((block) => block.type == 'properties'), isFalse);
      expect(result.blocks.map((block) => block.type), [
        'divider',
        'heading',
        'bullet',
        'bullet',
        'divider',
        'heading',
      ]);
      expect(result.blocks[1].data['level'], 2);
      expect(result.blocks[1].data['text'], '20. اختبار الروابط الخارجية');
    });

    test('imports fenced YAML frontmatter as structured properties', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '''
```yaml
---
title: "Knowledge Base"
status: in-progress
priority: high
tags:
  - knowledge
  - research
---
```
''',
      );

      expect(result.blocks, hasLength(1));
      expect(result.blocks.single.type, 'properties');
      final properties = result.blocks.single.data['properties'] as Map;
      expect(properties['title'], 'Knowledge Base');
      expect(properties['status'], 'in-progress');
      expect(properties['priority'], 'high');
      expect(properties['tags'], ['knowledge', 'research']);
    });

    test('converts Obsidian HTML Callouts to typed Callout blocks', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'Warning: نص التحذير',
        html: '''
<div class="callout" data-callout="warning">
  <div class="callout-title"><div class="callout-title-inner">تنبيه مهم</div></div>
  <div class="callout-content"><p>نص التحذير</p></div>
</div>
''',
      );

      expect(result.blocks, hasLength(1));
      expect(result.blocks.single.type, 'callout');
      expect(result.blocks.single.data['callout_type'], 'warning');
      expect(result.blocks.single.data['callout_title'], 'تنبيه مهم');
      expect(result.blocks.single.data['text'], 'نص التحذير');
    });

    test('renders standalone tag collections as structured tags', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '#معرفة #مشاريع #تقنية/Flutter',
      );

      expect(result.blocks, hasLength(1));
      expect(result.blocks.single.type, 'tags');
      expect(result.blocks.single.data['tags'], ['معرفة', 'مشاريع', 'تقنية/Flutter']);
    });

    test('keeps code blocks left-to-right even in Arabic notes', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '```dart\nfinal total = 1;\n```',
      );

      expect(result.blocks.single.type, 'code');
      expect(result.blocks.single.data['text_direction'], 'ltr');
    });

    test('leaves ordinary prose as plain text', () {
      const source = 'هذا نص عادي، وليس جدولاً ولا كتلة كود.';
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: source,
      );

      expect(result.kind, NoteClipboardImportKind.plainText);
      expect(result.isStructured, isFalse);
      expect(result.plainText, source);
    });


    test('supports a single spreadsheet row with tab-separated columns', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'First\tSecond\tThird',
      );

      expect(result.kind, NoteClipboardImportKind.tabSeparatedTable);
      final rows = result.blocks.single.data['table_rows'] as List;
      expect(rows.first, ['First', 'Second', 'Third']);
    });

    test('handles escaped pipe characters inside Markdown table cells', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: r'''
| Name | Expression |
| --- | --- |
| A | x \| y |
''',
      );

      expect(result.kind, NoteClipboardImportKind.markdownTable);
      final rows = result.blocks.single.data['table_rows'] as List;
      expect(rows[1][1], 'x | y');
    });

    test('imports an HTML table pasted as literal text', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '<table><tbody><tr><td>A</td><td>B</td></tr>'
            '<tr><td>1</td><td>2</td></tr></tbody></table>',
      );

      expect(result.kind, NoteClipboardImportKind.htmlTable);
      expect(result.blocks.single.type, 'table');
      expect(result.blocks.single.data['table_has_header'], isFalse);
      expect(result.blocks.single.data['table_rows'], [
        ['A', 'B'],
        ['1', '2'],
      ]);
    });

    test('preserves HTML table text alignment when available', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'A\tB\n1\t2',
        html: '<table><tr><th style="text-align:center">A</th>'
            '<th align="right">B</th></tr><tr><td>1</td><td>2</td></tr></table>',
      );

      expect(result.blocks.single.data['table_alignments'], ['center', 'right']);
    });

    test('keeps safe HTML links but strips unsafe link targets', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'unsafe safe',
        html: '<p><a href="javascript:alert(1)">unsafe</a> '
            '<a href="https://example.com">safe</a></p>',
      );

      final paragraph = result.blocks.single;
      expect(paragraph.data['text'], 'unsafe safe');
      final marks = paragraph.data['marks'] as List;
      expect(marks, hasLength(1));
      expect(marks.single['link'], 'https://example.com');
    });

    test('converts basic HTML ordered lists and blockquotes', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'First\nSecond',
        html: '<ol><li>First</li><li><strong>Second</strong></li></ol>'
            '<blockquote><p>Quoted text</p></blockquote>',
      );

      expect(result.blocks.map((block) => block.type), ['numbered', 'numbered', 'quote']);
      expect(result.blocks[0].data['text'], 'First');
      expect(result.blocks[1].data['text'], 'Second');
      expect(result.blocks[2].data['text'], 'Quoted text');
    });

    test('preserves indentation in preformatted HTML code', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'void main() {}',
        html: '<pre><code>void main() {\n  print("Hi");\n}</code></pre>',
      );

      expect(result.blocks.single.type, 'code');
      expect(result.blocks.single.data['text'], 'void main() {\n  print("Hi");\n}');
    });

    test('asks before converting a one-line code statement', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: "print('Hello');",
      );

      expect(result.requiresCodeConfirmation, isTrue);
      expect(result.blocks.single.type, 'code');
    });

    test('imports footnote definitions, references and inline footnotes', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'Claim [^source] and inline ^[extra].\n\n[^source]: Reference text',
      );

      expect(result.blocks.map((block) => block.type), ['paragraph', 'footnote_definition']);
      expect(result.blocks.first.data['text'], 'Claim [^source] and inline ^[extra].');
      expect(result.blocks.last.data['footnote_id'], 'source');
      expect(result.blocks.last.data['text'], 'Reference text');
    });

    test('keeps adjacent footnote tokens distinct from superscript syntax', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'Text [^first] then ^[inline note] and x^2.',
      );

      expect(
        result.blocks.single.data['text'],
        'Text [^first] then ^[inline note] and x2.',
      );
      final marks = (result.blocks.single.data['marks'] as List?) ?? const [];
      expect(marks, hasLength(1));
      expect((marks.single as Map)['script'], 'super');
    });

    test('imports a comment-only Markdown source as a hidden-capable paragraph', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '%%private note%%',
      );
      expect(result.blocks, hasLength(1));
      expect(result.blocks.single.type, 'paragraph');
      expect(result.blocks.single.data['text'], '%%private note%%');
    });

    test('ignores fence-looking lines inside Obsidian comments when classifying paste', () {
      const source = '%% comment\n```text\n%%\n[[visible page]]';
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: source,
      );

      expect(result.kind, NoteClipboardImportKind.markdown);
      expect(result.blocks.any((block) => block.type == 'page_link'), isTrue);
      expect(result.blocks.any((block) => block.type == 'code'), isFalse);
    });

    test('keeps Markdown constructs inside Obsidian comments as ordinary text', () {
      const source = 'Visible paragraph\n%%\n[[Hidden page]]\n'
          '# Hidden heading\n[^hidden]: Hidden footnote\n%%\nVisible ending';
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: source,
      );

      expect(result.blocks.any((block) => block.type == 'page_link'), isFalse);
      expect(result.blocks.any((block) => block.type == 'heading'), isFalse);
      expect(result.blocks.any((block) => block.type == 'footnote_definition'), isFalse);
      expect(result.blocks.single.data['text'], contains('[[Hidden page]]'));
      expect(result.blocks.single.data['text'], contains('[^hidden]: Hidden footnote'));
    });

    test('attaches Obsidian block IDs and recognizes self block references', () {
      final paragraph = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'Important paragraph\n^important',
      );
      final selfLink = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '[[#^important]]',
      );

      expect(paragraph.blocks.single.data['obsidian_block_id'], 'important');
      expect(selfLink.blocks.single.data['wiki_self_reference'], isTrue);
      expect(selfLink.blocks.single.data['target_page_id'], 'page-1');
      expect(selfLink.blocks.single.data['wiki_block_id'], 'important');
      expect(selfLink.blocks.single.data.containsKey('missing_target'), isFalse);
    });

    test('attaches block IDs to each block in a multi-block Markdown import', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'First paragraph\n^first-id\n\nSecond paragraph\n^second-id',
      );

      expect(result.blocks, hasLength(2));
      expect(result.blocks.first.data['obsidian_block_id'], 'first-id');
      expect(result.blocks.last.data['obsidian_block_id'], 'second-id');
    });

    test('does not attach block IDs that appear inside code or comments', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: 'Visible paragraph\n\n```text\n^inside-code\n```\n\n'
            '%%\n^inside-comment\n%%',
      );

      expect(
        result.blocks.where((block) => block.data.containsKey('obsidian_block_id')),
        isEmpty,
      );
      expect(result.blocks.any((block) => block.type == 'code'), isTrue);
    });

    test('parses typed YAML Properties including inline lists and Arabic keys', () {
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: '---\ntitle: "Research"\nactive: true\npriority: 3\ntags: [read, "deep work"]\nالمصدر: دفتر\n---\nBody',
      );
      final properties = result.blocks.first.data['properties'] as Map;
      expect(result.blocks.first.type, 'properties');
      expect(properties['title'], 'Research');
      expect(properties['active'], isTrue);
      expect(properties['priority'], 3);
      expect(properties['tags'], ['read', 'deep work']);
      expect(properties['المصدر'], 'دفتر');
    });

    test('reports when a large imported table exceeds the editor limit', () {
      final rows = List<String>.generate(105, (index) => 'R$index\tA\tB').join('\n');
      final result = NoteClipboardImportParser.parse(
        pageId: 'page-1',
        plainText: rows,
      );

      expect(result.blocks.single.data['table_rows'], hasLength(100));
      expect(result.truncatedTable, isTrue);
    });
  });
}
