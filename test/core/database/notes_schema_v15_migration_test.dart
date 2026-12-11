import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/local_user_db.dart';
import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/note_reference_index.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('v15 to v16 upgrade rebuilds disposable indexes without changing source', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-notes-v15-to-v16-',
    );
    final database = await databaseFactoryFfi.openDatabase(
      '${directory.path}/user_data.db',
    );
    try {
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      await NoteReferenceIndex.ensure(database);

      const now = '2026-12-11T08:00:00.000Z';
      await database.insert('note_categories', {
        'id': 'migration-category',
        'name': 'Migration',
        'created_at': now,
        'updated_at': now,
      });
      await database.insert('note_pages', {
        'id': 'migration-target',
        'category_id': 'migration-category',
        'title': 'Migration target',
        'content_md': '# Target',
        'content_version': 3,
        'created_at': now,
        'updated_at': now,
      });
      const markdown =
          '[Target](observant://note/migration-target)\n\n'
          'migrationbodytoken #migrationtag';
      await database.insert('note_pages', {
        'id': 'migration-source',
        'category_id': 'migration-category',
        'title': 'Migration source',
        'summary': 'Migration summary',
        'content_md': markdown,
        'content_version': 7,
        'created_at': now,
        'updated_at': now,
      });
      await database.insert('note_attachments', {
        'id': 'migration-attachment',
        'page_id': 'migration-source',
        'file_name': 'migrationattachmenttoken.pdf',
        'mime_type': 'application/pdf',
        'local_path': '/legacy-managed/migration-attachment.pdf',
        'size_bytes': 321,
        'checksum': 'sha-migration',
        'created_at': now,
        'updated_at': now,
        'deleted_at': null,
      });
      await database.insert('note_revisions', {
        'id': 'migration-revision',
        'page_id': 'migration-source',
        'revision_number': 1,
        'content_md': 'previous revision body',
        'created_at': now,
      });

      // The v15 schema already had the Markdown FTS table and batching state,
      // but it did not yet have v16 index-state/reference projections.
      final triggerRows = await database.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'trigger'",
      );
      for (final row in triggerRows) {
        final name = row['name']?.toString() ?? '';
        if (name.startsWith('trg_note_references_') ||
            name.contains('_fts_')) {
          await database.execute('DROP TRIGGER IF EXISTS "$name"');
        }
      }
      await database.execute('DROP TABLE IF EXISTS note_markdown_references');
      await database.execute('DROP TABLE IF EXISTS note_index_state');

      expect(await _tableExists(database, 'note_pages_fts'), isTrue);
      expect(await _tableExists(database, 'note_search_index_batch'), isTrue);
      expect(await _tableExists(database, 'note_index_state'), isFalse);
      expect(await _tableExists(database, 'note_markdown_references'), isFalse);

      // Exercise the same public upgrade function called by LocalUserDB.onUpgrade.
      await LocalUserDB.upgradeToV16(database);

      expect(await _tableExists(database, 'note_index_state'), isTrue);
      expect(await _tableExists(database, 'note_markdown_references'), isTrue);

      final stateRows = await database.query(
        'note_index_state',
        where: 'page_id = ?',
        whereArgs: ['migration-source'],
        orderBy: 'index_name ASC',
      );
      expect(stateRows.map((row) => row['index_name']), ['references', 'search']);
      expect(stateRows.every((row) => row['status'] == 'indexed'), isTrue);
      expect(
        stateRows.every((row) => row['source_content_version'] == 7),
        isTrue,
      );

      final references = await database.query(
        'note_markdown_references',
        where: 'source_page_id = ?',
        whereArgs: ['migration-source'],
        orderBy: 'source_start ASC',
      );
      expect(
        references.any(
          (row) =>
              row['target_type'] == 'obsidian_page' &&
              row['target_id'] == 'migration-target' &&
              row['status'] == 'resolved',
        ),
        isTrue,
      );
      expect(
        references.any(
          (row) =>
              row['target_type'] == 'obsidian_tag' &&
              row['target_id'] == 'migrationtag',
        ),
        isTrue,
      );

      final ftsHits = await database.rawQuery(
        'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
        ['migrationbodytoken'],
      );
      expect(ftsHits.map((row) => row['page_id']), contains('migration-source'));
      final attachmentSearch = await database.rawQuery(
        'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
        ['migrationattachmenttoken'],
      );
      expect(
        attachmentSearch.map((row) => row['page_id']),
        contains('migration-source'),
      );

      final page = (await database.query(
        'note_pages',
        where: 'id = ?',
        whereArgs: ['migration-source'],
      )).single;
      expect(page['content_md'], markdown);
      expect(page['content_version'], 7);
      expect(page['title'], 'Migration source');
      expect(page['summary'], 'Migration summary');

      final attachment = (await database.query(
        'note_attachments',
        where: 'id = ?',
        whereArgs: ['migration-attachment'],
      )).single;
      expect(attachment['local_path'], '/legacy-managed/migration-attachment.pdf');
      expect(attachment['size_bytes'], 321);
      expect(attachment['checksum'], 'sha-migration');

      final projectionBeforeRepeat = await database.query(
        'note_markdown_references',
        columns: ['target_type', 'target_id', 'source_start', 'source_end'],
        where: 'source_page_id = ?',
        whereArgs: ['migration-source'],
        orderBy: 'source_start ASC',
      );
      await LocalUserDB.upgradeToV16(database);
      final projectionAfterRepeat = await database.query(
        'note_markdown_references',
        columns: ['target_type', 'target_id', 'source_start', 'source_end'],
        where: 'source_page_id = ?',
        whereArgs: ['migration-source'],
        orderBy: 'source_start ASC',
      );
      expect(projectionAfterRepeat, projectionBeforeRepeat);
      expect(await database.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    } finally {
      await database.close();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  });
}

Future<bool> _tableExists(DatabaseExecutor database, String name) async {
  final rows = await database.rawQuery(
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
    [name],
  );
  return rows.isNotEmpty;
}
