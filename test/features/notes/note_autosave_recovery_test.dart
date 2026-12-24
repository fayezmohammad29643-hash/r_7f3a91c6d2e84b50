import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/note_autosave_coordinator.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_category.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  group('Markdown persistence recovery boundary', () {
    late Directory temporaryDirectory;
    late Database database;
    late String databasePath;
    late NoteAutosaveJournalStore legacyJournalStore;
    late NotesRepository repository;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'observant-markdown-recovery-boundary-',
      );
      databasePath = '${temporaryDirectory.path}/notes.db';
      database = await databaseFactoryFfi.openDatabase(databasePath);
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      legacyJournalStore = NoteAutosaveJournalStore(
        rootDirectoryProvider: () async => temporaryDirectory,
      );
      repository = NotesRepository(
        database: database,
        autosaveJournalStore: legacyJournalStore,
      );
      await repository.initialize();
    });

    tearDown(() async {
      if (database.isOpen) await database.close();
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    });

    test('Markdown saves persist the canonical source without creating a draft journal', () async {
      final page = await repository.createPage(
        categoryId: NoteCategory.defaultJournalId,
        title: 'Journal entry',
      );
      const source =
          '# Recovered from SQLite\n\nThe controller is the only live draft.';
      final saved = await repository.saveMarkdownContent(
        pageId: page.id,
        contentMd: source,
        expectedContentVersion: page.contentVersion,
      );

      expect(saved.contentMd, source);
      expect(await legacyJournalStore.readAll(), isEmpty);

      final reopened = NotesRepository(
        database: database,
        autosaveJournalStore: legacyJournalStore,
      );
      await reopened.initialize();
      expect((await reopened.getPageById(page.id))?.contentMd, source);
      expect(await legacyJournalStore.read(page.id), isNull);
    });

    test(
      'reopening SQLite recovers the last committed Markdown source, not an unflushed draft',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Crash recovery boundary',
        );
        const committedSource = '# Last committed source';
        final committed = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: committedSource,
          expectedContentVersion: page.contentVersion,
        );

        // Represents a newer editor buffer that has not reached Repository.
        // Markdown autosave has no durable draft journal.
        const unflushedDraft = '# Newer in-memory edit';
        expect(unflushedDraft, isNot(committed.contentMd));
        expect(await legacyJournalStore.read(page.id), isNull);

        await database.close();
        database = await databaseFactoryFfi.openDatabase(databasePath);
        await database.execute('PRAGMA foreign_keys = ON');
        repository = NotesRepository(
          database: database,
          autosaveJournalStore: legacyJournalStore,
        );
        await repository.initialize();

        final recovered = await repository.getPageById(page.id);
        expect(recovered?.contentMd, committedSource);
        expect(recovered?.contentMd, isNot(unflushedDraft));
        expect(await legacyJournalStore.read(page.id), isNull);

        // A later completed transaction becomes the next recovery point.
        final nextCommit = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: '# New committed source',
          expectedContentVersion: committed.contentVersion,
        );
        await database.close();
        database = await databaseFactoryFfi.openDatabase(databasePath);
        await database.execute('PRAGMA foreign_keys = ON');
        repository = NotesRepository(
          database: database,
          autosaveJournalStore: legacyJournalStore,
        );
        await repository.initialize();

        expect(
          (await repository.getPageById(page.id))?.contentMd,
          nextCommit.contentMd,
        );
      },
    );

    test(
      'permanent deletion cascades Markdown revisions and prevents recovery',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Delete Markdown note',
        );
        final first = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'First body to retain as a revision.',
          expectedContentVersion: page.contentVersion,
        );
        await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'Current Markdown body.',
          expectedContentVersion: first.contentVersion,
        );
        expect(await repository.getPageRevisions(page.id), hasLength(1));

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
        expect(await legacyJournalStore.read(page.id), isNull);
      },
    );
  });
}
