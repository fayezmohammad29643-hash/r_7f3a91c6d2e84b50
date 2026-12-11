import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test(
    'FTS rebuilds from Markdown, Metadata and page-owned attachments',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'observant-markdown-search-rebuild-',
      );
      final db = await databaseFactoryFfi.openDatabase(
        directory.path + '/notes.db',
      );
      try {
        await NotesSchema.create(db);
        expect(await NotesSearchIndex.ensure(db), isTrue);
        const now = '2026-12-10T10:00:00.000Z';
        await db.insert('note_categories', {
          'id': 'category-index',
          'name': 'Index',
          'created_at': now,
          'updated_at': now,
        });
        await db.insert('note_pages', {
          'id': 'page-index',
          'category_id': 'category-index',
          'title': 'Index test',
          'properties_json': '{"version":1,"aliases":["metadataaliasindexterm"],"properties":[],"tags":[]}',
          'content_md': 'Markdown searchable content',
          'created_at': now,
          'updated_at': now,
        });
        await db.insert('note_attachments', {
          'id': 'attachment-index',
          'page_id': 'page-index',
          'file_name': 'metadatafileindexterm.pdf',
          'mime_type': 'application/pdf',
          'local_path': '/managed/metadatafileindexterm.pdf',
          'created_at': now,
          'updated_at': now,
        });
        await db.insert('note_links', {
          'id': 'alias-index',
          'page_id': 'page-index',
          'target_type': 'obsidian_alias',
          'target_id': 'linkaliassearchterm',
          'metadata_json': '{"label":"Link alias search term"}',
          'created_at': now,
        });

        expect(await NotesSearchIndex.rebuildPage(db, 'page-index'), isTrue);

        for (final token in [
          'searchable',
          'metadataaliasindexterm',
          'metadatafileindexterm',
          'linkaliassearchterm',
        ]) {
          final hits = await db.rawQuery(
            'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
            [token],
          );
          expect(hits.map((row) => row['page_id']), contains('page-index'));
        }

        await db.execute('DELETE FROM note_pages_fts');
        await NotesSearchIndex.rebuildPage(db, 'page-index');
        final rebuilt = await db.rawQuery(
          'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
          ['metadataaliasindexterm'],
        );
        expect(rebuilt.map((row) => row['page_id']), contains('page-index'));

        await db.update(
          'note_links',
          {
            'target_id': 'updatedaliassearchterm',
            'metadata_json': '{"label":"Updated alias search term"}',
          },
          where: 'id = ?',
          whereArgs: ['alias-index'],
        );
        expect(await NotesSearchIndex.isFullyCurrent(db), isFalse);
        expect(await NotesSearchIndex.rebuildPending(db), 1);
        expect(
          await db.rawQuery(
            'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
            ['updatedaliassearchterm'],
          ),
          hasLength(1),
        );
        expect(
          await db.rawQuery(
            'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
            ['linkaliassearchterm'],
          ),
          isEmpty,
        );

        await db.delete(
          'note_links',
          where: 'id = ?',
          whereArgs: ['alias-index'],
        );
        expect(await NotesSearchIndex.isFullyCurrent(db), isFalse);
        await NotesSearchIndex.rebuildPending(db);
        expect(
          await db.rawQuery(
            'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
            ['updatedaliassearchterm'],
          ),
          isEmpty,
        );
      } finally {
        await db.close();
        if (await directory.exists()) await directory.delete(recursive: true);
      }
    },
  );
}
