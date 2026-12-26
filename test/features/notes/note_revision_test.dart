import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';
import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/note_file_store.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_category.dart';
import 'package:observant/features/notes/models/note_revision.dart';

void main() {
  group('NoteRevision Markdown snapshots', () {
    test('reads and writes the exact Markdown body', () {
      const markdown = '# عنوان\n\nمرحبا **Observant** مع English.';
      final revision = NoteRevision(
        id: 'revision-1',
        pageId: 'page-1',
        revisionNumber: 4,
        contentMd: markdown,
        createdAt: DateTime.utc(2026, 12, 10, 10),
      );

      final stored = revision.toMap();
      expect(stored['content_md'], markdown);
      expect(stored.containsKey('blocks_json'), isFalse);
      expect(stored.containsKey('attachments_json'), isFalse);
      expect(stored.containsKey('title_snapshot'), isFalse);

      final restored = NoteRevision.fromMap(stored);
      expect(restored.contentMd, markdown);
      expect(restored.revisionNumber, 4);
      expect(restored.pageId, 'page-1');
    });

    test('empty Markdown remains a valid snapshot value', () {
      final revision = NoteRevision.fromMap({
        'id': 'revision-empty',
        'page_id': 'page-2',
        'revision_number': 1,
        'content_md': '',
        'created_at': '2026-12-10T10:00:00.000Z',
      });
      expect(revision.contentMd, isEmpty);
    });
  });

  group('Note revision repository lifecycle', () {
    late Directory temporary;
    late Database database;
    late NotesRepository repository;

    setUpAll(sqfliteFfiInit);
    setUp(() async {
      temporary = await Directory.systemTemp.createTemp(
        'observant-revision-test-',
      );
      final documents = Directory(temporary.path + '/documents');
      await documents.create(recursive: true);
      database = await databaseFactoryFfi.openDatabase(
        temporary.path + '/notes.db',
      );
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      repository = NotesRepository(
        database: database,
        noteFileStore: NoteFileStore(documentsDirectory: () async => documents),
      );
      await repository.initialize();
    });
    tearDown(() async {
      if (database.isOpen) await database.close();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });

    test(
      'restores a Markdown snapshot atomically and leaves metadata untouched',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Revision fixture',
          summary: 'Keep this summary',
          contentMd: '# Original\\n\\nArabic: مرحبا',
        );
        final saved = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: '# Newer content\\n',
          expectedContentVersion: page.contentVersion,
        );
        final revisions = await repository.getPageRevisions(page.id);
        expect(revisions, isNotEmpty);
        expect(revisions.first.contentMd, '# Original\\n\\nArabic: مرحبا');
        final restoreCommit = await repository.restorePageRevision(
          pageId: page.id,
          revisionId: revisions.first.id,
          expectedContentVersion: saved.contentVersion,
        );
        expect(restoreCommit.contentMd, '# Original\\n\\nArabic: مرحبا');
        expect(restoreCommit.contentVersion, saved.contentVersion + 1);
        final restored = await repository.getPageById(page.id);
        expect(restored?.contentMd, '# Original\\n\\nArabic: مرحبا');
        expect(restored?.title, 'Revision fixture');
        await database.close();
        database = await databaseFactoryFfi.openDatabase(
          temporary.path + '/notes.db',
        );
        await database.execute('PRAGMA foreign_keys = ON');
        // Read directly through a fresh Repository instance. Read methods
        // operate on the reopened durable database without running unrelated
        // background index maintenance as part of this persistence assertion.
        final reopenedRepository = NotesRepository(database: database);
        final reopened = await reopenedRepository.getPageById(page.id);
        expect(reopened?.contentMd, '# Original\\n\\nArabic: مرحبا');
        expect(reopened?.contentVersion, restoreCommit.contentVersion);
        expect(restored?.summary, 'Keep this summary');
        expect(restored!.contentVersion, greaterThan(saved.contentVersion));
        expect(
          (await reopenedRepository.getPageRevisions(page.id)).length,
          lessThanOrEqualTo(20),
        );
      },
    );

    test(
      'rejects a stale revision restore without changing newer content',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Concurrent revision restore',
          contentMd: 'Initial content',
        );
        final firstSave = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'Content at restore-point creation',
          expectedContentVersion: page.contentVersion,
        );
        final selectedRevision = (await repository.getPageRevisions(page.id))
            .first;
        final newerSave = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'Newer content committed by another source',
          expectedContentVersion: firstSave.contentVersion,
        );
        final revisionsBeforeRestore = await repository.getPageRevisions(
          page.id,
        );

        await expectLater(
          repository.restorePageRevision(
            pageId: page.id,
            revisionId: selectedRevision.id,
            expectedContentVersion: firstSave.contentVersion,
          ),
          throwsA(
            isA<NoteContentConflictException>()
                .having(
                  (error) => error.expectedVersion,
                  'expectedVersion',
                  firstSave.contentVersion,
                )
                .having(
                  (error) => error.actualVersion,
                  'actualVersion',
                  newerSave.contentVersion,
                ),
          ),
        );

        final persisted = await repository.getPageById(page.id);
        final revisionsAfterRestore = await repository.getPageRevisions(
          page.id,
        );
        expect(
          persisted?.contentMd,
          'Newer content committed by another source',
        );
        expect(persisted?.contentVersion, newerSave.contentVersion);
        expect(
          revisionsAfterRestore.map((revision) => revision.id),
          revisionsBeforeRestore.map((revision) => revision.id),
        );
      },
    );

    test(
      'captures and restores an empty Markdown body as a real revision',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Empty body revision',
          contentMd: 'Non-empty body',
        );
        final savedEmpty = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: '',
          expectedContentVersion: page.contentVersion,
        );
        final nonEmptyRevision = (await repository.getPageRevisions(page.id))
            .first;
        expect(nonEmptyRevision.contentMd, 'Non-empty body');

        // Restoring from an empty current body must force-capture that blank
        // source even though ordinary autosave history omits blank snapshots.
        final restoredNonEmpty = await repository.restorePageRevision(
          pageId: page.id,
          revisionId: nonEmptyRevision.id,
          expectedContentVersion: savedEmpty.contentVersion,
        );
        expect(restoredNonEmpty.contentMd, 'Non-empty body');
        final emptyRevision = (await repository.getPageRevisions(page.id))
            .firstWhere((revision) => revision.contentMd.isEmpty);

        final restoredEmpty = await repository.restorePageRevision(
          pageId: page.id,
          revisionId: emptyRevision.id,
          expectedContentVersion: restoredNonEmpty.contentVersion,
        );
        expect(restoredEmpty.contentMd, isEmpty);
        expect(
          restoredEmpty.contentVersion,
          restoredNonEmpty.contentVersion + 1,
        );
      },
    );
  });
}
