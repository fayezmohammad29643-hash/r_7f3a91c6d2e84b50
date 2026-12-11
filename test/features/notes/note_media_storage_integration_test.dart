import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/note_attachment_resolver.dart';
import 'package:observant/features/notes/data/note_file_store.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_category.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  group('Markdown attachment storage integration', () {
    late Directory temporaryDirectory;
    late Directory documentsDirectory;
    late Database database;
    late NoteFileStore fileStore;
    late NotesRepository repository;
    late String pageId;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'observant-markdown-media-',
      );
      documentsDirectory = Directory('${temporaryDirectory.path}/documents');
      await documentsDirectory.create(recursive: true);
      database = await databaseFactoryFfi.openDatabase(
        '${temporaryDirectory.path}/notes.db',
      );
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      fileStore = NoteFileStore(
        documentsDirectory: () async => documentsDirectory,
      );
      repository = NotesRepository(
        database: database,
        noteFileStore: fileStore,
      );
      await repository.initialize();
      final page = await repository.createPage(
        categoryId: NoteCategory.defaultJournalId,
        title: 'Markdown media integration',
      );
      pageId = page.id;
    });

    tearDown(() async {
      if (database.isOpen) await database.close();
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    });

    test(
      'stores, searches and resolves page-owned Markdown attachments',
      () async {
        final imageSource = File('${temporaryDirectory.path}/photo.png');
        final documentSource = File('${temporaryDirectory.path}/report.pdf');
        await imageSource.writeAsBytes([
          137,
          80,
          78,
          71,
          13,
          10,
          26,
          10,
        ], flush: true);
        await documentSource.writeAsBytes([
          37,
          80,
          68,
          70,
          45,
          49,
          46,
          55,
        ], flush: true);

        final storedImage = await fileStore.storePath(
          sourcePath: imageSource.path,
          pageId: pageId,
          folder: 'images',
          originalName: 'photo.png',
          maxBytes: 1024,
        );
        final storedDocument = await fileStore.storePath(
          sourcePath: documentSource.path,
          pageId: pageId,
          folder: 'attachments',
          originalName: 'report.pdf',
          maxBytes: 1024,
        );
        final now = DateTime.utc(2026, 12, 11);
        final image = NoteAttachment(
          id: 'markdown-image-1',
          pageId: pageId,
          fileName: 'photo.png',
          mimeType: storedImage.mimeType,
          localPath: storedImage.path,
          sizeBytes: storedImage.sizeBytes,
          createdAt: now,
          updatedAt: now,
        );
        final document = NoteAttachment(
          id: 'markdown-document-1',
          pageId: pageId,
          fileName: 'report.pdf',
          mimeType: storedDocument.mimeType,
          localPath: storedDocument.path,
          sizeBytes: storedDocument.sizeBytes,
          createdAt: now,
          updatedAt: now,
        );
        final markdown = [
          '![Photo](observant-attachment://${image.id})',
          '[Report](observant-attachment://${document.id})',
        ].join('\n\n');

        final page = await repository.getPageById(pageId);
        final saved = await repository.saveMarkdownContent(
          pageId: pageId,
          contentMd: markdown,
          expectedContentVersion: page!.contentVersion,
          attachments: [image, document],
        );

        expect(saved.contentMd, markdown);
        expect(
          NoteFileStore.isManagedPathForPage(image.localPath, pageId),
          isTrue,
        );
        expect(
          NoteFileStore.isManagedPathForPage(document.localPath, pageId),
          isTrue,
        );
        expect(
          await repository
              .searchPageEntries('report.pdf')
              .then((entries) => entries.map((entry) => entry.page.id)),
          contains(pageId),
        );
        final attachmentRows = await repository.getAttachments(pageId);
        expect(attachmentRows.map((item) => item.id).toSet(), {
          image.id,
          document.id,
        });
        final columns = await database.rawQuery(
          'PRAGMA table_info(note_attachments)',
        );
        expect(columns.map((row) => row['name']), isNot(contains('block_id')));

        final resolver = NoteAttachmentResolver(
          repository: repository,
          fileStore: fileStore,
        );
        final resolvedImage = await resolver.resolve(
          pageId: pageId,
          uri: 'observant-attachment://${image.id}',
        );
        final resolvedDocument = await resolver.resolve(
          pageId: pageId,
          uri: 'observant-attachment://${document.id}',
        );
        expect(resolvedImage.isResolved, isTrue);
        expect(resolvedDocument.isResolved, isTrue);
        expect(resolvedImage.filePath, image.localPath);
        expect(resolvedDocument.filePath, document.localPath);
        expect(await File(resolvedImage.filePath!).exists(), isTrue);
        expect(await File(resolvedDocument.filePath!).exists(), isTrue);
      },
    );
  });
}
