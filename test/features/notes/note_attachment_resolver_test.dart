import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/features/notes/data/note_attachment_resolver.dart';
import 'package:observant/features/notes/data/note_file_store.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_category.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  group('Markdown attachment URI resolver', () {
    late Directory temporaryDirectory;
    late Directory documents;
    late Database database;
    late NoteFileStore fileStore;
    late NotesRepository repository;
    late String pageId;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'observant-attachment-resolver-',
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
        title: 'Attachment resolver fixture',
      );
      pageId = page.id;
    });

    tearDown(() async {
      if (database.isOpen) await database.close();
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    });

    Future<NoteAttachment> addAttachment({
      required String id,
      required String ownerId,
      required String relativeFolder,
      required String fileName,
      bool createFile = true,
      String? pathOverride,
    }) async {
      String path = pathOverride ??
          '${documents.path}/notes/pages/$ownerId/$relativeFolder/${id}.bin';
      if (createFile) {
        final file = File(path);
        await file.parent.create(recursive: true);
        await file.writeAsBytes([1, 2, 3, 4], flush: true);
      }
      final now = DateTime.utc(2026, 12, 11);
      final attachment = NoteAttachment(
        id: id,
        pageId: ownerId,
        fileName: fileName,
        mimeType: NoteFileStore.mimeTypeForName(fileName),
        localPath: path,
        sizeBytes: createFile ? 4 : 4,
        createdAt: now,
        updatedAt: now,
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

    test('resolves an image URI only from its owning page attachment row', () async {
      final attachment = await addAttachment(
        id: 'image_asset_1',
        ownerId: pageId,
        relativeFolder: 'images',
        fileName: 'diagram.png',
      );
      final resolver = NoteAttachmentResolver(
        repository: repository,
        fileStore: fileStore,
      );

      final result = await resolver.resolve(
        pageId: pageId,
        uri: 'observant-attachment://${attachment.id}',
      );

      expect(result.isResolved, isTrue);
      expect(result.attachment?.id, attachment.id);
      expect(result.filePath, attachment.localPath);
      expect(await File(result.filePath!).exists(), isTrue);
    });

    test('rejects malformed, missing, cross-page and deleted attachments', () async {
      final resolver = NoteAttachmentResolver(
        repository: repository,
        fileStore: fileStore,
      );
      expect(
        (await resolver.resolve(
          pageId: pageId,
          uri: 'https://example.com/secret.png',
        )).status,
        NoteAttachmentResolutionStatus.invalidUri,
      );
      for (final unsafeUri in const [
        'file:///etc/passwd',
        'observant-attachment://valid_id?path=/private/file',
        'observant-attachment://user@valid_id',
        'observant-attachment://valid_id#fragment',
        'observant-attachment://../escape',
        'observant-attachment://valid%2Fid',
      ]) {
        expect(
          (await resolver.resolve(pageId: pageId, uri: unsafeUri)).status,
          NoteAttachmentResolutionStatus.invalidUri,
          reason: unsafeUri,
        );
      }
      expect(
        (await resolver.resolve(
          pageId: pageId,
          uri: 'observant-attachment://valid_id/path',
        )).status,
        NoteAttachmentResolutionStatus.invalidUri,
      );
      expect(
        (await resolver.resolve(
          pageId: pageId,
          uri: 'observant-attachment://missing_asset',
        )).status,
        NoteAttachmentResolutionStatus.missingMetadata,
      );

      final otherPage = await repository.createPage(
        categoryId: NoteCategory.defaultJournalId,
        title: 'Different owner',
      );
      await addAttachment(
        id: 'other_page_asset',
        ownerId: otherPage.id,
        relativeFolder: 'attachments',
        fileName: 'other.pdf',
      );
      expect(
        (await resolver.resolve(
          pageId: pageId,
          uri: 'observant-attachment://other_page_asset',
        )).status,
        NoteAttachmentResolutionStatus.ownerMismatch,
      );

      final deleted = await addAttachment(
        id: 'deleted_asset',
        ownerId: pageId,
        relativeFolder: 'attachments',
        fileName: 'deleted.pdf',
      );
      await database.update(
        'note_attachments',
        {'deleted_at': DateTime.now().toIso8601String()},
        where: 'id = ?',
        whereArgs: [deleted.id],
      );
      expect(
        (await resolver.resolve(
          pageId: pageId,
          uri: 'observant-attachment://deleted_asset',
        )).status,
        NoteAttachmentResolutionStatus.deleted,
      );
    });

    test(
      'does not resolve attachments when the owning page is unavailable',
      () async {
        final attachment = await addAttachment(
          id: 'deleted_page_asset',
          ownerId: pageId,
          relativeFolder: 'images',
          fileName: 'still-on-disk.png',
        );
        final resolver = NoteAttachmentResolver(
          repository: repository,
          fileStore: fileStore,
        );

        expect(
          (await resolver.resolve(
            pageId: 'missing_page',
            uri: 'observant-attachment://deleted_page_asset',
          )).status,
          NoteAttachmentResolutionStatus.pageUnavailable,
        );

        await database.update(
          'note_pages',
          {'deleted_at': DateTime.utc(2026, 12, 26).toIso8601String()},
          where: 'id = ?',
          whereArgs: [pageId],
        );
        final result = await resolver.resolve(
          pageId: pageId,
          uri: 'observant-attachment://deleted_page_asset',
        );
        expect(result.status, NoteAttachmentResolutionStatus.pageUnavailable);
        expect(result.isResolved, isFalse);
        expect(await File(attachment.localPath).exists(), isTrue);
      },
    );

    test('rejects paths outside the page-owned managed directory', () async {    test('rejects paths outside the page-owned managed directory', () async {
      final outside = File('${temporaryDirectory.path}/outside.png');
      await outside.writeAsBytes([9, 8, 7], flush: true);
      await addAttachment(
        id: 'unsafe_asset',
        ownerId: pageId,
        relativeFolder: 'images',
        fileName: 'unsafe.png',
        createFile: false,
        pathOverride: outside.path,
      );
      final resolver = NoteAttachmentResolver(
        repository: repository,
        fileStore: fileStore,
      );

      final result = await resolver.resolve(
        pageId: pageId,
        uri: 'observant-attachment://unsafe_asset',
      );
      expect(result.status, NoteAttachmentResolutionStatus.unsafePath);
      expect(await outside.exists(), isTrue);
    });

    test('does not follow symlinked attachment files', () async {
      final actual = File(
        '${documents.path}/notes/pages/$pageId/images/actual.png',
      );
      await actual.parent.create(recursive: true);
      await actual.writeAsBytes([1, 2, 3], flush: true);
      final link = Link(
        '${documents.path}/notes/pages/$pageId/images/linked.png',
      );
      await link.create(actual.path);
      await addAttachment(
        id: 'symlink_asset',
        ownerId: pageId,
        relativeFolder: 'images',
        fileName: 'linked.png',
        createFile: false,
        pathOverride: link.path,
      );
      final resolver = NoteAttachmentResolver(
        repository: repository,
        fileStore: fileStore,
      );

      final result = await resolver.resolve(
        pageId: pageId,
        uri: 'observant-attachment://symlink_asset',
      );
      expect(result.isResolved, isFalse);
      expect(result.status, NoteAttachmentResolutionStatus.missingFile);
      expect(await actual.exists(), isTrue);
    });

    test('distinguishes a missing binary from missing metadata', () async {
      await addAttachment(
        id: 'missing_binary',
        ownerId: pageId,
        relativeFolder: 'attachments',
        fileName: 'not-on-disk.pdf',
        createFile: false,
      );
      final resolver = NoteAttachmentResolver(
        repository: repository,
        fileStore: fileStore,
      );

      final result = await resolver.resolve(
        pageId: pageId,
        uri: 'observant-attachment://missing_binary',
      );
      expect(result.status, NoteAttachmentResolutionStatus.missingFile);
      expect(result.attachment?.id, 'missing_binary');
    });
  });
}
