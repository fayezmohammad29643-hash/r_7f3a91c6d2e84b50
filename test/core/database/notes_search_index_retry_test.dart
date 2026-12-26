import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';

void main() {
  setUpAll(sqfliteFfiInit);
  setUp(NotesSearchIndex.resetRetryBackoffForTesting);


  test(
    'persists FTS5 module absence as a non-retrying capability circuit',
    () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-search-fts5-disabled-',
    );
    final db = await databaseFactoryFfi.openDatabase(
      '${directory.path}/notes.db',
    );
    try {
      await NotesSchema.create(db);
      await db.insert('note_index_retry_control', {
        'index_name': 'search',
        'consecutive_failures': 1,
        'retry_after': null,
        'last_error_code': 'fts5_module_missing',
        'last_failure_at': DateTime.now().toUtc().toIso8601String(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
      expect(await NotesSearchIndex.ensure(db), isFalse);
      expect(
        await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'note_pages_fts'",
        ),
        isEmpty,
      );
      final control = (await db.query(
        'note_index_retry_control',
        where: 'index_name = ?',
        whereArgs: ['search'],
      )).single;
      expect(control['last_error_code'], 'fts5_module_missing');
      expect(control['retry_after'], isNull);
    } finally {
      await db.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  });

  test(
    'reopens the FTS5 circuit after the bundled module becomes available',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'observant-search-fts5-reprobe-',
      );
      final db = await databaseFactoryFfi.openDatabase(
        '${directory.path}/notes.db',
      );
      try {
        await NotesSchema.create(db);
        await db.insert('note_index_retry_control', {
          'index_name': 'search',
          'consecutive_failures': 3,
          'retry_after': DateTime.now().toUtc().add(
            const Duration(minutes: 15),
          ).toIso8601String(),
          'last_error_code': 'fts5_module_missing',
          'last_failure_at': DateTime.now().toUtc().toIso8601String(),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        });

        expect(
          await NotesSearchIndex.resetFts5CapabilityCircuitIfAvailable(db),
          isTrue,
        );
        expect(
          await db.query(
            'note_index_retry_control',
            where: 'index_name = ?',
            whereArgs: ['search'],
          ),
          isEmpty,
        );
        expect(await NotesSearchIndex.ensure(db), isTrue);
        expect(
          await db.rawQuery(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'note_pages_fts'",
          ),
          hasLength(1),
        );
      } finally {
        await db.close();
        if (await directory.exists()) await directory.delete(recursive: true);
      }
    },
  );

  test('classifies SQLite errors without retaining schema identifiers', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-sqlite-message-class-',
    );
    final db = await databaseFactoryFfi.openDatabase(
      '${directory.path}/notes.db',
    );
    try {
      Object? failure;
      try {
        await db.rawQuery('SELECT * FROM private_probe_table_name');
      } on DatabaseException catch (error) {
        failure = error;
      }

      expect(failure, isNotNull);
      final details =
          NotesSearchIndex.sqliteFailureDetailsForTesting(failure!);
      expect(details['sqlite_error_detail'], 'no_such_table');
      expect(details['sqlite_error_family'], 'sqlite_error');
      expect(
        details.values.join(' '),
        isNot(contains('private_probe_table_name')),
      );
    } finally {
      await db.close();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  });

  test('repairs an incompatible FTS projection from canonical Markdown', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-search-schema-repair-',
    );
    final db = await databaseFactoryFfi.openDatabase(
      '${directory.path}/notes.db',
    );
    try {
      await db.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(db);
      const now = '2026-12-10T10:00:00.000Z';
      await db.insert('note_categories', {
        'id': 'category-schema-repair',
        'name': 'Schema repair',
        'created_at': now,
        'updated_at': now,
      });
      await db.insert('note_pages', {
        'id': 'page-schema-repair',
        'category_id': 'category-schema-repair',
        'title': 'Schema repair',
        'content_md': 'canonicalftsrepairtoken',
        'created_at': now,
        'updated_at': now,
      });

      await db.execute(
        'CREATE VIRTUAL TABLE note_pages_fts USING fts5(title, body)',
      );
      expect(await NotesSearchIndex.ensure(db), isTrue);
      expect(await NotesSearchIndex.isFullyCurrent(db), isTrue);

      final columns = await db.rawQuery('PRAGMA table_info(note_pages_fts)');
      final columnNames = columns.map((row) => row['name']).toSet();
      expect(
        columnNames,
        containsAll(['page_id', 'title', 'summary', 'body']),
      );

      final hits = await db.rawQuery(
        'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
        ['canonicalftsrepairtoken'],
      );
      expect(hits.map((row) => row['page_id']), contains('page-schema-repair'));

      final canonicalRows = await db.query(
        'note_pages',
        columns: ['content_md'],
        where: 'id = ?',
        whereArgs: ['page-schema-repair'],
      );
      expect(canonicalRows.single['content_md'], 'canonicalftsrepairtoken');

      final health =
          await NotesSearchIndex.ftsSchemaDiagnosticsForTesting(db);
      expect(health['fts_table_exists'], isTrue);
      expect(health['fts_columns_valid'], isTrue);
      expect(health['fts_shadow_tables_present'], isTrue);
      expect(health['fts_page_count'], 1);
      expect(health['fts_stale_page_count'], 0);
    } finally {
      await db.close();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  });

  test('persists retry backoff and skips repeated initialization attempts', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-search-retry-',
    );
    final databasePath = '${directory.path}/notes.db';
    var db = await databaseFactoryFfi.openDatabase(databasePath);
    try {
      await db.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(db);
      expect(await NotesSearchIndex.ensure(db), isTrue);

      const now = '2026-12-10T10:00:00.000Z';
      await db.insert('note_categories', {
        'id': 'category-retry',
        'name': 'Retry',
        'created_at': now,
        'updated_at': now,
      });
      await db.insert('note_pages', {
        'id': 'page-retry',
        'category_id': 'category-retry',
        'title': 'Retry page',
        'content_md': 'durable markdown content',
        'created_at': now,
        'updated_at': now,
      });

      // The page still exists, but its disposable FTS projection disappeared.
      await db.execute('DROP TABLE note_pages_fts');
      expect(await NotesSearchIndex.rebuildPage(db, 'page-retry'), isFalse);

      final control = await db.query(
        'note_index_retry_control',
        where: 'index_name = ?',
        whereArgs: ['search'],
        limit: 1,
      );
      expect(control, hasLength(1));
      expect(control.single['consecutive_failures'], 1);
      expect(control.single['last_error_code'], 'fts5_unavailable');
      final retryAfter =
          DateTime.parse(control.single['retry_after']! as String);
      expect(retryAfter.isAfter(DateTime.now().toUtc()), isTrue);

      // Persisted backoff survives closing/reopening the database connection.
      await db.close();
      db = await databaseFactoryFfi.openDatabase(databasePath);
      expect(await NotesSearchIndex.rebuildPending(db), 0);
      expect(
        await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'note_pages_fts'",
        ),
        isEmpty,
      );
      final unchanged = await db.query(
        'note_index_retry_control',
        where: 'index_name = ?',
        whereArgs: ['search'],
        limit: 1,
      );
      expect(unchanged.single['consecutive_failures'], 1);
      expect(unchanged.single['retry_after'], control.single['retry_after']);
    } finally {
      await db.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  });

  test('rebuild resumes after the persisted retry deadline and clears the circuit', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-search-retry-resume-',
    );
    final db = await databaseFactoryFfi.openDatabase(
      '${directory.path}/notes.db',
    );
    try {
      await db.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(db);
      expect(await NotesSearchIndex.ensure(db), isTrue);

      const now = '2026-12-10T10:00:00.000Z';
      await db.insert('note_categories', {
        'id': 'category-retry-resume',
        'name': 'Retry resume',
        'created_at': now,
        'updated_at': now,
      });
      await db.insert('note_pages', {
        'id': 'page-retry-resume',
        'category_id': 'category-retry-resume',
        'title': 'Retry page',
        'content_md': 'resumableftsretrytoken',
        'created_at': now,
        'updated_at': now,
      });

      await db.execute('DROP TABLE note_pages_fts');
      expect(
        await NotesSearchIndex.rebuildPage(db, 'page-retry-resume'),
        isFalse,
      );
      await db.execute('''
        UPDATE note_index_retry_control
        SET retry_after = '2000-01-01T00:00:00.000Z'
        WHERE index_name = 'search'
      ''');
      await db.execute('''
        CREATE VIRTUAL TABLE note_pages_fts USING fts5(
          page_id UNINDEXED, title, summary, body,
          tokenize = 'unicode61 remove_diacritics 2'
        )
      ''');

      expect(await NotesSearchIndex.rebuildPending(db), 1);
      expect(await NotesSearchIndex.isFullyCurrent(db), isTrue);
      expect(
        await db.query(
          'note_index_retry_control',
          where: 'index_name = ?',
          whereArgs: ['search'],
        ),
        isEmpty,
      );
      final hits = await db.rawQuery(
        'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
        ['resumableftsretrytoken'],
      );
      expect(hits.map((row) => row['page_id']), contains('page-retry-resume'));
    } finally {
      await db.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  });
}
