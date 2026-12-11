import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/note_live_preview_syntax.dart';
import 'package:observant/features/notes/models/note_block.dart';

void main() {
  final createdAt = DateTime.utc(2026, 12, 1);

  NoteBlock block(String type, Map<String, dynamic> data) => NoteBlock(
        id: 'block-1',
        pageId: 'page-1',
        type: type,
        data: data,
        orderIndex: 0,
        createdAt: createdAt,
        updatedAt: createdAt,
      );

  group('NoteLivePreviewSyntax', () {
    test('exposes heading, list, checklist and quote prefixes', () {
      expect(
        NoteLivePreviewSyntax.blockPrefix(block('heading', {'level': 6})),
        '###### ',
      );
      expect(NoteLivePreviewSyntax.blockPrefix(block('bullet', const {})), '- ');
      expect(NoteLivePreviewSyntax.blockPrefix(block('numbered', const {})), '1. ');
      expect(
        NoteLivePreviewSyntax.blockPrefix(block('checklist', {'checked': true})),
        '- [x] ',
      );
      expect(NoteLivePreviewSyntax.blockPrefix(block('quote', const {})), '> ');
      expect(NoteLivePreviewSyntax.blockPrefix(block('paragraph', const {})), '');
      expect(
        NoteLivePreviewSyntax.blockPrefix(
          block('footnote_definition', {'label': 'reference'}),
        ),
        '[^reference]: ',
      );
      expect(
        NoteLivePreviewSyntax.blockPrefix(block('code', {'code_language': 'dart'})),
        '```dart\n',
      );
      expect(NoteLivePreviewSyntax.blockSuffix(block('code', const {})), '\n```');
      expect(
        NoteLivePreviewSyntax.blockPrefix(block('code', {
          'code_language': 'dart',
          'code_fence': '~~~~',
          'text': 'print("``` inside");',
        })),
        '~~~~dart\n',
      );
      expect(
        NoteLivePreviewSyntax.blockSuffix(block('code', {
          'code_fence': '~~~~',
          'text': 'print("``` inside");',
        })),
        '\n~~~~',
      );
    });

    test('reveals only the inline mark containing the caret', () {
      final paragraph = block('paragraph', {
        'text': 'one bold word and italic word',
        'marks': [
          {'start': 4, 'end': 8, 'bold': true},
          {'start': 18, 'end': 24, 'italic': true},
        ],
      });

      final bold = NoteLivePreviewSyntax.activeInlineSyntax(paragraph, 6);
      final italic = NoteLivePreviewSyntax.activeInlineSyntax(paragraph, 20);

      expect(bold?.open, '**');
      expect(bold?.close, '**');
      expect(NoteLivePreviewSyntax.activeInlineSyntax(paragraph, 4)?.open, '**');
      expect(italic?.open, '*');
      expect(italic?.close, '*');
      expect(NoteLivePreviewSyntax.activeInlineSyntax(paragraph, 1), isNull);
      expect(NoteLivePreviewSyntax.activeInlineSyntax(paragraph, 12), isNull);

      final otherMarks = block('paragraph', {
        'text': 'code mark strike underline super sub',
        'marks': [
          {'start': 0, 'end': 4, 'inline_code': true},
          {'start': 5, 'end': 9, 'highlight': true},
          {'start': 10, 'end': 16, 'strikethrough': true},
          {'start': 17, 'end': 26, 'underline': true},
          {'start': 27, 'end': 32, 'script': 'super'},
          {'start': 33, 'end': 36, 'script': 'sub'},
        ],
      });
      expect(NoteLivePreviewSyntax.activeInlineSyntax(otherMarks, 2)?.open, '`');
      expect(NoteLivePreviewSyntax.activeInlineSyntax(otherMarks, 7)?.open, '==');
      expect(NoteLivePreviewSyntax.activeInlineSyntax(otherMarks, 12)?.open, '~~');
      expect(NoteLivePreviewSyntax.activeInlineSyntax(otherMarks, 20)?.open, '<u>');
      expect(NoteLivePreviewSyntax.activeInlineSyntax(otherMarks, 28)?.open, '<sup>');
      expect(NoteLivePreviewSyntax.activeInlineSyntax(otherMarks, 34)?.open, '<sub>');

      final linkedBold = block('paragraph', {
        'text': 'linked',
        'marks': [
          {'start': 0, 'end': 6, 'bold': true, 'link': 'https://example.com'},
        ],
      });
      expect(NoteLivePreviewSyntax.activeInlineSyntax(linkedBold, 3)?.open, '[**');
      expect(NoteLivePreviewSyntax.activeInlineSyntax(linkedBold, 3)?.close, '**](https://example.com)');
    });

    test('wraps and unwraps rich embed sources without changing their body', () {
      const latex = r'\frac{a}{b}';
      final mathSource = NoteLivePreviewSyntax.richEmbedSource('math', latex);
      expect(mathSource, '\$\$\n$latex\n\$\$');
      expect(NoteLivePreviewSyntax.stripRichEmbedSource('math', mathSource), latex);

      const diagram = 'flowchart TD\nA-->B';
      final diagramSource = NoteLivePreviewSyntax.richEmbedSource('diagram', diagram);
      expect(diagramSource, '```mermaid\n$diagram\n```');
      expect(
        NoteLivePreviewSyntax.stripRichEmbedSource('diagram', diagramSource),
        diagram,
      );

      const properties = 'title: Observant\nstatus: active';
      final propertiesSource = NoteLivePreviewSyntax.richEmbedSource(
        'properties',
        properties,
      );
      expect(propertiesSource, '---\n$properties\n---');
      expect(
        NoteLivePreviewSyntax.stripRichEmbedSource('properties', propertiesSource),
        properties,
      );
      expect(
        NoteLivePreviewSyntax.richEmbedSource('chart', 'pie\ntitle A'),
        '```mermaid\npie\ntitle A\n```',
      );
    });

    test('round-trips Markdown tables including escaped pipes', () {
      final rows = <List<String>>[
        ['العنوان', 'الوصف'],
        ['قيمة | أولى', 'سطر\nثان'],
      ];
      final source = NoteLivePreviewSyntax.markdownTableSource(rows);
      expect(source, contains(r'قيمة \| أولى'));
      expect(source, contains('<br>'));
      final parsed = NoteLivePreviewSyntax.parseMarkdownTable(source);
      expect(parsed, [
        ['العنوان', 'الوصف'],
        ['قيمة | أولى', 'سطر\nثان'],
      ]);

      final headerless = NoteLivePreviewSyntax.markdownTableSource(
        rows,
        hasHeader: false,
      );
      expect(headerless, isNot(contains('---')));
      expect(NoteLivePreviewSyntax.parseMarkdownTable(headerless, hasHeader: false), rows);
      final dashRows = <List<String>>[
        ['الأول', 'الثاني'],
        ['---', 'بيانات'],
        ['آخر', 'صف'],
      ];
      final dashSource = NoteLivePreviewSyntax.markdownTableSource(
        dashRows,
        hasHeader: false,
      );
      expect(
        NoteLivePreviewSyntax.parseMarkdownTable(dashSource, hasHeader: false),
        dashRows,
      );
      final caret = NoteLivePreviewSyntax.markdownTableCellCaretOffset(
        rows,
        1,
        1,
      );
      expect(source.substring(caret - 'سطر<br>ثان'.length, caret), 'سطر<br>ثان');
      final firstCellCaret = NoteLivePreviewSyntax.markdownTableCellCaretOffset(
        rows,
        0,
        0,
      );
      expect(source.substring(firstCellCaret - 'العنوان'.length, firstCellCaret), 'العنوان');
      final rowsWithThirdRow = <List<String>>[
        ...rows,
        ['ثالث', 'رابع'],
      ];
      final threeRowSource = NoteLivePreviewSyntax.markdownTableSource(rowsWithThirdRow);
      final thirdRowCaret = NoteLivePreviewSyntax.markdownTableCellCaretOffset(
        rowsWithThirdRow,
        2,
        1,
      );
      expect(
        threeRowSource.substring(thirdRowCaret - 'رابع'.length, thirdRowCaret),
        'رابع',
      );
    });


    test('projects structured embeds to and from Markdown without losing metadata', () {
      final fence = String.fromCharCode(96) +
          String.fromCharCode(96) +
          String.fromCharCode(96);
      final math = block('math', {
        'latex': r'\frac{a}{b}',
        'text': r'\frac{a}{b}',
        'custom_metadata': 'preserve',
      });
      const mathSource = '\$\$\n\\frac{a}{b}\n\$\$';
      expect(NoteLivePreviewSyntax.embedSource(math), mathSource);
      final updatedMath = NoteLivePreviewSyntax.projectEmbedSource(
        math,
        '\$\$\n\\frac{1}{2}\n\$\$',
      );
      expect(updatedMath['latex'], r'\frac{1}{2}');
      expect(updatedMath['text'], r'\frac{1}{2}');
      expect(updatedMath['custom_metadata'], 'preserve');

      final diagram = block('diagram', {
        'source': 'flowchart TD\nA-->B',
        'diagram_kind': 'diagram',
        'stable_marker': 42,
      });
      final diagramSource = NoteLivePreviewSyntax.embedSource(diagram);
      expect(diagramSource, '${fence}mermaid\nflowchart TD\nA-->B\n$fence');
      final updatedDiagram = NoteLivePreviewSyntax.projectEmbedSource(
        diagram,
        '${fence}mermaid\nflowchart LR\nA-->C\n$fence',
      );
      expect(updatedDiagram['source'], 'flowchart LR\nA-->C');
      expect(updatedDiagram['diagram_kind'], 'diagram');
      expect(updatedDiagram['stable_marker'], 42);

      final callout = block('callout', {
        'text': 'Original',
        'callout_type': 'warning',
        'callout_title': 'Careful',
        'callout_icon': 'warning',
        'custom_metadata': 'keep',
      });
      expect(NoteLivePreviewSyntax.embedSource(callout), '> [!warning] Careful\n> Original');
      final updatedCallout = NoteLivePreviewSyntax.projectEmbedSource(
        callout,
        '> [!tip] New title\n> Updated\n> second line',
      );
      expect(updatedCallout['callout_type'], 'tip');
      expect(updatedCallout['callout_title'], 'New title');
      expect(updatedCallout['text'], 'Updated\nsecond line');
      expect(updatedCallout['callout_icon'], 'tip');
      expect(updatedCallout['custom_metadata'], 'keep');

      final table = block('table', {
        'table_rows': [
          ['Name', 'Value'],
          ['One', 'Two'],
        ],
        'table_has_header': true,
        'table_alignments': ['left', 'right'],
        'custom_metadata': true,
      });
      expect(
        NoteLivePreviewSyntax.embedSource(table),
        '| Name | Value |\n| --- | --- |\n| One | Two |',
      );
      final updatedTable = NoteLivePreviewSyntax.projectEmbedSource(
        table,
        '| Name | Value |\n| --- | --- |\n| One | Updated |',
      );
      expect(updatedTable['table_rows'], [
        ['Name', 'Value'],
        ['One', 'Updated'],
      ]);
      expect(updatedTable['table_alignments'], ['left', 'right']);
      expect(updatedTable['custom_metadata'], true);

      final externalLink = block('link', {'text': 'Observant', 'url': 'https://example.com'});
      expect(NoteLivePreviewSyntax.embedSource(externalLink), '[Observant](https://example.com)');
      final updatedLink = NoteLivePreviewSyntax.projectEmbedSource(
        externalLink,
        '[Docs](https://docs.example.com)',
      );
      expect(updatedLink['text'], 'Docs');
      expect(updatedLink['url'], 'https://docs.example.com');

      final pageLink = block('page_link', {
        'target_page_title': 'Research',
        'wiki_heading': 'Methods',
        'text': 'Open methods',
        'target_page_id': 'page-target',
      });
      expect(NoteLivePreviewSyntax.embedSource(pageLink), '[[Research#Methods|Open methods]]');
      final updatedPageLink = NoteLivePreviewSyntax.projectEmbedSource(
        pageLink,
        '[[New Research#Results|New alias]]',
      );
      expect(updatedPageLink['target_page_title'], 'New Research');
      expect(updatedPageLink['wiki_heading'], 'Results');
      expect(updatedPageLink['text'], 'New alias');
      expect(updatedPageLink['target_page_id'], 'page-target');

      final noteEmbed = block('note_embed', {
        'target_page_title': 'Meeting',
        'target_page_id': 'page-note',
      });
      expect(NoteLivePreviewSyntax.embedSource(noteEmbed), '![[Meeting]]');
    });

    test('round-trips an Obsidian callout header and quoted body', () {
      final original = block('callout', {
        'callout_type': 'warning',
        'callout_title': 'تنبيه مهم',
        'callout_foldable': true,
        'collapsed': false,
        'text': 'السطر الأول\nالسطر الثاني',
      });
      final source = NoteLivePreviewSyntax.calloutSource(original);
      expect(source, '> [!warning]+ تنبيه مهم\n> السطر الأول\n> السطر الثاني');

      final parsed = NoteLivePreviewSyntax.parseCalloutSource(
        source,
        fallback: original.data,
      );
      expect(parsed['callout_type'], 'warning');
      expect(parsed['callout_title'], 'تنبيه مهم');
      expect(parsed['callout_foldable'], isTrue);
      expect(parsed['collapsed'], isFalse);
      expect(parsed['text'], 'السطر الأول\nالسطر الثاني');
    });
  });
}
