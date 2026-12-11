import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_category.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  group('Notes archive repository', () {
    late Directory temporaryDirectory;
    late Database database;
    late NotesRepository repository;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'observant-note-archive-',
      );
      database = await databaseFactoryFfi.openDatabase(
        '\${temporaryDirectory.path}/notes.db',
      );
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      await NotesSearchIndex.ensure(database);
      repository = NotesRepository(database: database);
      await repository.initialize();
    });

    tearDown(() async {
      if (database.isOpen) await database.close();
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    });

    test('archives a page out of the active list and restores it', () async {
      final category = await repository.createCategory(name: 'Research');
      final page = await repository.createPage(
        categoryId: category.id,
        title: 'Archived note',
      );

      expect(
        (await repository.getPagesByCategory(category.id)).map((item) => item.id),
        contains(page.id),
      );

      await repository.archivePage(page.id);

      expect(await repository.getPagesByCategory(category.id), isEmpty);
      expect(
        (await repository.getPagesByCategory(
          category.id,
          archivedOnly: true,
        )).map((item) => item.id),
        contains(page.id),
      );

      await repository.restoreArchivedPage(page.id);

      expect(
        (await repository.getPagesByCategory(category.id)).map((item) => item.id),
        contains(page.id),
      );
      expect(
        await repository.getPagesByCategory(category.id, archivedOnly: true),
        isEmpty,
      );
    });

    test('keeps archived categories out of the library until restored', () async {
      final category = await repository.createCategory(
        name: 'Research',
        coverLocalPath: '/notes/category_covers/research.png',
      );

      await repository.archiveCategory(category.id);

      expect(
        (await repository.getCategories()).map((item) => item.id),
        isNot(contains(category.id)),
      );
      final archived = await repository.getCategories(includeArchived: true);
      final archivedCategory =
          archived.singleWhere((item) => item.id == category.id);
      expect(archivedCategory.isArchived, isTrue);
      expect(
        archivedCategory.coverLocalPath,
        '/notes/category_covers/research.png',
      );

      await repository.restoreCategory(category.id);

      final restored = await repository.getCategories();
      final restoredCategory =
          restored.singleWhere((item) => item.id == category.id);
      expect(restoredCategory.isArchived, isFalse);
      expect(
        restoredCategory.coverLocalPath,
        '/notes/category_covers/research.png',
      );
    });

    test('does not allow creating a page inside an archived category', () async {
      final category = await repository.createCategory(name: 'Read only');
      await repository.archiveCategory(category.id);

      await expectLater(
        repository.createPage(
          categoryId: category.id,
          title: 'Should not be created',
        ),
        throwsStateError,
      );
    });

    test('protects the default journal from category archiving', () async {
      await expectLater(
        repository.archiveCategory(NoteCategory.defaultJournalId),
        throwsStateError,
      );
      final journal = await repository.getCategoryById(NoteCategory.defaultJournalId);
      expect(journal?.isArchived, isFalse);
    });
  });
}
