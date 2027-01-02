import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';
import 'package:observant/features/notes/services/note_link_reference_codec.dart';

void main() {
  const engine = NoteMarkdownEngine();

  group('CommonMark and GFM', () {
    test('parses six heading levels, paragraph marks and thematic breaks', () {
      final tick = String.fromCharCode(96);
      final source =
          '# One\n\n## Two\n\n### Three\n\n#### Four\n\n##### Five\n\n###### Six\n\n'
              'A **bold**, *italic*, ~~struck~~ and ' +
          tick +
          'code' +
          tick +
          ' paragraph.\n\n---';
      final document = engine.parse(source);

      expect(
        document.blocks
            .where((node) => node.type == NoteMarkdownNodeType.heading)
            .map((node) => node.level),
        [1, 2, 3, 4, 5, 6],
      );
      expect(
        document.blocks.any(
          (node) => node.type == NoteMarkdownNodeType.thematicBreak,
        ),
        isTrue,
      );
      final paragraph = document.blocks.firstWhere(
        (node) => node.type == NoteMarkdownNodeType.paragraph,
      );
      expect(_containsType(paragraph, NoteMarkdownNodeType.strong), isTrue);
      expect(_containsType(paragraph, NoteMarkdownNodeType.emphasis), isTrue);
      expect(
        _containsType(paragraph, NoteMarkdownNodeType.strikethrough),
        isTrue,
      );
      expect(_containsType(paragraph, NoteMarkdownNodeType.inlineCode), isTrue);
      expect(document.source, source);
    });

    test('parses nested lists and task-list check state', () {
      const source =
          '- First\n  - Nested\n- [ ] Open task\n- [X] Done task\n\n3. Third\n4. Fourth';
      final document = engine.parse(source);
      final lists = document.blocks
          .where(
            (node) =>
                node.type == NoteMarkdownNodeType.unorderedList ||
                node.type == NoteMarkdownNodeType.orderedList,
          )
          .toList();

      expect(lists, hasLength(2));
      final items = lists.first.children
          .where((node) => node.type == NoteMarkdownNodeType.listItem)
          .toList();
      expect(items, hasLength(3));
      expect(items[1].checked, false);
      expect(items[2].checked, true);
      expect(
        _containsType(items.first, NoteMarkdownNodeType.unorderedList),
        isTrue,
      );
      expect(lists.last.startNumber, 3);
    });

    test('parses GFM table rows and per-column alignment', () {
      const source =
          '| Left | Center | Right |\n| :--- | :---: | ---: |\n| A | B | C |';
      final document = engine.parse(source);
      final table = document.blocks.firstWhere(
        (node) => node.type == NoteMarkdownNodeType.table,
      );
      final rows = <NoteMarkdownNode>[];
      _collect(table, NoteMarkdownNodeType.tableRow, rows);
      expect(rows, hasLength(2));
      expect(rows.first.children.map((cell) => cell.alignment), [
        'left',
        'center',
        'right',
      ]);
    });

    test('does not extract links or tags from inline and fenced code', () {
      final tick = String.fromCharCode(96);
      final fence = tick * 3;
      final source =
          'Visible ' +
          tick +
          '[[not-a-link]] #not-a-tag' +
          tick +
          ' text.\n\n' +
          fence +
          'dart\n[hidden](observant://note/hidden) #hidden\n' +
          fence;
      final document = engine.parse(source);

      expect(document.references, isEmpty);
      expect(
        _containsType(document.blocks.first, NoteMarkdownNodeType.inlineCode),
        isTrue,
      );
      expect(
        document.blocks.any(
          (node) => node.type == NoteMarkdownNodeType.codeBlock,
        ),
        isTrue,
      );
    });
  });

  group('Observant syntax extensions', () {
    test('parses callouts and their folding state', () {
      const source =
          '> [!WARNING]- Review this\n> Body line one\n> Body line two\n\n'
          '> [!FUTURE] Future type\n> Generic content';
      final document = engine.parse(source);
      final callouts = document.blocks
          .where((node) => node.type == NoteMarkdownNodeType.callout)
          .toList();

      expect(callouts, hasLength(2));
      expect(callouts.first.calloutType, 'warning');
      expect(callouts.first.title, 'Review this');
      expect(callouts.first.isCollapsible, isTrue);
      expect(callouts.first.initiallyExpanded, isFalse);
      expect(callouts.last.calloutType, 'future');
    });

    test('parses details, display math, legacy math fences and Mermaid', () {
      final fence = String.fromCharCode(96) * 3;
      final source =
          '<details open>\n<summary>Design notes</summary>\n\n'
              '- First item\n- Second item\n\n</details>\n\n'
              '\$\$\n'
              r'\frac{a+b}{c}'
              '\n\$\$\n\n' +
          fence +
          'latex\nx^2 + y^2\n' +
          fence +
          '\n\n' +
          fence +
          'mermaid\nflowchart TD\n  A --> B\n' +
          fence;
      final document = engine.parse(source);
      final toggle = document.blocks.firstWhere(
        (node) => node.type == NoteMarkdownNodeType.toggle,
      );

      expect(toggle.title, 'Design notes');
      expect(toggle.initiallyExpanded, isTrue);
      expect(_containsType(toggle, NoteMarkdownNodeType.listItem), isTrue);
      expect(
        document.blocks.where(
          (node) => node.type == NoteMarkdownNodeType.mathBlock,
        ),
        hasLength(2),
      );
      expect(
        document.blocks.where(
          (node) => node.type == NoteMarkdownNodeType.mermaidBlock,
        ),
        hasLength(1),
      );
    });

    test(
      'preserves footnote definitions and recognizes both reference forms',
      () {
        const source =
            'Claim [^source] and inline ^[extra detail].\n\n'
            '[^source]: Source description';
        final document = engine.parse(source);
        expect(
          _containsType(
            document.blocks.first,
            NoteMarkdownNodeType.footnoteReference,
          ),
          isTrue,
        );
        expect(
          _containsType(
            document.blocks.first,
            NoteMarkdownNodeType.inlineFootnote,
          ),
          isTrue,
        );
        expect(
          document.blocks.any(
            (node) => node.type == NoteMarkdownNodeType.footnoteDefinition,
          ),
          isTrue,
        );
      },
    );

    test(
      'extracts explicit anchors and reports duplicates without generating IDs',
      () {
        const source =
            'First section.\n^section-one\n\nSecond section.\n^section-one';
        final document = engine.parse(source);
        expect(document.blocks.first.anchorId, 'section-one');
        expect(
          document.diagnostics.any(
            (item) => item.code == 'duplicate-block-anchor',
          ),
          isTrue,
        );
        expect(
          document.references.where(
            (item) => item.type == NoteMarkdownReferenceType.anchor,
          ),
          hasLength(1),
        );
      },
    );

    test('extracts Arabic and Latin tags while excluding comments', () {
      const source =
          'Read #planning and #قراءة %% #hidden %% then #work/notes.';
      final document = engine.parse(source);
      final tags = document.references
          .where((reference) => reference.type == NoteMarkdownReferenceType.tag)
          .map((reference) => reference.targetId)
          .toList();

      expect(tags, containsAll(['planning', 'قراءة', 'work/notes']));
      expect(tags, isNot(contains('hidden')));
    });

    test('escaped extension delimiters stay literal text', () {
      const source = r'\#tag \[[page]] \%%comment%% \==highlight==';
      final document = engine.parse(source);
      expect(document.references, isEmpty);
      expect(
        _containsType(document.blocks.first, NoteMarkdownNodeType.tag),
        isFalse,
      );
      expect(
        _containsType(document.blocks.first, NoteMarkdownNodeType.wikiLink),
        isFalse,
      );
    });
  });

  group('Reference grammar and safety', () {
    test(
      'extracts canonical note, embed, attachment and domain references',
      () {
        final dhikrId = NoteLinkReferenceCodec.dhikrId(
          category: 'أذكار الصباح',
          zekr: 'سبحان الله',
        );
        final source =
            '[Note](observant://note/page_42)\n\n'
                '![Embed](observant://note/page_99)\n\n'
                '![Image](observant-attachment://attachment_1)\n\n'
                '[Ayah](observant://quran/ayah/s2%3Aa255)\n\n'
                '[Dhikr](observant://dhikr/' +
            dhikrId +
            ')\n\n'
                '[Task](observant://schedule/task/task_8)\n\n'
                '[Project](observant://project/project_3)';
        final document = engine.parse(source);
        final types = document.references.map((item) => item.type).toSet();

        expect(
          types,
          containsAll([
            NoteMarkdownReferenceType.note,
            NoteMarkdownReferenceType.noteEmbed,
            NoteMarkdownReferenceType.attachment,
            NoteMarkdownReferenceType.quranAyah,
            NoteMarkdownReferenceType.dhikr,
            NoteMarkdownReferenceType.scheduleTask,
            NoteMarkdownReferenceType.project,
          ]),
        );
        expect(
          document.references.where(
            (item) => item.type == NoteMarkdownReferenceType.noteEmbed,
          ),
          hasLength(1),
        );
        expect(
          document.references
              .singleWhere(
                (item) => item.type == NoteMarkdownReferenceType.project,
              )
              .status,
          NoteMarkdownReferenceStatus.reserved,
        );
        final noteReference = document.references.singleWhere(
          (item) =>
              item.type == NoteMarkdownReferenceType.note && !item.isEmbed,
        );
        expect(
          source.substring(noteReference.range.start, noteReference.range.end),
          'observant://note/page_42',
        );
      },
    );

    test('maps standalone image attachment destinations to exact source ranges', () {
      const source = '![Image](observant-attachment://asset_image)';
      final document = engine.parse(source);
      final reference = document.references.single;

      expect(reference.type, NoteMarkdownReferenceType.attachment);
      expect(reference.targetId, 'asset_image');
      expect(
        source.substring(reference.range.start, reference.range.end),
        reference.uri,
      );
    });

    test('decodes explicit block anchors in note URI fragments', () {
      const source =
          '[Section](observant://note/page_42#^valid-anchor)\n\n'
          '[Missing](observant://note/page_99#^missing-anchor)';
      final document = engine.parse(source);
      final noteReferences = document.references
          .where((item) => item.type == NoteMarkdownReferenceType.note)
          .toList();

      expect(noteReferences, hasLength(2));
      expect(noteReferences.map((item) => item.anchorId), [
        'valid-anchor',
        'missing-anchor',
      ]);
      expect(
        noteReferences.map((item) => item.range.start).toSet(),
        hasLength(2),
      );
      expect(
        noteReferences.every((item) => item.range.end > item.range.start),
        isTrue,
      );
      expect(
        document.references.where(
          (item) => item.type == NoteMarkdownReferenceType.invalid,
        ),
        isEmpty,
      );
    });

    test(
      'makes unsafe link schemes inert and accepts supported external URLs',
      () {
        const source =
            '[Web](https://example.com)\n\n'
            '[Bad](javascript:alert(1))\n\n'
            '[Local](file:///private/secret.txt)\n\n'
            '[Data](data:text/html,hi)';
        final document = engine.parse(source);
        final unsafe = document.references
            .where((item) => item.type == NoteMarkdownReferenceType.invalid)
            .toList();

        expect(unsafe, hasLength(3));
        expect(
          unsafe.every(
            (item) => item.status == NoteMarkdownReferenceStatus.inert,
          ),
          isTrue,
        );
        expect(
          document.references.where(
            (item) => item.type == NoteMarkdownReferenceType.externalLink,
          ),
          hasLength(1),
        );
      },
    );

    test(
      'reserves Project references and validates local explicit anchors',
      () {
        const source =
            '[Project](observant://project/project_1)\n\n'
            '[Section](#^valid-anchor)\n\n[Invalid](#^bad%21anchor)';
        final document = engine.parse(source);

        expect(
          document.references.any(
            (item) =>
                item.type == NoteMarkdownReferenceType.project &&
                item.status == NoteMarkdownReferenceStatus.reserved,
          ),
          isTrue,
        );
        expect(
          document.references.any(
            (item) =>
                item.type == NoteMarkdownReferenceType.anchor &&
                item.targetId == 'valid-anchor',
          ),
          isTrue,
        );
        expect(
          document.diagnostics.any(
            (item) => item.code == 'invalid-local-anchor',
          ),
          isTrue,
        );
      },
    );

    test('keeps disallowed HTML inert and preserves its source', () {
      const source =
          '<script>alert(1)</script>\n\n'
          '<u onclick="run()">underlined</u>';
      final document = engine.parse(source);
      expect(document.source, source);
      expect(
        document.blocks.any(
              (node) => node.type == NoteMarkdownNodeType.rawHtml,
            ) ||
            document.blocks.any(
              (node) => _containsType(node, NoteMarkdownNodeType.rawHtml),
            ),
        isTrue,
      );
      expect(
        document.diagnostics.any(
              (item) => item.code == 'html-element-not-allowed',
            ) ||
            document.diagnostics.any(
              (item) => item.code == 'html-attributes-not-allowed',
            ),
        isTrue,
      );
    });

    test(
      'reports unclosed toggles and display math while retaining source',
      () {
        const source =
            '<details>\n<summary>Unclosed</summary>\nBody\n\n'
            'Still visible\n\n\$\$\nnot closed';
        final document = engine.parse(source);
        expect(
          document.diagnostics.any((item) => item.code == 'unclosed-toggle'),
          isTrue,
        );
        expect(
          document.diagnostics.any(
            (item) => item.code == 'unclosed-display-math',
          ),
          isTrue,
        );
        expect(document.source, source);
      },
    );
  });

  group('Extended Markdown conformance', () {
    test(
      'parses highlight, underline, superscript, subscript and inline math',
      () {
        const source =
            '==highlight== <u>underlined</u> ^raised^ ~lowered~ and \$x^2\$.';
        final document = engine.parse(source);
        bool contains(NoteMarkdownNodeType type) =>
            document.blocks.any((node) => _containsType(node, type));

        expect(contains(NoteMarkdownNodeType.highlight), isTrue);
        expect(contains(NoteMarkdownNodeType.underline), isTrue);
        expect(contains(NoteMarkdownNodeType.superscript), isTrue);
        expect(contains(NoteMarkdownNodeType.subscript), isTrue);
        expect(contains(NoteMarkdownNodeType.inlineMath), isTrue);
        expect(document.source, source);
      },
    );

    test('inline math treats escaped dollars as source and never crosses a line', () {
      const source =
          r'Cost \$5; valid $x + \alpha$; escaped close $price = \$5$; '
          r'empty $ $; incomplete $a' +
          '\n' +
          r'b$.';
      final document = engine.parse(source);
      final formulas = <NoteMarkdownNode>[];

      void collectMath(NoteMarkdownNode node) {
        if (node.type == NoteMarkdownNodeType.inlineMath) formulas.add(node);
        for (final child in node.children) {
          collectMath(child);
        }
      }

      for (final block in document.blocks) {
        collectMath(block);
      }

      expect(
        formulas.map((node) => node.text).toList(),
        ['x + \\alpha', r'price = \$5'],
      );
      expect(document.source, source);
    });

    test('preserves nested blockquote structure', () {
      const source = '> Outer level\n>\n> > Inner level\n> > > Deep level';
      final document = engine.parse(source);
      final quote = document.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.blockquote,
      );

      expect(_containsType(quote, NoteMarkdownNodeType.blockquote), isTrue);
      expect(_plainTextForTest(quote), contains('Outer level'));
      expect(_plainTextForTest(quote), contains('Deep level'));
    });

    test('preserves nested task-list state from the source markers', () {
      const source = '- [ ] Parent task\n  - [x] Child task';
      final document = engine.parse(source);
      final list = document.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.unorderedList,
      );
      final items = <NoteMarkdownNode>[];
      _collect(list, NoteMarkdownNodeType.listItem, items);

      expect(items.map((item) => item.checked), [false, true]);
    });

    test('handles escaped table pipes and empty cells', () {
      const source =
          '| Name | Empty | Value |\n'
          '| --- | --- | --- |\n'
          '| A\\|B |  | C |';
      final document = engine.parse(source);
      final table = document.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.table,
      );
      final rows = <NoteMarkdownNode>[];
      _collect(table, NoteMarkdownNodeType.tableRow, rows);

      expect(rows, hasLength(2));
      expect(_plainTextForTest(rows.last.children.first), 'A|B');
      expect(rows.last.children[1].children, isEmpty);
    });

    test('does not promote the first row of headerless HTML tables', () {
      const source =
          '<table>\n<tbody>\n'
          '<tr><td>First</td><td>Second</td></tr>\n'
          '<tr><td>Third</td><td>Fourth</td></tr>\n'
          '</tbody>\n</table>';
      final document = engine.parse(source);
      final table = document.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.table,
      );
      final rows = <NoteMarkdownNode>[];
      _collect(table, NoteMarkdownNodeType.tableRow, rows);

      expect(rows, hasLength(2));
      expect(
        rows
            .expand((row) => row.children)
            .every((cell) => cell.attributes['header'] != 'true'),
        isTrue,
      );
    });

    test(
      'resolves multiple footnote references and ignores code and comments',
      () {
        const source =
            'Claim [^source] and again [^source]. '
            '`[^code]` %% [^comment] %%\n\n'
            '[^source]: First definition line\n'
            '  continuation line';
        final document = engine.parse(source);
        final references = <NoteMarkdownNode>[];
        _collect(
          document.blocks.first,
          NoteMarkdownNodeType.footnoteReference,
          references,
        );

        expect(references, hasLength(2));
        expect(
          document.diagnostics.any(
            (diagnostic) => diagnostic.code == 'unresolved-footnote-reference',
          ),
          isFalse,
        );
        expect(document.source, source);
      },
    );

    test('keeps script, iframe, SVG and style source inert', () {
      const source =
          '<script>run()</script>\n\n'
          '<iframe src="https://example.com"></iframe>\n\n'
          '<svg><script>run()</script></svg>\n\n'
          '<style>body { display: none; }</style>';
      final document = engine.parse(source);
      final rawHtml = <NoteMarkdownNode>[];
      for (final block in document.blocks) {
        _collect(block, NoteMarkdownNodeType.rawHtml, rawHtml);
      }

      expect(rawHtml, isNotEmpty);
      expect(document.source, source);
      expect(
        document.diagnostics.any(
          (diagnostic) => diagnostic.code == 'html-element-not-allowed',
        ),
        isTrue,
      );
    });
  });

  test(
    'preserves original source and keeps all reference ranges in bounds',
    () {
      const source =
          'مرحبا 👋\r\n\n**Bold** [target](observant://note/page_1)\r\n';
      final document = engine.parse(source);
      expect(document.source, source);
      expect(document.blocks, isNotEmpty);
      for (final reference in document.references) {
        expect(reference.range.start, greaterThanOrEqualTo(0));
        expect(reference.range.end, lessThanOrEqualTo(source.length));
        expect(
          reference.range.end,
          greaterThanOrEqualTo(reference.range.start),
        );
      }
    },
  );
}

String _plainTextForTest(NoteMarkdownNode node) {
  if (node.type == NoteMarkdownNodeType.text ||
      node.type == NoteMarkdownNodeType.inlineCode) {
    return node.text;
  }
  return node.children.map(_plainTextForTest).join();
}

bool _containsType(NoteMarkdownNode node, NoteMarkdownNodeType type) {
  if (node.type == type) return true;
  return node.children.any((child) => _containsType(child, type));
}

void _collect(
  NoteMarkdownNode node,
  NoteMarkdownNodeType type,
  List<NoteMarkdownNode> result,
) {
  if (node.type == type) result.add(node);
  for (final child in node.children) {
    _collect(child, type, result);
  }
}
