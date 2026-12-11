import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('v14 upgrade preserves Metadata and page-owned files, removes Block storage', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-notes-v15-migration-',
    );
    final databasePath = directory.path + '/user_data.db';
    final db = await databaseFactoryFfi.openDatabase(databasePath);
    try {
      await db.execute('PRAGMA foreign_keys = ON');
      await _createLegacyV14Schema(db);
      await _createLegacyFtsArtifacts(db);

      const now = '2026-12-10T10:00:00.000Z';
      await db.insert('user_account', {
        'id': 'local-user',
        'name': 'Local user',
        'email': 'local@example.test',
        'updated_at': now,
      });
      await db.insert('note_categories', {
        'id': 'category-1',
        'name': 'Research',
        'created_at': now,
        'updated_at': now,
      });
      await db.insert('note_pages', {
        'id': 'page-1',
        'category_id': 'category-1',
        'title': 'Markdown migration',
        'summary': 'Page summary',
        'created_at': now,
        'updated_at': now,
      });
      await db.insert('note_blocks', {
        'id': 'block-1',
        'page_id': 'page-1',
        'block_type': 'paragraph',
        'data_json': '{"text":"legacybodytoken"}',
        'order_index': 0,
        'created_at': now,
        'updated_at': now,
      });
      await db.insert('note_attachments', {
        'id': 'attachment-1',
        'page_id': 'page-1',
        'block_id': 'block-1',
        'file_name': 'diagram.png',
        'mime_type': 'image/png',
        'local_path': '/managed/notes/pages/page-1/diagram.png',
        'size_bytes': 321,
        'checksum': 'sha-321',
        'created_at': now,
        'updated_at': now,
        'deleted_at': null,
      });
      await db.insert('note_links', {
        'id': 'alias-1',
        'page_id': 'page-1',
        'target_type': 'obsidian_alias',
        'target_id': 'roadmap',
        'metadata_json': '{"label":"Roadmap","source":"page_alias"}',
        'created_at': now,
      });
      await db.insert('note_links', {
        'id': 'property-1',
        'page_id': 'page-1',
        'target_type': 'obsidian_property',
        'target_id': 'priority',
        'metadata_json':
            '{"label":"Priority","value":"High","value_type":"text"}',
        'created_at': now,
      });
      await db.insert('note_links', {
        'id': 'property-number-1',
        'page_id': 'page-1',
        'target_type': 'obsidian_property',
        'target_id': 'estimate',
        'metadata_json':
            '{"label":"Estimate","value":"3.5","value_type":"number"}',
        'created_at': now,
      });
      await db.insert('note_links', {
        'id': 'derived-link-1',
        'page_id': 'page-1',
        'target_type': 'obsidian_page',
        'target_id': 'other-page',
        'metadata_json': '{"label":"Other page"}',
        'created_at': now,
      });
      await db.insert('note_revisions', {
        'id': 'revision-1',
        'page_id': 'page-1',
        'revision_number': 1,
        'title_snapshot': 'Old title',
        'blocks_json': '[{"block_type":"paragraph","data_json":"{}"}]',
        'attachments_json': '[]',
        'created_at': now,
      });
      await db.insert('note_templates', {
        'id': 'template-1',
        'name': 'Legacy template',
        'title_template': 'Legacy title',
        'summary_template': 'Legacy summary',
        'blocks_json': '[{"block_type":"paragraph","data_json":"{}"}]',
        'created_at': now,
        'updated_at': now,
      });
      await db.insert('note_file_cleanup_queue', {
        'id': 'cleanup-1',
        'local_path': '/managed/notes/old-file.bin',
        'requested_at': now,
      });

      await NotesSchema.upgradeToMarkdownV1(db);

      // Verify that the migration removed the old FTS objects and obsolete
      // block indexes before the new Markdown FTS projection is initialized.
      expect(await _tableExists(db, 'note_pages_fts'), isFalse);
      final staleTriggers = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE 'trg_note_%_fts_%'",
      );
      expect(staleTriggers, isEmpty);
      final staleIndexes = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name IN (?, ?, ?)",
        [
          'idx_note_blocks_page_order',
          'idx_note_attachments_block',
          'idx_note_links_alias_target_lookup',
        ],
      );
      expect(staleIndexes, isEmpty);
      expect(
        await db.query(
          'note_search_index_batch',
          where: 'page_id = ?',
          whereArgs: ['legacy-dirty-page'],
        ),
        isEmpty,
      );

      final pageRows = await db.query(
        'note_pages',
        where: 'id = ?',
        whereArgs: ['page-1'],
      );
      expect(pageRows, hasLength(1));
      final page = pageRows.single;
      expect(page['title'], 'Markdown migration');
      expect(page['summary'], 'Page summary');
      expect(page['content_md'], '');
      expect(page['content_version'], 1);

      final metadata = jsonDecode(page['properties_json']! as String) as Map;
      expect(metadata['version'], 1);
      expect(metadata['aliases'], contains('Roadmap'));
      final properties = (metadata['properties'] as List).cast<Map>();
      final priority = properties.singleWhere(
        (item) => item['key'] == 'Priority',
      );
      expect(priority['value'], 'High');
      final estimate = properties.singleWhere(
        (item) => item['key'] == 'Estimate',
      );
      expect(estimate['type'], 'number');
      expect(estimate['value'], 3.5);
      expect(metadata['tags'], isEmpty);

      expect(await _tableExists(db, 'note_blocks'), isFalse);
      expect(await _tableExists(db, 'note_index_state'), isTrue);
      expect(await _tableExists(db, 'note_markdown_references'), isTrue);
      final attachmentColumns = await db.rawQuery(
        'PRAGMA table_info(note_attachments)',
      );
      expect(
        attachmentColumns.map((row) => row['name']),
        isNot(contains('block_id')),
      );
      final attachments = await db.query('note_attachments');
      expect(attachments, hasLength(1));
      expect(attachments.single['page_id'], 'page-1');
      expect(
        attachments.single['local_path'],
        '/managed/notes/pages/page-1/diagram.png',
      );
      expect(attachments.single['size_bytes'], 321);
      expect(attachments.single['checksum'], 'sha-321');

      final revisionColumns = await db.rawQuery(
        'PRAGMA table_info(note_revisions)',
      );
      expect(revisionColumns.map((row) => row['name']), contains('content_md'));
      expect(
        revisionColumns.map((row) => row['name']),
        isNot(contains('blocks_json')),
      );
      expect(await db.query('note_revisions'), isEmpty);

      final templateColumns = await db.rawQuery(
        'PRAGMA table_info(note_templates)',
      );
      expect(templateColumns.map((row) => row['name']), contains('content_md'));
      expect(
        templateColumns.map((row) => row['name']),
        isNot(contains('blocks_json')),
      );
      final templates = await db.query('note_templates');
      expect(templates, hasLength(1));
      expect(templates.single['name'], 'Legacy template');
      expect(templates.single['content_md'], '');

      expect(await db.query('note_links'), isEmpty);
      expect(await db.query('user_account'), hasLength(1));
      expect(await db.query('note_categories'), hasLength(1));
      expect(await db.query('note_file_cleanup_queue'), hasLength(1));
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);

      expect(await NotesSearchIndex.ensure(db), isTrue);
      expect(await _tableExists(db, 'note_pages_fts'), isTrue);
      final rebuiltTriggerNames = (await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'trigger'",
      )).map((row) => row['name']?.toString() ?? '').toSet();
      expect(rebuiltTriggerNames, contains('trg_note_pages_fts_insert'));
      expect(rebuiltTriggerNames, contains('trg_note_attachments_fts_insert'));
      expect(
        rebuiltTriggerNames.where(
          (name) =>
              name.contains('note_blocks_fts') ||
              name.contains('note_links_fts'),
        ),
        isEmpty,
      );
      await db.update(
        'note_pages',
        {'content_md': 'freshmarkdownsearchtoken'},
        where: 'id = ?',
        whereArgs: ['page-1'],
      );
      expect(await NotesSearchIndex.rebuildPage(db, 'page-1'), isTrue);
      final hits = await db.rawQuery(
        'SELECT page_id FROM note_pages_fts WHERE note_pages_fts MATCH ?',
        ['freshmarkdownsearchtoken'],
      );
      expect(hits.map((row) => row['page_id']), contains('page-1'));

      await NotesSchema.upgradeToMarkdownV1(db);
      final afterRepeat = await db.query(
        'note_pages',
        columns: ['content_md'],
        where: 'id = ?',
        whereArgs: ['page-1'],
      );
      expect(afterRepeat.single['content_md'], 'freshmarkdownsearchtoken');
    } finally {
      await db.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  });

  test('a fresh notes database is created without any Block storage', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-notes-v15-fresh-',
    );
    final db = await databaseFactoryFfi.openDatabase(
      directory.path + '/fresh.db',
    );
    try {
      await db.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(db);
      expect(await _tableExists(db, 'note_blocks'), isFalse);

      final pageColumns = await db.rawQuery('PRAGMA table_info(note_pages)');
      expect(
        pageColumns.map((row) => row['name']),
        containsAll(['content_md', 'content_version', 'properties_json']),
      );

      final revisionColumns = await db.rawQuery(
        'PRAGMA table_info(note_revisions)',
      );
      expect(revisionColumns.map((row) => row['name']), contains('content_md'));
      expect(
        revisionColumns.map((row) => row['name']),
        isNot(contains('blocks_json')),
      );

      final templateColumns = await db.rawQuery(
        'PRAGMA table_info(note_templates)',
      );
      expect(templateColumns.map((row) => row['name']), contains('content_md'));
      expect(
        templateColumns.map((row) => row['name']),
        isNot(contains('blocks_json')),
      );

      final attachmentColumns = await db.rawQuery(
        'PRAGMA table_info(note_attachments)',
      );
      expect(
        attachmentColumns.map((row) => row['name']),
        isNot(contains('block_id')),
      );
      expect(await NotesSearchIndex.ensure(db), isTrue);
    } finally {
      await db.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  });
}

Future<void> _createLegacyV14Schema(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE user_account (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      email TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE note_categories (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      description TEXT,
      cover_local_path TEXT,
      icon_code_point INTEGER,
      color_value INTEGER,
      sort_order INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      archived_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE note_pages (
      id TEXT PRIMARY KEY,
      category_id TEXT NOT NULL,
      title TEXT NOT NULL DEFAULT '',
      summary TEXT,
      cover_local_path TEXT,
      entry_date TEXT,
      is_pinned INTEGER NOT NULL DEFAULT 0,
      is_favorite INTEGER NOT NULL DEFAULT 0,
      sort_order INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      last_opened_at TEXT,
      archived_at TEXT,
      deleted_at TEXT,
      FOREIGN KEY (category_id) REFERENCES note_categories(id) ON DELETE RESTRICT
    )
  ''');
  await db.execute('''
    CREATE TABLE note_blocks (
      id TEXT PRIMARY KEY,
      page_id TEXT NOT NULL,
      block_type TEXT NOT NULL,
      data_json TEXT NOT NULL DEFAULT '{}',
      order_index INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      FOREIGN KEY (page_id) REFERENCES note_pages(id) ON DELETE CASCADE
    )
  ''');
  await db.execute('''
    CREATE TABLE note_attachments (
      id TEXT PRIMARY KEY,
      page_id TEXT NOT NULL,
      block_id TEXT,
      file_name TEXT NOT NULL,
      mime_type TEXT,
      local_path TEXT NOT NULL,
      size_bytes INTEGER,
      checksum TEXT,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      deleted_at TEXT,
      FOREIGN KEY (page_id) REFERENCES note_pages(id) ON DELETE CASCADE,
      FOREIGN KEY (block_id) REFERENCES note_blocks(id) ON DELETE SET NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE note_links (
      id TEXT PRIMARY KEY,
      page_id TEXT NOT NULL,
      target_type TEXT NOT NULL,
      target_id TEXT NOT NULL,
      metadata_json TEXT NOT NULL DEFAULT '{}',
      created_at TEXT NOT NULL,
      FOREIGN KEY (page_id) REFERENCES note_pages(id) ON DELETE CASCADE,
      UNIQUE (page_id, target_type, target_id)
    )
  ''');
  await db.execute('''
    CREATE TABLE note_revisions (
      id TEXT PRIMARY KEY,
      page_id TEXT NOT NULL,
      revision_number INTEGER NOT NULL,
      title_snapshot TEXT NOT NULL DEFAULT '',
      blocks_json TEXT NOT NULL DEFAULT '[]',
      attachments_json TEXT NOT NULL DEFAULT '[]',
      created_at TEXT NOT NULL,
      FOREIGN KEY (page_id) REFERENCES note_pages(id) ON DELETE CASCADE,
      UNIQUE (page_id, revision_number)
    )
  ''');
  await db.execute('''
    CREATE TABLE note_templates (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      title_template TEXT NOT NULL DEFAULT '',
      summary_template TEXT,
      blocks_json TEXT NOT NULL DEFAULT '[]',
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE note_library_meta (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE note_file_cleanup_queue (
      id TEXT PRIMARY KEY,
      page_id TEXT,
      attachment_id TEXT,
      local_path TEXT NOT NULL,
      requested_at TEXT NOT NULL,
      attempt_count INTEGER NOT NULL DEFAULT 0,
      last_error TEXT
    )
  ''');
}

Future<void> _createLegacyFtsArtifacts(DatabaseExecutor db) async {
  await db.execute('''
    CREATE VIRTUAL TABLE note_pages_fts USING fts5(
      page_id UNINDEXED, title, summary, body
    )
  ''');
  await db.execute('''
    CREATE TABLE note_search_index_batch (
      page_id TEXT PRIMARY KEY,
      dirty INTEGER NOT NULL DEFAULT 0
    )
  ''');
  await db.insert('note_search_index_batch', {
    'page_id': 'legacy-dirty-page',
    'dirty': 1,
  });

  await db.execute(
    'CREATE INDEX idx_note_blocks_page_order ON note_blocks(page_id, order_index)',
  );
  await db.execute(
    'CREATE INDEX idx_note_attachments_block ON note_attachments(block_id)',
  );
  await db.execute(
    'CREATE INDEX idx_note_links_alias_target_lookup ON note_links(target_type, target_id, page_id)',
  );

  const legacyTriggers = <String, String>{
    'trg_note_pages_fts_insert': 'note_pages',
    'trg_note_pages_fts_update': 'note_pages',
    'trg_note_pages_fts_delete': 'note_pages',
    'trg_note_blocks_fts_insert': 'note_blocks',
    'trg_note_blocks_fts_update': 'note_blocks',
    'trg_note_blocks_fts_delete': 'note_blocks',
    'trg_note_links_fts_insert': 'note_links',
    'trg_note_links_fts_update': 'note_links',
    'trg_note_links_fts_delete': 'note_links',
    'trg_note_attachments_fts_insert': 'note_attachments',
    'trg_note_attachments_fts_update': 'note_attachments',
    'trg_note_attachments_fts_delete': 'note_attachments',
    'trg_note_pages_fts_batch_insert': 'note_pages',
    'trg_note_pages_fts_batch_update': 'note_pages',
    'trg_note_pages_fts_batch_delete': 'note_pages',
    'trg_note_blocks_fts_batch_insert': 'note_blocks',
    'trg_note_blocks_fts_batch_update': 'note_blocks',
    'trg_note_blocks_fts_batch_delete': 'note_blocks',
    'trg_note_links_fts_batch_insert': 'note_links',
    'trg_note_links_fts_batch_update': 'note_links',
    'trg_note_links_fts_batch_delete': 'note_links',
    'trg_note_attachments_fts_batch_insert': 'note_attachments',
    'trg_note_attachments_fts_batch_update': 'note_attachments',
    'trg_note_attachments_fts_batch_delete': 'note_attachments',
  };
  for (final entry in legacyTriggers.entries) {
    await db.execute(
      'CREATE TRIGGER ${entry.key} AFTER INSERT ON ${entry.value} '
      'BEGIN SELECT 1; END',
    );
  }
}

Future<bool> _tableExists(DatabaseExecutor db, String name) async {
  final rows = await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
    [name],
  );
  return rows.isNotEmpty;
}
