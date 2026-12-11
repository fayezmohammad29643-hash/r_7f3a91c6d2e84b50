import 'dart:convert';

import 'package:dart_quill_delta/dart_quill_delta.dart' show Delta;
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/note_quill_document_codec.dart';
import 'package:observant/features/notes/data/note_media_resolver.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/models/note_attachment.dart';

void main() {
  final createdAt = DateTime.utc(2026, 11, 10, 8, 30);
  final updatedAt = DateTime.utc(2026, 11, 12, 9, 45);

  NoteAttachment mediaRecord({
    required String id,
    required String fileName,
    required String localPath,
    String? mimeType,
    int? sizeBytes,
  }) => NoteAttachment(
    id: id,
    pageId: 'page-1',
    fileName: fileName,
    mimeType: mimeType,
    localPath: localPath,
    sizeBytes: sizeBytes,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );

  NoteBlock block({
    required String id,
    required String type,
    Map<String, dynamic> data = const {},
    int order = 0,
  }) {
    return NoteBlock(
      id: id,
      pageId: 'page-1',
      type: type,
      data: data,
      orderIndex: order,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  group('NoteQuillDocumentCodec', () {
    test(
      'round-trips text block types and metadata through Quill Delta JSON',
      () {
        final source = [
          block(
            id: 'paragraph-1',
            type: 'paragraph',
            data: {
              'text': 'فقرة عربية with English',
              'custom_field': {'keep': true},
              'marks': [
                {
                  'start': 0,
                  'end': 4,
                  'bold': true,
                  'italic': false,
                  'strikethrough': false,
                  'highlight': true,
                },
              ],
            },
          ),
          block(
            id: 'heading-1',
            type: 'heading',
            data: {'text': 'عنوان', 'level': 2},
            order: 1,
          ),
          block(
            id: 'bullet-1',
            type: 'bullet',
            data: {'text': 'عنصر قائمة'},
            order: 2,
          ),
          block(
            id: 'numbered-1',
            type: 'numbered',
            data: {'text': 'العنصر الأول'},
            order: 3,
          ),
          block(
            id: 'checklist-1',
            type: 'checklist',
            data: {
              'text': 'مهمة مكتملة',
              'checked': true,
              '_observant_task_strike_backup': [
                {'start': 0, 'end': 4},
              ],
            },
            order: 4,
          ),
          block(
            id: 'quote-1',
            type: 'quote',
            data: {'text': 'اقتباس'},
            order: 5,
          ),
          block(
            id: 'code-1',
            type: 'code',
            data: {'text': 'final answer = 42;'},
            order: 6,
          ),
        ];

        final encoded = NoteQuillDocumentCodec.toDocument(source);
        final reloadedDocument = Document.fromJson(encoded.toDelta().toJson());
        final restored = NoteQuillDocumentCodec.toNoteBlocks(
          reloadedDocument,
          fallbackPageId: 'fallback-page',
          updatedAt: updatedAt,
          previousBlocks: source,
        );

        expect(restored.map((item) => item.id), source.map((item) => item.id));
        expect(
          restored.map((item) => item.type),
          source.map((item) => item.type),
        );
        expect(restored[0].data['text'], source[0].data['text']);
        expect(restored[0].data['custom_field'], {'keep': true});
        expect(restored[0].data['marks'], isNotEmpty);
        expect(restored[1].data['level'], 2);
        expect(restored[4].data['checked'], true);
        expect(restored[4].data['_observant_task_strike_backup'], [
          {'start': 0, 'end': 4},
        ]);
        expect(restored[6].data['text'], source[6].data['text']);
        expect(restored.map((item) => item.pageId), everyElement('page-1'));
        expect(restored.map((item) => item.orderIndex), [0, 1, 2, 3, 4, 5, 6]);
        expect(restored.first.createdAt, createdAt);
      },
    );

    test('stores footnote definitions as ordinary Quill paragraphs', () {
      final source = [
        block(
          id: 'footnote-1',
          type: 'footnote_definition',
          data: {
            'label': 'reference',
            'text': 'The footnote body',
            'custom_metadata': {'preserve': true},
          },
        ),
      ];

      final document = NoteQuillDocumentCodec.toDocument(source);
      expect(document.toPlainText(), 'The footnote body\n');
      expect(
        document.toDelta().toJson().where(
          (operation) => operation['insert'] is Map,
        ),
        isEmpty,
      );

      final restored = NoteQuillDocumentCodec.toNoteBlocks(
        Document.fromJson(document.toDelta().toJson()),
        fallbackPageId: 'fallback-page',
        previousBlocks: source,
        updatedAt: updatedAt,
      );
      expect(restored, hasLength(1));
      expect(restored.single.id, 'footnote-1');
      expect(restored.single.type, 'footnote_definition');
      expect(restored.single.data['label'], 'reference');
      expect(restored.single.data['text'], 'The footnote body');
      expect(restored.single.data['custom_metadata'], {'preserve': true});
    });

    test(
      'does not persist the synthetic caret paragraph after a block embed',
      () {
        final table = block(
          id: 'terminal-table',
          type: 'table',
          data: const {
            'table_rows': [
              ['Name', 'Value'],
              ['Task', 'Pending'],
            ],
            'table_has_header': true,
          },
        );
        final document = NoteQuillDocumentCodec.toDocument([
          table,
        ], ensureTrailingParagraph: true);

        final restored = NoteQuillDocumentCodec.toNoteBlocks(
          document,
          fallbackPageId: 'page-1',
          previousBlocks: [table],
          updatedAt: updatedAt,
        );

        expect(restored, hasLength(1));
        expect(restored.single.id, table.id);
        expect(restored.single.type, 'table');
      },
    );

    test('keeps canonical file metadata out of the media embed payload', () {
      final media = block(
        id: 'image-payload',
        type: 'image',
        data: const {
          'attachment_id': 'attachment-image',
          'local_path': '/managed/photo.png',
          'file_name': 'photo.png',
          'mime_type': 'image/png',
          'size_bytes': 1200,
          'checksum': 'sha-photo',
          'canvas_width': 260.0,
          'canvas_rotation': 0.0,
        },
      );
      final payload =
          jsonDecode(NoteQuillDocumentCodec.encodeEmbedPayload(media)) as Map;
      final data = payload['data'] as Map;
      expect(data['attachment_id'], 'attachment-image');
      expect(data['canvas_width'], 260.0);
      for (final field in [
        'local_path',
        'file_name',
        'mime_type',
        'size_bytes',
        'checksum',
      ]) {
        expect(
          data.containsKey(field),
          isFalse,
          reason: '$field belongs in note_attachments only',
        );
      }
    });

    test(
      'round-trips preserved raw Markdown source blocks through Quill embeds',
      () {
        const rawSource =
            '%% private comment %%\n\n```unknown\n  preserved indentation\n```';
        final source = [
          block(
            id: 'markdown-source-1',
            type: 'markdown_source',
            data: const {
              'text': rawSource,
              'source_format': 'markdown',
              '_observant_raw_markdown': true,
            },
          ),
        ];

        final document = NoteQuillDocumentCodec.toDocument(source);
        final restored = NoteQuillDocumentCodec.toNoteBlocks(
          Document.fromJson(document.toDelta().toJson()),
          fallbackPageId: 'page-1',
          previousBlocks: source,
        );

        expect(restored, hasLength(1));
        expect(restored.single.id, 'markdown-source-1');
        expect(restored.single.type, 'markdown_source');
        expect(restored.single.data['text'], rawSource);
        expect(restored.single.data['_observant_raw_markdown'], isTrue);
      },
    );

    test('renders completed checklist text with strikethrough in every editor mode', () {
      final source = [
        block(
          id: 'completed-task',
          type: 'checklist',
          data: const {'text': 'Completed task', 'checked': true},
        ),
      ];

      final document = NoteQuillDocumentCodec.toDocument(source);
      final textOperation = document.toDelta().toJson().firstWhere(
        (operation) => operation['insert'] == 'Completed task',
      ) as Map;
      final attributes = textOperation['attributes'] as Map;
      expect(attributes['strike'], isTrue);

      final restored = NoteQuillDocumentCodec.toNoteBlocks(
        Document.fromJson(document.toDelta().toJson()),
        fallbackPageId: 'page-1',
        previousBlocks: source,
      );
      expect(restored.single.data['checked'], isTrue);
      expect(
        restored.single.data[NoteQuillDocumentCodec.checklistStrikeBackupKey],
        isEmpty,
      );
      expect(restored.single.data.containsKey('marks'), isFalse);
    });

    test(
      'keeps manual strikethrough marks separate from completed-task styling',
      () {
        final source = [
          block(
            id: 'completed-task-with-mark',
            type: 'checklist',
            data: const {
              'text': 'Old task',
              'checked': true,
              'marks': [
                {'start': 0, 'end': 3, 'strikethrough': true},
                {'start': 4, 'end': 8, 'bold': true},
              ],
            },
          ),
        ];

        final document = NoteQuillDocumentCodec.toDocument(source);
        final restored = NoteQuillDocumentCodec.toNoteBlocks(
          Document.fromJson(document.toDelta().toJson()),
          fallbackPageId: 'page-1',
          previousBlocks: source,
        );

        expect(
          restored.single.data[NoteQuillDocumentCodec.checklistStrikeBackupKey],
          [
            {'start': 0, 'end': 3},
          ],
        );
        final marks = restored.single.data['marks'] as List;
        expect(marks, hasLength(1));
        expect(marks.single['bold'], isTrue);
        expect(marks.single['strikethrough'], isFalse);
      },
    );

    test('round-trips underline, superscript, and subscript inline marks', () {
      final source = [
        block(
          id: 'script-marks',
          type: 'paragraph',
          data: {
            'text': 'under super sub',
            'marks': [
              {'start': 0, 'end': 5, 'underline': true},
              {'start': 6, 'end': 11, 'script': 'super'},
              {'start': 12, 'end': 15, 'script': 'sub'},
            ],
          },
        ),
      ];

      final document = NoteQuillDocumentCodec.toDocument(source);
      final deltaJson = document.toDelta().toJson();
      expect(deltaJson.toString(), contains('underline'));
      expect(deltaJson.toString(), contains('super'));
      expect(deltaJson.toString(), contains('sub'));

      final restored = NoteQuillDocumentCodec.toNoteBlocks(
        Document.fromJson(deltaJson),
        fallbackPageId: 'page-1',
        previousBlocks: source,
      );

      final marks = restored.single.data['marks'] as List;
      expect(marks.any((mark) => mark['underline'] == true), isTrue);
      expect(marks.any((mark) => mark['script'] == 'super'), isTrue);
      expect(marks.any((mark) => mark['script'] == 'sub'), isTrue);
    });

    test(
      'round-trips nested list indentation through Quill line attributes',
      () {
        final source = [
          block(
            id: 'parent-list',
            type: 'bullet',
            data: const {'text': 'Parent'},
          ),
          block(
            id: 'nested-list',
            type: 'numbered',
            data: const {'text': 'Child', 'indent': 2},
            order: 1,
          ),
          block(
            id: 'nested-task',
            type: 'checklist',
            data: const {'text': 'Task', 'checked': false, 'indent': 1},
            order: 2,
          ),
        ];

        final restored = NoteQuillDocumentCodec.toNoteBlocks(
          Document.fromJson(
            NoteQuillDocumentCodec.toDocument(source).toDelta().toJson(),
          ),
          fallbackPageId: 'page-1',
          previousBlocks: source,
        );

        expect(restored.map((item) => item.data['indent']), [null, 2, 1]);
        expect(restored.map((item) => item.type), [
          'bullet',
          'numbered',
          'checklist',
        ]);
      },
    );

    test('keeps multiline code in one original NoteBlock', () {
      final source = [
        block(
          id: 'code-multi',
          type: 'code',
          data: {'text': 'final first = 1;\nfinal second = 2;'},
        ),
      ];

      final restored = NoteQuillDocumentCodec.toNoteBlocks(
        Document.fromJson(
          NoteQuillDocumentCodec.toDocument(source).toDelta().toJson(),
        ),
        fallbackPageId: 'page-1',
        previousBlocks: source,
      );

      expect(restored, hasLength(1));
      expect(restored.single.id, 'code-multi');
      expect(restored.single.type, 'code');
      expect(
        restored.single.data['text'],
        'final first = 1;\nfinal second = 2;',
      );
    });

    test(
      'keeps pasted duplicate multiline code fragments as separate blocks',
      () {
        final source = block(
          id: 'code-copy',
          type: 'code',
          data: {'text': 'first();\nsecond();'},
        );
        final fragment = NoteQuillDocumentCodec.toDocument([source])
            .toDelta()
            .toJson();
        final duplicatedDocument = Document.fromJson([
          ...fragment,
          ...fragment,
        ]);

        final first = NoteQuillDocumentCodec.toNoteBlocks(
          duplicatedDocument,
          fallbackPageId: 'page-1',
        );
        final second = NoteQuillDocumentCodec.toNoteBlocks(
          duplicatedDocument,
          fallbackPageId: 'page-1',
          previousBlocks: first,
        );
        final third = NoteQuillDocumentCodec.toNoteBlocks(
          duplicatedDocument,
          fallbackPageId: 'page-1',
          previousBlocks: second,
        );

        expect(first, hasLength(2));
        expect(first.map((item) => item.type), everyElement('code'));
        expect(
          first.map((item) => item.data['text']),
          everyElement('first();\nsecond();'),
        );
        expect(first[0].id, isNot(first[1].id));
        expect(second.map((item) => item.id), first.map((item) => item.id));
        expect(third.map((item) => item.id), first.map((item) => item.id));
        expect(second.map((item) => item.id).toSet(), hasLength(2));
      },
    );

    test(
      'canonicalizes live image and file Embed nodes before persistence',
      () {
        final image = block(
          id: 'live-image-1',
          type: 'image',
          data: const {
            'attachment_id': 'attachment-image-1',
            'local_path': '/managed/images/photo.jpg',
            'file_name': 'photo.jpg',
          },
        );
        final file = block(
          id: 'live-file-1',
          type: 'file',
          data: const {
            'attachment_id': 'attachment-file-1',
            'local_path': '/managed/attachments/report.pdf',
            'file_name': 'report.pdf',
            'mime_type': 'application/pdf',
          },
          order: 1,
        );
        final document = NoteQuillDocumentCodec.toDocument([image, file]);

        final operations = NoteQuillDocumentCodec.canonicalDeltaJson(document);
        final embeds = operations
            .whereType<Map>()
            .map((operation) => operation['insert'])
            .whereType<Map>()
            .toList(growable: false);
        expect(embeds, hasLength(2));
        expect(embeds[0].keys, contains('custom'));
        expect(embeds[1].keys, contains('custom'));
        expect(
          NoteQuillDocumentCodec.normalizeCustom(embeds[0])?['type'],
          NoteQuillDocumentCodec.imageEmbedType,
        );
        expect(
          NoteQuillDocumentCodec.normalizeCustom(embeds[1])?['type'],
          NoteQuillDocumentCodec.fileEmbedType,
        );

        final decoded = NoteQuillDocumentCodec.toNoteBlocks(
          document,
          fallbackPageId: 'page-1',
        );
        expect(decoded.map((item) => item.id), [image.id, file.id]);
        expect(decoded.map((item) => item.type), ['image', 'file']);
        expect(
          decoded.every((item) => !item.data.containsKey('local_path')),
          isTrue,
        );
        final resolver = NoteMediaResolver(
          attachments: [
            mediaRecord(
              id: 'attachment-image-1',
              fileName: 'photo.jpg',
              localPath: '/managed/images/photo.jpg',
            ),
            mediaRecord(
              id: 'attachment-file-1',
              fileName: 'report.pdf',
              mimeType: 'application/pdf',
              localPath: '/managed/attachments/report.pdf',
            ),
          ],
        );
        final restored = resolver.hydrateBlocks(decoded);
        expect(restored[0].data['local_path'], image.data['local_path']);
        expect(restored[1].data['local_path'], file.data['local_path']);
        expect(restored[1].data['mime_type'], 'application/pdf');
      },
    );

    test('normalizes direct, wrapped, and Embeddable custom insert forms', () {
      const payload = '{"id":"codec-test","block_type":"image"}';
      final direct = NoteQuillDocumentCodec.normalizeCustom({
        NoteQuillDocumentCodec.imageEmbedType: payload,
      });
      final wrapped = NoteQuillDocumentCodec.normalizeCustom({
        'custom': {
          'type': NoteQuillDocumentCodec.imageEmbedType,
          'data': payload,
        },
      });
      final embeddable = NoteQuillDocumentCodec.normalizeCustom(
        CustomBlockEmbed(NoteQuillDocumentCodec.imageEmbedType, payload),
      );

      for (final normalized in [direct, wrapped, embeddable]) {
        expect(normalized?['type'], NoteQuillDocumentCodec.imageEmbedType);
        expect(normalized?['data'], payload);
      }
    });

    test('canonicalizes legacy Embeddable operations without flattening custom embeds', () {
      final image = block(
        id: 'legacy-live-embed',
        type: 'image',
        data: const {
          'attachment_id': 'legacy-attachment',
          'local_path': '/managed/legacy.png',
          'file_name': 'legacy.png',
        },
      );
      final rawEmbed = BlockEmbed.custom(
        CustomBlockEmbed(
          NoteQuillDocumentCodec.embedTypeForBlock(image.type),
          NoteQuillDocumentCodec.encodeEmbedPayload(image),
        ),
      );
      // This recreates a document whose Delta operation contains the
      // Embeddable object produced by the old direct-compose path.
      final document = Document.fromDelta(
        Delta()
          ..insert(rawEmbed)
          ..insert('\n'),
      );

      final canonical = NoteQuillDocumentCodec.canonicalDeltaJson(document);
      final embedOperation = canonical.firstWhere(
        (operation) => operation is Map && operation['insert'] is Map,
      ) as Map;
      final insert = embedOperation['insert'] as Map;

      expect(insert.keys.single, 'custom');
      expect(() => jsonEncode(canonical), returnsNormally);
      final normalized = NoteQuillDocumentCodec.normalizeCustom(insert);
      expect(normalized?['type'], NoteQuillDocumentCodec.imageEmbedType);
      final decoded = NoteQuillDocumentCodec.decodeEmbedPayload(
        normalized!['type'].toString(),
        normalized['data'].toString(),
      );
      expect(decoded?.id, image.id);
      expect(decoded?.data.containsKey('local_path'), isFalse);
      final restored = NoteMediaResolver(
        attachments: [
          mediaRecord(
            id: 'legacy-attachment',
            fileName: 'legacy.png',
            localPath: '/managed/legacy.png',
          ),
        ],
      ).hydrateBlock(decoded!);
      expect(restored.data['local_path'], '/managed/legacy.png');
    });

    test('creates custom embeds as JSON Delta maps for new documents', () {
      final image = block(
        id: 'json-map-image',
        type: 'image',
        data: const {
          'attachment_id': 'json-map-attachment',
          'local_path': '/managed/image.png',
        },
      );
      final document = NoteQuillDocumentCodec.toDocument([image]);
      final rawOperation = document.toDelta().toJson().firstWhere(
        (operation) => operation['insert'] is! String,
      );
      expect(rawOperation['insert'], isA<Map>());
      expect((rawOperation['insert'] as Map).keys.single, 'custom');

      final canonical = NoteQuillDocumentCodec.canonicalDeltaJson(document);
      final embedOperation = canonical.firstWhere(
        (operation) => operation is Map && operation['insert'] is Map,
      ) as Map;
      final insert = embedOperation['insert'] as Map;

      expect(insert.keys.single, 'custom');
      expect(() => jsonEncode(canonical), returnsNormally);
      final serializedDelta = jsonEncode(canonical);
      final reopenedDocument = Document.fromJson(
        jsonDecode(serializedDelta) as List,
      );
      final restored = NoteQuillDocumentCodec.toNoteBlocks(
        reopenedDocument,
        fallbackPageId: 'page-1',
        previousBlocks: [image],
      );
      expect(restored.single.id, image.id);
      expect(restored.single.data.containsKey('local_path'), isFalse);
      final hydrated = NoteMediaResolver(
        attachments: [
          mediaRecord(
            id: 'json-map-attachment',
            fileName: 'image.png',
            localPath: '/managed/image.png',
          ),
        ],
      ).hydrateBlock(restored.single);
      expect(hydrated.data['local_path'], '/managed/image.png');
    });

    test('does not drop adjacent custom embeds when rebuilding a snapshot', () {
      final image = block(
        id: 'media-image-1',
        type: 'image',
        data: const {
          'attachment_id': 'attachment-image-1',
          'local_path': '/local/image-1.png',
          'file_name': 'image-1.png',
        },
      );
      final file = block(
        id: 'media-file-1',
        type: 'file',
        data: const {
          'attachment_id': 'attachment-file-1',
          'local_path': '/local/file-1.pdf',
          'file_name': 'file-1.pdf',
        },
        order: 1,
      );
      final delta = [
        {
          'insert': {
            'custom': {
              'type': NoteQuillDocumentCodec.embedTypeForBlock(image.type),
              'data': NoteQuillDocumentCodec.encodeEmbedPayload(image),
            },
          },
        },
        {
          'insert': {
            'custom': {
              'type': NoteQuillDocumentCodec.embedTypeForBlock(file.type),
              'data': NoteQuillDocumentCodec.encodeEmbedPayload(file),
            },
          },
        },
        {'insert': '\n'},
      ];

      final restored = NoteQuillDocumentCodec.toNoteBlocks(
        Document.fromJson(delta),
        fallbackPageId: 'page-1',
      );

      expect(restored, hasLength(2));
      expect(restored.map((item) => item.id), [image.id, file.id]);
      expect(restored.map((item) => item.type), ['image', 'file']);
      expect(restored[0].data['attachment_id'], 'attachment-image-1');
      expect(restored[1].data['attachment_id'], 'attachment-file-1');
    });

    test('assigns unique stable IDs to duplicated custom embeds', () {
      final source = [
        block(
          id: 'same-image-id',
          type: 'image',
          data: {'local_path': '/tmp/a.jpg'},
        ),
        block(
          id: 'same-image-id',
          type: 'image',
          data: {'local_path': '/tmp/a.jpg'},
          order: 1,
        ),
      ];
      final document = NoteQuillDocumentCodec.toDocument(source);
      final first = NoteQuillDocumentCodec.toNoteBlocks(
        document,
        fallbackPageId: 'page-1',
      );
      final second = NoteQuillDocumentCodec.toNoteBlocks(
        document,
        fallbackPageId: 'page-1',
        previousBlocks: first,
      );

      expect(first, hasLength(2));
      expect(first[0].id, isNot(first[1].id));
      expect(second.map((item) => item.id), first.map((item) => item.id));
    });

    test('round-trips table, toggle, and divider as custom Quill embeds', () {
      final source = [
        block(
          id: 'table-1',
          type: 'table',
          data: {
            'table_rows': [
              ['الاسم', 'القيمة'],
              ['أ', '١'],
            ],
            'canvas_x': 12.5,
            'custom': {'version': 3},
          },
        ),
        block(
          id: 'toggle-1',
          type: 'toggle',
          data: {
            'text': 'عنوان قابل للطي',
            'toggle_body': 'المحتوى الداخلي',
            'collapsed': true,
            'custom_toggle': 17,
          },
          order: 1,
        ),
        block(
          id: 'divider-1',
          type: 'divider',
          data: {'divider_style': 'solid', 'canvas_y': 260.0},
          order: 2,
        ),
      ];

      final document = NoteQuillDocumentCodec.toDocument(source);
      final restored = NoteQuillDocumentCodec.toNoteBlocks(
        Document.fromJson(document.toDelta().toJson()),
        fallbackPageId: 'page-1',
        updatedAt: updatedAt,
        previousBlocks: source,
      );

      expect(restored.map((item) => item.id), [
        'table-1',
        'toggle-1',
        'divider-1',
      ]);
      expect(restored.map((item) => item.type), ['table', 'toggle', 'divider']);
      expect(restored[0].data['table_rows'], [
        ['الاسم', 'القيمة'],
        ['أ', '١'],
      ]);
      expect(restored[0].data['custom'], {'version': 3});
      expect(restored[1].data['toggle_body'], 'المحتوى الداخلي');
      expect(restored[1].data['custom_toggle'], 17);
      expect(restored[2].data['divider_style'], 'solid');
    });

    test(
      'round-trips rich document embeds without losing their editable source',
      () {
        final source = [
          block(
            id: 'math-1',
            type: 'math',
            data: {'latex': r'\frac{x_1+x_2}{n}', 'display': true},
          ),
          block(
            id: 'diagram-1',
            type: 'diagram',
            data: {
              'source': 'flowchart TD\nA[Start] --> B[Finish]',
              'diagram_kind': 'flowchart',
              'source_language': 'mermaid',
              'custom_metadata': {'keep': true},
            },
            order: 1,
          ),
          block(
            id: 'chart-1',
            type: 'chart',
            data: {'source': 'pie showData\n  "A" : 40\n  "B" : 60'},
            order: 2,
          ),
          block(
            id: 'properties-1',
            type: 'properties',
            data: {
              'properties': {
                'title': 'Knowledge Base',
                'tags': ['research', 'notes'],
              },
              'properties_source':
                  'title: Knowledge Base\ntags:\n  - research\n  - notes',
            },
            order: 3,
          ),
          block(
            id: 'tags-1',
            type: 'tags',
            data: {
              'tags': ['knowledge', 'projects'],
            },
            order: 4,
          ),
        ];

        final document = NoteQuillDocumentCodec.toDocument(source);
        final restored = NoteQuillDocumentCodec.toNoteBlocks(
          Document.fromJson(document.toDelta().toJson()),
          fallbackPageId: 'page-1',
          updatedAt: updatedAt,
          previousBlocks: source,
        );

        expect(restored.map((item) => item.type), [
          'math',
          'diagram',
          'chart',
          'properties',
          'tags',
        ]);
        expect(restored.map((item) => item.id), source.map((item) => item.id));
        expect(restored[0].data['latex'], r'\frac{x_1+x_2}{n}');
        expect(restored[1].data['source'], source[1].data['source']);
        expect(restored[1].data['custom_metadata'], {'keep': true});
        expect(restored[2].data['source'], source[2].data['source']);
        expect(restored[3].data['properties'], source[3].data['properties']);
        expect(restored[4].data['tags'], ['knowledge', 'projects']);
      },
    );

    test(
      'retains inline formatting marks and mixed Arabic/English content',
      () {
        final source = [
          block(
            id: 'mixed-1',
            type: 'paragraph',
            data: {
              'text': 'مرحبا Flutter Quill',
              'marks': [
                {
                  'start': 6,
                  'end': 12,
                  'bold': true,
                  'italic': true,
                  'strikethrough': false,
                  'highlight': false,
                },
              ],
            },
          ),
        ];

        final restored = NoteQuillDocumentCodec.toNoteBlocks(
          NoteQuillDocumentCodec.toDocument(source),
          fallbackPageId: 'page-1',
          previousBlocks: source,
        );

        expect(restored.single.data['text'], source.single.data['text']);
        expect(restored.single.data['marks'], isNotEmpty);
        expect(restored.single.data['marks'].first['bold'], true);
        expect(restored.single.data['marks'].first['italic'], true);
      },
    );

    test('round-trips inline code and Markdown links through saved marks', () {
      final source = [
        block(
          id: 'inline-markdown',
          type: 'paragraph',
          data: {
            'text': 'code and link',
            'marks': [
              {'start': 0, 'end': 4, 'inline_code': true},
              {'start': 9, 'end': 13, 'link': 'https://example.com'},
            ],
          },
        ),
      ];

      final document = NoteQuillDocumentCodec.toDocument(source);
      final restored = NoteQuillDocumentCodec.toNoteBlocks(
        Document.fromJson(document.toDelta().toJson()),
        fallbackPageId: 'page-1',
        previousBlocks: source,
      );

      final marks = restored.single.data['marks'] as List;
      expect(marks.any((mark) => mark['inline_code'] == true), isTrue);
      expect(
        marks.any((mark) => mark['link'] == 'https://example.com'),
        isTrue,
      );
    });

    test('round-trips images and files inline with surrounding text', () {
      final image = block(
        id: 'inline-image-1',
        type: 'image',
        data: const {
          '_observant_inline_embed': true,
          'attachment_id': 'image-attachment',
          'local_path': '/managed/inline-photo.png',
          'file_name': 'inline-photo.png',
          'canvas_width': 210.0,
          'canvas_rotation': 0.3,
          'canvas_offset_x': 14.0,
          'canvas_offset_y': -20.0,
        },
      );
      final file = block(
        id: 'inline-file-1',
        type: 'file',
        data: const {
          '_observant_inline_embed': true,
          'attachment_id': 'file-attachment',
          'local_path': '/managed/inline-report.pdf',
          'file_name': 'inline-report.pdf',
          'mime_type': 'application/pdf',
          'size_bytes': 12345,
        },
        order: 1,
      );
      const text = 'before \uFFFC middle \uFFFC after';
      final parent = block(
        id: 'mixed-inline-parent',
        type: 'paragraph',
        data: {
          'text': text,
          'inline_embeds': [
            {
              'id': image.id,
              'offset': 7,
              'embed_type': NoteQuillDocumentCodec.imageEmbedType,
              'payload': NoteQuillDocumentCodec.encodeEmbedPayload(image),
              'local_path': image.data['local_path'],
              'attachment_id': image.data['attachment_id'],
            },
            {
              'id': file.id,
              'offset': 16,
              'embed_type': NoteQuillDocumentCodec.fileEmbedType,
              'payload': NoteQuillDocumentCodec.encodeEmbedPayload(file),
              'local_path': file.data['local_path'],
              'attachment_id': file.data['attachment_id'],
            },
          ],
        },
      );

      final document = NoteQuillDocumentCodec.toDocument([parent]);
      final operations = NoteQuillDocumentCodec.canonicalDeltaJson(document);
      final embeds = operations
          .whereType<Map>()
          .where((operation) => operation['insert'] is Map)
          .toList(growable: false);
      expect(embeds, hasLength(2));
      expect(
        jsonEncode(operations),
        contains(NoteQuillDocumentCodec.imageEmbedType),
      );
      expect(
        jsonEncode(operations),
        contains(NoteQuillDocumentCodec.fileEmbedType),
      );

      final restored = NoteQuillDocumentCodec.toNoteBlocks(
        Document.fromJson(operations),
        fallbackPageId: 'page-1',
        previousBlocks: [parent],
        updatedAt: updatedAt,
      );
      expect(restored, hasLength(1));
      expect(restored.single.id, parent.id);
      expect(restored.single.type, 'paragraph');
      expect(restored.single.data['text'], text);
      final storedEmbeds = (restored.single.data['inline_embeds'] as List)
          .whereType<Map>()
          .toList(growable: false);
      expect(storedEmbeds.map((item) => item['id']), [image.id, file.id]);
      for (final entry in storedEmbeds) {
        expect(entry.containsKey('local_path'), isFalse);
        final payload = jsonDecode(entry['payload'] as String) as Map;
        final data = payload['data'] as Map;
        expect(data.containsKey('local_path'), isFalse);
        expect(data.containsKey('file_name'), isFalse);
        expect(data['attachment_id'], isNotNull);
      }

      // Resolve the stable Quill IDs against the canonical attachment rows.
      final resolver = NoteMediaResolver(
        attachments: [
          NoteAttachment(
            id: 'image-attachment',
            pageId: 'page-1',
            fileName: 'inline-photo.png',
            mimeType: 'image/png',
            localPath: '/managed/inline-photo.png',
            createdAt: createdAt,
            updatedAt: updatedAt,
          ),
          NoteAttachment(
            id: 'file-attachment',
            pageId: 'page-1',
            fileName: 'inline-report.pdf',
            mimeType: 'application/pdf',
            localPath: '/managed/inline-report.pdf',
            sizeBytes: 12345,
            createdAt: createdAt,
            updatedAt: updatedAt,
          ),
        ],
      );
      final hydrated = resolver.hydrateBlock(restored.single);
      final hydratedEmbeds = (hydrated.data['inline_embeds'] as List)
          .whereType<Map>()
          .toList(growable: false);
      expect(hydratedEmbeds.map((item) => item['local_path']), [
        '/managed/inline-photo.png',
        '/managed/inline-report.pdf',
      ]);
      final storageProjection = NoteMediaResolver.persistableBlocks([hydrated])
          .single;
      final storageEmbeds = (storageProjection.data['inline_embeds'] as List)
          .whereType<Map>();
      expect(
        storageEmbeds.every((item) => !item.containsKey('local_path')),
        isTrue,
      );

      final reopened = NoteQuillDocumentCodec.toDocument([hydrated]);
      final reopenedBlocks = NoteQuillDocumentCodec.toNoteBlocks(
        Document.fromJson(reopened.toDelta().toJson()),
        fallbackPageId: 'page-1',
        previousBlocks: restored,
      );
      expect(reopenedBlocks.single.data['text'], text);
      expect(
        (reopenedBlocks.single.data['inline_embeds'] as List)
            .whereType<Map>()
            .map((item) => item['id']),
        [image.id, file.id],
      );
    });

    test(
      'does not restore an inline embed after its Delta node is removed',
      () {
        final image = block(
          id: 'deleted-inline-image',
          type: 'image',
          data: const {
            '_observant_inline_embed': true,
            'local_path': '/managed/deleted.png',
          },
        );
        const text = 'left \uFFFC right';
        final parent = block(
          id: 'deleted-inline-parent',
          type: 'paragraph',
          data: {
            'text': text,
            'inline_embeds': [
              {
                'id': image.id,
                'offset': 5,
                'embed_type': NoteQuillDocumentCodec.imageEmbedType,
                'payload': NoteQuillDocumentCodec.encodeEmbedPayload(image),
                'local_path': image.data['local_path'],
              },
            ],
          },
        );
        final fullDelta = NoteQuillDocumentCodec.toDocument([parent])
            .toDelta()
            .toJson();
        final withoutEmbed = fullDelta
            .where((operation) {
              if (operation['insert'] is! Map) return true;
              return !jsonEncode(operation['insert']).contains(image.id);
            })
            .toList(growable: false);
        final restored = NoteQuillDocumentCodec.toNoteBlocks(
          Document.fromJson(withoutEmbed),
          fallbackPageId: 'page-1',
          previousBlocks: [parent],
        );
        expect(restored, hasLength(1));
        expect(restored.single.data['inline_embeds'], isNull);
        expect(restored.single.data['text'], 'left  right');
      },
    );

    test('preserves all six heading levels as distinct Delta attributes', () {
      final source = [
        for (var level = 1; level <= 6; level++)
          block(
            id: 'heading-$level',
            type: 'heading',
            data: {'text': 'Heading $level', 'level': level},
            order: level - 1,
          ),
      ];
      final document = NoteQuillDocumentCodec.toDocument(source);
      final delta = NoteQuillDocumentCodec.canonicalDeltaJson(document);
      final headers = delta
          .whereType<Map>()
          .where(
            (operation) =>
                operation['insert'] is String &&
                (operation['insert'] as String).contains('\n'),
          )
          .map((operation) => operation['attributes'])
          .whereType<Map>()
          .map((attributes) => attributes['header'])
          .whereType<num>()
          .map((level) => level.toInt())
          .toList(growable: false);
      expect(headers, [1, 2, 3, 4, 5, 6]);

      final restored = NoteQuillDocumentCodec.toNoteBlocks(
        Document.fromJson(delta),
        fallbackPageId: 'page-1',
        previousBlocks: source,
      );
      expect(restored.map((item) => item.data['level']), [1, 2, 3, 4, 5, 6]);
      expect(restored.map((item) => item.id), source.map((item) => item.id));
    });

    test(
      'does not turn a former list item back into a list without list format',
      () {
        final source = block(
          id: 'list-1',
          type: 'bullet',
          data: {'text': 'أصبحت فقرة'},
        );
        final document = Document.fromJson([
          {'insert': 'أصبحت فقرة'},
          {
            'insert': '\n',
            'attributes': {
              'token': NoteQuillDocumentCodec.encodeLineMetadata(source),
            },
          },
        ]);

        final restored = NoteQuillDocumentCodec.toNoteBlocks(
          document,
          fallbackPageId: 'page-1',
          previousBlocks: [source],
        );

        expect(restored.single.type, 'paragraph');
        expect(restored.single.data['text'], 'أصبحت فقرة');
      },
    );

    test(
      'keeps intentional empty paragraphs after the initial placeholder',
      () {
        final initial = NoteQuillDocumentCodec.toDocument(const []);
        final document = Document.fromJson([
          ...initial.toDelta().toJson(),
          {'insert': 'النص بعد السطر الفارغ'},
          {'insert': '\n'},
        ]);

        final restored = NoteQuillDocumentCodec.toNoteBlocks(
          document,
          fallbackPageId: 'page-1',
        );

        expect(restored, hasLength(2));
        expect(restored.first.data['text'], '');
        expect(restored.last.data['text'], 'النص بعد السطر الفارغ');
      },
    );

    test(
      'assigns stable IDs to newly created lines across repeated snapshots',
      () {
        final document = Document.fromJson([
          {'insert': 'مقطع جديد'},
          {'insert': '\n'},
        ]);
        final first = NoteQuillDocumentCodec.toNoteBlocks(
          document,
          fallbackPageId: 'page-1',
        );
        final second = NoteQuillDocumentCodec.toNoteBlocks(
          document,
          fallbackPageId: 'page-1',
          previousBlocks: first,
        );

        expect(first.single.id, isNotEmpty);
        expect(second.single.id, first.single.id);
      },
    );

    test('supports every note block type migrated in phase two', () {
      final supportedTypes = <String>[
        'paragraph',
        'heading',
        'bullet',
        'numbered',
        'checklist',
        'quote',
        'divider',
        'table',
        'code',
        'toggle',
        'image',
        'file',
        'link',
        'page_link',
        'note_embed',
        'callout',
      ];
      expect(
        NoteQuillDocumentCodec.supportsQuillEditing([
          for (var index = 0; index < supportedTypes.length; index++)
            block(id: 'supported-$index', type: supportedTypes[index]),
        ]),
        isTrue,
      );
      expect(
        NoteQuillDocumentCodec.supportsQuillEditing([
          block(id: 'future', type: 'future_unknown_block'),
        ]),
        isTrue,
      );
      expect(
        NoteQuillDocumentCodec.supportsQuillEditing([
          block(id: '', type: 'future_unknown_block'),
        ]),
        isFalse,
      );
      expect(
        NoteQuillDocumentCodec.supportsQuillEditing([
          block(id: 'missing-type', type: '  '),
        ]),
        isFalse,
      );
    });

    test('round-trips future block types as lossless custom embeds', () {
      final source = [
        block(
          id: 'future-block-1',
          type: 'future_custom_widget',
          data: {
            'text': 'محتوى مستقبلي',
            'schema': 7,
            'nested': {
              'enabled': true,
              'items': [1, 2, 3],
            },
          },
          order: 4,
        ),
      ];

      final restored = NoteQuillDocumentCodec.toNoteBlocks(
        Document.fromJson(
          NoteQuillDocumentCodec.toDocument(source).toDelta().toJson(),
        ),
        fallbackPageId: 'fallback-page',
        previousBlocks: source,
      );

      expect(restored, hasLength(1));
      expect(restored.single.id, 'future-block-1');
      expect(restored.single.pageId, 'page-1');
      expect(restored.single.type, 'future_custom_widget');
      expect(restored.single.data, source.single.data);
      expect(restored.single.createdAt, createdAt);
      expect(restored.single.orderIndex, 0);
    });

    test('round-trips every custom note embed without losing IDs or data', () {
      final source = [
        block(
          id: 'image-1',
          type: 'image',
          data: {
            'attachment_id': 'attachment-image',
            'local_path': '/app/files/photo.jpg',
            'file_name': 'photo.jpg',
            'image_aspect_ratio': 1.5,
            'canvas_width': 320.0,
            'canvas_rotation': 0.2,
            'private_field': {'keep': true},
          },
        ),
        block(
          id: 'file-1',
          type: 'file',
          data: {
            'attachment_id': 'attachment-file',
            'local_path': '/app/files/report.pdf',
            'file_name': 'report.pdf',
            'mime_type': 'application/pdf',
            'size_bytes': 1024,
          },
          order: 1,
        ),
        block(
          id: 'link-1',
          type: 'link',
          data: {
            'text': 'موقع ملتزم',
            'url': 'https://example.com',
            'custom': 9,
          },
          order: 2,
        ),
        block(
          id: 'page-link-1',
          type: 'page_link',
          data: {
            'text': 'صفحة مرتبطة',
            'target_page_id': 'page-target',
            'target_page_title': 'صفحة مرتبطة',
            'target_category_id': 'category-target',
          },
          order: 3,
        ),
        block(
          id: 'note-embed-1',
          type: 'note_embed',
          data: {
            'text': 'ملاحظة مضمنة',
            'target_page_id': 'page-embedded',
            'target_page_title': 'صفحة مضمنة',
            'wiki_heading': 'المقدمة',
            'wiki_embed': true,
          },
          order: 4,
        ),
        block(
          id: 'callout-1',
          type: 'callout',
          data: {
            'text': 'تنبيه مهم',
            'callout_icon': 'warning',
            'custom_callout': true,
          },
          order: 5,
        ),
        block(
          id: 'toggle-1',
          type: 'toggle',
          data: {'text': 'عنوان', 'toggle_body': 'تفاصيل', 'collapsed': true},
          order: 6,
        ),
      ];

      final decoded = NoteQuillDocumentCodec.toNoteBlocks(
        Document.fromJson(
          NoteQuillDocumentCodec.toDocument(source).toDelta().toJson(),
        ),
        fallbackPageId: 'fallback-page',
        previousBlocks: source,
      );
      final resolver = NoteMediaResolver(
        attachments: [
          mediaRecord(
            id: 'attachment-image',
            fileName: 'photo.jpg',
            localPath: '/app/files/photo.jpg',
          ),
          mediaRecord(
            id: 'attachment-file',
            fileName: 'report.pdf',
            mimeType: 'application/pdf',
            localPath: '/app/files/report.pdf',
            sizeBytes: 1024,
          ),
        ],
      );
      final restored = resolver.hydrateBlocks(decoded);

      expect(decoded[0].data.containsKey('local_path'), isFalse);
      expect(decoded[1].data.containsKey('local_path'), isFalse);
      expect(restored.map((item) => item.id), source.map((item) => item.id));
      expect(
        restored.map((item) => item.type),
        source.map((item) => item.type),
      );
      expect(restored.map((item) => item.pageId), everyElement('page-1'));
      for (var index = 0; index < source.length; index++) {
        expect(restored[index].data, source[index].data);
        expect(restored[index].createdAt, source[index].createdAt);
        expect(restored[index].orderIndex, index);
      }
    });

    test(
      'an empty source creates a valid Quill document without a stored block',
      () {
        final document = NoteQuillDocumentCodec.toDocument(const []);
        expect(document.toPlainText(), '\n');
        final restored = NoteQuillDocumentCodec.toNoteBlocks(
          document,
          fallbackPageId: 'page-1',
        );
        expect(restored, isEmpty);
      },
    );

    test(
      'stores LTR and RTL direction per text line, independent of app locale',
      () {
        final source = [
          block(
            id: 'english',
            type: 'paragraph',
            data: const {'text': 'Observant editor'},
          ),
          block(
            id: 'arabic',
            type: 'paragraph',
            data: const {'text': 'محرر الملاحظات'},
            order: 1,
          ),
          block(
            id: 'code',
            type: 'code',
            data: const {'text': 'final value = 42;'},
            order: 2,
          ),
        ];

        final lineAttributes = NoteQuillDocumentCodec.toDocument(source)
            .toDelta()
            .toJson()
            .whereType<Map>()
            .where((operation) => operation['insert'] == '\n')
            .map((operation) => (operation['attributes'] as Map)['direction'])
            .toList(growable: false);

        expect(lineAttributes, ['ltr', 'rtl', 'ltr']);
      },
    );

    test(
      'uses per-row direction for Arabic TSV and English CSV code fences',
      () {
        final source = [
          block(
            id: 'arabic-tsv',
            type: 'code',
            data: const {
              'code_language': 'tsv',
              'text': 'الاسم\tالتصنيف\nالمعرفة\tبحث',
            },
          ),
          block(
            id: 'english-csv',
            type: 'code',
            data: const {
              'code_language': 'csv',
              'text': 'name,category\nKnowledge,Research',
            },
            order: 1,
          ),
        ];

        final directions = NoteQuillDocumentCodec.toDocument(source)
            .toDelta()
            .toJson()
            .whereType<Map>()
            .where((operation) => operation['insert'] == '\n')
            .map((operation) => (operation['attributes'] as Map)['direction'])
            .toList(growable: false);

        expect(directions, ['rtl', 'rtl', 'ltr', 'ltr']);
      },
    );

    test('retains the independent H1 through H6 block levels in Delta', () {
      final source = List<NoteBlock>.generate(
        6,
        (index) => block(
          id: 'heading-${index + 1}',
          type: 'heading',
          data: {'text': 'Heading ${index + 1}', 'level': index + 1},
          order: index,
        ),
      );

      final headers = NoteQuillDocumentCodec.toDocument(source)
          .toDelta()
          .toJson()
          .whereType<Map>()
          .where((operation) => operation['insert'] == '\n')
          .map((operation) => (operation['attributes'] as Map)['header'])
          .toList(growable: false);

      expect(headers, [1, 2, 3, 4, 5, 6]);
    });
  });
}
