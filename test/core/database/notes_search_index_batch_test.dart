import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test(
    'page batches index Markdown once and keep derived links disposable',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'observant-search-batch-',
      );
      final db = await databaseFactoryFfi.openDatabase(
        directory.path + '/notes.db',
      );
      try {
        await db.execute('PRAGMA foreign_keys = ON');
        await NotesSchema.create(db);
        expect(await NotesSearchIndex.ensure(db), isTrue);
        const pageId = 'page-batched-search';
        const now = '2026-12-10T10:00:00.000Z';

        await NotesSearchIndex.withPageBatch(db, pageId, () async {
          await db.insert('note_categories', {
            'id': 'category-batched-search',
            'name': 'Search',
            'created_at': now,
            'updated_at': now,
          });
          await db.insert('note_pages', {
            'id': pageId,
            'category_id': 'category-batched-search',
            'title': 'Batched page',
            'content_md': 'batchfinalprojectiontoken initial',
            'created_at': now,
            'updated_at': now,
          });
          await db.update(
            'note_pages',
            {'content_md': 'batchfinalprojectiontoken latest'},
            where: 'id = ?',
            whereArgs: [pageId],
          );
        });

        final indexed = await db.rawQuery(
          'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
          ['batchfinalprojectiontoken'],
        );
        expect(indexed.map((row) => row['page_id']), contains(pageId));
        expect(
          await db.query(
            'note_search_index_batch',
            where: 'page_id = ?',
            whereArgs: [pageId],
          ),
          isEmpty,
        );

        final guardColumns = await db.rawQuery(
          'PRAGMA table_info(note_search_index_batch)',
        );
        expect(guardColumns.map((column) => column['name']), contains('dirty'));

        final beforeNoOp = Sqflite.firstIntValue(
          await db.rawQuery('SELECT total_changes()'),
        )!;
        await NotesSearchIndex.withPageBatch(db, pageId, () async {});
        final afterNoOp = Sqflite.firstIntValue(
          await db.rawQuery('SELECT total_changes()'),
        )!;
        expect(afterNoOp - beforeNoOp, 2);

        await NotesSearchIndex.withPageBatch(db, pageId, () async {
          await db.insert('note_links', {
            'id': 'derived-link',
            'page_id': pageId,
            'target_type': 'quran_ayah',
            'target_id': 's2:a255',
            'metadata_json': '{}',
            'created_at': now,
          });
        });
        expect(
          await db.rawQuery(
            'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
            ['s2'],
          ),
          isEmpty,
        );

        await NotesSearchIndex.withPageBatch(db, pageId, () async {
          await db.insert('note_attachments', {
            'id': 'attachment-search',
            'page_id': pageId,
            'file_name': 'architecturesearchtoken.pdf',
            'mime_type': 'application/pdf',
            'local_path': '/managed/architecturesearchtoken.pdf',
            'size_bytes': 42,
            'checksum': 'sha-42',
            'created_at': now,
            'updated_at': now,
            'deleted_at': null,
          });
        });
        expect(
          await db.rawQuery(
            'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
            ['architecturesearchtoken'],
          ),
          hasLength(1),
        );
        expect(
          await db.rawQuery(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'note_blocks'",
          ),
          isEmpty,
        );
      } finally {
        await db.close();
        if (await directory.exists()) await directory.delete(recursive: true);
      }
    },
  );  test(
    'recreates the disposable FTS table from canonical pages after a corrupt projection',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'observant-search-recovery-',
      );
      final db = await databaseFactoryFfi.openDatabase(
        directory.path + '/notes.db',
      );
      try {
        await db.execute('PRAGMA foreign_keys = ON');
        await NotesSchema.create(db);
        expect(await NotesSearchIndex.ensure(db), isTrue);

        const categoryId = 'category-search-recovery';
        const pageId = 'page-search-recovery';
        const now = '2026-12-12T10:00:00.000Z';
        await db.insert('note_categories', {
          'id': categoryId,
          'name': 'Recovery',
          'created_at': now,
          'updated_at': now,
        });
        await db.insert('note_pages', {
          'id': pageId,
          'category_id': categoryId,
          'title': 'Recovery source',
          'content_md': 'searchrecoverycanonicaltoken',
          'created_at': now,
          'updated_at': now,
        });

        // Simulate a damaged/incompatible disposable projection. The current
        // incremental rebuild reaches the insert path but cannot write into
        // this table. Recovery must recreate FTS5 and rebuild from note_pages.
        await db.execute('DROP TABLE note_pages_fts');
        await db.execute('''
          CREATE TABLE note_pages_fts (
            rowid INTEGER PRIMARY KEY,
            page_id TEXT NOT NULL,
            title TEXT NOT NULL,
            summary TEXT NOT NULL,
            body TEXT NOT NULL CHECK(body = '__intentionally_blocked__')
          )
        ''');

        expect(await NotesSearchIndex.rebuildPage(db, pageId), isTrue);
        final matches = await db.rawQuery(
          'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
          ['searchrecoverycanonicaltoken'],
        );
        expect(matches.map((row) => row['page_id']), contains(pageId));
        expect(await NotesSearchIndex.isFullyCurrent(db), isTrue);

        final schema = await db.rawQuery(
          "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'note_pages_fts'",
        );
        expect(schema.single['sql'].toString().toLowerCase(), contains('using fts5'));
      } finally {
        await db.close();
        if (await directory.exists()) await directory.delete(recursive: true);
      }
    },
  );
}
