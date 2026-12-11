import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/features/notes/data/note_attachment_cleanup_service.dart';
import 'package:observant/features/notes/data/note_file_store.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_category.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  group('Markdown attachment retention and cleanup', () {
    late Directory temporaryDirectory;
    late Directory documents;
    late Database database;
    late NoteFileStore fileStore;
    late NotesRepository repository;
    late String pageId;
    late DateTime createdAt;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'observant-attachment-cleanup-',
      );
      documents = Directory('${temporaryDirectory.path}/documents');
      await documents.create(recursive: true);
      database = await databaseFactoryFfi.openDatabase(
        '${temporaryDirectory.path}/notes.db',
      );
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      fileStore = NoteFileStore(documentsDirectory: () async => documents);
      repository = NotesRepository(
        database: database,
        noteFileStore: fileStore,
      );
      await repository.initialize();
      final page = await repository.createPage(
        categoryId: NoteCategory.defaultJournalId,
        title: 'Attachment retention fixture',
      );
      pageId = page.id;
      createdAt = DateTime.utc(2026, 12, 11);
    });

    tearDown(() async {
      if (database.isOpen) await database.close();
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    });

    Future<NoteAttachment> storeAttachment(String id, String name) async {
      final source = File('${temporaryDirectory.path}/$name');
      await source.writeAsBytes([10, 20, 30, 40], flush: true);
      final stored = await fileStore.storePath(
        sourcePath: source.path,
        pageId: pageId,
        folder: name.endsWith('.png') ? 'images' : 'attachments',
        originalName: name,
        maxBytes: 1024,
      );
      return NoteAttachment(
        id: id,
        pageId: pageId,
        fileName: name,
        mimeType: stored.mimeType,
        localPath: stored.path,
        sizeBytes: stored.sizeBytes,
        checksum: 'hash-$id',
        createdAt: createdAt,
        updatedAt: createdAt,
      );
    }

    Future<NoteAttachment> insertAttachment({
      required String id,
      required String path,
      String fileName = 'fixture.pdf',
      DateTime? deletedAt,
    }) async {
      final attachment = NoteAttachment(
        id: id,
        pageId: pageId,
        fileName: fileName,
        mimeType: NoteFileStore.mimeTypeForName(fileName),
        localPath: path,
        sizeBytes: 4,
        checksum: 'hash-$id',
        createdAt: createdAt,
        updatedAt: createdAt,
        deletedAt: deletedAt,
      );
      await database.insert('note_attachments', {
        'id': attachment.id,
        'page_id': attachment.pageId,
        'file_name': attachment.fileName,
        'mime_type': attachment.mimeType,
        'local_path': attachment.localPath,
        'size_bytes': attachment.sizeBytes,
        'checksum': attachment.checksum,
        'created_at': attachment.createdAt.toIso8601String(),
        'updated_at': attachment.updatedAt.toIso8601String(),
        'deleted_at': attachment.deletedAt?.toIso8601String(),
      });
      return attachment;
    }

    test('keeps attachments referenced by current Markdown and retained revisions', () async {
      final attachment = await storeAttachment('retained_asset', 'retained.pdf');
      const body = '[Retained](observant-attachment://retained_asset)';
      final saved = await repository.saveMarkdownContent(
        pageId: pageId,
        contentMd: body,
        expectedContentVersion: 1,
        attachments: [attachment],
      );
      await database.insert('note_revisions', {
        'id': 'revision-retains-asset',
        'page_id': pageId,
        'revision_number': 50,
        'content_md': body,
        'created_at': DateTime.now().subtract(const Duration(minutes: 8)).toIso8601String(),
      });

      await repository.saveMarkdownContent(
        pageId: pageId,
        contentMd: 'Current Markdown no longer embeds the file.',
        expectedContentVersion: saved.contentVersion,
      );
      final report = await repository.cleanupPageAttachments(pageId);

      expect(report.retainedRevisionOnlyAttachmentIds, contains('retained_asset'));
      expect(report.deletedAttachmentIds, isNot(contains('retained_asset')));
      expect(await File(attachment.localPath).exists(), isTrue);
      expect(await repository.getAttachmentById('retained_asset'), isNotNull);
    });

    test('queues and deletes an unreferenced attachment after preserving no revisions', () async {
      final attachment = await storeAttachment('orphan_attachment', 'orphan.pdf');
      await insertAttachment(
        id: attachment.id,
        path: attachment.localPath,
        fileName: attachment.fileName,
      );
      final report = await repository.cleanupPageAttachments(pageId);

      expect(report.deletedAttachmentIds, contains(attachment.id));
      expect(await File(attachment.localPath).exists(), isFalse);
      expect(await repository.getAttachmentById(attachment.id), isNull);
      expect(
        await database.query('note_file_cleanup_queue'),
        isEmpty,
      );
    });

    test('reactivates a soft-deleted attachment still referenced by current Markdown', () async {
      final attachment = await storeAttachment('reactivated_asset', 'restore.pdf');
      const markdown = '[Restore](observant-attachment://reactivated_asset)';
      await repository.saveMarkdownContent(
        pageId: pageId,
        contentMd: markdown,
        expectedContentVersion: 1,
        attachments: [attachment],
      );
      await database.update(
        'note_attachments',
        {'deleted_at': DateTime.now().toIso8601String()},
        where: 'id = ?',
        whereArgs: [attachment.id],
      );

      final report = await repository.cleanupPageAttachments(pageId);
      final current = await repository.getAttachmentById(attachment.id);

      expect(report.reactivatedAttachmentIds, contains(attachment.id));
      expect(current?.deletedAt, isNull);
      expect(await File(attachment.localPath).exists(), isTrue);
      expect((await repository.getPageById(pageId))?.contentMd, markdown);
    });

    test('reports broken Markdown references without deleting their source', () async {
      const markdown =
          '[Missing record](observant-attachment://missing_record) '
          '[Missing file](observant-attachment://missing_file)';
      await repository.saveMarkdownContent(
        pageId: pageId,
        contentMd: markdown,
        expectedContentVersion: 1,
      );
      final path = '${documents.path}/notes/pages/$pageId/attachments/missing.pdf';
      await insertAttachment(
        id: 'missing_file',
        path: path,
      );

      final report = await repository.cleanupPageAttachments(pageId);
      expect(report.missingMetadataIds, contains('missing_record'));
      expect(report.missingFileAttachmentIds, contains('missing_file'));
      expect((await repository.getPageById(pageId))?.contentMd, markdown);
      expect(await repository.getAttachmentById('missing_file'), isNotNull);
    });

    test('detects repeated attachment references without duplicating files', () async {
      final attachment = await storeAttachment('repeated_asset', 'repeated.pdf');
      const markdown =
          '[First](observant-attachment://repeated_asset) '
          '[Second](observant-attachment://repeated_asset)';
      await repository.saveMarkdownContent(
        pageId: pageId,
        contentMd: markdown,
        expectedContentVersion: 1,
        attachments: [attachment],
      );
      final report = await repository.cleanupPageAttachments(pageId);
      expect(report.duplicateReferenceIds, contains('repeated_asset'));
      expect(await File(attachment.localPath).exists(), isTrue);
      expect(await repository.getAttachmentById('repeated_asset'), isNotNull);
    });

    test('deletes aged orphan files but retains unsafe external paths', () async {
      final orphan = File(
        '${documents.path}/notes/pages/$pageId/attachments/orphan-untracked.pdf',
      );
      await orphan.parent.create(recursive: true);
      await orphan.writeAsBytes([1, 2, 3], flush: true);
      final outside = File('${temporaryDirectory.path}/outside.pdf');
      await outside.writeAsBytes([4, 5, 6], flush: true);
      await insertAttachment(
        id: 'unsafe_external_path',
        path: outside.path,
      );

      final service = NoteAttachmentCleanupService(
        database: database,
        fileStore: fileStore,
        orphanFileGracePeriod: Duration.zero,
      );
      final report = await service.reconcilePage(pageId);

      expect(report.orphanedFilePaths, contains(orphan.path));
      expect(await orphan.exists(), isFalse);
      expect(report.unsafePaths, contains(outside.path));
      expect(await outside.exists(), isTrue);
      expect(await repository.getAttachmentById('unsafe_external_path'), isNotNull);
    });

    test('keeps failed managed-file cleanup in the durable queue for retry', () async {
      final path =
          '${documents.path}/notes/pages/$pageId/attachments/retry-later.pdf';
      await database.insert('note_file_cleanup_queue', {
        'id': 'cleanup-retry-entry',
        'page_id': pageId,
        'attachment_id': 'retry-later',
        'local_path': path,
        'requested_at': DateTime.now().toIso8601String(),
        'attempt_count': 0,
        'last_error': null,
      });
      final unavailableStore = NoteFileStore(
        documentsDirectory: () async {
          throw FileSystemException('simulated storage unavailability');
        },
      );
      final service = NoteAttachmentCleanupService(
        database: database,
        fileStore: unavailableStore,
      );

      expect(await service.drainCleanupQueue(), 0);
      final queued = (await database.query(
        'note_file_cleanup_queue',
        where: 'id = ?',
        whereArgs: ['cleanup-retry-entry'],
      )).single;
      expect(queued['attempt_count'], 1);
      expect(queued['last_error'], 'unsafe_or_unavailable_path');
    });

    test('never deletes a symlink target during orphan cleanup', () async {
      final target = File('${temporaryDirectory.path}/keep-outside.pdf');
      await target.writeAsBytes([2, 4, 6], flush: true);
      final link = Link(
        '${documents.path}/notes/pages/$pageId/attachments/linked-outside.pdf',
      );
      await link.parent.create(recursive: true);
      await link.create(target.path);
      await insertAttachment(
        id: 'symlink_attachment',
        path: link.path,
      );

      final report = await repository.cleanupPageAttachments(pageId);

      expect(report.deletedAttachmentIds, contains('symlink_attachment'));
      expect(await target.exists(), isTrue);
      expect(await Link(link.path).exists(), isTrue);
      expect(
        await database.query(
          'note_file_cleanup_queue',
          where: 'local_path = ?',
          whereArgs: [link.path],
        ),
        hasLength(1),
      );
    });

    test('permanent page deletion queues and removes page-owned media', () async {
      final attachment = await storeAttachment('delete_with_page', 'page-owned.png');
      await repository.saveMarkdownContent(
        pageId: pageId,
        contentMd: '![Page media](observant-attachment://delete_with_page)',
        expectedContentVersion: 1,
        attachments: [attachment],
      );
      expect(await File(attachment.localPath).exists(), isTrue);

      await repository.permanentlyDeletePage(pageId);

      expect(await File(attachment.localPath).exists(), isFalse);
      expect(await repository.getPageById(pageId), isNull);
      expect(await database.query('note_file_cleanup_queue'), isEmpty);
      expect(
        await database.query(
          'note_attachments',
          where: 'page_id = ?',
          whereArgs: [pageId],
        ),
        isEmpty,
      );
    });
  });
}
