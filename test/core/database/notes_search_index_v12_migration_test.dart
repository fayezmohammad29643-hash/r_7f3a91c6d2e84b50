import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('FTS indexes Markdown body text directly', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-markdown-search-',
    );
    final db = await databaseFactoryFfi.openDatabase(
      directory.path + '/notes.db',
    );
    try {
      await NotesSchema.create(db);
      expect(await NotesSearchIndex.ensure(db), isTrue);
      const now = '2026-12-10T10:00:00.000Z';
      await db.insert('note_categories', {
        'id': 'category-markdown',
        'name': 'Markdown',
        'created_at': now,
        'updated_at': now,
      });
      await db.insert('note_pages', {
        'id': 'page-markdown',
        'category_id': 'category-markdown',
        'title': 'Markdown source',
        'content_md': '# directlyindexedmarkdownbodytoken',
        'created_at': now,
        'updated_at': now,
      });
      expect(await NotesSearchIndex.rebuildPage(db, 'page-markdown'), isTrue);
      final hits = await db.rawQuery(
        'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
        ['directlyindexedmarkdownbodytoken'],
      );
      expect(hits.map((row) => row['page_id']), contains('page-markdown'));
      expect(
        await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE '%note_blocks%'",
        ),
        isEmpty,
      );
    } finally {
      await db.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  });
}
