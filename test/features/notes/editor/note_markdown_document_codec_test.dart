import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/note_markdown_document_codec.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/models/note_document.dart';
import 'package:observant/features/notes/models/note_link.dart';
import 'package:observant/features/notes/models/note_page.dart';

void main() {
  final createdAt = DateTime.utc(2026, 11, 20, 8, 30);
  final updatedAt = DateTime.utc(2026, 11, 21, 9, 45);
  final codec = NoteMarkdownDocumentCodec();

  NoteBlock block(
    String id,
    String type,
    Map<String, dynamic> data,
    int order,
  ) => NoteBlock(
    id: id,
    pageId: 'page-1',
    type: type,
    data: data,
    orderIndex: order,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );

  NoteDocument makeDocument({List<NoteBlock>? blocks}) {
    final page = NotePage(
      id: 'page-1',
      categoryId: 'category-1',
      title: 'ملاحظة أصلية',
      summary: 'ملخص أصلي',
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
    return NoteDocument(
      page: page,
      blocks:
          blocks ??
          [
            block('paragraph-1', 'paragraph', {
              'text': 'مرحبا **بالعالم**',
              'marks': [
                {'start': 6, 'end': 13, 'bold': true},
              ],
              'domain_metadata': {'source': 'manual', 'keep': true},
            }, 0),
            block('callout-1', 'callout', {
              'text': 'معلومة مهمة',
              'callout_type': 'WARNING',
              'callout_title': 'تنبيه',
              'callout_foldable': true,
              'collapsed': true,
              'custom_callout_field': 'retained',
            }, 1),
            block('image-1', 'image', {
              'file_name': 'cover.png',
              'local_path': '/private/notes/cover.png',
              'attachment_id': 'attachment-1',
              'width': 640,
            }, 2),
            block('future-1', 'future_custom_block', {
              'text': 'future payload',
              'custom': {
                'nested': [1, 2, 3],
              },
            }, 3),
          ],
      attachments: [
        NoteAttachment(
          id: 'attachment-1',
          pageId: page.id,
          fileName: 'cover.png',
          mimeType: 'image/png',
          localPath: '/private/notes/cover.png',
          createdAt: createdAt,
          updatedAt: updatedAt,
        ),
      ],
      links: [
        NoteLink(
          id: 'link-1',
          pageId: page.id,
          targetType: 'quran_ayah',
          targetId: '2:255',
          metadata: const {'label': 'آية الكرسي'},
          createdAt: createdAt,
        ),
      ],
    );
  }

  group('NoteMarkdownDocumentCodec', () {
    test(
      'round-trips block payloads without changing IDs or local records',
      () {
        final original = makeDocument();
        final source = codec.encode(original);
        expect(source, isNot(contains('/private/notes/cover.png')));
        expect(source, isNot(contains('sha256:test')));
        expect(source, isNot(contains('attachment-1')));
        expect(source, isNot(contains('2:255')));
        final result = codec.decode(
          source,
          baseline: original,
          updatedAt: updatedAt.add(const Duration(minutes: 1)),
        );

        expect(result.document.page.toMap(), original.page.toMap());
        expect(
          result.document.blocks.map((item) => item.toMap()).toList(),
          original.blocks.map((item) => item.toMap()).toList(),
        );
        expect(
          result.document.attachments.single.toMap(),
          original.attachments.single.toMap(),
        );
        expect(
          result.document.links.single.toMap(),
          original.links.single.toMap(),
        );
        expect(result.warnings, isEmpty);
      },
    );

    test('editing supported paragraph Markdown retains block ID and custom metadata', () {
      final original = makeDocument(
        blocks: [
          block('paragraph-1', 'paragraph', {
            'text': 'النص القديم',
            'domain_metadata': {'retain': true},
          }, 0),
        ],
      );
      final source = codec
          .encode(original)
          .replaceFirst('النص القديم', 'النص الجديد **مهم**');
      final result = codec.decode(
        source,
        baseline: original,
        updatedAt: updatedAt.add(const Duration(minutes: 2)),
      );

      final edited = result.document.blocks.single;
      expect(edited.id, 'paragraph-1');
      expect(edited.type, 'paragraph');
      expect(edited.data['text'], 'النص الجديد مهم');
      expect(edited.data['marks'], isNotEmpty);
      expect(edited.data['domain_metadata'], {'retain': true});
      expect(edited.updatedAt, updatedAt.add(const Duration(minutes: 2)));
    });

    test('keeps ordered numbering and empty custom blocks in the source projection', () {
      final original = makeDocument(
        blocks: [
          block('number-1', 'numbered', {'text': 'الأول'}, 0),
          block('number-2', 'numbered', {'text': 'الثاني'}, 1),
          block('empty-table', 'table', {'table_rows': []}, 2),
        ],
      );
      final source = codec.encode(original);

      expect(source, contains('1. الأول'));
      expect(source, contains('2. الثاني'));
      expect(source, contains('<!-- observant:empty-block:v1 -->'));

      final result = codec.decode(source, baseline: original);
      expect(
        result.document.blocks.map((item) => item.toMap()).toList(),
        original.blocks.map((item) => item.toMap()).toList(),
      );
    });

    test(
      'projects math, Mermaid, properties, and tags into readable source',
      () {
        final original = makeDocument(
          blocks: [
            block('math-1', 'math', {
              'latex': 'x^2 + y^2',
              'text': 'x^2 + y^2',
            }, 0),
            block('diagram-1', 'diagram', {
              'source': 'graph TD\n  A --> B',
              'diagram_kind': 'flowchart',
            }, 1),
            block('chart-1', 'chart', {
              'source': 'xychart-beta\n  x-axis [A, B]',
              'diagram_kind': 'chart',
            }, 2),
            block('properties-1', 'properties', {
              'properties': {'status': 'draft', 'priority': 2},
            }, 3),
            block('tags-1', 'tags', {
              'tags': ['research', 'قراءة'],
            }, 4),
          ],
        );
        final source = codec.encode(original);

        expect(source, contains(r'$$'));
        expect(source, contains('x^2 + y^2'));
        expect(source, contains('```mermaid'));
        expect(source, contains('graph TD'));
        expect(source, contains('```chart'));
        expect(source, contains('status: "draft"'));
        expect(source, contains('#research #قراءة'));

        final result = codec.decode(source, baseline: original);
        expect(
          result.document.blocks.map((item) => item.toMap()).toList(),
          original.blocks.map((item) => item.toMap()).toList(),
        );
      },
    );

    test('updates page title and summary through the source frontmatter', () {
      final original = makeDocument(blocks: []);
      final source = codec
          .encode(original)
          .replaceFirst('ملاحظة أصلية', 'عنوان جديد')
          .replaceFirst('ملخص أصلي', 'ملخص جديد');
      final result = codec.decode(
        source,
        baseline: original,
        updatedAt: updatedAt,
      );

      expect(result.document.page.title, 'عنوان جديد');
      expect(result.document.page.summary, 'ملخص جديد');
    });

    test('retains nested YAML frontmatter as raw Markdown instead of flattening it', () {
      final original = makeDocument(blocks: []);
      final source = codec
          .encode(original)
          .replaceFirst(
            'summary: "ملخص أصلي"\naliases: []\n---',
            'summary: "ملخص أصلي"\naliases: []\ncustom:\n  owner: team\n---',
          );
      final result = codec.decode(source, baseline: original);

      expect(result.document.page.title, original.page.title);
      expect(result.document.page.summary, original.page.summary);
      expect(result.document.blocks, hasLength(1));
      expect(result.document.blocks.single.type, 'markdown_source');
      expect(
        result.document.blocks.single.data['text'],
        contains('custom:\n  owner: team'),
      );
      expect(result.preservedRawMarkdown, isTrue);
      expect(result.warnings, isNotEmpty);
    });

    test('round-trips aliases and typed page properties through managed frontmatter', () {
      final base = makeDocument(blocks: []);
      final original = base.copyWith(
        links: [
          ...base.links,
          NoteLink(
            id: 'alias-1',
            pageId: base.page.id,
            targetType: 'obsidian_alias',
            targetId: 'old name',
            metadata: const {'label': 'Old name', 'source': 'page_alias'},
            createdAt: createdAt,
          ),
          NoteLink(
            id: 'property-1',
            pageId: base.page.id,
            targetType: 'obsidian_property',
            targetId: 'active',
            metadata: const {
              'label': 'active',
              'value': true,
              'value_type': 'checkbox',
            },
            createdAt: createdAt,
          ),
          NoteLink(
            id: 'property-2',
            pageId: base.page.id,
            targetType: 'obsidian_property',
            targetId: 'tags',
            metadata: const {
              'label': 'tags',
              'value': ['study', 'research'],
              'value_type': 'tags',
            },
            createdAt: createdAt,
          ),
        ],
      );
      final source = codec
          .encode(original)
          .replaceFirst('aliases: ["Old name"]', 'aliases: ["New name"]')
          .replaceFirst('active: true', 'active: false')
          .replaceFirst(
            'tags: ["study", "research"]',
            'tags: ["reading", "research"]',
          );
      final result = codec.decode(source, baseline: original);

      final metadataLinks = result.document.links
          .where(
            (link) =>
                link.targetType == 'obsidian_alias' ||
                link.targetType == 'obsidian_property',
          )
          .toList(growable: false);
      expect(metadataLinks, hasLength(3));
      expect(
        metadataLinks.any(
          (link) =>
              link.targetType == 'obsidian_alias' &&
              link.metadata['label'] == 'New name',
        ),
        isTrue,
      );
      expect(
        metadataLinks.any(
          (link) =>
              link.targetType == 'obsidian_property' &&
              link.targetId == 'active' &&
              link.metadata['value'] == false &&
              link.metadata['value_type'] == 'checkbox',
        ),
        isTrue,
      );
      final tagsProperty = metadataLinks.singleWhere(
        (link) =>
            link.targetType == 'obsidian_property' && link.targetId == 'tags',
      );
      expect(
        tagsProperty.metadata['value'],
        orderedEquals(['reading', 'research']),
      );
      expect(tagsProperty.metadata['value_type'], 'tags');
      expect(
        result.document.links.any((link) => link.targetType == 'quran_ayah'),
        isTrue,
      );
    });

    test('round-trips self block references and their explicit aliases', () {
      final original = makeDocument(
        blocks: [
          block('self-link', 'page_link', {
            'target_page_id': 'page-1',
            'target_page_title': '',
            'text': 'Local section',
            'wiki_link': true,
            'wiki_self_reference': true,
            'wiki_block_id': 'important',
            'wiki_alias': 'Local section',
          }, 0),
          block('self-embed', 'note_embed', {
            'target_page_id': 'page-1',
            'target_page_title': '',
            'text': 'Embedded section',
            'wiki_link': true,
            'wiki_embed': true,
            'wiki_self_reference': true,
            'wiki_block_id': 'important',
            'wiki_alias': 'Embedded section',
          }, 1),
        ],
      );

      final source = codec.encode(original);
      expect(source, contains('[[#^important|Local section]]'));
      expect(source, contains('![[#^important|Embedded section]]'));
      final decoded = codec.decode(source, baseline: original);
      expect(decoded.document.blocks[0].data['wiki_self_reference'], isTrue);
      expect(decoded.document.blocks[0].data['wiki_alias'], 'Local section');
      expect(decoded.document.blocks[1].data['wiki_self_reference'], isTrue);
      expect(decoded.document.blocks[1].data['wiki_alias'], 'Embedded section');
    });

    test(
      'imports inline Obsidian footnotes into editable paragraph content',
      () {
        final original = makeDocument(
          blocks: [
            block('paragraph-1', 'paragraph', {'text': 'فقرة'}, 0),
          ],
        );
        final source = codec
            .encode(original)
            .replaceFirst('فقرة', 'نص مع حاشية.^[تفاصيل الحاشية]');
        final result = codec.decode(source, baseline: original);

        expect(result.document.blocks.single.id, 'paragraph-1');
        expect(result.document.blocks.single.type, 'paragraph');
        expect(
          result.document.blocks.single.data['text'],
          'نص مع حاشية.^[تفاصيل الحاشية]',
        );
        expect(result.preservedRawMarkdown, isFalse);
        expect(result.warnings, isEmpty);
      },
    );

    test(
      'keeps newly added block IDs stable during one source editing session',
      () {
        final original = makeDocument(
          blocks: [
            block('paragraph-1', 'paragraph', {'text': 'First paragraph'}, 0),
          ],
        );
        final source = codec
            .encode(original)
            .replaceFirst('First paragraph', 'First paragraph\n\n- Added item');
        final firstParse = codec.decode(
          source,
          baseline: original,
          generatedBlockIdPrefix: 'source-session',
        );
        final changedSource = source.replaceFirst('Added item', 'Edited item');
        final secondParse = codec.decode(
          changedSource,
          baseline: original,
          generatedBlockIdPrefix: 'source-session',
        );

        expect(firstParse.document.blocks, hasLength(2));
        expect(secondParse.document.blocks, hasLength(2));
        expect(firstParse.document.blocks[0].id, 'paragraph-1');
        expect(secondParse.document.blocks[0].id, 'paragraph-1');
        expect(firstParse.document.blocks[1].id, 'source-session_1');
        expect(secondParse.document.blocks[1].id, 'source-session_1');
        expect(secondParse.document.blocks[1].data['text'], 'Edited item');
      },
    );

    test('preserves paragraph edge whitespace in the source projection', () {
      const originalText = '  padded paragraph  ';
      final original = makeDocument(
        blocks: [
          block('paragraph-spacing', 'paragraph', {'text': originalText}, 0),
        ],
      );
      final source = codec.encode(original);

      expect(source, contains(originalText));
      final editedSource = source.replaceFirst('paragraph', 'edited paragraph');
      final result = codec.decode(editedSource, baseline: original);

      expect(result.document.blocks.single.id, 'paragraph-spacing');
      expect(
        result.document.blocks.single.data['text'],
        '  padded edited paragraph  ',
      );
    });

    test('preserves whitespace in existing raw Markdown source blocks', () {
      const rawSource =
          '  %% private note %%\n\n```unknown\n  indented line\n```';
      final original = makeDocument(
        blocks: [
          block('raw-1', 'markdown_source', {
            'text': rawSource,
            'source_format': 'markdown',
            '_observant_raw_markdown': true,
          }, 0),
        ],
      );
      final source = codec.encode(original);
      final result = codec.decode(source, baseline: original);

      expect(result.document.blocks.single.id, 'raw-1');
      expect(result.document.blocks.single.type, 'markdown_source');
      expect(result.document.blocks.single.data['text'], rawSource);
    });

    test('imports unanchored Markdown as new blocks while keeping the baseline page', () {
      final original = makeDocument(blocks: []);
      const source = '# عنوان وارد\n\n- عنصر\n';
      final result = codec.decode(source, baseline: original);

      expect(result.document.page.id, original.page.id);
      expect(result.document.blocks.map((item) => item.type), [
        'heading',
        'bullet',
      ]);
      expect(result.document.blocks.first.data['level'], 1);
    });

    test('removes a block when its anchored content is cleared', () {
      final original = makeDocument(
        blocks: [
          block('paragraph-1', 'paragraph', {'text': 'First paragraph'}, 0),
          block('paragraph-2', 'paragraph', {'text': 'Second paragraph'}, 1),
        ],
      );
      final source = codec.encode(original);
      final markers = source
          .split('\n')
          .where((line) => line.startsWith('<!-- observant:block:'))
          .toList(growable: false);
      final firstContent = source.indexOf('First paragraph');
      final secondMarkerStart = source.indexOf(markers[1]);
      final edited = source.replaceRange(firstContent, secondMarkerStart, '');

      final result = codec.decode(edited, baseline: original);
      expect(result.document.blocks, hasLength(1));
      expect(result.document.blocks.single.id, 'paragraph-2');
      expect(result.document.blocks.single.data['text'], 'Second paragraph');
    });

    test('rejects a missing block anchor rather than merging its content', () {
      final original = makeDocument(
        blocks: [
          block('paragraph-1', 'paragraph', {'text': 'First paragraph'}, 0),
          block('paragraph-2', 'paragraph', {'text': 'Second paragraph'}, 1),
        ],
      );
      final source = codec.encode(original);
      final markers = source
          .split('\n')
          .where((line) => line.startsWith('<!-- observant:block:'))
          .toList(growable: false);
      final secondMarker = markers[1];

      expect(
        () => codec.decode(
          source.replaceFirst('$secondMarker\n', ''),
          baseline: original,
        ),
        throwsFormatException,
      );
    });

    test('rejects removing all anchors while source content remains', () {
      final original = makeDocument(
        blocks: [
          block('paragraph-1', 'paragraph', {'text': 'Keep this identity'}, 0),
        ],
      );
      final source = codec.encode(original);
      final markerLine = source
          .split('\n')
          .firstWhere((line) => line.startsWith('<!-- observant:block:'));

      expect(
        () => codec.decode(
          source.replaceFirst('$markerLine\n', ''),
          baseline: original,
        ),
        throwsFormatException,
      );
    });

    test('imports footnotes and trailing block IDs into stable block data', () {
      final original = makeDocument(blocks: []);
      const source =
          'Claim [^source] and inline ^[extra].\n\n'
          '[^source]: Reference details\n\n'
          'Important paragraph\n^important';
      final result = codec.decode(source, baseline: original);

      expect(result.document.blocks.map((item) => item.type), [
        'paragraph',
        'footnote_definition',
        'paragraph',
      ]);
      expect(result.document.blocks[1].data['footnote_id'], 'source');
      expect(
        result.document.blocks.last.data['obsidian_block_id'],
        'important',
      );
    });

    test('rejects duplicate anchors to avoid ambiguous block identity', () {
      final original = makeDocument(
        blocks: [
          block('paragraph-1', 'paragraph', {'text': 'فقرة'}, 0),
        ],
      );
      final source = codec.encode(original);
      final marker = source
          .split('\n')
          .firstWhere((line) => line.startsWith('<!-- observant:block:'));
      expect(
        () => codec.decode('$source$marker\nمحتوى آخر', baseline: original),
        throwsFormatException,
      );
    });
  });
}
