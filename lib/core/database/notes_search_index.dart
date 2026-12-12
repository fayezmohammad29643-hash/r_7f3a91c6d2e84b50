import 'package:sqflite/sqflite.dart';

import 'notes_schema.dart';
import '../../features/notes/services/note_log_service.dart';

/// Disposable FTS5 projection for Markdown-first note search.
///
/// The current body comes only from note_pages.content_md. Search indexing is
/// deliberately decoupled from note writes: triggers enqueue work, and failed
/// indexing leaves the canonical page untouched and the index pending.
class NotesSearchIndex {
  NotesSearchIndex._();

  // A failed incremental FTS mutation may indicate a damaged disposable
  // virtual table. Permit one source-based rebuild at a time; note_pages is
  // never dropped or rewritten by this recovery path.
  static bool _ftsRecoveryInProgress = false;
  static final Expando<bool> _ftsRecoveryAttempted = Expando<bool>(
    'notes-search-index-recovery-attempted',
  );
  static bool _ftsRebuildFailureLogged = false;
  static bool _ftsRecoveryFailureLogged = false;

  static const _directTriggerNames = <String>[
    'trg_note_pages_fts_insert',
    'trg_note_pages_fts_update',
    'trg_note_pages_fts_delete',
    'trg_note_alias_search_insert',
    'trg_note_alias_search_update',
    'trg_note_alias_search_delete',
    'trg_note_attachments_fts_insert',
    'trg_note_attachments_fts_update',
    'trg_note_attachments_fts_delete',
  ];

  static const _batchTriggerNames = <String>[
    'trg_note_pages_fts_batch_insert',
    'trg_note_pages_fts_batch_update',
    'trg_note_pages_fts_batch_delete',
    'trg_note_attachments_fts_batch_insert',
    'trg_note_attachments_fts_batch_update',
    'trg_note_attachments_fts_batch_delete',
  ];

  static Iterable<String> get _allTriggerNames sync* {
    yield* _directTriggerNames;
    yield* _batchTriggerNames;
  }

  static Future<T> withPageBatch<T>(
    DatabaseExecutor db,
    String pageId,
    Future<T> Function() action,
  ) async {
    await _ensureBatchTable(db);
    await db.insert('note_search_index_batch', {
      'page_id': pageId,
      'dirty': 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    try {
      final result = await action();
      final rows = await db.query(
        'note_search_index_batch',
        columns: ['dirty'],
        where: 'page_id = ?',
        whereArgs: [pageId],
        limit: 1,
      );
      final dirty =
          rows.isNotEmpty &&
          ((rows.single['dirty'] as num?)?.toInt() ?? 0) != 0;
      if (dirty) {
        // This method never propagates an FTS failure into the content write.
        await rebuildPage(db, pageId);
      }
      return result;
    } finally {
      await db.delete(
        'note_search_index_batch',
        where: 'page_id = ?',
        whereArgs: [pageId],
      );
    }
  }

  static Future<void> _ensureBatchTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_search_index_batch (
        page_id TEXT PRIMARY KEY,
        dirty INTEGER NOT NULL DEFAULT 0
      )
    ''');
    final columns = await db.rawQuery(
      'PRAGMA table_info(note_search_index_batch)',
    );
    if (!columns.any((column) => column['name']?.toString() == 'dirty')) {
      await db.execute(
        'ALTER TABLE note_search_index_batch '
        'ADD COLUMN dirty INTEGER NOT NULL DEFAULT 0',
      );
    }
  }

  static String _projectionSelect(String predicate) =>
      '''
      SELECT
        p.rowid,
        p.id,
        COALESCE(p.title, ''),
        COALESCE(p.summary, ''),
        COALESCE(p.content_md, '') || ' ' ||
        COALESCE(p.properties_json, '') || ' ' ||
        COALESCE((
          SELECT group_concat(
            target_id || ' ' || COALESCE(metadata_json, ''),
            ' '
          )
          FROM note_links
          WHERE page_id = p.id
            AND target_type IN ('obsidian_alias', 'obsidian_property')
        ), '') || ' ' ||
        COALESCE((
          SELECT group_concat(file_name || ' ' || COALESCE(mime_type, ''), ' ')
          FROM note_attachments
          WHERE page_id = p.id AND deleted_at IS NULL
        ), '')
      FROM note_pages p
      WHERE
      ''' +
      predicate;

  static Future<bool> _ftsTableExists(DatabaseExecutor db) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'note_pages_fts'",
    );
    return rows.isNotEmpty;
  }

  static Future<void> _ensureSearchStateRows(DatabaseExecutor db) async {
    final now = DateTime.now().toIso8601String();
    await db.rawInsert(
      '''
      INSERT OR IGNORE INTO note_index_state(
        page_id, index_name, source_content_version, indexed_at,
        status, last_error, updated_at
      )
      SELECT id, 'search', content_version, NULL, 'pending', NULL, ?
      FROM note_pages
      ''',
      [now],
    );
  }

  static Future<void> _markPending(
    DatabaseExecutor db,
    String pageId, {
    int? sourceVersion,
    String? errorCode,
  }) async {
    final rows = await db.query(
      'note_pages',
      columns: ['content_version'],
      where: 'id = ?',
      whereArgs: [pageId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    final version =
        sourceVersion ?? (rows.single['content_version'] as num?)?.toInt() ?? 1;
    final now = DateTime.now().toIso8601String();
    await db.insert('note_index_state', {
      'page_id': pageId,
      'index_name': 'search',
      'source_content_version': version,
      'indexed_at': null,
      'status': 'pending',
      'last_error': errorCode,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<bool> rebuildPage(DatabaseExecutor db, String pageId) async {
    try {
      if (db is Database) {
        return await db.transaction(
          (txn) => _rebuildPageInTransaction(txn, pageId),
        );
      }
      return await _rebuildPageInTransaction(db, pageId);
    } catch (error, stackTrace) {
      // A failed projection is disposable; canonical Markdown remains intact.
      // Record the first failure only so an unusable FTS table cannot flood
      // diagnostics once for every note during repository initialization.
      if (!_ftsRebuildFailureLogged) {
        _ftsRebuildFailureLogged = true;
        NoteLogService.instance.recordCaught(
          scope: 'notes.database.notes_search_index',
          event: 'search_index_rebuild_failed',
          level: 'error',
          message: 'Markdown search indexing failed; the disposable projection is pending.',
          error: error,
          stackTrace: stackTrace,
        );
      }

      // Recreate FTS only once per process. DDL must execute outside a
      // transaction: attempting DROP/CREATE from a nested recovery transaction
      // can fail while SQLite is unwinding the transaction that hit the FTS
      // error. Page rows are then rebuilt in independent transactions.
      if (db is Database &&
          _ftsRecoveryAttempted[db] != true &&
          !_ftsRecoveryInProgress) {
        _ftsRecoveryAttempted[db] = true;
        _ftsRecoveryInProgress = true;
        var recovered = false;
        try {
          recovered = await _recreateAndRebuildFromSource(db);
        } catch (recoveryError, recoveryStackTrace) {
          if (!_ftsRecoveryFailureLogged) {
            _ftsRecoveryFailureLogged = true;
            NoteLogService.instance.recordCaught(
              scope: 'notes.database.notes_search_index',
              event: 'search_index_recovery_failed',
              level: 'error',
              message: 'The one-time disposable Markdown search index recovery failed.',
              error: recoveryError,
              stackTrace: recoveryStackTrace,
            );
          }
        } finally {
          _ftsRecoveryInProgress = false;
        }
        if (recovered) {
          // A successful repair restores normal retry behavior should a
          // separate projection corruption occur later in this DB lifetime.
          _ftsRecoveryAttempted[db] = false;
          NoteLogService.instance.log(
            level: 'warning',
            scope: 'notes.database.notes_search_index',
            event: 'search_index_recovered',
            message: 'The disposable search index was recreated from canonical note data.',
          );
          return true;
        }
      }

      try {
        await _markPending(db, pageId, errorCode: error.runtimeType.toString());
      } catch (_) {
        // A broken disposable index must never replace or invalidate Markdown.
      }
      return false;
    }
  }

  /// Executes only inside one SQLite transaction. The index snapshot and its
  /// indexed version therefore commit atomically against concurrent note writes.
  static Future<bool> _rebuildPageInTransaction(
    DatabaseExecutor db,
    String pageId,
  ) async {
    final pageRows = await db.query(
      'note_pages',
      columns: ['content_version'],
      where: 'id = ?',
      whereArgs: [pageId],
      limit: 1,
    );
    if (pageRows.isEmpty) {
      if (await _ftsTableExists(db)) {
        await db.delete(
          'note_pages_fts',
          where: 'page_id = ?',
          whereArgs: [pageId],
        );
      }
      return true;
    }

    if (!await _ftsTableExists(db)) {
      await _markPending(db, pageId, errorCode: 'fts5_unavailable');
      return false;
    }

    final sourceVersion =
        (pageRows.single['content_version'] as num?)?.toInt() ?? 1;
    await db.delete(
      'note_pages_fts',
      where: 'page_id = ?',
      whereArgs: [pageId],
    );
    await db.rawInsert(
      'INSERT INTO note_pages_fts(rowid, page_id, title, summary, body) ' +
          _projectionSelect('p.id = ?'),
      [pageId],
    );

    final now = DateTime.now().toIso8601String();
    await db.insert('note_index_state', {
      'page_id': pageId,
      'index_name': 'search',
      'source_content_version': sourceVersion,
      'indexed_at': now,
      'status': 'indexed',
      'last_error': null,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    return true;
  }

  /// Recreates the disposable FTS5 table and rebuilds every row from
  /// note_pages. This is intentionally independent of note content writes.
  static Future<bool> _recreateAndRebuildFromSource(DatabaseExecutor db) async {
    // DROP/CREATE is intentionally run directly on the database, outside a
    // transaction. A transaction that just failed while mutating FTS5 may
    // still be unwinding and can reject nested DDL.
    if (db is! Database) return false;

    await db.execute('DROP TABLE IF EXISTS note_pages_fts');
    await db.execute('''
      CREATE VIRTUAL TABLE note_pages_fts USING fts5(
        page_id UNINDEXED,
        title,
        summary,
        body,
        tokenize = 'unicode61 remove_diacritics 2'
      )
    ''');
    await _ensureSearchStateRows(db);
    await db.update(
      'note_index_state',
      {
        'status': 'pending',
        'indexed_at': null,
        'last_error': 'fts_recreated',
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'index_name = ?',
      whereArgs: ['search'],
    );

    final pages = await db.query(
      'note_pages',
      columns: ['id'],
      orderBy: 'id ASC',
    );
    var allIndexed = true;
    for (final row in pages) {
      final id = row['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final indexed = await db.transaction(
        (transaction) => _rebuildPageInTransaction(transaction, id),
      );
      if (!indexed) allIndexed = false;
    }
    return allIndexed;
  }

  static Future<bool> rebuildAllPages(DatabaseExecutor db) async {
    try {
      if (!await _ftsTableExists(db)) return false;
      await _ensureSearchStateRows(db);
      await db.update(
        'note_index_state',
        {
          'status': 'pending',
          'indexed_at': null,
          'last_error': null,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'index_name = ?',
        whereArgs: ['search'],
      );
      await db.delete('note_pages_fts');
      final rows = await db.query(
        'note_pages',
        columns: ['id'],
        orderBy: 'id ASC',
      );
      var allIndexed = true;
      for (final row in rows) {
        final pageId = row['id']?.toString() ?? '';
        if (pageId.isEmpty) continue;
        if (!await rebuildPage(db, pageId)) allIndexed = false;
      }
      return allIndexed;
    } catch (_) {
      return false;
    }
  }

  static Future<int> rebuildPending(Database db, {int limit = 1000}) async {
    try {
      if (!await _ftsTableExists(db)) {
        // Retry creation on platforms where FTS5 became available after the
        // initial database open. ensure() performs one full rebuild on create.
        if (!await ensure(db) || !await _ftsTableExists(db)) return 0;
      }
      await _ensureSearchStateRows(db);
      final rows = await db.rawQuery(
        '''
        SELECT p.id
        FROM note_pages p
        LEFT JOIN note_index_state s
          ON s.page_id = p.id AND s.index_name = 'search'
        WHERE s.page_id IS NULL
           OR s.status != 'indexed'
           OR s.source_content_version != p.content_version
        ORDER BY p.updated_at ASC, p.id ASC
        LIMIT ?
        ''',
        [limit.clamp(1, 1000000).toInt()],
      );
      var indexed = 0;
      for (final row in rows) {
        final pageId = row['id']?.toString() ?? '';
        if (pageId.isNotEmpty && await rebuildPage(db, pageId)) indexed++;
      }
      return indexed;
    } catch (_) {
      return 0;
    }
  }

  static Future<bool> isFullyCurrent(DatabaseExecutor db) async {
    try {
      if (!await _ftsTableExists(db)) return false;
      final rows = await db.rawQuery('''
        SELECT COUNT(*) AS stale_count
        FROM note_pages p
        LEFT JOIN note_index_state s
          ON s.page_id = p.id AND s.index_name = 'search'
        WHERE s.page_id IS NULL
           OR s.status != 'indexed'
           OR s.source_content_version != p.content_version
        ''');
      return ((rows.single['stale_count'] as num?)?.toInt() ?? 0) == 0;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _createPendingTriggers(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TRIGGER trg_note_pages_fts_insert
      AFTER INSERT ON note_pages
      BEGIN
        INSERT OR REPLACE INTO note_index_state(
          page_id, index_name, source_content_version, indexed_at,
          status, last_error, updated_at
        ) VALUES (
          new.id, 'search', new.content_version, NULL, 'pending', NULL,
          strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        );
      END
    ''');
    await db.execute('''
      CREATE TRIGGER trg_note_pages_fts_update
      AFTER UPDATE OF title, summary, content_md, properties_json ON note_pages
      WHEN old.title IS NOT new.title
        OR old.summary IS NOT new.summary
        OR old.content_md IS NOT new.content_md
        OR old.properties_json IS NOT new.properties_json
      BEGIN
        INSERT OR REPLACE INTO note_index_state(
          page_id, index_name, source_content_version, indexed_at,
          status, last_error, updated_at
        ) VALUES (
          new.id, 'search', new.content_version, NULL, 'pending', NULL,
          strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        );
      END
    ''');
    await db.execute('''
      CREATE TRIGGER trg_note_pages_fts_delete
      AFTER DELETE ON note_pages
      BEGIN
        DELETE FROM note_pages_fts WHERE page_id = old.id;
        DELETE FROM note_index_state
        WHERE page_id = old.id AND index_name = 'search';
      END
    ''');
    await db.execute('''
      CREATE TRIGGER trg_note_alias_search_insert
      AFTER INSERT ON note_links
      WHEN new.target_type IN ('obsidian_alias', 'obsidian_property')
      BEGIN
        INSERT OR REPLACE INTO note_index_state(
          page_id, index_name, source_content_version, indexed_at,
          status, last_error, updated_at
        )
        SELECT new.page_id, 'search', p.content_version, NULL, 'pending', NULL,
               strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        FROM note_pages p WHERE p.id = new.page_id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER trg_note_alias_search_update
      AFTER UPDATE OF page_id, target_type, target_id, metadata_json ON note_links
      WHEN old.target_type IN ('obsidian_alias', 'obsidian_property')
        OR new.target_type IN ('obsidian_alias', 'obsidian_property')
      BEGIN
        INSERT OR REPLACE INTO note_index_state(
          page_id, index_name, source_content_version, indexed_at,
          status, last_error, updated_at
        )
        SELECT old.page_id, 'search', p.content_version, NULL, 'pending', NULL,
               strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        FROM note_pages p WHERE p.id = old.page_id;
        INSERT OR REPLACE INTO note_index_state(
          page_id, index_name, source_content_version, indexed_at,
          status, last_error, updated_at
        )
        SELECT new.page_id, 'search', p.content_version, NULL, 'pending', NULL,
               strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        FROM note_pages p WHERE p.id = new.page_id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER trg_note_alias_search_delete
      AFTER DELETE ON note_links
      WHEN old.target_type IN ('obsidian_alias', 'obsidian_property')
      BEGIN
        INSERT OR REPLACE INTO note_index_state(
          page_id, index_name, source_content_version, indexed_at,
          status, last_error, updated_at
        )
        SELECT old.page_id, 'search', p.content_version, NULL, 'pending', NULL,
               strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        FROM note_pages p WHERE p.id = old.page_id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER trg_note_attachments_fts_insert
      AFTER INSERT ON note_attachments
      BEGIN
        INSERT OR REPLACE INTO note_index_state(
          page_id, index_name, source_content_version, indexed_at,
          status, last_error, updated_at
        )
        SELECT new.page_id, 'search', p.content_version, NULL, 'pending', NULL,
               strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        FROM note_pages p WHERE p.id = new.page_id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER trg_note_attachments_fts_update
      AFTER UPDATE OF page_id, file_name, mime_type, deleted_at ON note_attachments
      WHEN old.page_id IS NOT new.page_id
        OR old.file_name IS NOT new.file_name
        OR old.mime_type IS NOT new.mime_type
        OR old.deleted_at IS NOT new.deleted_at
      BEGIN
        INSERT OR REPLACE INTO note_index_state(
          page_id, index_name, source_content_version, indexed_at,
          status, last_error, updated_at
        )
        SELECT old.page_id, 'search', p.content_version, NULL, 'pending', NULL,
               strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        FROM note_pages p WHERE p.id = old.page_id;
        INSERT OR REPLACE INTO note_index_state(
          page_id, index_name, source_content_version, indexed_at,
          status, last_error, updated_at
        )
        SELECT new.page_id, 'search', p.content_version, NULL, 'pending', NULL,
               strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        FROM note_pages p WHERE p.id = new.page_id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER trg_note_attachments_fts_delete
      AFTER DELETE ON note_attachments
      BEGIN
        INSERT OR REPLACE INTO note_index_state(
          page_id, index_name, source_content_version, indexed_at,
          status, last_error, updated_at
        )
        SELECT old.page_id, 'search', p.content_version, NULL, 'pending', NULL,
               strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        FROM note_pages p WHERE p.id = old.page_id;
      END
    ''');
  }

  static Future<void> _createBatchDirtyTriggers(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TRIGGER trg_note_pages_fts_batch_insert
      AFTER INSERT ON note_pages
      BEGIN
        UPDATE note_search_index_batch SET dirty = 1 WHERE page_id = new.id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER trg_note_pages_fts_batch_update
      AFTER UPDATE OF title, summary, content_md, properties_json ON note_pages
      WHEN old.title IS NOT new.title
        OR old.summary IS NOT new.summary
        OR old.content_md IS NOT new.content_md
        OR old.properties_json IS NOT new.properties_json
      BEGIN
        UPDATE note_search_index_batch SET dirty = 1
        WHERE page_id = old.id OR page_id = new.id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER trg_note_pages_fts_batch_delete
      AFTER DELETE ON note_pages
      BEGIN
        UPDATE note_search_index_batch SET dirty = 1 WHERE page_id = old.id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER trg_note_attachments_fts_batch_insert
      AFTER INSERT ON note_attachments
      BEGIN
        UPDATE note_search_index_batch SET dirty = 1 WHERE page_id = new.page_id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER trg_note_attachments_fts_batch_update
      AFTER UPDATE OF page_id, file_name, mime_type, deleted_at ON note_attachments
      WHEN old.page_id IS NOT new.page_id
        OR old.file_name IS NOT new.file_name
        OR old.mime_type IS NOT new.mime_type
        OR old.deleted_at IS NOT new.deleted_at
      BEGIN
        UPDATE note_search_index_batch SET dirty = 1
        WHERE page_id = old.page_id OR page_id = new.page_id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER trg_note_attachments_fts_batch_delete
      AFTER DELETE ON note_attachments
      BEGIN
        UPDATE note_search_index_batch SET dirty = 1 WHERE page_id = old.page_id;
      END
    ''');
  }

  static Future<bool> ensure(DatabaseExecutor db) async {
    try {
      await NotesSearchIndex._ensureBatchTable(db);
      await NotesSchema.ensureDerivedIndexSchema(db);
      final existed = await _ftsTableExists(db);
      await db.execute('''
        CREATE VIRTUAL TABLE IF NOT EXISTS note_pages_fts USING fts5(
          page_id UNINDEXED,
          title,
          summary,
          body,
          tokenize = 'unicode61 remove_diacritics 2'
        )
      ''');
      for (final name in _allTriggerNames) {
        await db.execute('DROP TRIGGER IF EXISTS ' + name);
      }
      await _createPendingTriggers(db);
      await _createBatchDirtyTriggers(db);
      await _ensureSearchStateRows(db);
      if (!existed) {
        await rebuildAllPages(db);
      } else if (db is Database) {
        await rebuildPending(db);
      }
      return true;
    } catch (_) {
      try {
        for (final name in _allTriggerNames) {
          await db.execute('DROP TRIGGER IF EXISTS ' + name);
        }
        await db.execute('DROP TABLE IF EXISTS note_pages_fts');
        await _ensureSearchStateRows(db);
        final pages = await db.query('note_pages', columns: ['id']);
        for (final row in pages) {
          final id = row['id']?.toString() ?? '';
          if (id.isNotEmpty) {
            await _markPending(db, id, errorCode: 'fts5_unavailable');
          }
        }
      } catch (_) {
        // Canonical note data remains independent from the disposable index.
      }
      return false;
    }
  }
}
