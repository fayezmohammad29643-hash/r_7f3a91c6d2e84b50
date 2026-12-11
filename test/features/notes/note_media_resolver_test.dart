import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/data/note_media_resolver.dart';
import 'package:observant/features/notes/editor/note_quill_document_codec.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_block.dart';

void main() {
  final now = DateTime.utc(2026, 12, 1);

  NoteAttachment attachment(String id, String path) => NoteAttachment(
    id: id,
    pageId: 'page-1',
    fileName: '$id.png',
    mimeType: 'image/png',
    localPath: path,
    sizeBytes: 123,
    checksum: 'checksum-$id',
    createdAt: now,
    updatedAt: now,
  );

  test('hydrates standalone media from its canonical attachment row', () {
    final resolver = NoteMediaResolver(
      attachments: [attachment('attachment-a', '/managed/a.png')],
    );
    final source = NoteBlock(
      id: 'block-a',
      pageId: 'page-1',
      type: 'image',
      data: const {'attachment_id': 'attachment-a', 'canvas_width': 240.0},
      orderIndex: 0,
      createdAt: now,
      updatedAt: now,
    );

    final hydrated = resolver.hydrateBlock(source);
    expect(hydrated.data['attachment_id'], 'attachment-a');
    expect(hydrated.data['local_path'], '/managed/a.png');
    expect(hydrated.data['file_name'], 'attachment-a.png');
    expect(hydrated.data['mime_type'], 'image/png');
    expect(hydrated.data['size_bytes'], 123);
    expect(hydrated.data['canvas_width'], 240.0);
    expect(source.data.containsKey('local_path'), isFalse);
  });

  test('hydrates inline payloads for reading and strips canonical metadata for storage', () {
    final embed = NoteBlock(
      id: 'inline-a',
      pageId: 'page-1',
      type: 'image',
      data: const {'attachment_id': 'attachment-a', 'canvas_width': 180.0},
      orderIndex: 0,
      createdAt: now,
      updatedAt: now,
    );
    final paragraph = NoteBlock(
      id: 'paragraph-1',
      pageId: 'page-1',
      type: 'paragraph',
      data: {
        'text': '\uFFFC',
        'inline_embeds': [
          {
            'offset': 0,
            'embed_type': NoteQuillDocumentCodec.imageEmbedType,
            'attachment_id': 'attachment-a',
            'payload': NoteQuillDocumentCodec.encodeEmbedPayload(embed),
          },
        ],
      },
      orderIndex: 0,
      createdAt: now,
      updatedAt: now,
    );
    final resolver = NoteMediaResolver(
      attachments: [attachment('attachment-a', '/managed/a.png')],
    );

    final hydrated = resolver.hydrateBlock(paragraph);
    final entry = (hydrated.data['inline_embeds'] as List).single as Map;
    final data = (jsonDecode(entry['payload'] as String) as Map)['data'] as Map;
    expect(data['attachment_id'], 'attachment-a');
    expect(data['local_path'], '/managed/a.png');
    expect(data['file_name'], 'attachment-a.png');
    expect(paragraph.data['inline_embeds'] is List, isTrue);

    final stored = NoteMediaResolver.persistableBlocks([hydrated]).single;
    final storedEntry = (stored.data['inline_embeds'] as List).single as Map;
    final storedData =
        (jsonDecode(storedEntry['payload'] as String) as Map)['data'] as Map;
    expect(storedData['attachment_id'], 'attachment-a');
    expect(storedData.containsKey('local_path'), isFalse);
    expect(storedData.containsKey('file_name'), isFalse);
    expect(storedEntry.containsKey('local_path'), isFalse);
  });

  test('maps multiple inline attachment IDs to one parent paragraph', () {
    final first = NoteQuillDocumentCodec.encodeEmbedPayload(
      NoteBlock(
        id: 'inline-1',
        pageId: 'page-1',
        type: 'image',
        data: const {'attachment_id': 'attachment-1'},
        orderIndex: 0,
        createdAt: now,
        updatedAt: now,
      ),
    );
    final second = NoteQuillDocumentCodec.encodeEmbedPayload(
      NoteBlock(
        id: 'inline-2',
        pageId: 'page-1',
        type: 'file',
        data: const {'attachment_id': 'attachment-2'},
        orderIndex: 1,
        createdAt: now,
        updatedAt: now,
      ),
    );
    final paragraph = NoteBlock(
      id: 'paragraph-1',
      pageId: 'page-1',
      type: 'paragraph',
      data: {
        'text': '\uFFFC\uFFFC',
        'inline_embeds': [
          {'offset': 0, 'attachment_id': 'attachment-1', 'payload': first},
          {'offset': 1, 'attachment_id': 'attachment-2', 'payload': second},
        ],
      },
      orderIndex: 0,
      createdAt: now,
      updatedAt: now,
    );

    expect(NoteMediaResolver.attachmentReferences([paragraph]), {
      'attachment-1': 'paragraph-1',
      'attachment-2': 'paragraph-1',
    });
  });
}
