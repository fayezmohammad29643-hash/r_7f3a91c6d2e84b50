import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/utils/note_attachment_reconciliation.dart';

void main() {
  final now = DateTime.utc(2026, 1, 1);

  NoteBlock block({
    String id = 'block-1',
    String type = 'paragraph',
    Map<String, dynamic> data = const {'text': 'note'},
    int order = 0,
  }) => NoteBlock(
    id: id,
    pageId: 'page-1',
    type: type,
    data: data,
    orderIndex: order,
    createdAt: now,
    updatedAt: now,
  );

  NoteAttachment attachment({
    String id = 'attachment-1',
    String fileName = 'photo.png',
    String? mimeType = 'image/png',
    String localPath = '/local/photo.png',
  }) => NoteAttachment(
    id: id,
    pageId: 'page-1',
    fileName: fileName,
    mimeType: mimeType,
    localPath: localPath,
    sizeBytes: 42,
    createdAt: now,
    updatedAt: now,
  );

  group('NoteAttachmentReconciliation', () {
    test('repairs an image embed already identified by attachment ID', () {
      final result = NoteAttachmentReconciliation.reconcile(
        pageId: 'page-1',
        blocks: [
          block(
            type: 'image',
            data: const {'attachment_id': 'attachment-1', 'canvas_width': 240},
          ),
        ],
        attachments: [attachment()],
      );

      expect(result.blocks, hasLength(1));
      expect(result.blocks.single.type, 'image');
      expect(result.blocks.single.data['attachment_id'], 'attachment-1');
      expect(result.blocks.single.data['local_path'], '/local/photo.png');
      expect(result.blocks.single.data.containsKey('remote_path'), isFalse);
      expect(result.blocks.single.data['canvas_width'], 240);
      expect(result.attachmentBlockIds['attachment-1'], 'block-1');
    });

    test('ignores attachments that do not have a device-local file path', () {
      final result = NoteAttachmentReconciliation.reconcile(
        pageId: 'page-1',
        blocks: [block()],
        attachments: [attachment(localPath: '')],
      );

      expect(result.blocks, hasLength(1));
      expect(result.blocks.single.type, 'paragraph');
      expect(result.attachmentBlockIds, isEmpty);
    });

    test('does not guess which unlinked media block owns an attachment', () {
      final result = NoteAttachmentReconciliation.reconcile(
        pageId: 'page-1',
        blocks: [
          block(type: 'image', data: const {'canvas_width': 240}),
        ],
        attachments: [attachment()],
      );

      expect(result.blocks, hasLength(2));
      expect(result.blocks.first.data.containsKey('attachment_id'), isFalse);
      expect(result.blocks.last.data['attachment_id'], 'attachment-1');
      expect(result.attachmentBlockIds['attachment-1'], result.blocks.last.id);
    });

    test(
      'links inline media to the parent paragraph without adding another block',
      () {
        final paragraph = block(
          id: 'paragraph-inline',
          data: {
            'text': '\uFFFC',
            'inline_embeds': [
              {
                'offset': 0,
                'attachment_id': 'attachment-1',
                'embed_type': 'observant-note-image',
                'payload': '{"block_type":"image","data":{"attachment_id":"attachment-1"}}',
              },
            ],
          },
        );
        final result = NoteAttachmentReconciliation.reconcile(
          pageId: 'page-1',
          blocks: [paragraph],
          attachments: [attachment()],
        );
        expect(result.blocks, hasLength(1));
        expect(result.blocks.single.id, 'paragraph-inline');
        expect(result.blocks.single.type, 'paragraph');
        expect(result.attachmentBlockIds['attachment-1'], 'paragraph-inline');
      },
    );

    test('does not recreate a standalone embed marked as deleted', () {
      final result = NoteAttachmentReconciliation.reconcile(
        pageId: 'page-1',
        blocks: [
          block(
            type: 'image',
            data: const {'attachment_id': 'attachment-deleted'},
          ),
        ],
        attachments: const [],
        deletedAttachmentIds: const {'attachment-deleted'},
      );
      expect(result.blocks, isEmpty);
      expect(result.attachmentBlockIds, isEmpty);
    });

    test('materializes missing image and file embeds without a stored block relationship', () {
      final imageResult = NoteAttachmentReconciliation.reconcile(
        pageId: 'page-1',
        blocks: [block()],
        attachments: [attachment()],
      );
      final image = imageResult.blocks.last;
      expect(image.id, isNotEmpty);
      expect(image.type, 'image');
      expect(image.data['attachment_id'], 'attachment-1');

      final fileResult = NoteAttachmentReconciliation.reconcile(
        pageId: 'page-1',
        blocks: [block()],
        attachments: [
          attachment(
            id: 'attachment-pdf',
            fileName: 'report.pdf',
            mimeType: 'application/pdf',
          ),
        ],
      );
      expect(fileResult.blocks.last.id, isNotEmpty);
      expect(fileResult.blocks.last.type, 'file');
    });

    test('matches a legacy embed by its saved local path when attachment ID is absent', () {
      final result = NoteAttachmentReconciliation.reconcile(
        pageId: 'page-1',
        blocks: [
          block(
            type: 'file',
            data: const {
              'local_path': '/local/photo.png',
              'file_name': 'photo.png',
            },
          ),
        ],
        attachments: [attachment()],
      );

      expect(result.blocks, hasLength(1));
      expect(result.blocks.single.type, 'image');
      expect(result.blocks.single.data['attachment_id'], 'attachment-1');
      expect(result.attachmentBlockIds['attachment-1'], 'block-1');
    });

    test('recognizes images when a provider supplies a generic MIME type', () {
      final result = NoteAttachmentReconciliation.reconcile(
        pageId: 'page-1',
        blocks: [block()],
        attachments: [
          attachment(
            fileName: 'camera-photo.png',
            mimeType: 'application/octet-stream',
          ),
        ],
      );

      expect(result.blocks.last.type, 'image');
      expect(result.blocks.last.data['canvas_rotation'], 0.0);
    });

    test('does not overwrite a block already owned by another attachment', () {
      final result = NoteAttachmentReconciliation.reconcile(
        pageId: 'page-1',
        blocks: [
          block(
            type: 'image',
            data: const {'attachment_id': 'other-attachment'},
          ),
        ],
        attachments: [attachment()],
      );

      expect(result.blocks, hasLength(2));
      expect(result.blocks.first.data['attachment_id'], 'other-attachment');
      expect(result.blocks.last.type, 'image');
      expect(result.blocks.last.data['attachment_id'], 'attachment-1');
    });
  });
}
