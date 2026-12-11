import 'package:flutter_quill/flutter_quill.dart';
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
        'domain_metadata': {'retain': true},
      },
      orderIndex: 0,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
    return NoteDocument(
      page: page,
      blocks: [block],
      attachments: [
        NoteAttachment(
          id: 'attachment-1',
          pageId: page.id,
          fileName: 'lesson.pdf',
          mimeType: 'application/pdf',
          localPath: '/private/notes/lesson.pdf',
          sizeBytes: 1200,
          checksum: 'sha256:test',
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
          metadata: const {'surah': 2, 'ayah': 255},
          createdAt: createdAt,
        ),
      ],
    );
  }

  test('Quill projection keeps page, attachment, and link records intact', () {
    final original = makeDocument();
    final quillDocument = NoteDocumentCodec.toQuillDocument(original);

    final restored = NoteDocumentCodec.fromQuillDocument(
      quillDocument,
      baseline: original,
      updatedAt: updatedAt.add(const Duration(minutes: 1)),
    );

    expect(restored.page.id, original.page.id);
    expect(restored.page.title, original.page.title);
    expect(restored.page.updatedAt, updatedAt.add(const Duration(minutes: 1)));
    expect(restored.blocks.single.id, original.blocks.single.id);
    expect(restored.blocks.single.data['domain_metadata'], {'retain': true});
    expect(
      restored.attachments.single.toMap(),
      original.attachments.single.toMap(),
    );
    expect(restored.links.single.toMap(), original.links.single.toMap());
  });

  test('Quill projection exposes a valid editor document', () {
    final editorDocument = NoteDocumentCodec.toQuillDocument(makeDocument());

    expect(editorDocument, isA<Document>());
    expect(editorDocument.toDelta().toJson(), isNotEmpty);
  });
}
