import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/notes_repository.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('search falls back to literal Markdown matching when FTS query is unavailable', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-notes-search-fallback-',
    );
    final database = await databaseFactoryFfi.openDatabase(
      '${directory.path}/notes.db',
    );
    try {
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      const now = '2026-12-11T08:00:00.000Z';
      await database.insert('note_categories', {
        'id': 'fallback-category',
        'name': 'Fallback',
        'created_at': now,
        'updated_at': now,
      });
      await database.insert('note_pages', {
        'id': 'fallback-page',
        'category_id': 'fallback-category',
        'title': 'Fallback fixture',
        'summary': 'A literal search fallback fixture',
        'content_md': 'Arabic البحث الدقيق and fallbackneedle in Markdown.',
        'content_version': 1,
        'created_at': now,
        'updated_at': now,
      });
      expect(await NotesSearchIndex.rebuildPage(database, 'fallback-page'), isTrue);
      expect(await NotesSearchIndex.isFullyCurrent(database), isTrue);

      final repository = NotesRepository(database: database);
      await repository.initialize();

      // Keep the table name/state but replace FTS5 with an ordinary SQLite
      // table. The index-state check still passes; MATCH then fails at query
      // time and NotesRepository must switch to its literal instr() fallback.
      await database.execute('DROP TABLE note_pages_fts');
      await database.execute('''
        CREATE TABLE note_pages_fts (
          rowid INTEGER,
          page_id TEXT,
          title TEXT,
          summary TEXT,
          body TEXT
        )
      ''');

      final english = await repository.searchPageEntries('fallbackneedle');
      final arabic = await repository.searchPageEntries('البحث الدقيق');

      expect(english.map((entry) => entry.page.id), ['fallback-page']);
      expect(arabic.map((entry) => entry.page.id), ['fallback-page']);
      expect(await NotesSearchIndex.isFullyCurrent(database), isTrue);
    } finally {
      await database.close();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  });
  
  test('search uses the literal fallback while a projection remains pending', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-notes-search-pending-',
    );
    final database = await databaseFactoryFfi.openDatabase(
      '${directory.path}/notes.db',
    );
    try {
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      const now = '2026-12-11T08:00:00.000Z';
      await database.insert('note_categories', {
        'id': 'pending-category',
        'name': 'Pending',
        'created_at': now,
        'updated_at': now,
      });
      await database.insert('note_pages', {
        'id': 'pending-page',
        'category_id': 'pending-category',
        'title': 'Pending fixture',
        'content_md': 'Projection recovery phrase stays searchable.',
        'content_version': 4,
        'created_at': now,
        'updated_at': now,
      });

      final repository = NotesRepository(database: database);
      await repository.initialize();

      // Simulate an interrupted projection after the schema has initialized.
      // The current search call must use literal matching and leave the row
      // pending for a later maintenance pass.
      await database.execute('DROP TABLE note_pages_fts');
      await database.execute('CREATE TABLE note_pages_fts (rowid INTEGER)');
      await database.update(
        'note_index_state',
        {'status': 'pending', 'indexed_at': null},
        where: 'page_id = ? AND index_name = ?',
        whereArgs: ['pending-page', 'search'],
      );
      final results = await repository.searchPageEntries('recovery phrase');

      expect(results.map((entry) => entry.page.id), ['pending-page']);
      final state = (await database.query(
        'note_index_state',
        where: 'page_id = ? AND index_name = ?',
        whereArgs: ['pending-page', 'search'],
      )).single;
      expect(state['status'], 'pending');
    } finally {
      await database.close();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  });
}
