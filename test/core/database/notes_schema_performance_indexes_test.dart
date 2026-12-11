import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('Markdown schema retains page, link, archive and trash query indexes', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-notes-query-plan-',
    );
    final db = await databaseFactoryFfi.openDatabase(directory.path + '/notes.db');
    try {
      await NotesSchema.create(db);

      final indexRows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index'",
      );
      final indexNames = indexRows
          .map((row) => row['name']?.toString() ?? '')
          .toSet();
      expect(indexNames, containsAll([
        'idx_note_pages_active_title_lookup',
        'idx_note_links_target_lookup',
        'idx_note_pages_archive_list',
        'idx_note_pages_trash',
        'idx_note_attachments_page',
        'idx_note_revisions_page_number',
        'idx_note_templates_updated',
      ]));
      expect(indexNames, isNot(contains('idx_note_blocks_page_order')));
      expect(indexNames, isNot(contains('idx_note_attachments_block')));

      final titlePlan = await db.rawQuery('''
        EXPLAIN QUERY PLAN
        SELECT id FROM note_pages
        WHERE LOWER(TRIM(title)) = LOWER(TRIM(?))
          AND deleted_at IS NULL
          AND archived_at IS NULL
      ''', ['A note title']);
      expect(
        titlePlan.map((row) => row.values.join(' ')).join(' '),
        contains('idx_note_pages_active_title_lookup'),
      );

      final linkPlan = await db.rawQuery('''
        EXPLAIN QUERY PLAN
        SELECT page_id FROM note_links
        WHERE target_type = ? AND target_id = ?
      ''', ['obsidian_page', 'page-42']);
      expect(linkPlan.map((row) => row.values.join(' ')).join(' '),
          contains('idx_note_links_target_lookup'));

      final archivePlan = await db.rawQuery('''
        EXPLAIN QUERY PLAN
        SELECT id FROM note_pages
        WHERE archived_at IS NOT NULL AND deleted_at IS NULL
        ORDER BY archived_at DESC, updated_at DESC, id ASC
        LIMIT 24
      ''');
      final archiveText = archivePlan.map((row) => row.values.join(' ')).join(' ');
      expect(archiveText, contains('idx_note_pages_archive_list'));
      expect(archiveText, isNot(contains('USE TEMP B-TREE')));

      final trashPlan = await db.rawQuery('''
        EXPLAIN QUERY PLAN
        SELECT id FROM note_pages
        WHERE deleted_at IS NOT NULL
        ORDER BY deleted_at DESC, id ASC
        LIMIT 24
      ''');
      final trashText = trashPlan.map((row) => row.values.join(' ')).join(' ');
      expect(trashText, contains('idx_note_pages_trash'));
      expect(trashText, isNot(contains('USE TEMP B-TREE')));

      final tables = await db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'");
      expect(tables.map((row) => row['name']), isNot(contains('note_blocks')));
    } finally {
      await db.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  });
}
