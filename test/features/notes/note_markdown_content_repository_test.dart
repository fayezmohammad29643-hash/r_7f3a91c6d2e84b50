import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/note_autosave_coordinator.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/data/note_file_store.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_category.dart';
import 'package:observant/features/notes/services/note_log_service.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  group('Markdown content persistence', () {
    late Directory temporaryDirectory;
    late Database database;
    late NotesRepository repository;
    late NoteFileStore fileStore;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'observant-markdown-persistence-',
      );
      final documentsDirectory = Directory(temporaryDirectory.path + '/documents');
      await documentsDirectory.create(recursive: true);
      fileStore = NoteFileStore(documentsDirectory: () async => documentsDirectory);
      database = await databaseFactoryFfi.openDatabase(
        '${temporaryDirectory.path}/notes.db',
      );
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      repository = NotesRepository(
        database: database,
        autosaveJournalStore: NoteAutosaveJournalStore(
          rootDirectoryProvider: () async => temporaryDirectory,
        ),
        noteFileStore: fileStore,
      );
      await repository.initialize();
    });

    tearDown(() async {
      if (database.isOpen) await database.close();
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    });

    Future<NoteAttachment> storeAttachment({
      required String pageId,
      required String fileName,
      required String folder,
      List<int> bytes = const [1, 2, 3, 4],
    }) async {
      final source = File(temporaryDirectory.path + '/source-' + pageId + '-' + fileName);
      await source.writeAsBytes(bytes, flush: true);
      final stored = await fileStore.storePath(
        sourcePath: source.path,
        pageId: pageId,
        folder: folder,
        originalName: fileName,
        maxBytes: NoteFileStore.maxAttachmentBytes,
      );
      final now = DateTime.now();
      return NoteAttachment(
        id: 'attachment-' + pageId + '-' + fileName,
        pageId: pageId,
        fileName: fileName,
        mimeType: stored.mimeType,
        localPath: stored.path,
        sizeBytes: stored.sizeBytes,
        checksum: stored.checksum,
        createdAt: now,
        updatedAt: now,
      );
    }


    test(
      'does not rerun repository-wide maintenance on each autosave',
      () async {
        final maintenanceRuns =
            NotesRepository.maintenanceRunCountForTesting(database);
        expect(maintenanceRuns, 1);

        var page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Maintenance throttle',
          contentMd: 'Initial body',
        );
        for (var index = 0; index < 4; index++) {
          page = await repository.saveMarkdownContent(
            pageId: page.id,
            contentMd: 'Autosave body ' + index.toString(),
            expectedContentVersion: page.contentVersion,
          );
        }

        final secondRepository = NotesRepository(database: database);
        await secondRepository.initialize();

        expect(
          NotesRepository.maintenanceRunCountForTesting(database),
          maintenanceRuns,
        );
        expect(await NotesSearchIndex.isFullyCurrent(database), isTrue);

        final persisted = await database.query(
          'note_pages',
          columns: ['content_md'],
          where: 'id = ?',
          whereArgs: [page.id],
          limit: 1,
        );
        expect(persisted.single['content_md'], 'Autosave body 3');
      },
    );

    test(
      'records nested Markdown save stages with correlated durations',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'P1 save instrumentation',
          contentMd: 'Initial body',
        );
        final log = NoteLogService.instance;
        final beforeSequence =
            log.entries.isEmpty ? 0 : log.entries.last.sequence;

        await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'Updated body with a safe P1 timing probe.',
          expectedContentVersion: page.contentVersion,
        );

        final emitted = log.entries
            .where((entry) => entry.sequence > beforeSequence)
            .toList(growable: false);
        final saveStart = emitted.singleWhere(
          (entry) => entry.event == 'notes_markdown_content_save_started',
        );
        final saveStages = <String>[
          'notes_markdown_save_initialize',
          'notes_markdown_save_attachment_preflight',
          'notes_markdown_save_sql_transaction',
          'notes_markdown_save_reference_index',
          'notes_markdown_save_attachment_reconciliation',
        ];
        for (final stage in saveStages) {
          final started = emitted.singleWhere(
            (entry) => entry.event == '${stage}_started',
          );
          final succeeded = emitted.singleWhere(
            (entry) => entry.event == '${stage}_succeeded',
          );
          expect(started.parentTraceId, saveStart.traceId);
          expect(succeeded.parentTraceId, saveStart.traceId);
          expect(succeeded.durationMs, isNotNull);
          expect(succeeded.metadata['duration_us'], isA<num>());
        }

        final transaction = emitted.singleWhere(
          (entry) =>
              entry.event == 'notes_markdown_save_sql_transaction_started',
        );
        final referenceIndexStarted = emitted.singleWhere(
          (entry) =>
              entry.event == 'notes_markdown_save_reference_index_started',
        );
        final pageRebuildStarted = emitted.singleWhere(
          (entry) =>
              entry.event == 'notes_reference_index_page_rebuild_started',
        );
        expect(pageRebuildStarted.parentTraceId, referenceIndexStarted.traceId);
        for (final stage in [
          'notes_reference_index_source_load',
          'notes_reference_index_markdown_parse',
          'notes_reference_index_resolve_targets',
          'notes_reference_index_replace_projection',
        ]) {
          final started = emitted.singleWhere(
            (entry) => entry.event == '${stage}_started',
          );
          final succeeded = emitted.singleWhere(
            (entry) => entry.event == '${stage}_succeeded',
          );
          expect(started.parentTraceId, pageRebuildStarted.traceId);
          expect(succeeded.parentTraceId, pageRebuildStarted.traceId);
          expect(succeeded.metadata['duration_us'], isA<num>());
        }

        final ftsBatchStarted = emitted.singleWhere(
          (entry) => entry.event == 'notes_search_index_page_batch_started',
        );
        final ftsBatchSucceeded = emitted.singleWhere(
          (entry) => entry.event == 'notes_search_index_page_batch_succeeded',
        );
        expect(ftsBatchStarted.parentTraceId, transaction.traceId);
        expect(ftsBatchSucceeded.parentTraceId, transaction.traceId);
        expect(ftsBatchSucceeded.metadata['duration_us'], isA<num>());

        final initializeSucceeded = emitted.singleWhere(
          (entry) => entry.event == 'notes_repository_initialize_succeeded',
        );
        expect(initializeSucceeded.metadata['maintenance_ran'], isFalse);
        expect(initializeSucceeded.metadata['initialization_skipped'], isTrue);
        expect(
          emitted.where(
            (entry) => entry.event == 'notes_repository_maintenance_started',
          ),
          isEmpty,
        );

        final saveSucceeded = emitted.singleWhere(
          (entry) => entry.event == 'notes_markdown_content_save_succeeded',
        );
        expect(saveSucceeded.traceId, saveStart.traceId);
        expect(saveSucceeded.metadata['content_changed'], isTrue);
        expect(saveSucceeded.metadata['text_length'], isNull);
        expect(
          emitted
              .singleWhere(
                (entry) =>
                    entry.event == 'notes_reference_index_markdown_parse_succeeded',
              )
              .metadata['markdown_length'],
          isA<num>(),
        );
        final encoded = emitted.map((entry) => entry.toJson()).toList();
        expect(
          encoded.toString(),
          isNot(contains('Updated body with a safe P1 timing probe.')),
        );
      },
    );

    test(
      'breaks repository maintenance into search, reference and cleanup spans',
      () async {
        final maintenanceDatabase = await databaseFactoryFfi.openDatabase(
          '${temporaryDirectory.path}/maintenance-probe.db',
        );
        addTearDown(() async {
          if (maintenanceDatabase.isOpen) await maintenanceDatabase.close();
        });
        await maintenanceDatabase.execute('PRAGMA foreign_keys = ON');
        await NotesSchema.create(maintenanceDatabase);

        final maintenanceRepository = NotesRepository(
          database: maintenanceDatabase,
          autosaveJournalStore: NoteAutosaveJournalStore(
            rootDirectoryProvider: () async => temporaryDirectory,
          ),
          noteFileStore: fileStore,
        );
        final log = NoteLogService.instance;
        final beforeSequence =
            log.entries.isEmpty ? 0 : log.entries.last.sequence;

        await maintenanceRepository.initialize();

        final emitted = log.entries
            .where((entry) => entry.sequence > beforeSequence)
            .toList(growable: false);
        final initialize = emitted.singleWhere(
          (entry) => entry.event == 'notes_repository_initialize_started',
        );
        final initializeSucceeded = emitted.singleWhere(
          (entry) => entry.event == 'notes_repository_initialize_succeeded',
        );
        expect(initializeSucceeded.traceId, initialize.traceId);
        expect(initializeSucceeded.parentTraceId, initialize.parentTraceId);
        expect(initializeSucceeded.metadata['maintenance_ran'], isTrue);

        final maintenance = emitted.singleWhere(
          (entry) => entry.event == 'notes_repository_maintenance_started',
        );
        final maintenanceSucceeded = emitted.singleWhere(
          (entry) => entry.event == 'notes_repository_maintenance_succeeded',
        );
        expect(maintenance.parentTraceId, initialize.traceId);
        expect(maintenanceSucceeded.parentTraceId, initialize.traceId);

        for (final stage in [
          'notes_repository_maintenance_search_index',
          'notes_repository_maintenance_reference_index',
          'notes_repository_maintenance_attachment_cleanup',
        ]) {
          final started = emitted.singleWhere(
            (entry) => entry.event == '${stage}_started',
          );
          final succeeded = emitted.singleWhere(
            (entry) => entry.event == '${stage}_succeeded',
          );
          expect(started.parentTraceId, maintenance.traceId);
          expect(succeeded.parentTraceId, maintenance.traceId);
          expect(succeeded.metadata['duration_us'], isA<num>());
        }
      },
    );

    test(
      'creates a new note with its first Markdown body atomically',
      () async {
        const markdown =
            '# First saved body\\n\\nThis must be present in the initial row.';
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Atomic first body',
          summary: 'Metadata and source are created together.',
          contentMd: markdown,
        );

        expect(page.contentMd, markdown);
        expect(page.contentVersion, 1);
        final rows = await database.query(
          'note_pages',
          where: 'id = ?',
          whereArgs: [page.id],
          limit: 1,
        );
        expect(rows, hasLength(1));
        expect(rows.single['content_md'], markdown);
        expect(rows.single['content_version'], 1);
      },
    );

    test('stores exact Markdown and increments content_version once', () async {
      final page = await repository.createPage(
        categoryId: NoteCategory.defaultJournalId,
        title: 'Versioned note',
      );
      const markdown = '# عنوان\n\n**نص عربي** مع English.';
      final saved = await repository.saveMarkdownContent(
        pageId: page.id,
        contentMd: markdown,
        expectedContentVersion: page.contentVersion,
      );
      expect(saved.contentMd, markdown);
      expect(saved.contentVersion, page.contentVersion + 1);

      final repeated = await repository.saveMarkdownContent(
        pageId: page.id,
        contentMd: markdown,
        expectedContentVersion: page.contentVersion,
      );
      expect(repeated.contentVersion, saved.contentVersion);
    });

    test('rejects stale writes without replacing the newer body', () async {
      final page = await repository.createPage(
        categoryId: NoteCategory.defaultJournalId,
        title: 'Conflict test',
      );
      final first = await repository.saveMarkdownContent(
        pageId: page.id,
        contentMd: 'First version',
        expectedContentVersion: page.contentVersion,
      );
      await expectLater(
        repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'Stale content',
          expectedContentVersion: page.contentVersion,
        ),
        throwsA(isA<NoteContentConflictException>()),
      );
      final current = await repository.getPageById(page.id);
      expect(current?.contentMd, 'First version');
      expect(current?.contentVersion, first.contentVersion);
    });

    test(
      'Metadata-only changes do not rewrite content or its version',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Before',
        );
        final saved = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'Stable **Markdown** body',
          expectedContentVersion: page.contentVersion,
        );
        final updated = await repository.updatePageMetadata(
          pageId: page.id,
          title: 'After',
          summary: 'A separate summary',
        );
        expect(updated.title, 'After');
        expect(updated.contentMd, saved.contentMd);
        expect(updated.contentVersion, saved.contentVersion);
        expect(await repository.getPageRevisions(page.id), isEmpty);
      },
    );

    test('stores page-owned attachment without a block_id column', () async {
      final page = await repository.createPage(
        categoryId: NoteCategory.defaultJournalId,
        title: 'Attachment note',
      );
      final attachment = await storeAttachment(
        pageId: page.id,
        fileName: 'diagram.png',
        folder: 'images',
      );
      final saved = await repository.saveMarkdownContent(
        pageId: page.id,
        contentMd: '![Diagram](observant-attachment://' + attachment.id + ')',
        expectedContentVersion: page.contentVersion,
        attachments: [attachment],
      );
      final rows = await database.query(
        'note_attachments',
        where: 'page_id = ?',
        whereArgs: [page.id],
      );
      final columns = await database.rawQuery(
        'PRAGMA table_info(note_attachments)',
      );
      expect(rows, hasLength(1));
      expect(rows.single['id'], attachment.id);
      expect(columns.any((column) => column['name'] == 'block_id'), isFalse);
      expect(saved.contentMd, contains('observant-attachment://' + attachment.id));
    });

    test(
      'captures prior Markdown and restores it without touching metadata',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Revision metadata',
          summary: 'Keep this summary',
        );
        final first = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: '# First source',
          expectedContentVersion: page.contentVersion,
        );
        final second = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: '# Second source',
          expectedContentVersion: first.contentVersion,
        );
        final revisions = await repository.getPageRevisions(page.id);
        expect(revisions, hasLength(1));
        expect(revisions.single.contentMd, '# First source');

        await repository.restorePageRevision(
          pageId: page.id,
          revisionId: revisions.single.id,
          expectedContentVersion: second.contentVersion,
        );
        final restored = await repository.getPageById(page.id);
        expect(restored?.contentMd, '# First source');
        expect(restored?.contentVersion, second.contentVersion + 1);
        expect(restored?.title, 'Revision metadata');
        expect(restored?.summary, 'Keep this summary');
        expect(
          (await repository.getPageRevisions(page.id))
              .map((revision) => revision.contentMd),
          contains('# Second source'),
        );
      },
    );

    test(
      'metadata updates and stale NotePage objects cannot overwrite Markdown',
      () async {
        final stale = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Original title',
        );
        final saved = await repository.saveMarkdownContent(
          pageId: stale.id,
          contentMd: 'The current source',
          expectedContentVersion: stale.contentVersion,
        );
        await repository.updatePage(stale.copyWith(title: 'Metadata update'));
        final current = await repository.getPageById(stale.id);
        expect(current?.title, 'Metadata update');
        expect(current?.contentMd, saved.contentMd);
        expect(current?.contentVersion, saved.contentVersion);
      },
    );

    test(
      'old attachment rows are retained when a Markdown reference is removed',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Attachment retention',
        );
        final attachment = await storeAttachment(
          pageId: page.id,
          fileName: 'old.pdf',
          folder: 'attachments',
        );
        final withAttachment = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: '[Old file](observant-attachment://' + attachment.id + ')',
          expectedContentVersion: page.contentVersion,
          attachments: [attachment],
        );
        await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'The attachment is no longer in the current body.',
          expectedContentVersion: withAttachment.contentVersion,
        );
        final rows = await database.query(
          'note_attachments',
          where: 'page_id = ?',
          whereArgs: [page.id],
        );
        expect(rows, hasLength(1));
        expect(rows.single['id'], attachment.id);
      },
    );

    test(
      'rejects orphan attachment metadata that has no Markdown reference',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Orphan attachment',
        );
        final now = DateTime.utc(2026, 12, 10);
        final attachment = NoteAttachment(
          id: 'unreferenced_attachment',
          pageId: page.id,
          fileName: 'orphan.pdf',
          mimeType: 'application/pdf',
          localPath: '/managed/orphan.pdf',
          sizeBytes: 10,
          createdAt: now,
          updatedAt: now,
        );
        await expectLater(
          repository.saveMarkdownContent(
            pageId: page.id,
            contentMd: 'There is no attachment URI here.',
            expectedContentVersion: page.contentVersion,
            attachments: [attachment],
          ),
          throwsA(isA<ArgumentError>()),
        );
        expect(
          await database.query(
            'note_attachments',
            where: 'page_id = ?',
            whereArgs: [page.id],
          ),
          isEmpty,
        );
      },
    );

    test(
      'permanent deletion cascades Markdown revisions and attachments',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Delete note',
          coverLocalPath: '/managed/cover.png',
        );
        final attachment = await storeAttachment(
          pageId: page.id,
          fileName: 'delete.png',
          folder: 'images',
        );
        final first = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: '![Delete](observant-attachment://' + attachment.id + ')',
          expectedContentVersion: page.contentVersion,
          attachments: [attachment],
        );
        await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'A new body',
          expectedContentVersion: first.contentVersion,
        );
        final paths = await repository.getPageManagedMediaPaths(page.id);
        expect(paths, contains('/managed/cover.png'));
        expect(paths, contains(attachment.localPath));
        await repository.permanentlyDeletePage(page.id);
        expect(await repository.getPageById(page.id), isNull);
        expect(
          await database.query(
            'note_revisions',
            where: 'page_id = ?',
            whereArgs: [page.id],
          ),
          isEmpty,
        );
        expect(
          await database.query(
            'note_attachments',
            where: 'page_id = ?',
            whereArgs: [page.id],
          ),
          isEmpty,
        );
      },
    );

    test(
      'throttles automatic revisions to one snapshot per five-minute window',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Revision cadence',
        );
        final first = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'First body',
          expectedContentVersion: page.contentVersion,
        );
        final second = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'Second body',
          expectedContentVersion: first.contentVersion,
        );
        var revisions = await repository.getPageRevisions(page.id);
        expect(revisions, hasLength(1));
        expect(revisions.single.contentMd, 'First body');

        await database.update(
          'note_revisions',
          {
            'created_at': DateTime.now()
                .subtract(const Duration(minutes: 6))
                .toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [revisions.single.id],
        );
        final third = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'Third body',
          expectedContentVersion: second.contentVersion,
        );
        revisions = await repository.getPageRevisions(page.id);
        expect(revisions, hasLength(2));
        expect(revisions.first.contentMd, 'Second body');

        await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'Fourth body',
          expectedContentVersion: third.contentVersion,
        );
        expect(await repository.getPageRevisions(page.id), hasLength(2));
      },
    );

    test('retains only the newest twenty Markdown revisions', () async {
      final page = await repository.createPage(
        categoryId: NoteCategory.defaultJournalId,
        title: 'Revision retention',
      );
      final first = await repository.saveMarkdownContent(
        pageId: page.id,
        contentMd: 'Current snapshot before retention',
        expectedContentVersion: page.contentVersion,
      );
      final oldTimestamp = DateTime.now()
          .subtract(const Duration(minutes: 10))
          .toIso8601String();
      for (var revisionNumber = 1; revisionNumber <= 20; revisionNumber++) {
        await database.insert('note_revisions', {
          'id': 'seeded_revision_$revisionNumber',
          'page_id': page.id,
          'revision_number': revisionNumber,
          'content_md': 'Older snapshot $revisionNumber',
          'created_at': oldTimestamp,
        });
      }

      await repository.saveMarkdownContent(
        pageId: page.id,
        contentMd: 'Updated current body',
        expectedContentVersion: first.contentVersion,
      );
      final revisions = await repository.getPageRevisions(page.id, limit: 100);
      expect(revisions, hasLength(20));
      expect(revisions.first.revisionNumber, 21);
      expect(revisions.last.revisionNumber, 2);
      expect(
        revisions.map((revision) => revision.contentMd),
        contains('Current snapshot before retention'),
      );
      expect(
        revisions.map((revision) => revision.revisionNumber),
        isNot(contains(1)),
      );
    });

    test(
      'page previews are derived from Markdown instead of note_blocks',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Preview',
        );
        await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: '# Heading\n\nA **readable** preview.',
          expectedContentVersion: page.contentVersion,
        );
        final previews = await repository.getPagePreviews([page.id]);
        expect(previews[page.id], contains('Heading'));
        expect(previews[page.id], contains('readable'));
        expect(previews[page.id], isNot(contains('**')));
      },
    );
  });
}
