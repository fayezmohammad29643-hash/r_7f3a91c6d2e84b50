import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/note_file_store.dart';
import 'package:observant/features/notes/data/note_transfer_service.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_category.dart';

void main() {
  setUpAll(sqfliteFfiInit);
  group('Note transfer service', () {
    late Directory temporaryDirectory;
    late Database database;
    late NotesRepository repository;
    late NoteFileStore fileStore;
    late NoteTransferService transfer;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'observant-transfer-test-',
      );
      final documents = Directory(temporaryDirectory.path + '/documents');
      await documents.create(recursive: true);
      fileStore = NoteFileStore(documentsDirectory: () async => documents);
      database = await databaseFactoryFfi.openDatabase(
        temporaryDirectory.path + '/notes.db',
      );
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      repository = NotesRepository(
        database: database,
        noteFileStore: fileStore,
      );
      await repository.initialize();
      transfer = NoteTransferService(
        repository: repository,
        fileStore: fileStore,
        exportDirectoryProvider: () async =>
            Directory(temporaryDirectory.path + '/exports'),
      );
    });

    tearDown(() async {
      if (database.isOpen) await database.close();
      if (await temporaryDirectory.exists())
        await temporaryDirectory.delete(recursive: true);
    });

    test('Markdown import/export preserves exact source and does not add frontmatter', () async {
      const markdown =
          '# Imported\n\nUnknown syntax: <widget attr="kept" />\n\n[external](https://example.com)\n';
      final imported = await transfer.importMarkdown(
        bytes: utf8.encode(markdown),
        categoryId: NoteCategory.defaultJournalId,
        title: 'Source file',
        summary: 'Metadata from the import UI',
      );
      expect(imported.page.contentMd, markdown);
      expect(imported.page.title, 'Source file');
      expect(imported.page.summary, 'Metadata from the import UI');
      expect(imported.warnings, isNotEmpty);
      final exported = await transfer.exportMarkdown(imported.page);
      expect(await exported.readAsString(), markdown);
    });

    test('bundle round trip preserves metadata and rebinds attachment references', () async {
      final page = await repository.createPage(
        categoryId: NoteCategory.defaultJournalId,
        title: 'Bundle note',
        summary: 'A round-trip summary',
        propertiesJson: '{"version":1,"aliases":[],"properties":[{"name":"status","value":"draft"}],"tags":["roundtrip"]}',
      );
      final coverSource = File(temporaryDirectory.path + '/cover-source.png');
      final coverBytes = <int>[137, 80, 78, 71, 13, 10, 26, 10, 9, 8, 7];
      await coverSource.writeAsBytes(coverBytes, flush: true);
      final storedCover = await fileStore.storePath(
        sourcePath: coverSource.path,
        pageId: page.id,
        folder: 'images',
        originalName: 'cover.png',
        maxBytes: NoteFileStore.maxImageBytes,
      );
      await database.update(
        'note_pages',
        {'cover_local_path': storedCover.path},
        where: 'id = ?',
        whereArgs: [page.id],
      );
      final source = File(temporaryDirectory.path + '/attachment-source.png');
      final binary = <int>[137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3];
      await source.writeAsBytes(binary, flush: true);
      final stored = await fileStore.storePath(
        sourcePath: source.path,
        pageId: page.id,
        folder: 'images',
        originalName: 'diagram.png',
        maxBytes: NoteFileStore.maxImageBytes,
      );
      final now = DateTime.now();
      final attachment = NoteAttachment(
        id: 'source-attachment',
        pageId: page.id,
        fileName: 'diagram.png',
        mimeType: 'image/png',
        localPath: stored.path,
        sizeBytes: stored.sizeBytes,
        checksum: stored.checksum,
        createdAt: now,
        updatedAt: now,
      );
      const markdown =
          '![Diagram](observant-attachment://source-attachment)\n\nRepeated: [file](observant-attachment://source-attachment)';
      final saved = await repository.saveMarkdownContent(
        pageId: page.id,
        contentMd: markdown,
        expectedContentVersion: page.contentVersion,
        attachments: [attachment],
      );
      final bundle = await transfer.exportBundle(
        page: saved,
        attachments: await repository.getAttachments(page.id),
      );
      // Import must be independent of the original page and its binaries.
      await repository.permanentlyDeletePage(page.id);
      final imported = await transfer.importBundle(
        bytes: await bundle.readAsBytes(),
        categoryId: NoteCategory.defaultJournalId,
      );
      final importedAttachments = await repository.getAttachments(
        imported.page.id,
      );
      expect(imported.page.title, saved.title);
      expect(imported.page.summary, saved.summary);
      expect(imported.page.propertiesJson, saved.propertiesJson);
      expect(imported.page.coverLocalPath, isNotNull);
      final importedCover = File(imported.page.coverLocalPath!);
      expect(await importedCover.exists(), isTrue);
      expect(await importedCover.readAsBytes(), coverBytes);
      expect(importedAttachments, hasLength(1));
      expect(
        imported.page.contentMd,
        contains('observant-attachment://' + importedAttachments.single.id),
      );
      expect(imported.page.contentMd, isNot(contains('source-attachment')));
      expect(
        imported.page.contentMd.split('observant-attachment://').length - 1,
        2,
      );
      final importedFile = File(importedAttachments.single.localPath);
      expect(await importedFile.exists(), isTrue);
      expect(await importedFile.readAsBytes(), binary);
      expect(importedAttachments.single.checksum, stored.checksum);
    });

    test('bundle round trip preserves portable page metadata', () async {
      final page = await repository.createPage(
        categoryId: NoteCategory.defaultJournalId,
        title: 'Portable metadata',
        summary: 'Metadata round trip',
        propertiesJson:
            '{"version":1,"aliases":["portable"],"properties":[{"name":"status","value":"ready"}],"tags":["export"]}',
      );
      const createdAt = '2025-08-12T09:10:11.000Z';
      const updatedAt = '2026-02-13T14:15:16.000Z';
      await database.update(
        'note_pages',
        {
          'entry_date': '2025-08-12',
          'is_pinned': 1,
          'is_favorite': 1,
          'sort_order': 23,
          'created_at': createdAt,
          'updated_at': updatedAt,
          'archived_at': '2026-03-01T08:00:00.000Z',
        },
        where: 'id = ?',
        whereArgs: [page.id],
      );
      final source = (await repository.getPageById(page.id))!;
      final bundle = await transfer.exportBundle(
        page: source,
        attachments: const [],
      );

      await repository.permanentlyDeletePage(page.id);
      final imported = await transfer.importBundle(
        bytes: await bundle.readAsBytes(),
        categoryId: NoteCategory.defaultJournalId,
      );

      expect(imported.page.title, source.title);
      expect(imported.page.summary, source.summary);
      expect(imported.page.propertiesJson, source.propertiesJson);
      expect(imported.page.contentMd, source.contentMd);
      expect(imported.page.entryDate, source.entryDate);
      expect(imported.page.isPinned, source.isPinned);
      expect(imported.page.isFavorite, source.isFavorite);
      expect(imported.page.sortOrder, source.sortOrder);
      expect(imported.page.createdAt, source.createdAt);
      expect(imported.page.updatedAt, source.updatedAt);
      expect(imported.page.archivedAt, source.archivedAt);
      expect(imported.page.categoryId, NoteCategory.defaultJournalId);
      expect(imported.page.id, isNot(source.id));
    });

    test('bundle rebinds only real Markdown attachment destinations', () async {
      final page = await repository.createPage(
        categoryId: NoteCategory.defaultJournalId,
        title: 'Code sample',
      );
      final source = File(temporaryDirectory.path + '/sample.png');
      await source.writeAsBytes([1, 2, 3, 4], flush: true);
      final stored = await fileStore.storePath(
        sourcePath: source.path,
        pageId: page.id,
        folder: 'images',
        originalName: 'sample.png',
      );
      final now = DateTime.now();
      final attachment = NoteAttachment(
        id: 'code-sample-asset',
        pageId: page.id,
        fileName: 'sample.png',
        mimeType: 'image/png',
        localPath: stored.path,
        sizeBytes: stored.sizeBytes,
        checksum: stored.checksum,
        createdAt: now,
        updatedAt: now,
      );
      const markdown =
          '![Image](observant-attachment://code-sample-asset)\\n\\n'
          '```text\\nobservant-attachment://code-sample-asset\\n```\\n\\n'
          '`observant-attachment://code-sample-asset`';
      final saved = await repository.saveMarkdownContent(
        pageId: page.id,
        contentMd: markdown,
        expectedContentVersion: page.contentVersion,
        attachments: [attachment],
      );
      final bundle = await transfer.exportBundle(
        page: saved,
        attachments: await repository.getAttachments(page.id),
      );
      final imported = await transfer.importBundle(
        bytes: await bundle.readAsBytes(),
        categoryId: NoteCategory.defaultJournalId,
      );
      final refs = RegExp(r'observant-attachment://([A-Za-z0-9._-]+)')
          .allMatches(imported.page.contentMd)
          .map((match) => match.group(1)!)
          .toList();
      expect(refs, hasLength(3));
      expect(refs.first, isNot('code-sample-asset'));
      expect(refs[1], 'code-sample-asset');
      expect(refs[2], 'code-sample-asset');
      expect(
        imported.page.contentMd,
        contains('```text\\nobservant-attachment://code-sample-asset'),
      );
      expect(
        imported.page.contentMd,
        contains('`observant-attachment://code-sample-asset`'),
      );
    });

    test(
      'rejects oversized declared ZIP expansion before decoding entries',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'ZIP bomb fixture',
        );
        final bundle = await transfer.exportBundle(page: page, attachments: []);
        final bytes = Uint8List.fromList(await bundle.readAsBytes());
        final view = ByteData.sublistView(bytes);
        var centralDirectory = -1;
        for (var offset = 0; offset + 46 <= bytes.length; offset++) {
          if (view.getUint32(offset, Endian.little) == 0x02014b50) {
            centralDirectory = offset;
            break;
          }
        }
        expect(centralDirectory, isNonNegative);
        view.setUint32(
          centralDirectory + 24,
          NoteTransferService.maxBundleExpandedBytes + 1,
          Endian.little,
        );
        await expectLater(
          transfer.importBundle(
            bytes: bytes,
            categoryId: NoteCategory.defaultJournalId,
          ),
          throwsFormatException,
        );
        expect(
          await repository.getPagesByCategory(
            NoteCategory.defaultJournalId,
            limit: null,
          ),
          hasLength(1),
        );
      },
    );

    test('rolls back stored files when bundle page creation fails', () async {
      final page = await repository.createPage(
        categoryId: NoteCategory.defaultJournalId,
        title: 'Rollback fixture',
      );
      final source = File(temporaryDirectory.path + '/rollback.pdf');
      await source.writeAsBytes([1, 2, 3, 4], flush: true);
      final stored = await fileStore.storePath(
        sourcePath: source.path,
        pageId: page.id,
        folder: 'attachments',
        originalName: 'rollback.pdf',
        maxBytes: NoteFileStore.maxAttachmentBytes,
      );
      final now = DateTime.now();
      final attachment = NoteAttachment(
        id: 'rollback-asset',
        pageId: page.id,
        fileName: 'rollback.pdf',
        mimeType: 'application/pdf',
        localPath: stored.path,
        sizeBytes: stored.sizeBytes,
        checksum: stored.checksum,
        createdAt: now,
        updatedAt: now,
      );
      final saved = await repository.saveMarkdownContent(
        pageId: page.id,
        contentMd: '[PDF](observant-attachment://rollback-asset)',
        expectedContentVersion: page.contentVersion,
        attachments: [attachment],
      );
      final bundle = await transfer.exportBundle(
        page: saved,
        attachments: await repository.getAttachments(page.id),
      );
      await expectLater(
        transfer.importBundle(
          bytes: await bundle.readAsBytes(),
          categoryId: 'missing-category',
        ),
        throwsStateError,
      );
      final pagesRoot = Directory(
        temporaryDirectory.path + '/documents/notes/pages',
      );
      final remainingFiles = pagesRoot.existsSync()
          ? await pagesRoot
                .list(recursive: true)
                .where((entity) => entity is File)
                .toList()
          : <FileSystemEntity>[];
      expect(remainingFiles, hasLength(1));
      expect(await database.query('note_attachments'), hasLength(1));
    });

    test(
      'bundle import rejects missing attachment payloads before creating a page',
      () async {
        final manifest = utf8.encode(
          jsonEncode({
            'schema_version': 2,
            'title': 'Missing attachment',
            'attachments': <Map<String, Object?>>[],
          }),
        );
        final content = utf8.encode(
          '![missing](observant-attachment://missing-asset)',
        );
        final archive = Archive()
          ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
          ..addFile(ArchiveFile('content.md', content.length, content));
        final bytes = ZipEncoder().encode(archive);

        await expectLater(
          transfer.importBundle(
            bytes: bytes,
            categoryId: NoteCategory.defaultJournalId,
          ),
          throwsFormatException,
        );
        expect(
          await repository.getPagesByCategory(
            NoteCategory.defaultJournalId,
            limit: null,
          ),
          isEmpty,
        );
        final pagesRoot = Directory(
          temporaryDirectory.path + '/documents/notes/pages',
        );
        final remainingFiles = pagesRoot.existsSync()
            ? await pagesRoot
                  .list(recursive: true)
                  .where((entity) => entity is File)
                  .toList()
            : <FileSystemEntity>[];
        expect(remainingFiles, isEmpty);
      },
    );

    test(
      'bundle import preserves external URLs and reports that remote files are not downloaded',
      () async {
        const markdown = '[remote image](https://example.com/image.png)';
        final manifest = utf8.encode(
          jsonEncode({
            'schema_version': 2,
            'title': 'Remote reference',
            'attachments': <Map<String, Object?>>[],
          }),
        );
        final content = utf8.encode(markdown);
        final archive = Archive()
          ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
          ..addFile(ArchiveFile('content.md', content.length, content));
        final imported = await transfer.importBundle(
          bytes: ZipEncoder().encode(archive),
          categoryId: NoteCategory.defaultJournalId,
        );
        expect(imported.page.contentMd, markdown);
        expect(imported.warnings, isNotEmpty);
      },
    );

    test(
      'bundle import rejects non-string note metadata',
      () async {
        final manifest = utf8.encode(
          jsonEncode({
            'schema_version': 2,
            'title': {'unexpected': 'map'},
            'attachments': <Map<String, Object?>>[],
          }),
        );
        final content = utf8.encode('# Invalid metadata');
        final archive = Archive()
          ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
          ..addFile(ArchiveFile('content.md', content.length, content));

        await expectLater(
          transfer.importBundle(
            bytes: ZipEncoder().encode(archive),
            categoryId: NoteCategory.defaultJournalId,
          ),
          throwsFormatException,
        );
        expect(
          await repository.getPagesByCategory(
            NoteCategory.defaultJournalId,
            limit: null,
          ),
          isEmpty,
        );
      },
    );

    test(
      'bundle import rejects missing cover payloads before creating a page',
      () async {
        final manifest = utf8.encode(
          jsonEncode({
            'schema_version': 3,
            'title': 'Missing cover',
            'cover': {
              'file_name': 'cover.png',
              'mime_type': 'image/png',
              'size_bytes': 3,
              'checksum': 'unused',
              'archive_path': 'cover/cover.png',
            },
            'attachments': <Map<String, Object?>>[],
          }),
        );
        final content = utf8.encode('# Coverless archive');
        final archive = Archive()
          ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
          ..addFile(ArchiveFile('content.md', content.length, content));
        final bytes = ZipEncoder().encode(archive);

        await expectLater(
          transfer.importBundle(
            bytes: bytes,
            categoryId: NoteCategory.defaultJournalId,
          ),
          throwsFormatException,
        );
        expect(
          await repository.getPagesByCategory(
            NoteCategory.defaultJournalId,
            limit: null,
          ),
          isEmpty,
        );
      },
    );

    test(
      'bundle import rejects path traversal before creating a page',
      () async {
        final manifest = utf8.encode(
          jsonEncode({
            'schema_version': 1,
            'title': 'Unsafe',
            'attachments': [
              {
                'id': 'bad',
                'file_name': 'bad.bin',
                'archive_path': 'attachments/../escape.bin',
                'size_bytes': 1,
              },
            ],
          }),
        );
        final content = utf8.encode('[file](observant-attachment://bad)');
        final archive = Archive()
          ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
          ..addFile(ArchiveFile('content.md', content.length, content))
          ..addFile(ArchiveFile('attachments/../escape.bin', 1, [1]));
        final bytes = ZipEncoder().encode(archive);
        await expectLater(
          transfer.importBundle(
            bytes: bytes,
            categoryId: NoteCategory.defaultJournalId,
          ),
          throwsFormatException,
        );
        expect(
          await repository.getPagesByCategory(
            NoteCategory.defaultJournalId,
            limit: null,
          ),
          isEmpty,
        );
      },
    );

    test(
      'Markdown import rejects malformed UTF-8 without creating a row',
      () async {
        await expectLater(
          transfer.importMarkdown(
            bytes: [0xff, 0xfe],
            categoryId: NoteCategory.defaultJournalId,
            title: 'Invalid encoding',
          ),
          throwsFormatException,
        );
        expect(
          await repository.getPagesByCategory(
            NoteCategory.defaultJournalId,
            limit: null,
          ),
          isEmpty,
        );
      },
    );
  });
}
