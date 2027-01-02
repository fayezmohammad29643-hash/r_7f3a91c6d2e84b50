import 'dart:convert';

import 'package:sqflite/sqflite.dart';

/// SQLite schema owned by the notes feature.
/// The application database version is managed by LocalUserDB.
class NotesSchema {
  NotesSchema._();

  static const String _defaultPropertiesJson =
      '{"version":1,"aliases":[],"properties":[],"tags":[]}';

  static Future<void> create(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_categories (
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
      CREATE TABLE IF NOT EXISTS note_pages (
        id TEXT PRIMARY KEY,
        category_id TEXT NOT NULL,
        title TEXT NOT NULL DEFAULT '',
        summary TEXT,
        properties_json TEXT NOT NULL DEFAULT '{"version":1,"aliases":[],"properties":[],"tags":[]}',
        content_md TEXT NOT NULL DEFAULT '',
        content_version INTEGER NOT NULL DEFAULT 1 CHECK (content_version >= 1),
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

    await _createAttachmentsTable(db);
    await _createLinksTable(db);
    await _createDerivedIndexTables(db);
    await _createRevisionsTable(db);
    await _createTemplatesTable(db);

    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_library_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await _createFileCleanupQueue(db);
    await _createCoreIndexes(db);
    await ensurePerformanceIndexes(db);
  }

  /// Converts a v9–v14 block-backed database to the Markdown-first schema.
  ///
  /// The app is pre-release. This migration preserves page/category Metadata
  /// and managed attachment files, but intentionally drops old Block bodies
  /// and Block revision bodies instead of introducing a competing text model.
  static Future<void> upgradeToMarkdownV1(DatabaseExecutor db) async {
    final tables = await _tableNames(db);
    if (!tables.contains('note_pages')) {
      throw StateError('Cannot migrate Notes: note_pages does not exist.');
    }

    final pageColumns = await _columnNames(db, 'note_pages');
    final attachmentColumns = tables.contains('note_attachments')
        ? await _columnNames(db, 'note_attachments')
        : <String>{};
    final revisionColumns = tables.contains('note_revisions')
        ? await _columnNames(db, 'note_revisions')
        : <String>{};
    final templateColumns = tables.contains('note_templates')
        ? await _columnNames(db, 'note_templates')
        : <String>{};

    final alreadyMarkdown =
        pageColumns.containsAll({
          'properties_json',
          'content_md',
          'content_version',
        }) &&
        !tables.contains('note_blocks') &&
        !attachmentColumns.contains('block_id') &&
        revisionColumns.contains('content_md') &&
        !revisionColumns.contains('blocks_json') &&
        templateColumns.contains('content_md') &&
        !templateColumns.contains('blocks_json');

    if (alreadyMarkdown) {
      await _createFileCleanupQueue(db);
      await _createDerivedIndexTables(db);
      await _createCoreIndexes(db);
      await ensurePerformanceIndexes(db);
      return;
    }

    await _dropLegacySearchArtifacts(db);

    if (!pageColumns.contains('properties_json')) {
      await db.execute(
        "ALTER TABLE note_pages ADD COLUMN properties_json TEXT NOT NULL DEFAULT '$_defaultPropertiesJson'",
      );
    }
    if (!pageColumns.contains('content_md')) {
      await db.execute(
        "ALTER TABLE note_pages ADD COLUMN content_md TEXT NOT NULL DEFAULT ''",
      );
    }
    if (!pageColumns.contains('content_version')) {
      await db.execute(
        'ALTER TABLE note_pages ADD COLUMN content_version INTEGER NOT NULL DEFAULT 1',
      );
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_library_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await _migrateAliasesAndProperties(db);
    await _rebuildAttachmentsWithoutBlockId(db);

    if (tables.contains('note_blocks')) {
      await db.execute('DROP TABLE note_blocks');
    }

    // Remaining link rows were projections of the discarded Block body.
    // Alias/property rows were migrated into page Metadata above.
    if (tables.contains('note_links')) {
      await db.delete('note_links');
    } else {
      await _createLinksTable(db);
    }

    await db.execute('DROP TABLE IF EXISTS note_revisions');
    await _createRevisionsTable(db);

    await _rebuildTemplatesWithMarkdown(db);

    if (tables.contains('note_sync_queue')) {
      await db.execute('DROP TABLE note_sync_queue');
    }
    if (tables.contains('note_search_index_batch')) {
      await db.delete('note_search_index_batch');
    }

    await _createFileCleanupQueue(db);
    await _createDerivedIndexTables(db);
    await _createCoreIndexes(db);
    await ensurePerformanceIndexes(db);
  }

  static Future<void> _migrateAliasesAndProperties(DatabaseExecutor db) async {
    final tables = await _tableNames(db);
    if (!tables.contains('note_links')) return;

    final pageRows = await db.query(
      'note_pages',
      columns: ['id', 'title', 'properties_json'],
    );
    final legacyRows = await db.query(
      'note_links',
      where: 'target_type IN (?, ?)',
      whereArgs: ['obsidian_alias', 'obsidian_property'],
      orderBy: 'created_at ASC, id ASC',
    );
    final rowsByPage = <String, List<Map<String, Object?>>>{};
    for (final row in legacyRows) {
      final pageId = row['page_id']?.toString() ?? '';
      if (pageId.isEmpty) continue;
      rowsByPage.putIfAbsent(pageId, () => []).add(row);
    }

    for (final page in pageRows) {
      final pageId = page['id']?.toString() ?? '';
      if (pageId.isEmpty) continue;

      final propertiesJson = _decodeJsonMap(page['properties_json']);
      final aliases = <String>[];
      final aliasKeys = <String>{};
      final titleKey = _normalizedKey(page['title']?.toString() ?? '');
      final rawAliases = propertiesJson['aliases'];
      if (rawAliases is List) {
        for (final value in rawAliases) {
          final alias = value.toString().trim();
          final key = _normalizedKey(alias);
          if (key.isNotEmpty && key != titleKey && aliasKeys.add(key)) {
            aliases.add(alias);
          }
        }
      }

      final propertyItems = <Map<String, dynamic>>[];
      final propertyKeys = <String>{};
      final rawProperties = propertiesJson['properties'];
      if (rawProperties is List) {
        for (final value in rawProperties.whereType<Map>()) {
          final item = value.map(
            (key, itemValue) => MapEntry(key.toString(), itemValue),
          );
          final key = item['key']?.toString().trim() ?? '';
          final normalized = _normalizedKey(key);
          if (normalized.isEmpty || propertyKeys.contains(normalized)) continue;
          final rawType = item['type']?.toString().toLowerCase() ?? 'text';
          const supportedTypes = {
            'text',
            'list',
            'number',
            'checkbox',
            'date',
            'datetime',
            'tags',
          };
          final type = supportedTypes.contains(rawType) ? rawType : 'text';
          final normalizedValue = _normalizePropertyValue(type, item['value']);
          if (normalizedValue == null) continue;
          propertyKeys.add(normalized);
          propertyItems.add({
            'key': key,
            'type': type,
            'value': normalizedValue,
          });
        }
      }

      for (final row in rowsByPage[pageId] ?? const []) {
        final targetType = row['target_type']?.toString() ?? '';
        final targetId = row['target_id']?.toString() ?? '';
        final metadata = _decodeJsonMap(row['metadata_json']);
        final label = metadata['label']?.toString().trim() ?? '';
        if (targetType == 'obsidian_alias') {
          final alias = label.isNotEmpty ? label : targetId;
          final key = _normalizedKey(alias);
          if (key.isNotEmpty && key != titleKey && aliasKeys.add(key)) {
            aliases.add(alias);
          }
          continue;
        }

        final propertyKey = label.isNotEmpty ? label : targetId;
        final normalized = _normalizedKey(propertyKey);
        final propertyValue = metadata['value'];
        if (normalized.isEmpty ||
            propertyValue == null ||
            propertyKeys.contains(normalized)) {
          continue;
        }
        final storedType =
            metadata['value_type']?.toString().toLowerCase() ?? 'text';
        const supportedTypes = {
          'text',
          'list',
          'number',
          'checkbox',
          'date',
          'datetime',
          'tags',
        };
        final type = supportedTypes.contains(storedType) ? storedType : 'text';
        final normalizedValue = _normalizePropertyValue(type, propertyValue);
        if (normalizedValue == null) continue;
        propertyKeys.add(normalized);
        propertyItems.add({
          'key': propertyKey,
          'type': type,
          'value': normalizedValue,
        });
      }

      propertiesJson
        ..['version'] = 1
        ..['aliases'] = aliases
        ..['properties'] = propertyItems
        ..['tags'] = propertiesJson['tags'] is List
            ? propertiesJson['tags']
            : <Object?>[];

      await db.update(
        'note_pages',
        {'properties_json': jsonEncode(propertiesJson)},
        where: 'id = ?',
        whereArgs: [pageId],
      );
    }
  }

  static Future<void> _rebuildAttachmentsWithoutBlockId(
    DatabaseExecutor db,
  ) async {
    final tables = await _tableNames(db);
    if (!tables.contains('note_attachments')) {
      await _createAttachmentsTable(db);
      return;
    }

    final columns = await _columnNames(db, 'note_attachments');
    if (!columns.contains('block_id')) return;

    final oldRows = await db.query('note_attachments');
    final pageRows = await db.query('note_pages', columns: ['id']);
    final pageIds = pageRows.map((row) => row['id']?.toString() ?? '').toSet();

    // Drop the child table first, while foreign keys are enabled. Re-create
    // it with only page ownership, then copy each valid page-owned row.
    await db.execute('DROP TABLE note_attachments');
    await _createAttachmentsTable(db);

    for (final row in oldRows) {
      final id = row['id']?.toString() ?? '';
      final pageId = row['page_id']?.toString() ?? '';
      if (id.isEmpty || !pageIds.contains(pageId)) continue;

      final createdAt =
          row['created_at']?.toString() ?? '1970-01-01T00:00:00.000Z';
      final localPath =
          row['local_path']?.toString() ??
          row['storage_path']?.toString() ??
          '';
      await db.insert('note_attachments', {
        'id': id,
        'page_id': pageId,
        'file_name': row['file_name']?.toString() ?? 'attachment',
        'mime_type': row['mime_type']?.toString(),
        'local_path': localPath,
        'size_bytes': row['size_bytes'] ?? row['file_size'],
        'checksum':
            row['checksum']?.toString() ?? row['content_hash']?.toString(),
        'created_at': createdAt,
        'updated_at': row['updated_at']?.toString() ?? createdAt,
        'deleted_at': row['deleted_at']?.toString(),
      });
    }
  }

  static Future<void> _rebuildTemplatesWithMarkdown(DatabaseExecutor db) async {
    final tables = await _tableNames(db);
    if (!tables.contains('note_templates')) {
      await _createTemplatesTable(db);
      return;
    }
    final columns = await _columnNames(db, 'note_templates');
    if (columns.contains('content_md') && !columns.contains('blocks_json')) {
      return;
    }

    final oldRows = await db.query('note_templates');
    await db.execute('DROP TABLE note_templates');
    await _createTemplatesTable(db);

    for (final row in oldRows) {
      final id = row['id']?.toString() ?? '';
      final name = row['name']?.toString() ?? '';
      if (id.isEmpty || name.isEmpty) continue;
      final createdAt =
          row['created_at']?.toString() ?? '1970-01-01T00:00:00.000Z';
      await db.insert('note_templates', {
        'id': id,
        'name': name,
        'title_template': row['title_template']?.toString() ?? '',
        'summary_template': row['summary_template']?.toString(),
        'content_md': '',
        'created_at': createdAt,
        'updated_at': row['updated_at']?.toString() ?? createdAt,
      });
    }
  }

  /// Drops only disposable search artifacts, never note/category/profile rows.
  static Future<void> _dropLegacySearchArtifacts(DatabaseExecutor db) async {
    const triggerNames = <String>[
      'trg_note_pages_fts_insert',
      'trg_note_pages_fts_update',
      'trg_note_pages_fts_delete',
      'trg_note_blocks_fts_insert',
      'trg_note_blocks_fts_update',
      'trg_note_blocks_fts_delete',
      'trg_note_links_fts_insert',
      'trg_note_links_fts_update',
      'trg_note_links_fts_delete',
      'trg_note_attachments_fts_insert',
      'trg_note_attachments_fts_update',
      'trg_note_attachments_fts_delete',
      'trg_note_pages_fts_batch_insert',
      'trg_note_pages_fts_batch_update',
      'trg_note_pages_fts_batch_delete',
      'trg_note_blocks_fts_batch_insert',
      'trg_note_blocks_fts_batch_update',
      'trg_note_blocks_fts_batch_delete',
      'trg_note_links_fts_batch_insert',
      'trg_note_links_fts_batch_update',
      'trg_note_links_fts_batch_delete',
      'trg_note_attachments_fts_batch_insert',
      'trg_note_attachments_fts_batch_update',
      'trg_note_attachments_fts_batch_delete',
    ];
    for (final name in triggerNames) {
      await db.execute('DROP TRIGGER IF EXISTS ' + name);
    }
    await db.execute('DROP TABLE IF EXISTS note_pages_fts');
    await db.execute('DROP INDEX IF EXISTS idx_note_blocks_page_order');
    await db.execute('DROP INDEX IF EXISTS idx_note_attachments_block');
    await db.execute('DROP INDEX IF EXISTS idx_note_links_alias_target_lookup');
  }

  static Future<void> _createAttachmentsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_attachments (
        id TEXT PRIMARY KEY,
        page_id TEXT NOT NULL,
        file_name TEXT NOT NULL,
        mime_type TEXT,
        local_path TEXT NOT NULL,
        size_bytes INTEGER,
        checksum TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT,
        FOREIGN KEY (page_id) REFERENCES note_pages(id) ON DELETE CASCADE
      )
    ''');
  }

  static Future<void> _createLinksTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_links (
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
  }

  /// Creates only rebuildable projections and their freshness metadata.
  /// Markdown remains the sole durable source for note content and references.
  static Future<void> ensureDerivedIndexSchema(DatabaseExecutor db) async {
    await _createDerivedIndexTables(db);
  }

  static Future<void> _createDerivedIndexTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_index_state (
        page_id TEXT NOT NULL,
        index_name TEXT NOT NULL CHECK (index_name IN ('search', 'references')),
        source_content_version INTEGER NOT NULL DEFAULT 0,
        indexed_at TEXT,
        status TEXT NOT NULL DEFAULT 'pending'
          CHECK (status IN ('pending', 'indexed')),
        last_error TEXT,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (page_id, index_name),
        FOREIGN KEY (page_id) REFERENCES note_pages(id) ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_index_retry_control (
        index_name TEXT PRIMARY KEY CHECK (index_name IN ('search')),
        consecutive_failures INTEGER NOT NULL DEFAULT 0
          CHECK (consecutive_failures >= 0),
        retry_after TEXT,
        last_error_code TEXT,
        last_failure_at TEXT,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_markdown_references (
        id TEXT PRIMARY KEY,
        source_page_id TEXT NOT NULL,
        source_content_version INTEGER NOT NULL,
        target_type TEXT NOT NULL,
        target_id TEXT NOT NULL DEFAULT '',
        uri TEXT NOT NULL DEFAULT '',
        label TEXT NOT NULL DEFAULT '',
        anchor_id TEXT NOT NULL DEFAULT '',
        is_embed INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL,
        source_start INTEGER NOT NULL,
        source_end INTEGER NOT NULL,
        metadata_json TEXT NOT NULL DEFAULT '{}',
        indexed_at TEXT NOT NULL,
        FOREIGN KEY (source_page_id) REFERENCES note_pages(id) ON DELETE CASCADE,
        UNIQUE (
          source_page_id,
          source_content_version,
          source_start,
          source_end,
          target_type
        )
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_markdown_references_target '
      'ON note_markdown_references(target_type, target_id, status, source_page_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_markdown_references_source '
      'ON note_markdown_references(source_page_id, source_content_version, source_start)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_index_state_status '
      'ON note_index_state(index_name, status, page_id)',
    );
  }

  static Future<void> _createRevisionsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_revisions (
        id TEXT PRIMARY KEY,
        page_id TEXT NOT NULL,
        revision_number INTEGER NOT NULL,
        content_md TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        FOREIGN KEY (page_id) REFERENCES note_pages(id) ON DELETE CASCADE,
        UNIQUE (page_id, revision_number)
      )
    ''');
  }

  static Future<void> _createTemplatesTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_templates (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        title_template TEXT NOT NULL DEFAULT '',
        summary_template TEXT,
        content_md TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
  }

  static Future<void> _createCoreIndexes(DatabaseExecutor db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_categories_order '
      'ON note_categories(archived_at, sort_order, name)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_pages_category '
      'ON note_pages(category_id, deleted_at, archived_at, is_pinned DESC, sort_order, updated_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_pages_entry_date '
      'ON note_pages(entry_date DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_pages_updated_at '
      'ON note_pages(updated_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_pages_favorites '
      'ON note_pages(is_favorite, archived_at, deleted_at, updated_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_pages_pinned '
      'ON note_pages(is_pinned, archived_at, deleted_at, updated_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_pages_archive_trash '
      'ON note_pages(archived_at, deleted_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_attachments_page '
      'ON note_attachments(page_id, deleted_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_links_page '
      'ON note_links(page_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_revisions_page_number '
      'ON note_revisions(page_id, revision_number DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_templates_updated '
      'ON note_templates(updated_at DESC, name COLLATE NOCASE)',
    );
  }

  static Future<void> ensurePerformanceIndexes(DatabaseExecutor db) async {
    final trashRows = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'index' AND name = 'idx_note_pages_trash'",
    );
    final trashSql = trashRows.isEmpty
        ? ''
        : (trashRows.first['sql']?.toString() ?? '').toLowerCase().replaceAll(
            RegExp(r'\s+'),
            ' ',
          );
    if (!trashSql.contains('where deleted_at is not null') ||
        !trashSql.contains('deleted_at desc, id asc')) {
      await db.execute('DROP INDEX IF EXISTS idx_note_pages_trash');
      await db.execute(
        'CREATE INDEX idx_note_pages_trash '
        'ON note_pages(deleted_at DESC, id ASC) '
        'WHERE deleted_at IS NOT NULL',
      );
    }

    try {
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_note_pages_active_title_lookup '
        'ON note_pages(LOWER(TRIM(title)), category_id) '
        'WHERE deleted_at IS NULL AND archived_at IS NULL',
      );
    } catch (_) {
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_note_pages_active_title_lookup '
        'ON note_pages(title COLLATE NOCASE, category_id) '
        'WHERE deleted_at IS NULL AND archived_at IS NULL',
      );
    }

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_links_target_lookup '
      'ON note_links(target_type, target_id, page_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_pages_archive_list '
      'ON note_pages(archived_at DESC, updated_at DESC, id) '
      'WHERE archived_at IS NOT NULL AND deleted_at IS NULL',
    );
    await db.execute('DROP INDEX IF EXISTS idx_note_blocks_page_order');
    await db.execute('DROP INDEX IF EXISTS idx_note_attachments_block');
    await db.execute('DROP INDEX IF EXISTS idx_note_links_alias_target_lookup');
  }

  static Future<void> _createFileCleanupQueue(DatabaseExecutor db) async {
    // Cleanup requests deliberately outlive page/attachment row deletion.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_file_cleanup_queue (
        id TEXT PRIMARY KEY,
        page_id TEXT,
        attachment_id TEXT,
        local_path TEXT NOT NULL,
        requested_at TEXT NOT NULL,
        attempt_count INTEGER NOT NULL DEFAULT 0,
        last_error TEXT
      )
    ''');
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_note_file_cleanup_path '
      'ON note_file_cleanup_queue(local_path)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_note_file_cleanup_requested '
      'ON note_file_cleanup_queue(requested_at, id)',
    );
  }

  static Future<Set<String>> _tableNames(DatabaseExecutor db) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    return rows.map((row) => row['name']?.toString() ?? '').toSet();
  }

  static Future<Set<String>> _columnNames(
    DatabaseExecutor db,
    String table,
  ) async {
    final rows = await db.rawQuery('PRAGMA table_info(' + table + ')');
    return rows.map((row) => row['name']?.toString() ?? '').toSet();
  }

  static Map<String, dynamic> _decodeJsonMap(Object? value) {
    if (value == null) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(value.toString());
      if (decoded is Map) {
        return decoded.map((key, item) => MapEntry(key.toString(), item));
      }
    } on FormatException {
      // Malformed legacy Metadata is ignored; the source body remains untouched.
    }
    return <String, dynamic>{};
  }

  static Object? _normalizePropertyValue(String type, Object? value) {
    if (value == null) return null;
    switch (type) {
      case 'text':
        final text = value.toString().trim();
        return text.isEmpty ? null : text;
      case 'list':
      case 'tags':
        final source = value is List
            ? value
            : value.toString().split(RegExp(r'[,\n]'));
        final items = source
            .map((item) => item.toString().trim())
            .where((item) => item.isNotEmpty)
            .toList(growable: false);
        return items.isEmpty ? null : items;
      case 'number':
        if (value is num) return value.isFinite ? value : null;
        final parsed = num.tryParse(value.toString().trim());
        return parsed != null && parsed.isFinite ? parsed : null;
      case 'checkbox':
        if (value is bool) return value;
        final text = value.toString().trim().toLowerCase();
        if (const {'true', '1', 'yes', 'on'}.contains(text)) return true;
        if (const {'false', '0', 'no', 'off'}.contains(text)) return false;
        return null;
      case 'date':
        final text = value.toString().trim();
        final parts = text.split('-');
        if (parts.length != 3 ||
            parts[0].length != 4 ||
            parts[1].length != 2 ||
            parts[2].length != 2 ||
            parts.any((part) => int.tryParse(part) == null)) {
          return null;
        }
        final date = DateTime.tryParse(text);
        if (date == null) return null;
        final year = date.year.toString().padLeft(4, '0');
        final month = date.month.toString().padLeft(2, '0');
        final day = date.day.toString().padLeft(2, '0');
        return year + '-' + month + '-' + day == text ? text : null;
      case 'datetime':
        final dateTime = DateTime.tryParse(value.toString());
        return dateTime?.toIso8601String();
      default:
        final text = value.toString().trim();
        return text.isEmpty ? null : text;
    }
  }

  static String _normalizedKey(String value) =>
      value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
}
