import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_category.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  group('Incremental Markdown persistence', () {
    late Directory temporaryDirectory;
    late Database database;
    late NotesRepository repository;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'observant-markdown-incremental-',
      );
      database = await databaseFactoryFfi.openDatabase(
        '${temporaryDirectory.path}/notes.db',
      );
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      repository = NotesRepository(database: database);
      await repository.initialize();
    });

    tearDown(() async {
      if (database.isOpen) await database.close();
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    });

    test(
      'a changed Markdown source advances one version and replaces search text',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'Large Markdown note',
        );
        final initialSource = List<String>.generate(
          160,
          (index) => 'stable paragraph $index with reusable content.',
        ).join('\n\n');
        final first = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: '$initialSource\n\nobsoleteincrementalsearchtoken',
          expectedContentVersion: page.contentVersion,
        );

        await Future<void>.delayed(const Duration(milliseconds: 5));
        final updatedSource = '$initialSource\n\nfreshincrementalsearchtoken';
        final second = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: updatedSource,
          expectedContentVersion: first.contentVersion,
        );

        expect(second.contentMd, updatedSource);
        expect(second.contentVersion, first.contentVersion + 1);
        expect(
          (await repository.searchPages('freshincrementalsearchtoken'))
              .map((item) => item.id),
          contains(page.id),
        );
        expect(
          await repository.searchPages('obsoleteincrementalsearchtoken'),
          isEmpty,
        );
      },
    );

    test(
      'an identical Markdown source is a no-op for version and revisions',
      () async {
        final page = await repository.createPage(
          categoryId: NoteCategory.defaultJournalId,
          title: 'No-op Markdown note',
        );
        const source =
            '# Stable source\n\nNo changes should create a revision.';
        final first = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: source,
          expectedContentVersion: page.contentVersion,
        );
        final repeated = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: source,
          expectedContentVersion: first.contentVersion,
        );

        expect(repeated.contentVersion, first.contentVersion);
        expect(await repository.getPageRevisions(page.id), isEmpty);
      },
    );
  });
}
