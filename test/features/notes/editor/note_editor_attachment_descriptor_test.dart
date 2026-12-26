import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/host/note_editor_attachment_descriptor.dart';

void main() {
  group('NoteEditorAttachmentDescriptor', () {
    test('exposes only bounded display metadata to the renderer', () {
      final descriptor = NoteEditorAttachmentDescriptor.available(
        attachmentId: 'asset_1',
        fileName: 'diagram.png',
        mimeType: 'image/png',
        sizeBytes: 42,
      );
      expect(descriptor.isAvailable, isTrue);
      expect(descriptor.kind, 'image');
      expect(
        descriptor.toBridgePayload(requestId: 'attachment-1', revision: 3),
        {
          'requestId': 'attachment-1',
          'revision': 3,
          'status': 'available',
          'kind': 'image',
          'fileName': 'diagram.png',
          'mimeType': 'image/png',
          'sizeBytes': 42,
        },
      );
      expect(descriptor.toBridgePayload(
        requestId: 'attachment-1', revision: 3,
      ).keys, isNot(contains('path')));
    });

    test('encodes unavailable attachments as status-only placeholders', () {
      const descriptor = NoteEditorAttachmentDescriptor.unavailable(
        attachmentId: 'missing_asset',
      );
      expect(
        descriptor.toBridgePayload(requestId: 'attachment-2', revision: 4),
        {
          'requestId': 'attachment-2',
          'revision': 4,
          'status': 'unavailable',
        },
      );
    });

    test('rejects path-bearing names, malformed MIME and excessive size', () {
      expect(
        NoteEditorAttachmentDescriptor.available(
          attachmentId: 'asset_1',
          fileName: '../secret.png',
          mimeType: 'image/png',
          sizeBytes: 1,
        ).isAvailable,
        isFalse,
      );
      expect(
        NoteEditorAttachmentDescriptor.available(
          attachmentId: 'asset_1',
          fileName: r'C:\\private\\secret.png',
          mimeType: 'image/png',
          sizeBytes: 1,
        ).isAvailable,
        isFalse,
      );
      expect(
        NoteEditorAttachmentDescriptor.available(
          attachmentId: 'asset_1',
          fileName: 'file.bin',
          mimeType: 'text/html\\n',
          sizeBytes: 1,
        ).isAvailable,
        isFalse,
      );
      expect(
        NoteEditorAttachmentDescriptor.available(
          attachmentId: 'asset_1',
          fileName: 'huge.bin',
          mimeType: 'application/octet-stream',
          sizeBytes: 100 * 1024 * 1024 + 1,
        ).isAvailable,
        isFalse,
      );
    });

    test('treats SVG as a file, not an inline image capability', () {
      final descriptor = NoteEditorAttachmentDescriptor.available(
        attachmentId: 'asset_svg',
        fileName: 'vector.svg',
        mimeType: 'image/svg+xml',
        sizeBytes: 20,
      );
      expect(descriptor.isAvailable, isTrue);
      expect(descriptor.kind, 'file');
    });
  });
}
