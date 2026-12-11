import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/note_document_codec.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/models/note_document.dart';
import 'package:observant/features/notes/models/note_link.dart';
import 'package:observant/features/notes/models/note_page.dart';

void main() {
  final createdAt = DateTime.utc(2026, 11, 20, 8, 30);
  final updatedAt = DateTime.utc(2026, 11, 21, 9, 45);

  NoteDocument makeDocument() {
    final page = NotePage(
      id: 'page-1',
      categoryId: 'category-1',
      title: 'ملاحظة المعرفة',
      summary: 'ملخص عربي',
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
    final block = NoteBlock(
      id: 'block-1',
      pageId: page.id,
      type: 'paragraph',
      data: const {
        'text': 'مرحبا بالعالم',
        'custom_payload': {'keep': true},
      },
      orderIndex: 0,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
    final attachment = NoteAttachment(
      id: 'attachment-1',
      pageId: page.id,
      fileName: 'lesson.pdf',
      mimeType: 'application/pdf',
      localPath: '/private/notes/lesson.pdf',
      sizeBytes: 1200,
      checksum: 'sha256:test',
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
    final link = NoteLink(
      id: 'link-1',
      pageId: page.id,
      targetType: 'quran_ayah',
      targetId: '2:255',
      metadata: const {'surah': 2, 'ayah': 255},
      createdAt: createdAt,
    );
    return NoteDocument(
      page: page,
      blocks: [block],
      attachments: [attachment],
      links: [link],
    );
  }

  group('NoteDocument', () {
    test('keeps content collections unmodifiable and orders blocks', () {
      final document = makeDocument();
      final laterBlock = NoteBlock(
        id: 'block-2',
        pageId: document.page.id,
        type: 'paragraph',
        data: const {'text': 'النص التالي'},
        orderIndex: 2,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );
      final ordered = document.copyWith(
        blocks: [laterBlock, document.blocks.single],
      );

      expect(ordered.blocks.map((block) => block.id), ['block-1', 'block-2']);
      expect(
        () => document.blocks.add(document.blocks.single),
        throwsA(isA<UnsupportedError>()),
      );
      expect(
        () => document.attachments.clear(),
        throwsA(isA<UnsupportedError>()),
      );
      expect(() => document.links.clear(), throwsA(isA<UnsupportedError>()));
    });

    test('round-trips the complete aggregate through a versioned snapshot', () {
      final original = makeDocument();
      final restored = NoteDocumentCodec.fromSnapshot(
        NoteDocumentCodec.encodeSnapshot(original),
      );

      expect(restored.page.toMap(), original.page.toMap());
      expect(restored.blocks.single.toMap(), original.blocks.single.toMap());
      expect(
        restored.attachments.single.toMap(),
        original.attachments.single.toMap(),
      );
      expect(restored.links.single.toMap(), original.links.single.toMap());
    });

    test('rejects unsupported snapshot versions rather than guessing', () {
      expect(
        () => NoteDocumentCodec.fromSnapshot({'schema_version': 99}),
        throwsFormatException,
      );
      expect(
        () => NoteDocumentCodec.fromSnapshot({'schema_version': 1.5}),
        throwsFormatException,
      );
    });

    test('rejects blocks that belong to a different note page', () {
      final page = makeDocument().page;
      expect(
        () => NoteDocument(
          page: page,
          blocks: [
            NoteBlock(
              id: 'wrong-page-block',
              pageId: 'another-page',
              type: 'paragraph',
              data: const {'text': 'x'},
              orderIndex: 0,
              createdAt: createdAt,
              updatedAt: updatedAt,
            ),
          ],
        ),
        throwsArgumentError,
      );
    });
  });
}
