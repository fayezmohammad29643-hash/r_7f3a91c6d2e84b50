import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/note_attachment_resolver.dart';
import 'package:observant/features/notes/data/note_file_store.dart';
import 'package:observant/features/notes/data/note_reference_index.dart';
import 'package:observant/features/notes/data/note_transfer_service.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_category.dart';
import 'package:observant/features/notes/models/note_page.dart';
import 'package:observant/features/notes/screens/note_markdown_editor_screen.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('real editor-to-SQLite journey keeps Markdown canonical across indexes, '
      'attachments, revisions and bundle transfer', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);

    debugPrint('PHASE10 E2E: before temp directory');
    final temporaryDirectory = await _runOutsideFakeAsync(
      tester,
      () => Directory.systemTemp.createTemp('observant-markdown-first-e2e-'),
    );
    debugPrint('PHASE10 E2E: temp directory created');
    final documentsDirectory = Directory(
      temporaryDirectory.path + '/documents',
    );
    final exportDirectory = Directory(temporaryDirectory.path + '/exports');
    await _runOutsideFakeAsyncVoid(
      tester,
      () => documentsDirectory.create(recursive: true),
    );
    debugPrint('PHASE10 E2E: documents directory created');
    debugPrint('PHASE10 E2E: before database open');

    final database = await _runOutsideFakeAsync(
      tester,
      () => databaseFactoryFfi.openDatabase(
        temporaryDirectory.path + '/notes.db',
      ),
    );
    debugPrint('PHASE10 E2E: database opened');
    try {
      await _runOutsideFakeAsyncVoid(
        tester,
        () => database.execute('PRAGMA foreign_keys = ON'),
      );
      debugPrint('PHASE10 E2E: foreign keys enabled');
      await _runOutsideFakeAsyncVoid(
        tester,
        () => NotesSchema.create(database),
      );
      debugPrint('PHASE10 E2E: schema created');
      expect(
        await _runOutsideFakeAsync(
          tester,
          () => NotesSearchIndex.ensure(database),
        ),
        isTrue,
      );
      debugPrint('PHASE10 E2E: FTS ensured');
      await _runOutsideFakeAsyncVoid(
        tester,
        () => NoteReferenceIndex.ensure(database),
      );
      debugPrint('PHASE10 E2E: reference schema ensured');

      final fileStore = NoteFileStore(
        documentsDirectory: () async => documentsDirectory,
      );
      final repository = NotesRepository(
        database: database,
        noteFileStore: fileStore,
      );
      debugPrint('PHASE10 E2E: repository constructed');
      await _runOutsideFakeAsyncVoid(tester, () => repository.initialize());
      debugPrint('PHASE10 E2E: repository initialized');

      final categoryTimestamp = DateTime.now();
      final category = NoteCategory(
        id: NoteCategory.defaultJournalId,
        name: NoteCategory.defaultJournalName,
        createdAt: categoryTimestamp,
        updatedAt: categoryTimestamp,
      );
      debugPrint('PHASE10 E2E: default category model prepared');
      final target = await _runOutsideFakeAsync(
        tester,
        () => repository.createPage(
          categoryId: category.id,
          title: 'Target note',
          contentMd: '# Target',
        ),
      );
      debugPrint('PHASE10 E2E: target page created');
      const originalMarkdown =
          '# Original source\n\nThis saved revision must be restorable.';
      // The unified editing surface submits the complete canonical source.
      // Keep the existing heading and append the new journey content.
      final originalBlockBoundary = originalMarkdown.lastIndexOf('\n\n') + 2;
      final sourcePrefix = originalMarkdown.substring(0, originalBlockBoundary);
      final source = await _runOutsideFakeAsync(
        tester,
        () => repository.createPage(
          categoryId: category.id,
          title: 'Journey note',
          summary: 'Metadata remains independent.',
          contentMd: originalMarkdown,
        ),
      );
      debugPrint('PHASE10 E2E: source page created');

      final pdfBytes = <int>[
        0x25,
        0x50,
        0x44,
        0x46,
        0x2D,
        0x31,
        0x2E,
        0x37,
        0x0A,
        0x25,
        0xE2,
        0xE3,
        0xCF,
        0xD3,
        0x0A,
      ];
      final markdown = [
        '# رحلة Markdown-first',
        'مرحبا بالعالم — Observant 😃',
        'English text with e2ejourneysearchneedle.',
        '- [ ] مراجعة الملاحظة',
        '> [!NOTE]\n> احتفظ بالنص الأصلي كما كُتب.',
        '| الحقل | القيمة |\n| --- | --- |\n| الحالة | جاهز |',
        '[ملاحظة الهدف](observant://note/' + target.id + ')',
        '[آية](observant://quran/ayah/s2%3Aa255)',
        '[وثائق](https://example.com/guide)',
        '#e2e-tag',
      ].join('\n\n');
      final journeyMarkdown = sourcePrefix + markdown;
      final journeyDisplay = journeyMarkdown
          .replaceAllMapped(
            RegExp(r'\[([^\]]+)\]\([^)]+\)'),
            (match) => match.group(1)!,
          )
          .replaceFirst('# Original source', 'Original source')
          .replaceFirst('# رحلة Markdown-first', 'رحلة Markdown-first')
          .replaceFirst('- [ ] مراجعة الملاحظة', '• [ ] مراجعة الملاحظة');

      Future<void> openEditor(NotePage page, {bool attachFile = false}) async {
        // Store the selected test file through the production NoteFileStore
        // while outside WidgetTest's FakeAsync zone. The editor's injected
        // picker-storage callback then returns this real managed file record;
        // the UI still performs its picker flow, Markdown insertion and
        // repository save, without running asynchronous filesystem I/O in a
        // fake timer zone.
        final storedAttachment = attachFile
            ? await _runOutsideFakeAsync(
                tester,
                () => fileStore.storePlatformFile(
                  pickedFile: PlatformFile(
                    name: 'journey.pdf',
                    size: pdfBytes.length,
                    bytes: Uint8List.fromList(pdfBytes),
                  ),
                  pageId: page.id,
                  folder: 'attachments',
                  maxBytes: NoteFileStore.maxAttachmentBytes,
                ),
              )
            : null;

        // The widget's initial read is deliberately backed by the supplied
        // page snapshot. All writes and subsequent repository operations still
        // use the real SQLite-backed NotesRepository implementation.
        final editorRepository = _EditorNotesRepository(
          database: database,
          noteFileStore: fileStore,
          initialPage: page,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: NoteMarkdownEditorScreen(
              category: category,
              page: page,
              repository: editorRepository,
              fileStore: fileStore,
              pickFile: attachFile
                  ? () async => PlatformFile(
                      name: 'journey.pdf',
                      size: pdfBytes.length,
                      bytes: Uint8List.fromList(pdfBytes),
                    )
                  : null,
              storePlatformFile: attachFile
                  ? ({
                      required PlatformFile pickedFile,
                      required String pageId,
                      required String folder,
                      required int maxBytes,
                    }) async {
                      if (storedAttachment == null ||
                          pageId != page.id ||
                          folder != 'attachments' ||
                          storedAttachment.sizeBytes > maxBytes) {
                        throw StateError(
                          'The prepared managed attachment does not match the picker request.',
                        );
                      }
                      return storedAttachment;
                    }
                  : null,
            ),
          ),
        );
        await _waitForEditor(tester);
        if (attachFile) {
          // The attachment toolbar is intentionally visible only while the
          // on-screen keyboard is open. Model that real device state instead
          // of tapping a control that should be hidden in this test state.
          tester.view.viewInsets = const FakeViewPadding(bottom: 300);
          await tester.pump();
          expect(find.byTooltip('Attach file'), findsOneWidget);
        }
      }

      debugPrint('PHASE10 E2E: before opening editor');
      await openEditor(source);
      debugPrint('PHASE10 E2E: editor opened');
      final editor = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      await tester.enterText(editor, journeyMarkdown);
      await tester.pump();
      final enteredSource = tester.widget<TextField>(editor).controller!.text;
      final liveEditor = tester.widget<NoteMarkdownLiveEditor>(
        find.byType(NoteMarkdownLiveEditor),
      );
      expect(enteredSource, journeyDisplay);
      expect(liveEditor.source, journeyMarkdown);

      // Change Metadata while the source buffer is dirty. The subsequent
      // content autosave must not write stale title/summary values back.
      await _runOutsideFakeAsync(
        tester,
        () => repository.updatePageMetadata(
          pageId: source.id,
          title: 'Metadata changed during editing',
          summary: 'Written independently of the Markdown source.',
        ),
      );

      debugPrint('PHASE10 E2E: metadata update returned');
      await _waitForEditorSavedState(
        tester,
        database,
        source.id,
        journeyMarkdown,
      );
      var saved = (await _runOutsideFakeAsync(
        tester,
        () => repository.getPageById(source.id),
      ))!;
      expect(saved.contentMd, journeyMarkdown);
      expect(saved.title, 'Metadata changed during editing');
      expect(saved.summary, 'Written independently of the Markdown source.');
      debugPrint('PHASE10 E2E: markdown autosaved');

      expect(
        await _runOutsideFakeAsync(
          tester,
          () => repository.rebuildNoteIndex(source.id),
        ),
        isTrue,
      );
      final links = await _runOutsideFakeAsync(
        tester,
        () => repository.getLinks(source.id),
      );
      expect(
        links.any(
          (link) =>
              link.targetType == 'obsidian_page' &&
              link.targetId == target.id &&
              link.metadata['status'] == 'resolved',
        ),
        isTrue,
      );
      expect(
        await _runOutsideFakeAsync(
          tester,
          () => repository.getPageBacklinks(target.id),
        ),
        hasLength(1),
      );
      debugPrint('PHASE10 E2E: references and backlinks indexed');
      final searchResults = await _runOutsideFakeAsync(
        tester,
        () => repository.searchPageEntries('e2ejourneysearchneedle'),
      );
      expect(searchResults.map((entry) => entry.page.id), contains(source.id));

      // The unified surface keeps the entire source in one persistent field.
      // Moving the caret does not switch to a block-local editor or renderer.
      final unifiedEditor = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
      );
      final unifiedController = unifiedEditor.controller!;
      expect(unifiedController.text, journeyDisplay);
      expect(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
        findsOneWidget,
      );
      expect(find.byType(Table), findsNothing);
      unifiedController.selection = TextSelection.collapsed(
        offset: journeyDisplay.length,
      );
      await tester.pump();
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('note-markdown-content-field')),
            )
            .controller,
        same(unifiedController),
      );
      expect(unifiedController.text, journeyDisplay);
      debugPrint(
        'PHASE10 E2E: unified source editor retained across caret movement',
      );

      // Dispose the editor before restoring the historical source, then
      // reopen it from the repository's current row.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      debugPrint('PHASE10 E2E: editor closed');
      final revisions = await _runOutsideFakeAsync(
        tester,
        () => repository.getPageRevisions(source.id),
      );
      final originalRevision = revisions.firstWhere(
        (revision) => revision.contentMd == originalMarkdown,
      );
      await _runOutsideFakeAsync(
        tester,
        () => repository.restorePageRevision(
          pageId: source.id,
          revisionId: originalRevision.id,
        ),
      );
      final restored = (await _runOutsideFakeAsync(
        tester,
        () => repository.getPageById(source.id),
      ))!;
      expect(restored.contentMd, originalMarkdown);
      expect(restored.title, 'Metadata changed during editing');
      expect(restored.summary, 'Written independently of the Markdown source.');
      expect(restored.contentVersion, greaterThan(saved.contentVersion));

      // Reopen the real editor after restore and save the intended journey
      // source again, this time inserting a binary through its picker flow.
      debugPrint('PHASE10 E2E: revision restored');
      await openEditor(restored, attachFile: true);
      await tester.enterText(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
        journeyMarkdown,
      );
      await _waitForEditorSavedState(
        tester,
        database,
        source.id,
        journeyMarkdown,
      );
      saved = (await _runOutsideFakeAsync(
        tester,
        () => repository.getPageById(source.id),
      ))!;
      expect(saved.contentMd, journeyMarkdown);

      // Start media insertion only after the editor visibly completes the
      // previous source write. The selected binary was stored by the real
      // NoteFileStore when the editor fixture was opened.
      await tester.tap(find.byTooltip('Attach file'));
      await _waitForEditorTextContains(tester, 'observant-attachment://');
      await _waitForEditorAttachmentSavedState(
        tester,
        database,
        source.id,
        sourcePrefix,
      );
      final attachedPage = (await _runOutsideFakeAsync(
        tester,
        () => repository.getPageById(source.id),
      ))!;
      final attachments = await _runOutsideFakeAsync(
        tester,
        () => repository.getAttachments(source.id),
      );
      expect(attachments, hasLength(1));
      final attachment = attachments.single;
      expect(
        attachedPage.contentMd,
        contains('observant-attachment://' + attachment.id),
      );

      final resolver = NoteAttachmentResolver(
        repository: repository,
        fileStore: fileStore,
      );
      final resolution = await _runOutsideFakeAsync(
        tester,
        () => resolver.resolve(
          pageId: source.id,
          uri: 'observant-attachment://' + attachment.id,
        ),
      );
      expect(resolution.isResolved, isTrue);
      expect(
        await _runOutsideFakeAsync(
          tester,
          () => File(resolution.filePath!).readAsBytes(),
        ),
        pdfBytes,
      );
      debugPrint('PHASE10 E2E: attachment stored and resolved');

      // Templates omit attachment identities while preserving the rest of
      // the source text as Markdown.
      final template = await _runOutsideFakeAsync(
        tester,
        () => repository.createTemplate(
          name: 'Journey template',
          title: attachedPage.title,
          summary: attachedPage.summary,
          contentMd: attachedPage.contentMd,
        ),
      );
      expect(
        template.contentMd,
        isNot(contains('observant-attachment://' + attachment.id)),
      );
      final templatePage = await _runOutsideFakeAsync(
        tester,
        () => repository.createPageFromTemplate(
          categoryId: category.id,
          templateId: template.id,
        ),
      );
      expect(templatePage.contentMd, template.contentMd);
      expect(templatePage.contentMd, contains('e2ejourneysearchneedle'));

      debugPrint('PHASE10 E2E: Markdown template created');
      final transfer = NoteTransferService(
        repository: repository,
        fileStore: fileStore,
        exportDirectoryProvider: () async => exportDirectory,
      );
      final pageAttachments = await _runOutsideFakeAsync(
        tester,
        () => repository.getAttachments(source.id),
      );
      final bundle = await _runOutsideFakeAsync(
        tester,
        () => transfer.exportBundle(
          page: attachedPage,
          attachments: pageAttachments,
        ),
      );
      final bundleBytes = await _runOutsideFakeAsync(
        tester,
        () => bundle.readAsBytes(),
      );
      final imported = await _runOutsideFakeAsync(
        tester,
        () =>
            transfer.importBundle(bytes: bundleBytes, categoryId: category.id),
      );
      final importedAttachments = await _runOutsideFakeAsync(
        tester,
        () => repository.getAttachments(imported.page.id),
      );
      expect(imported.page.title, attachedPage.title);
      expect(imported.page.summary, attachedPage.summary);
      expect(imported.page.propertiesJson, attachedPage.propertiesJson);
      expect(importedAttachments, hasLength(1));
      expect(
        imported.page.contentMd,
        attachedPage.contentMd.replaceAll(
          'observant-attachment://' + attachment.id,
          'observant-attachment://' + importedAttachments.single.id,
        ),
      );
      expect(
        await _runOutsideFakeAsync(
          tester,
          () => File(importedAttachments.single.localPath).readAsBytes(),
        ),
        pdfBytes,
      );

      debugPrint('PHASE10 E2E: Observant bundle round-trip complete');

      // Deleting the target entity never mutates the source Markdown.
      final sourceBeforeTargetDeletion = (await _runOutsideFakeAsync(
        tester,
        () => repository.getPageById(source.id),
      ))!.contentMd;
      await _runOutsideFakeAsyncVoid(
        tester,
        () => repository.permanentlyDeletePage(target.id),
      );
      final sourceAfterTargetDeletion = (await _runOutsideFakeAsync(
        tester,
        () => repository.getPageById(source.id),
      ))!;
      expect(sourceAfterTargetDeletion.contentMd, sourceBeforeTargetDeletion);
      final brokenLinks = await _runOutsideFakeAsync(
        tester,
        () => repository.getLinks(source.id),
      );
      final brokenTarget = brokenLinks.singleWhere(
        (link) => link.targetType == 'obsidian_page',
      );
      expect(brokenTarget.targetId, target.id);
      expect(brokenTarget.metadata['status'], 'broken');

      // Delete every disposable projection and rebuild twice. The source
      // rows and their content versions must remain unchanged.
      debugPrint(
        'PHASE10 E2E: target deletion preserved source and marked broken link',
      );
      final sourceVersionBeforeRebuild =
          sourceAfterTargetDeletion.contentVersion;
      await _runOutsideFakeAsyncVoid(
        tester,
        () => database.delete('note_pages_fts'),
      );
      await _runOutsideFakeAsyncVoid(
        tester,
        () => database.delete('note_markdown_references'),
      );
      await _runOutsideFakeAsyncVoid(
        tester,
        () => database.delete('note_index_state'),
      );
      expect(
        await _runOutsideFakeAsync(
          tester,
          () => repository.rebuildAllNoteIndexes(),
        ),
        isTrue,
      );
      debugPrint('PHASE10 E2E: first full index rebuild complete');

      final firstProjection = await _referenceProjection(tester, database);
      final firstSearch = await _runOutsideFakeAsync(
        tester,
        () => repository.searchPageEntries('e2ejourneysearchneedle'),
      );
      expect(
        firstSearch.map((entry) => entry.page.id),
        containsAll([source.id, imported.page.id, templatePage.id]),
      );
      final rebuiltSource = (await _runOutsideFakeAsync(
        tester,
        () => repository.getPageById(source.id),
      ))!;
      expect(rebuiltSource.contentMd, sourceBeforeTargetDeletion);
      expect(rebuiltSource.contentVersion, sourceVersionBeforeRebuild);

      expect(
        await _runOutsideFakeAsync(
          tester,
          () => repository.rebuildAllNoteIndexes(),
        ),
        isTrue,
      );
      debugPrint('PHASE10 E2E: second full index rebuild complete');
      expect(await _referenceProjection(tester, database), firstProjection);
      final secondSearch = await _runOutsideFakeAsync(
        tester,
        () => repository.searchPageEntries('e2ejourneysearchneedle'),
      );
      expect(
        secondSearch.map((entry) => entry.page.id).toSet(),
        firstSearch.map((entry) => entry.page.id).toSet(),
      );
      final linksAfterRepeat = await _runOutsideFakeAsync(
        tester,
        () => repository.getLinks(source.id),
      );
      expect(
        linksAfterRepeat
            .singleWhere((link) => link.targetType == 'obsidian_page')
            .metadata['status'],
        'broken',
      );

      // Final SQLite contract: one Markdown body column per note, revision
      // and template, with no Block table or attachment-to-Block foreign key.
      final tableNames = (await _runOutsideFakeAsync(
        tester,
        () => database.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table'",
        ),
      )).map((row) => row['name']?.toString() ?? '').toSet();
      expect(tableNames, isNot(contains('note_blocks')));

      Future<Set<String>> columns(String table) async =>
          (await _runOutsideFakeAsync(
            tester,
            () => database.rawQuery('PRAGMA table_info($table)'),
          )).map((row) => row['name']?.toString() ?? '').toSet();

      expect(
        await columns('note_pages'),
        containsAll(['content_md', 'content_version', 'properties_json']),
      );
      final revisionColumns = await columns('note_revisions');
      expect(revisionColumns, contains('content_md'));
      expect(revisionColumns, isNot(contains('blocks_json')));
      final templateColumns = await columns('note_templates');
      expect(templateColumns, contains('content_md'));
      expect(templateColumns, isNot(contains('blocks_json')));
      final attachmentColumns = await columns('note_attachments');
      expect(attachmentColumns, isNot(contains('block_id')));
      expect(
        await _runOutsideFakeAsync(
          tester,
          () => database.rawQuery('PRAGMA foreign_key_check'),
        ),
        isEmpty,
      );
      debugPrint('PHASE10 E2E: SQLite contract and foreign keys verified');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      if (database.isOpen) {
        await _runOutsideFakeAsyncVoid(tester, () => database.close());
      }
      final tempDirectoryExists = await _runOutsideFakeAsync(
        tester,
        () => temporaryDirectory.exists(),
      );
      if (tempDirectoryExists) {
        await _runOutsideFakeAsyncVoid(
          tester,
          () => temporaryDirectory.delete(recursive: true),
        );
      }
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}

class _EditorNotesRepository extends NotesRepository {
  _EditorNotesRepository({
    required Database database,
    required NoteFileStore noteFileStore,
    required this.initialPage,
  }) : super(database: database, noteFileStore: noteFileStore);

  final NotePage initialPage;

  @override
  Future<void> initialize() async {}

  @override
  Future<NotePage?> getPageById(String pageId) async {
    return pageId == initialPage.id ? initialPage : null;
  }

  // sqflite_common_ffi work must not be scheduled by WidgetTest's FakeAsync
  // timers. The E2E waits for the visible Saved state before database reads.
  @override
  Future<NotePage> saveMarkdownContent({
    required String pageId,
    required String contentMd,
    required int expectedContentVersion,
    List<NoteAttachment> attachments = const [],
  }) {
    return Zone.root.run(
      () => super.saveMarkdownContent(
        pageId: pageId,
        contentMd: contentMd,
        expectedContentVersion: expectedContentVersion,
        attachments: attachments,
      ),
    );
  }
}

class _AsyncTestValue<T> {
  const _AsyncTestValue(this.value);

  final T value;
}

Future<T> _runOutsideFakeAsync<T>(
  WidgetTester tester,
  Future<T> Function() operation,
) async {
  final result = await tester.runAsync(
    () async => _AsyncTestValue<T>(await operation()),
  );
  if (result == null) {
    throw StateError('Real asynchronous test operation did not complete.');
  }
  return result.value;
}

Future<void> _runOutsideFakeAsyncVoid(
  WidgetTester tester,
  Future<void> Function() operation,
) async {
  final completed = await tester.runAsync(() async {
    await operation();
    return true;
  });
  if (completed != true) {
    throw StateError('Real asynchronous test operation did not complete.');
  }
}

Future<void> _waitForEditor(WidgetTester tester) async {
  final editor = find.byKey(
    const ValueKey<String>('note-markdown-content-field'),
  );
  for (var attempt = 0; attempt < 24; attempt++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (editor.evaluate().isNotEmpty) return;
  }
  fail('The Markdown editor did not finish loading.');
}

Future<void> _waitForEditorTextContains(
  WidgetTester tester,
  String expectedText,
) async {
  final editor = find.byKey(
    const ValueKey<String>('note-markdown-content-field'),
  );
  for (var attempt = 0; attempt < 120; attempt++) {
    await tester.pump(const Duration(milliseconds: 50));
    final field = tester.widget<TextField>(editor);
    if (field.controller?.text.contains(expectedText) ?? false) return;
  }
  throw TestFailure(
    'The Markdown editor did not insert the expected text: $expectedText',
  );
}

Future<void> _waitForEditorSavedState(
  WidgetTester tester,
  Database database,
  String pageId,
  String expectedMarkdown,
) async {
  for (var attempt = 0; attempt < 80; attempt++) {
    // Advance the debounce timer, then verify persisted canonical source.
    // The UI intentionally no longer renders a Saved status label.
    await tester.pump(const Duration(milliseconds: 100));
    final persisted = await _runOutsideFakeAsync(tester, () async {
      final rows = await database.query(
        'note_pages',
        columns: ['content_md'],
        where: 'id = ?',
        whereArgs: [pageId],
        limit: 1,
      );
      return rows.isNotEmpty && rows.single['content_md'] == expectedMarkdown;
    });
    if (persisted &&
        find
            .byKey(const ValueKey<String>('note-markdown-autosave-idle'))
            .evaluate()
            .isNotEmpty) {
      return;
    }
  }

  final latest = await _runOutsideFakeAsync(tester, () async {
    final rows = await database.query(
      'note_pages',
      columns: ['content_md'],
      where: 'id = ?',
      whereArgs: [pageId],
      limit: 1,
    );
    return rows.isEmpty
        ? '<missing page>'
        : rows.single['content_md'].toString();
  });
  throw TestFailure(
    'The editor did not persist the expected canonical Markdown source. '
    'Expected: ${expectedMarkdown.length} characters; '
    'actual: ${latest.length} characters.',
  );
}

Future<void> _waitForEditorAttachmentSavedState(
  WidgetTester tester,
  Database database,
  String pageId,
  String sourcePrefix,
) async {
  for (var attempt = 0; attempt < 80; attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
    final persisted = await _runOutsideFakeAsync(tester, () async {
      final rows = await database.query(
        'note_pages',
        columns: ['content_md'],
        where: 'id = ?',
        whereArgs: [pageId],
        limit: 1,
      );
      if (rows.isEmpty) return false;
      final markdown = rows.single['content_md']?.toString() ?? '';
      return markdown.startsWith(sourcePrefix) &&
          markdown.contains('observant-attachment://');
    });
    final idle = find
        .byKey(const ValueKey<String>('note-markdown-autosave-idle'))
        .evaluate()
        .isNotEmpty;
    if (persisted && idle) return;
  }

  throw TestFailure(
    'The inserted attachment URI was not fully autosaved with the Markdown source.',
  );
}

Future<List<String>> _referenceProjection(
  WidgetTester tester,
  Database database,
) async {
  final rows = await _runOutsideFakeAsync(
    tester,
    () => database.query(
      'note_markdown_references',
      columns: [
        'source_page_id',
        'target_type',
        'target_id',
        'status',
        'source_content_version',
        'source_start',
        'source_end',
      ],
      orderBy: 'source_page_id ASC, source_start ASC, target_type ASC',
    ),
  );
  return rows
      .map(
        (row) => [
          row['source_page_id'],
          row['target_type'],
          row['target_id'],
          row['status'],
          row['source_content_version'],
          row['source_start'],
          row['source_end'],
        ].join('|'),
      )
      .toList(growable: false);
}
