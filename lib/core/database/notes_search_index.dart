import 'package:flutter/foundation.dart';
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

  static const Duration _initialRetryDelay = Duration(seconds: 30);
  static const Duration _maximumRetryDelay = Duration(minutes: 15);
  static bool _runtimeDiagnosticsLogged = false;
  static int _memoryRetryFailures = 0;
  static DateTime? _memoryRetryAfter;

  /// Re-probes FTS5 after switching from Android's system SQLite to the
  /// bundled sqlite3 engine. Old app versions persisted a circuit marker when
  /// the platform module was missing; clear it only after a real temp-table
  /// probe succeeds. The main database schema and note source are untouched.
  static Future<bool> resetFts5CapabilityCircuitIfAvailable(
    DatabaseExecutor db,
  ) async {
    try {
      final rows = await db.query(
        'note_index_retry_control',
        columns: ['last_error_code'],
        where: 'index_name = ?',
        whereArgs: ['search'],
        limit: 1,
      );
      if (rows.isEmpty) return false;
      final errorCode = rows.single['last_error_code']?.toString();
      if (!const {
        'fts5_module_missing',
        'fts5_unavailable',
        // Previous releases persisted only SQLite's primary error family.
        'sqlite_error',
      }.contains(errorCode)) {
        return false;
      }

      await db.execute(
        'CREATE VIRTUAL TABLE temp.observant_fts5_capability_probe USING fts5(value)',
      );
      await db.execute('DROP TABLE temp.observant_fts5_capability_probe');
      await _clearRetryControl(db);
      return true;
    } catch (_) {
      // Keep the circuit open when FTS5 is still unavailable.
      return false;
    }
  }

  @visibleForTesting
  static void resetRetryBackoffForTesting() {
    _memoryRetryFailures = 0;
    _memoryRetryAfter = null;
  }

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
    Future<T> Function() action, {
    int? parentTraceId,
  }) async {
    final batchSpan = NoteLogService.instance.beginSpan(
      scope: 'notes.database.notes_search_index',
      operation: 'notes_search_index_page_batch',
      parentTraceId: parentTraceId,
    );
    var searchIndexRebuilt = false;
    try {
      await _ensureBatchTable(db);
      await db.insert('note_search_index_batch', {
        'page_id': pageId,
        'dirty': 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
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
        final rebuildSpan = NoteLogService.instance.beginSpan(
          scope: 'notes.database.notes_search_index',
          operation: 'notes_search_index_rebuild_page',
          parentTraceId: batchSpan.traceId,
        );
        try {
          searchIndexRebuilt = await rebuildPage(db, pageId);
          rebuildSpan.succeed(
            metadata: {'search_index_rebuilt': searchIndexRebuilt},
          );
        } catch (error, stackTrace) {
          rebuildSpan.fail(error, stackTrace);
          rethrow;
        }
      }
      batchSpan.succeed(
        metadata: {'search_index_rebuilt': searchIndexRebuilt},
      );
      return result;
    } catch (error, stackTrace) {
      batchSpan.fail(error, stackTrace);
      rethrow;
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

  static const Set<String> _expectedFtsColumns = <String>{
    'page_id',
    'title',
    'summary',
    'body',
  };

  static const Set<String> _expectedFtsShadowTables = <String>{
    'note_pages_fts_data',
    'note_pages_fts_idx',
    'note_pages_fts_content',
    'note_pages_fts_docsize',
    'note_pages_fts_config',
  };

  static Future<bool> _ftsTableExists(DatabaseExecutor db) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'note_pages_fts'",
    );
    return rows.isNotEmpty;
  }

  /// A table with the expected name may still be a legacy or incompatible
  /// projection. Validate the FTS5 module and the public columns before using it.
  static Future<bool> _ftsColumnsAreValid(DatabaseExecutor db) async {
    final definitions = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?",
      ['note_pages_fts'],
    );
    if (definitions.isEmpty) return false;
    final sql = definitions.single['sql']?.toString().toLowerCase() ?? '';
    if (!sql.contains('using fts5')) return false;

    final columns = await db.rawQuery('PRAGMA table_info(note_pages_fts)');
    final names = columns
        .map((column) => column['name']?.toString() ?? '')
        .where((name) => name.isNotEmpty)
        .toSet();
    return _expectedFtsColumns.every(names.contains);
  }

  /// Returns only allowlisted schema facts and aggregate counts. No SQL,
  /// page identifiers, Markdown, or unfiltered SQLite messages are logged.
  static Future<Map<String, Object?>> _ftsSchemaDiagnostics(
    DatabaseExecutor db,
  ) async {
    final result = <String, Object?>{};
    var exists = false;
    try {
      exists = await _ftsTableExists(db);
      result['fts_table_exists'] = exists;
    } catch (_) {
      return result;
    }
    if (!exists) {
      result['fts_columns_valid'] = false;
      result['fts_shadow_tables_present'] = false;
      return result;
    }

    try {
      result['fts_columns_valid'] = await _ftsColumnsAreValid(db);
    } catch (_) {
      // Continue with independent diagnostics if schema inspection fails.
    }
    try {
      final rows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final names = rows
          .map((row) => row['name']?.toString() ?? '')
          .toSet();
      result['fts_shadow_tables_present'] =
          _expectedFtsShadowTables.every(names.contains);
    } catch (_) {
      // Shadow-table inspection is best-effort.
    }
    try {
      final names = _allTriggerNames.toList(growable: false);
      final placeholders = List<String>.filled(names.length, '?').join(', ');
      final rows = await db.rawQuery(
        "SELECT name FROM sqlite_master "
        "WHERE type = 'trigger' AND name IN ($placeholders)",
        names,
      );
      result['fts_trigger_count'] = rows.length;
    } catch (_) {
      // Trigger counts are supplementary only.
    }

    Future<void> addCount(String key, String query) async {
      try {
        final rows = await db.rawQuery(query);
        if (rows.isNotEmpty) {
          result[key] = (rows.single['value'] as num?)?.toInt() ?? 0;
        }
      } catch (_) {
        // A broken index must not hide the original error event.
      }
    }

    await addCount(
      'fts_row_count',
      'SELECT COUNT(*) AS value FROM note_pages_fts',
    );
    await addCount(
      'fts_page_count',
      'SELECT COUNT(*) AS value FROM note_pages',
    );
    await addCount(
      'fts_pending_page_count',
      "SELECT COUNT(*) AS value FROM note_index_state "
          "WHERE index_name = 'search' AND status != 'indexed'",
    );
    await addCount(
      'fts_stale_page_count',
      '''
      SELECT COUNT(*) AS value
      FROM note_pages p
      LEFT JOIN note_index_state s
        ON s.page_id = p.id AND s.index_name = 'search'
      WHERE s.page_id IS NULL
         OR s.status != 'indexed'
         OR s.source_content_version != p.content_version
      ''',
    );
    return result;
  }

  @visibleForTesting
  static Map<String, Object?> sqliteFailureDetailsForTesting(Object error) =>
      _sqliteFailureDetails(error);

  @visibleForTesting
  static Future<Map<String, Object?>> ftsSchemaDiagnosticsForTesting(
    DatabaseExecutor db,
  ) =>
      _ftsSchemaDiagnostics(db);

  static int _retryDelaySeconds(int failureCount) {
    return switch (failureCount) {
      <= 1 => _initialRetryDelay.inSeconds,
      2 => 60,
      3 => 120,
      4 => 240,
      5 => 480,
      _ => _maximumRetryDelay.inSeconds,
    };
  }

  static Future<bool> _isRetryBackoffActive(DatabaseExecutor db) async {
    final now = DateTime.now().toUtc();
    final memoryDeadline = _memoryRetryAfter;
    bool memoryFallbackIsActive() =>
        memoryDeadline != null && now.isBefore(memoryDeadline);

    try {
      final rows = await db.query(
        'note_index_retry_control',
        columns: ['retry_after', 'last_error_code'],
        where: 'index_name = ?',
        whereArgs: ['search'],
        limit: 1,
      );
      if (rows.isEmpty) return memoryFallbackIsActive();
      // Missing FTS5 is a runtime capability limitation, not a transient
      // indexing failure. Persist a circuit-open marker and use literal search
      // until an explicit capability reset or database rebuild occurs.
      if (rows.single['last_error_code'] == 'fts5_module_missing') return true;
      final value = rows.single['retry_after']?.toString();
      if (value == null || value.isEmpty) return memoryFallbackIsActive();
      final retryAfter = DateTime.tryParse(value);
      return retryAfter == null
          ? memoryFallbackIsActive()
          : now.isBefore(retryAfter);
    } catch (_) {
      // The in-memory deadline is a fallback only when SQLite cannot read
      // the persistent retry-control row.
      return memoryFallbackIsActive();
    }
  }

  static Future<Map<String, int>> _scheduleRetry(
    DatabaseExecutor db, {
    required String errorCode,
  }) async {
    var previous = _memoryRetryFailures;
    try {
      final rows = await db.query(
        'note_index_retry_control',
        columns: ['consecutive_failures'],
        where: 'index_name = ?',
        whereArgs: ['search'],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        final stored =
            (rows.single['consecutive_failures'] as num?)?.toInt() ?? 0;
        if (stored > previous) previous = stored;
      }
    } catch (_) {
      // Use the process-local counter as a safe fallback.
    }

    final attempt = previous + 1;
    final delaySeconds = _retryDelaySeconds(attempt);
    final now = DateTime.now().toUtc();
    final retryAfter = now.add(Duration(seconds: delaySeconds));

    // Set this before writing SQLite: even a failed transaction cannot trigger
    // a tight retry loop in the current process.
    _memoryRetryFailures = attempt;
    _memoryRetryAfter = retryAfter;

    await db.insert(
      'note_index_retry_control',
      {
        'index_name': 'search',
        'consecutive_failures': attempt,
        'retry_after': retryAfter.toIso8601String(),
        'last_error_code': errorCode,
        'last_failure_at': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return {
      'retry_attempt': attempt,
      'retry_delay_ms': delaySeconds * 1000,
    };
  }

  static Future<void> _clearRetryControl(DatabaseExecutor db) async {
    _memoryRetryFailures = 0;
    _memoryRetryAfter = null;
    await db.delete(
      'note_index_retry_control',
      where: 'index_name = ?',
      whereArgs: ['search'],
    );
  }

  static String _sqliteErrorFamily(int primaryCode) {
    return switch (primaryCode) {
      1 => 'sqlite_error',
      2 => 'sqlite_internal',
      3 => 'sqlite_permission',
      4 => 'sqlite_abort',
      5 => 'busy',
      6 => 'locked',
      7 => 'out_of_memory',
      8 => 'read_only',
      9 => 'interrupted',
      10 => 'io_error',
      11 => 'corrupt',
      12 => 'not_found',
      13 => 'full',
      14 => 'cannot_open',
      15 => 'protocol',
      16 => 'empty',
      17 => 'schema_changed',
      18 => 'too_big',
      19 => 'constraint',
      20 => 'type_mismatch',
      21 => 'misuse',
      22 => 'no_large_file_support',
      23 => 'authorization',
      24 => 'format',
      25 => 'range',
      26 => 'not_a_database',
      _ => 'unknown',
    };
  }

  /// Converts sqflite's formatted exception into a fixed safe classification.
  /// The formatted message itself is never persisted because it can contain SQL.
  static String _sqliteMessageClass(Object error) {
    if (error is! DatabaseException) return 'unavailable';
    final message = error.toString().toLowerCase();

    if (message.contains('no such module') && message.contains('fts5')) {
      return 'fts5_module_missing';
    }
    if (message.contains('no such column')) return 'no_such_column';
    if (message.contains('no such table')) return 'no_such_table';
    if (message.contains('no such function')) return 'no_such_function';
    if (message.contains('no such module')) return 'no_such_module';
    if (message.contains('database table is locked') ||
        message.contains('database is locked') ||
        message.contains('database schema is locked')) {
      return 'database_locked';
    }
    if (message.contains('database disk image is malformed') ||
        message.contains('malformed database schema')) {
      return 'database_malformed';
    }
    if (message.contains('readonly database') ||
        message.contains('read-only database')) {
      return 'database_read_only';
    }
    if (message.contains('database or disk is full') ||
        message.contains('disk is full')) {
      return 'disk_full';
    }
    if (message.contains('fts5') &&
        (message.contains('delete') ||
            message.contains('corrupt') ||
            message.contains('malformed'))) {
      return 'fts5_operation_error';
    }
    if (message.contains('syntax error')) return 'syntax_error';
    if (message.contains('constraint failed')) return 'constraint_failed';
    if (message.contains('sql logic error')) return 'sql_logic_error';
    return 'other_sqlite_error';
  }

  static Map<String, Object?> _sqliteFailureDetails(Object error) {
    if (error is! DatabaseException) {
      return const {'sqlite_error_family': 'non_sqlite_exception'};
    }
    final detail = _sqliteMessageClass(error);
    try {
      final resultCode = error.getResultCode();
      if (resultCode == null) {
        return {
          'sqlite_error_family': 'sqlite_code_unavailable',
          'sqlite_error_detail': detail,
        };
      }
      final primaryCode = resultCode & 0xff;
      return {
        'sqlite_result_code': resultCode,
        'sqlite_primary_code': primaryCode,
        'sqlite_error_family': _sqliteErrorFamily(primaryCode),
        'sqlite_error_detail': detail,
      };
    } catch (_) {
      return {
        'sqlite_error_family': 'sqlite_code_unavailable',
        'sqlite_error_detail': detail,
      };
    }
  }

  static void _logRetryScheduled({
    required Map<String, int> retry,
    required String errorCode,
    required String stage,
  }) {
    NoteLogService.instance.log(
      level: 'warning',
      scope: 'notes.database.notes_search_index',
      event: 'search_index_retry_scheduled',
      metadata: {
        'sqlite_error_family': errorCode,
        'sqlite_operation_stage': stage,
        'retry_attempt': retry['retry_attempt']!,
        'retry_delay_ms': retry['retry_delay_ms']!,
      },
    );
  }

  static Future<void> _logRuntimeCapabilities(DatabaseExecutor db) async {
    if (_runtimeDiagnosticsLogged) return;
    _runtimeDiagnosticsLogged = true;
    try {
      final versionRows = await db.rawQuery(
        'SELECT sqlite_version() AS sqlite_version',
      );
      final version = versionRows.isEmpty
          ? null
          : versionRows.single['sqlite_version']?.toString();
      final compileOptions = await db.rawQuery('PRAGMA compile_options');
      final fts5Reported = compileOptions.any((row) =>
          row.values.any((value) =>
              value?.toString().toUpperCase().contains('FTS5') == true));
      NoteLogService.instance.log(
        level: 'info',
        scope: 'notes.database.notes_search_index',
        event: 'search_index_runtime_info',
        metadata: {
          if (version != null) 'sqlite_version': version,
          'sqlite_fts5_compile_option_present': fts5Reported,
          'fts_table_exists': await _ftsTableExists(db),
        },
      );
    } catch (_) {
      // Runtime capability diagnostics must never affect database startup.
    }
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
    var stage = 'begin_transaction';
    try {
      if (await _isRetryBackoffActive(db)) return false;

      final bool indexed;
      if (db is Database) {
        indexed = await db.transaction(
          (txn) => _rebuildPageInTransaction(
            txn,
            pageId,
            setStage: (value) => stage = value,
          ),
        );
      } else {
        indexed = await _rebuildPageInTransaction(
          db,
          pageId,
          setStage: (value) => stage = value,
        );
      }

      if (!indexed && stage == 'fts_table_unavailable') {
        final retry = await _scheduleRetry(
          db,
          errorCode: 'fts5_unavailable',
        );
        _logRetryScheduled(
          retry: retry,
          errorCode: 'fts5_unavailable',
          stage: stage,
        );
      }
      return indexed;
    } catch (error, stackTrace) {
      final sqliteDetails = _sqliteFailureDetails(error);
      final errorCode =
          sqliteDetails['sqlite_error_detail']?.toString() ??
          sqliteDetails['sqlite_error_family']?.toString() ??
          'unknown';

      try {
        await _markPending(db, pageId, errorCode: errorCode);
      } catch (_) {
        // The canonical Markdown row remains authoritative even if this
        // disposable-index status write also fails.
      }

      Map<String, int>? retry;
      try {
        retry = await _scheduleRetry(db, errorCode: errorCode);
        _logRetryScheduled(
          retry: retry,
          errorCode: errorCode,
          stage: stage,
        );
      } catch (retryError, retryStackTrace) {
        final retryDetails = _sqliteFailureDetails(retryError);
        NoteLogService.instance.recordCaught(
          scope: 'notes.database.notes_search_index',
          event: 'search_index_retry_persist_failed',
          level: 'warning',
          error: retryError,
          stackTrace: retryStackTrace,
          metadata: {
            ...retryDetails,
            'sqlite_operation_stage': 'persist_retry_control',
          },
        );
      }

      NoteLogService.instance.recordCaught(
        scope: 'notes.database.notes_search_index',
        event: 'search_index_rebuild_failed',
        level: 'error',
        error: error,
        stackTrace: stackTrace,
        metadata: {
          ...sqliteDetails,
          ...(await _ftsSchemaDiagnostics(db)),
          'sqlite_operation_stage': stage,
        },
      );
      return false;
    }
  }

  /// Executes only inside one SQLite transaction. The index snapshot and its
  /// indexed version therefore commit atomically against concurrent note writes.
  static Future<bool> _rebuildPageInTransaction(
    DatabaseExecutor db,
    String pageId, {
    required void Function(String stage) setStage,
  }) async {
    setStage('read_page_version');
    final pageRows = await db.query(
      'note_pages',
      columns: ['content_version'],
      where: 'id = ?',
      whereArgs: [pageId],
      limit: 1,
    );
    if (pageRows.isEmpty) {
      setStage('check_fts_table_for_deleted_page');
      if (await _ftsTableExists(db)) {
        await db.delete(
          'note_pages_fts',
          where: 'page_id = ?',
          whereArgs: [pageId],
        );
      }
      return true;
    }

    setStage('check_fts_table');
    if (!await _ftsTableExists(db)) {
      setStage('fts_table_unavailable');
      await _markPending(db, pageId, errorCode: 'fts5_unavailable');
      return false;
    }

    final sourceVersion =
        (pageRows.single['content_version'] as num?)?.toInt() ?? 1;
    setStage('delete_existing_projection');
    await db.delete(
      'note_pages_fts',
      where: 'page_id = ?',
      whereArgs: [pageId],
    );
    setStage('insert_projection');
    await db.rawInsert(
      'INSERT INTO note_pages_fts(rowid, page_id, title, summary, body) ' +
          _projectionSelect('p.id = ?'),
      [pageId],
    );

    final now = DateTime.now().toIso8601String();
    setStage('write_index_state');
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

  static Future<bool> rebuildAllPages(DatabaseExecutor db) async {
    var stage = 'check_fts_table';
    try {
      if (await _isRetryBackoffActive(db)) return false;
      if (!await _ftsTableExists(db)) return false;

      stage = 'ensure_search_state';
      await _ensureSearchStateRows(db);
      stage = 'mark_search_pending';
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

      stage = 'clear_fts_table';
      await db.delete('note_pages_fts');
      stage = 'load_page_ids';
      final rows = await db.query(
        'note_pages',
        columns: ['id'],
        orderBy: 'id ASC',
      );

      var allIndexed = true;
      for (final row in rows) {
        final pageId = row['id']?.toString() ?? '';
        if (pageId.isEmpty) continue;
        if (!await rebuildPage(db, pageId)) {
          allIndexed = false;
          if (await _isRetryBackoffActive(db)) break;
        }
      }

      if (allIndexed) await _clearRetryControl(db);
      return allIndexed;
    } catch (error, stackTrace) {
      final sqliteDetails = _sqliteFailureDetails(error);
      final errorCode =
          sqliteDetails['sqlite_error_detail']?.toString() ??
          sqliteDetails['sqlite_error_family']?.toString() ??
          'unknown';
      Map<String, int>? retry;
      try {
        retry = await _scheduleRetry(db, errorCode: errorCode);
      } catch (_) {
        // The in-memory retry deadline remains active.
      }
      NoteLogService.instance.recordCaught(
        scope: 'notes.database.notes_search_index',
        event: 'search_index_rebuild_all_failed',
        level: 'error',
        error: error,
        stackTrace: stackTrace,
        metadata: {
          ...sqliteDetails,
          ...(await _ftsSchemaDiagnostics(db)),
          'sqlite_operation_stage': stage,
          if (retry != null) ...retry,
        },
      );
      return false;
    }
  }

  static Future<int> rebuildPending(Database db, {int limit = 1000}) async {
    var stage = 'check_retry_backoff';
    try {
      // This persisted circuit breaker survives process restarts and avoids
      // rescanning every stale page on each screen/repository initialization.
      if (await _isRetryBackoffActive(db)) return 0;

      stage = 'check_fts_table';
      if (!await _ftsTableExists(db)) {
        // FTS can become available after the initial database open. Keep this
        // ensure pass separate from the bounded pending-page batch below.
        if (!await ensure(db, rebuildPendingOnExisting: false) ||
            !await _ftsTableExists(db)) {
          return 0;
        }
      }

      stage = 'ensure_search_state';
      await _ensureSearchStateRows(db);
      stage = 'query_pending_pages';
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

      if (rows.isEmpty) {
        await _clearRetryControl(db);
        return 0;
      }

      var indexed = 0;
      var interruptedByBackoff = false;
      for (final row in rows) {
        final pageId = row['id']?.toString() ?? '';
        if (pageId.isEmpty) continue;
        if (await rebuildPage(db, pageId)) {
          indexed++;
        } else if (await _isRetryBackoffActive(db)) {
          interruptedByBackoff = true;
          break;
        }
      }

      if (!interruptedByBackoff && await isFullyCurrent(db)) {
        await _clearRetryControl(db);
      }
      return indexed;
    } catch (error, stackTrace) {
      final sqliteDetails = _sqliteFailureDetails(error);
      final errorCode =
          sqliteDetails['sqlite_error_detail']?.toString() ??
          sqliteDetails['sqlite_error_family']?.toString() ??
          'unknown';
      Map<String, int>? retry;
      try {
        retry = await _scheduleRetry(db, errorCode: errorCode);
      } catch (_) {
        // The in-memory deadline remains active for this process.
      }
      NoteLogService.instance.recordCaught(
        scope: 'notes.database.notes_search_index',
        event: 'search_index_rebuild_pending_failed',
        level: 'error',
        error: error,
        stackTrace: stackTrace,
        metadata: {
          ...sqliteDetails,
          ...(await _ftsSchemaDiagnostics(db)),
          'sqlite_operation_stage': stage,
          if (retry != null) ...retry,
        },
      );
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

  static Future<bool> ensure(
    DatabaseExecutor db, {
    bool rebuildPendingOnExisting = true,
  }) async {
    var stage = 'check_retry_backoff';
    try {
      if (await _isRetryBackoffActive(db)) return false;

      stage = 'ensure_batch_table';
      await NotesSearchIndex._ensureBatchTable(db);
      stage = 'ensure_derived_schema';
      await NotesSchema.ensureDerivedIndexSchema(db);
      await _logRuntimeCapabilities(db);

      stage = 'check_fts_table';
      var existed = await _ftsTableExists(db);
      if (existed && !await _ftsColumnsAreValid(db)) {
        stage = 'repair_fts_schema';
        for (final name in _allTriggerNames) {
          await db.execute('DROP TRIGGER IF EXISTS ' + name);
        }
        await db.execute('DROP TABLE note_pages_fts');
        existed = false;
        NoteLogService.instance.log(
          level: 'warning',
          scope: 'notes.database.notes_search_index',
          event: 'search_index_fts_schema_repaired',
          metadata: {
            'fts_table_exists': true,
            'fts_columns_valid': false,
          },
        );
      }

      stage = 'create_fts_table';
      await db.execute('''
        CREATE VIRTUAL TABLE IF NOT EXISTS note_pages_fts USING fts5(
          page_id UNINDEXED,
          title,
          summary,
          body,
          tokenize = 'unicode61 remove_diacritics 2'
        )
      ''');
      stage = 'verify_fts_schema';
      if (!await _ftsColumnsAreValid(db)) {
        throw StateError('fts_schema_invalid');
      }

      stage = 'replace_fts_triggers';
      for (final name in _allTriggerNames) {
        await db.execute('DROP TRIGGER IF EXISTS ' + name);
      }
      await _createPendingTriggers(db);
      await _createBatchDirtyTriggers(db);
      stage = 'ensure_search_state';
      await _ensureSearchStateRows(db);

      if (!existed) {
        stage = 'initial_rebuild';
        await rebuildAllPages(db);
      } else if (db is Database && rebuildPendingOnExisting) {
        stage = 'rebuild_existing_pending_pages';
        await rebuildPending(db);
      }
      return true;
    } catch (error, stackTrace) {
      final sqliteDetails = _sqliteFailureDetails(error);
      final errorCode =
          sqliteDetails['sqlite_error_detail']?.toString() ??
          sqliteDetails['sqlite_error_family']?.toString() ??
          'unknown';
      Map<String, int>? retry;
      try {
        retry = await _scheduleRetry(db, errorCode: errorCode);
      } catch (_) {
        // Keep the process-local deadline even when SQLite cannot persist it.
      }

      NoteLogService.instance.recordCaught(
        scope: 'notes.database.notes_search_index',
        event: 'search_index_ensure_failed',
        level: 'error',
        error: error,
        stackTrace: stackTrace,
        metadata: {
          ...sqliteDetails,
          ...(await _ftsSchemaDiagnostics(db)),
          'sqlite_operation_stage': stage,
          if (retry != null) ...retry,
        },
      );

      // Keep canonical Markdown and the last usable FTS projection intact.
      // A later ensure pass can repair missing triggers/schema after backoff.
      try {
        await _ensureSearchStateRows(db);
        await db.update(
          'note_index_state',
          {
            'status': 'pending',
            'indexed_at': null,
            'last_error': errorCode,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
          where: 'index_name = ?',
          whereArgs: ['search'],
        );
      } catch (_) {
        // Never let a disposable index maintenance failure alter note content.
      }
      return false;
    }
  }
}
