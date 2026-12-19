import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  const engine = NoteMarkdownEngine();

  group('Reference identity and source ranges', () {
    test(
      'separates note links from embeds and maps repeated destinations exactly',
      () {
        const uri = 'observant://note/repeated_note';
        const source =
            '[First](' +
            uri +
            ') and [Second](' +
            uri +
            ') and ![Preview](' +
            uri +
            ')';
        final document = engine.parse(source);
        final references = document.references
            .where((reference) => reference.uri == uri)
            .toList();

        expect(references, hasLength(3));
        expect(references.map((reference) => reference.type), [
          NoteMarkdownReferenceType.note,
          NoteMarkdownReferenceType.note,
          NoteMarkdownReferenceType.noteEmbed,
        ]);
        for (final reference in references) {
          expect(
            source.substring(reference.range.start, reference.range.end),
            uri,
          );
        }
      },
    );

    test('keeps anchor marker range separate from anchored block range', () {
      const source = '🧭 Important section.\n^section-one';
      final document = engine.parse(source);
      final anchor = document.references.singleWhere(
        (reference) => reference.type == NoteMarkdownReferenceType.anchor,
      );

      expect(
        source.substring(anchor.range.start, anchor.range.end),
        '^section-one',
      );
      expect(document.blocks.single.anchorId, 'section-one');
      expect(document.blocks.single.range.start, 0);
    });

    test(
      'maps link destinations correctly after supplementary Unicode characters',
      () {
        const uri = 'observant://note/target_1';
        const source = '👋 مرحباً — [Target](' + uri + ')';
        final document = engine.parse(source);
        final reference = document.references.single;

        expect(
          source.substring(reference.range.start, reference.range.end),
          uri,
        );
        expect(reference.range.start, source.indexOf(uri));
      },
    );
  });

  group('Parser-authored AST source spans', () {
    test(
      'maps nested formatting and repeated paragraphs to their exact source',
      () {
        const source =
            '🧭 مرحباً **نص *مائل* داخل عريض**.\n\n'
            'تكرار مطابق.\n\n'
            'تكرار مطابق.';
        final document = engine.parse(source);

        expect(
          document.diagnostics.where(
            (diagnostic) => diagnostic.code == 'markdown-source-range-unmapped',
          ),
          isEmpty,
        );

        final strong = _findNode(document.blocks, NoteMarkdownNodeType.strong);
        final emphasis = _findNode(
          document.blocks,
          NoteMarkdownNodeType.emphasis,
        );
        expect(strong, isNotNull);
        expect(emphasis, isNotNull);
        expect(
          source.substring(strong!.range.start, strong.range.end),
          'نص *مائل* داخل عريض',
        );
        expect(
          source.substring(emphasis!.range.start, emphasis.range.end),
          'مائل',
        );
        expect(
          strong.syntaxRanges
              .map((range) => source.substring(range.start, range.end))
              .toList(),
          ['**', '**'],
        );

        final repeatedParagraphs = document.blocks
            .where((node) => node.type == NoteMarkdownNodeType.paragraph)
            .where((node) => node.rawSource == 'تكرار مطابق.')
            .toList();
        expect(repeatedParagraphs, hasLength(2));
        expect(
          repeatedParagraphs.map(
            (node) => source.substring(node.range.start, node.range.end),
          ),
          ['تكرار مطابق.', 'تكرار مطابق.'],
        );
        expect(
          repeatedParagraphs.map((node) => node.range.start).toSet(),
          hasLength(2),
        );
      },
    );
  });

  test(
    'maps common block and inline constructs without approximate source ranges',
    () {
      const source =
          '# عنوان\n\n'
          'فقرة **عريضة** و*مائلة* مع [رابط](https://example.com/path).\n\n'
          '- الأول\n'
          '- الثاني\n\n'
          '> اقتباس مع **تنسيق**.\n\n'
          '| أ | ب |\n'
          '| --- | --- |\n'
          '| ج | د |\n\n'
          '~~~dart\n'
          'final answer = 42;\n'
          '~~~';

      final document = engine.parse(source);
      expect(
        document.diagnostics.where(
          (diagnostic) => diagnostic.code == 'markdown-source-range-unmapped',
        ),
        isEmpty,
      );

      for (final node in _walk(document.blocks)) {
        if (node.rawSource.isEmpty) continue;
        expect(
          source.substring(node.range.start, node.range.end),
          node.rawSource,
          reason:
              'Raw source must agree with ' +
              node.type.toString() +
              ' range ' +
              node.range.toString(),
        );
      }
      expect(
        document.blocks.any(
          (node) => node.type == NoteMarkdownNodeType.heading,
        ),
        isTrue,
      );
      expect(
        document.blocks.any((node) => node.type == NoteMarkdownNodeType.table),
        isTrue,
      );
      expect(
        document.blocks.any(
          (node) => node.type == NoteMarkdownNodeType.codeBlock,
        ),
        isTrue,
      );
      expect(
        document.blocks.any(
          (node) => node.type == NoteMarkdownNodeType.blockquote,
        ),
        isTrue,
      );
    },
  );

  test(
    'does not extract attachment destinations from inline or fenced code',
    () {
      const markdown =
          '![Image](observant-attachment://code-sample-asset)\n\n'
          '```text\nobservant-attachment://code-sample-asset\n```\n\n'
          '`observant-attachment://code-sample-asset`';

      final references = engine
          .parse(markdown)
          .references
          .where(
            (reference) =>
                reference.type == NoteMarkdownReferenceType.attachment,
          )
          .toList();

      expect(references, hasLength(1));
      expect(references.single.targetId, 'code-sample-asset');
      expect(
        references.single.range.start,
        markdown.indexOf('observant-attachment://code-sample-asset'),
      );
      expect(
        markdown.substring(
          references.single.range.start,
          references.single.range.end,
        ),
        'observant-attachment://code-sample-asset',
      );
    },
  );

  group('Diagnostics and source recovery', () {
    test('reports missing and duplicate footnote definitions', () {
      const source =
          'Missing[^absent] and present[^source].\n\n'
          '[^source]: First line\n  continuation line\n\n'
          '[^source]: Duplicate definition';
      final document = engine.parse(source);

      expect(
        document.diagnostics.any(
          (diagnostic) => diagnostic.code == 'unresolved-footnote-reference',
        ),
        isTrue,
      );
      expect(
        document.diagnostics.any(
          (diagnostic) => diagnostic.code == 'duplicate-footnote-definition',
        ),
        isTrue,
      );
      expect(document.source, source);
    });

    test('reports unclosed tilde fences without losing code', () {
      const source = '~~~dart\nfinal value = 42;\n';
      final document = engine.parse(source);

      expect(
        document.blocks.any(
          (node) => node.type == NoteMarkdownNodeType.codeBlock,
        ),
        isTrue,
      );
      expect(
        document.diagnostics.any(
          (diagnostic) => diagnostic.code == 'unclosed-code-fence',
        ),
        isTrue,
      );
      expect(document.source, source);
    });

    test('reports unsafe Mermaid source and keeps code fallback source', () {
      const source =
          '~~~mermaid\nflowchart TD\nA --> B\nclick B "https://example.com"\n~~~';
      final document = engine.parse(source);

      expect(document.blocks.single.type, NoteMarkdownNodeType.mermaidBlock);
      expect(
        document.diagnostics.any(
          (diagnostic) => diagnostic.code == 'unsafe-mermaid-source',
        ),
        isTrue,
      );
      expect(document.blocks.single.text, contains('click B'));
    });

    test(
      'keeps the complete source of inline HTML rejected for event attributes',
      () {
        const source = 'Before <u onclick="run()">underlined</u> after.';
        final document = engine.parse(source);
        final rawHtml = _findNode(
          document.blocks,
          NoteMarkdownNodeType.rawHtml,
        );

        expect(rawHtml, isNotNull);
        expect(rawHtml!.rawSource, '<u onclick="run()">underlined</u>');
        expect(
          document.diagnostics.any(
            (diagnostic) => diagnostic.code == 'html-attributes-not-allowed',
          ),
          isTrue,
        );
      },
    );
  });

  group('Tag and URI safety', () {
    test('does not mistake URL fragments for tags', () {
      const source =
          'See https://example.com/search?query=value=#fragment and #visible.';
      final document = engine.parse(source);
      final tags = document.references
          .where((reference) => reference.type == NoteMarkdownReferenceType.tag)
          .map((reference) => reference.targetId)
          .toList();

      expect(tags, ['visible']);
    });

    test('keeps unsupported and malformed URI destinations inert', () {
      const source =
          '[Script](javascript:alert(1))\n\n'
          '[Local](file:///private/secret)\n\n'
          '[Credentials](https://user:pass@example.com)\n\n'
          '[Query](observant://note/page_1?unexpected=value)\n\n'
          '[Extra segment](observant://note/page_1/extra)\n\n'
          '[Bad escaped ID](observant://note/bad%20id)';
      final document = engine.parse(source);
      final invalid = document.references
          .where(
            (reference) => reference.type == NoteMarkdownReferenceType.invalid,
          )
          .toList();

      expect(invalid, hasLength(6));
      expect(
        invalid.every(
          (reference) => reference.status == NoteMarkdownReferenceStatus.inert,
        ),
        isTrue,
      );
    });

    test('does not index heading tags or text inside comments', () {
      const source =
          '# Heading #heading-tag\n\n'
          'Visible #visible %% hidden #secret %%';
      final document = engine.parse(source);
      final tags = document.references
          .where((reference) => reference.type == NoteMarkdownReferenceType.tag)
          .map((reference) => reference.targetId)
          .toList();

      expect(tags, ['visible']);
    });
  });

  test('maps Setext headings, ordered and nested lists, blockquotes, breaks, '
      'images and links to exact source spans', () {
    const source =
        'عنوان فرعي\n==========\n\n'
        '3. عنصر أول\n'
        '4. عنصر ثانٍ\n'
        '   - عنصر متداخل\n\n'
        '> اقتباس مع **تنسيق**\n\n'
        'سطر مع فاصل  \n'
        'ثم `code` و~~محذوف~~ و[رابط](https://example.com).\n\n'
        '![وصف](https://example.com/image.png "تعليق")\n\n'
        '---';

    final document = engine.parse(source);
    final unmapped = document.diagnostics
        .where(
          (diagnostic) => diagnostic.code == 'markdown-source-range-unmapped',
        )
        .toList();
    expect(
      unmapped,
      isEmpty,
      reason: unmapped
          .map(
            (diagnostic) =>
                diagnostic.range.toString() +
                ': ' +
                source.substring(diagnostic.range.start, diagnostic.range.end),
          )
          .join('\n'),
    );

    final allNodes = _walk(document.blocks).toList();
    for (final node in allNodes) {
      expect(node.range.start, greaterThanOrEqualTo(0));
      expect(node.range.end, lessThanOrEqualTo(source.length));
      if (node.rawSource.isEmpty) continue;
      expect(
        source.substring(node.range.start, node.range.end),
        node.rawSource,
        reason: node.type.toString() + ' source span',
      );
    }

    final types = document.blocks.map((node) => node.type).toSet();
    expect(types, contains(NoteMarkdownNodeType.heading));
    expect(types, contains(NoteMarkdownNodeType.orderedList));
    expect(types, contains(NoteMarkdownNodeType.blockquote));
    expect(types, contains(NoteMarkdownNodeType.thematicBreak));
    expect(
      allNodes.any((node) => node.type == NoteMarkdownNodeType.image),
      isTrue,
    );
    expect(
      allNodes.any((node) => node.type == NoteMarkdownNodeType.link),
      isTrue,
    );
    expect(
      allNodes.any((node) => node.type == NoteMarkdownNodeType.hardBreak),
      isTrue,
    );
  });

  test('maps multiline blockquote paragraph ranges exactly', () {
    const source =
        '> اقتباس مع **تنسيق**\n'
        '> سطر ثانٍ مع *مائل*.\n'
        '> سطر ثالث مع [رابط](https://example.com)';
    final document = engine.parse(source);
    final quote = _findNode(document.blocks, NoteMarkdownNodeType.blockquote);
    final paragraph = _findNode(
      document.blocks,
      NoteMarkdownNodeType.paragraph,
    );
    final strong = _findNode(document.blocks, NoteMarkdownNodeType.strong);
    final emphasis = _findNode(document.blocks, NoteMarkdownNodeType.emphasis);
    final link = _findNode(document.blocks, NoteMarkdownNodeType.link);

    expect(quote, isNotNull);
    expect(paragraph, isNotNull);
    expect(strong, isNotNull);
    expect(emphasis, isNotNull);
    expect(link, isNotNull);
    final unmapped = document.diagnostics
        .where(
          (diagnostic) => diagnostic.code == 'markdown-source-range-unmapped',
        )
        .toList();
    expect(
      unmapped,
      isEmpty,
      reason: unmapped
          .map(
            (diagnostic) =>
                diagnostic.code +
                ' ' +
                diagnostic.range.start.toString() +
                '..' +
                diagnostic.range.end.toString() +
                ': ' +
                source.substring(diagnostic.range.start, diagnostic.range.end),
          )
          .join('\\n'),
    );
    expect(
      source.substring(paragraph!.range.start, paragraph.range.end),
      paragraph.rawSource,
    );
    expect(source.substring(strong!.range.start, strong.range.end), 'تنسيق');
    expect(source.substring(emphasis!.range.start, emphasis.range.end), 'مائل');
    expect(source.substring(link!.range.start, link.range.end), 'رابط');
    final linkSyntax = link.syntaxRanges
        .map((range) => source.substring(range.start, range.end))
        .toList();
    expect(linkSyntax, contains('](https://example.com)'));
  });

  test(
    'preserves duplicate sibling identity across edits before and between them',
    () {
      List<NoteMarkdownNode> repeated(NoteMarkdownDocument document) {
        return _walk(document.blocks)
            .where(
              (node) =>
                  node.type == NoteMarkdownNodeType.paragraph &&
                  document.source
                          .substring(node.range.start, node.range.end)
                          .trim() ==
                      'متكرر.',
            )
            .toList();
      }

      const originalSource = 'قبل.\n\nمتكرر.\n\nمتكرر.';
      final original = engine.parse(originalSource);
      final originalDuplicates = repeated(original);
      expect(originalDuplicates, hasLength(2));
      expect(
        originalDuplicates.map((node) => node.stableId).toSet(),
        hasLength(2),
      );

      const prefixedSource = 'مقدمة جديدة.\n\nقبل.\n\nمتكرر.\n\nمتكرر.';
      final prefixed = engine.parse(prefixedSource, previousDocument: original);
      final prefixedDuplicates = repeated(prefixed);
      expect(prefixedDuplicates, hasLength(2));
      expect(
        prefixedDuplicates.map((node) => node.stableId),
        originalDuplicates.map((node) => node.stableId),
      );

      const insertedBetween =
          'مقدمة جديدة.\n\nقبل.\n\nمتكرر.\n\nإضافة.\n\nمتكرر.';
      final withMiddleInsertion = engine.parse(
        insertedBetween,
        previousDocument: prefixed,
      );
      final afterInsertion = repeated(withMiddleInsertion);
      expect(afterInsertion, hasLength(2));
      expect(
        afterInsertion.map((node) => node.stableId),
        prefixedDuplicates.map((node) => node.stableId),
      );

      const deletedFirst = 'مقدمة جديدة.\n\nقبل.\n\nمتكرر.';
      final firstDuplicateStart = prefixedSource.indexOf('متكرر.');
      final secondDuplicateStart = prefixedSource.indexOf(
        'متكرر.',
        firstDuplicateStart + 1,
      );
      final afterDeletion = engine.parse(
        deletedFirst,
        previousDocument: prefixed,
        previousEditRange: NoteMarkdownSourceRange(
          firstDuplicateStart,
          secondDuplicateStart,
        ),
        insertedLength: 0,
      );
      expect(
        repeated(afterDeletion).single.stableId,
        prefixedDuplicates.last.stableId,
      );
    },
  );

  test('does not retain identity when its own source span is edited', () {
    const originalSource = 'قبل.\n\nمتكرر.';
    final original = engine.parse(originalSource);
    const changedSource = 'قبل.\n\nمختلف.';
    final changed = engine.parse(changedSource, previousDocument: original);

    final before = _walk(original.blocks).singleWhere(
      (node) =>
          node.type == NoteMarkdownNodeType.paragraph &&
          original.source.substring(node.range.start, node.range.end) ==
              'متكرر.',
    );
    final after = _walk(changed.blocks).singleWhere(
      (node) =>
          node.type == NoteMarkdownNodeType.paragraph &&
          changed.source.substring(node.range.start, node.range.end) ==
              'مختلف.',
    );
    expect(after.stableId, isNot(before.stableId));
  });

  test('retains ordered-list start numbers for parent and nested lists', () {
    const source =
        '5. First parent\n'
        '   3) Nested first\n'
        '   4) Nested second\n'
        '6. Second parent';
    final document = engine.parse(source);
    final orderedLists = _walk(document.blocks)
        .where((node) => node.type == NoteMarkdownNodeType.orderedList)
        .toList(growable: false);

    expect(orderedLists, hasLength(2));
    expect(orderedLists[0].startNumber, 5);
    expect(orderedLists[1].startNumber, 3);
    expect(
      orderedLists[0].children.where(
        (node) => node.type == NoteMarkdownNodeType.listItem,
      ),
      hasLength(2),
    );
    expect(
      orderedLists[1].children.where(
        (node) => node.type == NoteMarkdownNodeType.listItem,
      ),
      hasLength(2),
    );
  });
}

Iterable<NoteMarkdownNode> _walk(List<NoteMarkdownNode> nodes) sync* {
  for (final node in nodes) {
    yield node;
    yield* _walk(node.children);
  }
}

NoteMarkdownNode? _findNode(
  List<NoteMarkdownNode> nodes,
  NoteMarkdownNodeType type,
) {
  for (final node in nodes) {
    if (node.type == type) return node;
    final nested = _findNode(node.children, type);
    if (nested != null) return nested;
  }
  return null;
}
