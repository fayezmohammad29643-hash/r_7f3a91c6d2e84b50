import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';

void main() {
  setUpAll(sqfliteFfiInit);
  setUp(NotesSearchIndex.resetRetryBackoffForTesting);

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
