import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/models/note_category.dart';
import 'package:observant/features/notes/models/note_link.dart';
import 'package:observant/features/notes/models/note_page.dart';
import 'package:observant/features/notes/models/note_page_collection_entry.dart';
import 'package:observant/features/notes/models/note_revision.dart';

void main() {
  group('Notes data models', () {
    final createdAt = DateTime.utc(2026, 11, 7, 12, 30);

    test('category round-trips its customizable fields', () {
      final category = NoteCategory(
        id: NoteCategory.defaultJournalId,
        name: NoteCategory.defaultJournalName,
        description: 'يومياتي',
        iconCodePoint: 0xe8b8,
        colorValue: 0xff123456,
        sortOrder: 2,
        createdAt: createdAt,
        updatedAt: createdAt,
      );

      final restored = NoteCategory.fromMap(category.toMap());
      expect(restored.id, category.id);
      expect(restored.name, category.name);
      expect(restored.description, category.description);
      expect(restored.iconCodePoint, category.iconCodePoint);
      expect(restored.colorValue, category.colorValue);
      expect(restored.sortOrder, category.sortOrder);
      expect(restored.isDefaultJournal, isTrue);
    });

    test('page stores journal date as a calendar date', () {
      final page = NotePage(
        id: 'page-1',
        categoryId: NoteCategory.defaultJournalId,
        title: 'مدخل اليوم',
        entryDate: DateTime(2026, 11, 7, 23, 45),
        createdAt: createdAt,
        updatedAt: createdAt,
      );

      final map = page.toMap();
      expect(map['entry_date'], '2026-11-07');
      final restored = NotePage.fromMap(map);
      expect(restored.entryDate, DateTime(2026, 11, 7));
      expect(restored.title, 'مدخل اليوم');
    });

    test(
      'page preserves organization flags without changing content timestamp',
      () {
        final page = NotePage(
          id: 'page-organized',
          categoryId: NoteCategory.defaultJournalId,
          title: 'ملاحظة مهمة',
          isPinned: true,
          isFavorite: true,
          archivedAt: createdAt,
          deletedAt: null,
          createdAt: createdAt,
          updatedAt: createdAt,
        );

        final restored = NotePage.fromMap(page.toMap());
        expect(restored.isPinned, isTrue);
        expect(restored.isFavorite, isTrue);
        expect(restored.archivedAt, createdAt);
        expect(restored.updatedAt, createdAt);

        final unpinned = restored.copyWith(isPinned: false);
        expect(unpinned.isPinned, isFalse);
        expect(unpinned.updatedAt, createdAt);
      },
    );

    test('collection entry keeps section context with the original page', () {
      final page = NotePage(
        id: 'page-search-result',
        categoryId: 'category-study',
        title: 'مراجعة الدرس',
        createdAt: createdAt,
        updatedAt: createdAt,
      );
      final entry = NotePageCollectionEntry(
        page: page,
        categoryName: 'الدراسة',
        categoryColorValue: 0xff668274,
        preview: 'ملخص قصير',
      );

      expect(entry.page.id, 'page-search-result');
      expect(entry.categoryName, 'الدراسة');
      expect(entry.categoryColorValue, 0xff668274);
      expect(entry.preview, 'ملخص قصير');
    });

    test('block preserves structured JSON data and ordering', () {
      final block = NoteBlock(
        id: 'block-1',
        pageId: 'page-1',
        type: 'checklist',
        data: const {
          'text': 'مراجعة الملاحظات',
          'checked': true,
          'nested': {'count': 2},
        },
        orderIndex: 3,
        createdAt: createdAt,
        updatedAt: createdAt,
      );

      final restored = NoteBlock.fromMap(block.toMap());
      expect(restored.type, 'checklist');
      expect(restored.orderIndex, 3);
      expect(restored.data['checked'], isTrue);
      expect((restored.data['nested'] as Map)['count'], 2);
    });

    test('attachment preserves its device-local file reference', () {
      final attachment = NoteAttachment(
        id: 'attachment-1',
        pageId: 'page-1',
        fileName: 'notes.pdf',
        mimeType: 'application/pdf',
        localPath: '/local/notes.pdf',
        sizeBytes: 1200,
        checksum: 'abc123',
        createdAt: createdAt,
        updatedAt: createdAt,
      );

      final restored = NoteAttachment.fromMap(attachment.toMap());
      expect(restored.fileName, 'notes.pdf');
      expect(restored.localPath, '/local/notes.pdf');
      expect(restored.sizeBytes, 1200);
    });

    test(
      'link preserves metadata and revision round-trips its Markdown source',
      () {
        final link = NoteLink(
          id: 'link-1',
          pageId: 'page-1',
          targetType: 'quran_ayah',
          targetId: '2:255',
          metadata: const {'label': 'آية الكرسي'},
          createdAt: createdAt,
        );
        final restoredLink = NoteLink.fromMap(link.toMap());
        expect(restoredLink.targetType, 'quran_ayah');
        expect(restoredLink.metadata['label'], 'آية الكرسي');

        final revision = NoteRevision(
          id: 'revision-1',
          pageId: 'page-1',
          revisionNumber: 1,
          contentMd: 'نص محفوظ',
          createdAt: createdAt,
        );
        final restoredRevision = NoteRevision.fromMap(revision.toMap());
        expect(restoredRevision.revisionNumber, 1);
        expect(restoredRevision.contentMd, 'نص محفوظ');
        expect(restoredRevision.toMap().containsKey('blocks_json'), isFalse);
      },
    );
  });
}
