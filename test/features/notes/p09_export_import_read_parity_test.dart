import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/note_export_service.dart';
import 'package:observant/features/notes/data/note_file_store.dart';
import 'package:observant/features/notes/data/note_transfer_service.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';
import 'package:observant/features/notes/markdown/note_markdown_renderer.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_category.dart';

const _p09ServiceParityFixture = r'''# P09.5 service parity fixture

This fixture keeps **bold**, *italic*, \`inline code\`, ~~strike~~, and [an external link](https://example.com/reference).

## Tasks and Observant callouts

- [ ] An open task
- [x] A completed task

> [!WARNING] Preserve this callout
> The callout body must survive an export/import cycle.

## Internal references

[Internal note](observant://note/target_note)

![Embedded note](observant://note/embedded_note)

[Attachment file](observant-attachment://p09-fixture-attachment)

![Attachment image](observant-attachment://p09-fixture-attachment)

[Quran reference](observant://quran/ayah/s2%3Aa255)

[Scheduled task](observant://schedule/task/task_8)

[Reserved project reference](observant://project/project_1)

A tag #p09-parity and explicit anchor follows.

^p09-fixture-anchor

A footnote reference [^source] remains connected.

[^source]: A footnote definition retained in the source.

## Mathematics

$
\frac{a+b}{c}
$

## Mermaid

\`\`\`mermaid
flowchart TD
  A[Source] --> B[Export]
  B --> C[Import]
\`\`\`
''';

void main() {
  setUpAll(sqfliteFfiInit);

  group('P09.5 Markdown service and read-view parity', () {
    late Directory temporaryDirectory;
    late Database database;
    late NotesRepository repository;
    late NoteFileStore fileStore;
    late NoteTransferService transfer;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'observant-p09-parity-',
      );
      final documents = Directory('${temporaryDirectory.path}/documents');
      await documents.create(recursive: true);
      fileStore = NoteFileStore(documentsDirectory: () async => documents);
      database = await databaseFactoryFfi.openDatabase(
        '${temporaryDirectory.path}/notes.db',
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
            Directory('${temporaryDirectory.path}/exports'),
      );
    });

    tearDown(() async {
      if (database.isOpen) await database.close();
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    });

    testWidgets(
      'keeps Observant structures through Markdown export, bundle import, and read rendering',
      (tester) async {
        print('P09.5 TRACE test-start');
        const fixture = _p09ServiceParityFixture;
        print('P09.5 TRACE fixture-read');
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'P09.5 parity fixture',
        );

        print('P09.5 TRACE page-created');
        const originalAttachmentId = 'p09-fixture-attachment';
        final sourceFile = File(
          '${temporaryDirectory.path}/fixture.png',
        );
        const imageBytes = <int>[
          137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3, 4,
        ];
        await sourceFile.writeAsBytes(imageBytes, flush: true);
        final stored = await fileStore.storePath(
          sourcePath: sourceFile.path,
          pageId: page.id,
          folder: 'images',
          originalName: 'fixture.png',
          maxBytes: NoteFileStore.maxImageBytes,
        );
        final now = DateTime.utc(2026, 12, 26);
        final attachment = NoteAttachment(
          id: originalAttachmentId,
          pageId: page.id,
          fileName: 'fixture.png',
          mimeType: 'image/png',
          localPath: stored.path,
          sizeBytes: stored.sizeBytes,
          checksum: stored.checksum,
          createdAt: now,
          updatedAt: now,
        );

        print('P09.5 TRACE attachment-stored');
        final saved = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: fixture,
          expectedContentVersion: page.contentVersion,
          attachments: [attachment],
        );
        expect(saved.contentMd, fixture);

        print('P09.5 TRACE markdown-saved');
        // Markdown export is the canonical source, not a rendered DOM or AST.
        expect(
          const NoteExportService().toMarkdown(page: saved),
          fixture,
        );
        final markdownFile = await transfer.exportMarkdown(saved);
        expect(await markdownFile.readAsString(), fixture);

        print('P09.5 TRACE markdown-exported');
        final bundle = await transfer.exportBundle(
          page: saved,
          attachments: await repository.getAttachments(page.id),
        );
        print('P09.5 TRACE bundle-exported');
        final imported = await transfer.importBundle(
          bytes: await bundle.readAsBytes(),
          categoryId: NoteCategory.defaultJournalId,
        );
        print('P09.5 TRACE bundle-imported');
        final importedAttachments = await repository.getAttachments(
          imported.page.id,
        );
        expect(importedAttachments, hasLength(1));
        final reboundId = importedAttachments.single.id;
        expect(reboundId, isNot(originalAttachmentId));
        expect(importedAttachments.single.checksum, stored.checksum);
        expect(await File(importedAttachments.single.localPath).readAsBytes(),
            imageBytes);

        final expectedMarkdown = _rebindAttachmentReferences(
          fixture,
          originalId: originalAttachmentId,
          replacementId: reboundId,
        );
        expect(imported.page.contentMd, expectedMarkdown);
        expect(imported.page.contentMd, isNot(contains(originalAttachmentId)));
        final importedMarkdownFile = await transfer.exportMarkdown(
          imported.page,
        );
        expect(
          await importedMarkdownFile.readAsString(),
          expectedMarkdown,
        );

        print('P09.5 TRACE attachment-verified');
        const engine = NoteMarkdownEngine();
        final originalDocument = engine.parse(fixture);
        final importedDocument = engine.parse(imported.page.contentMd);
        expect(
          _flatten(originalDocument.blocks).map((node) => node.type),
          _flatten(importedDocument.blocks).map((node) => node.type),
        );
        expect(
          originalDocument.references.map((reference) => reference.type),
          importedDocument.references.map((reference) => reference.type),
        );
        final referenceTypes = importedDocument.references
            .map((reference) => reference.type)
            .toSet();
        expect(
          referenceTypes,
          containsAll([
            NoteMarkdownReferenceType.note,
            NoteMarkdownReferenceType.noteEmbed,
            NoteMarkdownReferenceType.attachment,
            NoteMarkdownReferenceType.quranAyah,
            NoteMarkdownReferenceType.scheduleTask,
            NoteMarkdownReferenceType.project,
            NoteMarkdownReferenceType.tag,
            NoteMarkdownReferenceType.anchor,
          ]),
        );
        expect(
          importedDocument.references
              .singleWhere(
                (reference) =>
                    reference.type == NoteMarkdownReferenceType.project,
              )
              .status,
          NoteMarkdownReferenceStatus.reserved,
        );
        final tasks = _flatten(importedDocument.blocks)
            .where((node) => node.type == NoteMarkdownNodeType.listItem)
            .map((node) => node.checked)
            .whereType<bool>()
            .toList();
        expect(tasks, [false, true]);

        print('P09.5 TRACE ast-verified');
        var attachmentBuilds = 0;
        var embedBuilds = 0;
        var mermaidBuilds = 0;
        var mathBuilds = 0;
        print('P09.5 TRACE render-start blocks=${importedDocument.blocks.length} refs=${importedDocument.references.length}');
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: NoteMarkdownView(
                  document: importedDocument,
                  currentNoteId: imported.page.id,
                  attachmentBuilder: (context, reference) {
                    print('P09.5 TRACE attachment-builder ${reference.targetId}');
                    attachmentBuilds++;
                    return Text('attachment:${reference.targetId}');
                  },
                  embedBuilder: (context, reference, stack, depth) {
                    print('P09.5 TRACE embed-builder ${reference.targetId}');
                    embedBuilds++;
                    return Text('embed:${reference.targetId}');
                  },
                  mermaidBuilder: (context, source) {
                    print('P09.5 TRACE mermaid-builder');
                    mermaidBuilds++;
                    return Text('mermaid:${source.trim()}');
                  },
                  mathBuilder: (context, source) {
                    print('P09.5 TRACE math-builder');
                    mathBuilds++;
                    return Text('math:${source.trim()}');
                  },
                ),
              ),
            ),
          ),
        );

        print('P09.5 TRACE render-done');
        expect(attachmentBuilds, 2);
        expect(embedBuilds, 1);
        expect(mermaidBuilds, 1);
        expect(mathBuilds, 1);
        expect(find.text('attachment:$reboundId'), findsNWidgets(2));
        expect(find.text('embed:embedded_note'), findsOneWidget);
        expect(find.textContaining('math:\\frac{a+b}{c}'), findsOneWidget);
        expect(find.textContaining('mermaid:flowchart TD'), findsOneWidget);
        expect(find.text('Preserve this callout'), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(importedDocument.source, expectedMarkdown);
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );
  });
}

String _rebindAttachmentReferences(
  String markdown, {
  required String originalId,
  required String replacementId,
}) {
  final references = const NoteMarkdownEngine()
      .parse(markdown)
      .references
      .where(
        (reference) =>
            reference.type == NoteMarkdownReferenceType.attachment &&
            reference.targetId == originalId,
      )
      .toList()
    ..sort((left, right) => right.range.start.compareTo(left.range.start));
  var result = markdown;
  for (final reference in references) {
    result = result.replaceRange(
      reference.range.start,
      reference.range.end,
      'observant-attachment://$replacementId',
    );
  }
  return result;
}

Iterable<NoteMarkdownNode> _flatten(List<NoteMarkdownNode> nodes) sync* {
  for (final node in nodes) {
    yield node;
    yield* _flatten(node.children);
  }
}
