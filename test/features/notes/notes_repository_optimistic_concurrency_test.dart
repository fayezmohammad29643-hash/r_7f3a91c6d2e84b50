import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/features/notes/data/notes_repository.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  test(
    'separate Repository instances reject a stale SQLite content write',
    () async {
      final database = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onConfigure: (db) async {
            await db.execute('PRAGMA foreign_keys = ON');
          },
          onCreate: (db, version) async {
            await NotesSchema.create(db);
          },
        ),
      );
      addTearDown(() => database.close());

      // Two independent Repository objects share the same durable SQLite
      // database, just as two editor sources can hold separate page snapshots.
      final sourceARepository = NotesRepository(database: database);
      final sourceBRepository = NotesRepository(database: database);
      await sourceARepository.initialize();

      final categories = await sourceARepository.getCategories();
      final page = await sourceARepository.createPage(
        categoryId: categories.first.id,
        title: 'Optimistic concurrency',
        contentMd: 'initial committed source',
      );

      final committedByA = await sourceARepository.saveMarkdownContent(
        pageId: page.id,
        contentMd: 'newer source committed by A',
        expectedContentVersion: page.contentVersion,
      );

      expect(committedByA.contentVersion, page.contentVersion + 1);
      expect(committedByA.contentMd, 'newer source committed by A');

      await expectLater(
        sourceBRepository.saveMarkdownContent(
          pageId: page.id,
          contentMd: 'stale source from B',
          expectedContentVersion: page.contentVersion,
        ),
        throwsA(
          isA<NoteContentConflictException>()
              .having((error) => error.expectedVersion, 'expectedVersion', 1)
              .having((error) => error.actualVersion, 'actualVersion', 2),
        ),
      );

      final persisted = await sourceBRepository.getPageById(page.id);
      expect(persisted, isNotNull);
      expect(persisted!.contentMd, 'newer source committed by A');
      expect(persisted.contentVersion, 2);
    },
  );
}
