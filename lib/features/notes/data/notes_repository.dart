import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite/sqflite.dart';

import '../../../core/database/local_user_db.dart';
import '../../../core/database/notes_search_index.dart';
import '../models/note_attachment.dart';
import '../markdown/note_markdown_ast.dart';
import '../markdown/note_markdown_engine.dart';
import '../models/note_category.dart';
import '../models/note_link.dart';
import '../models/note_knowledge_graph.dart';
import '../models/note_page.dart';
import '../models/note_page_collection_entry.dart';
import '../models/note_revision.dart';
import '../models/note_template.dart';
import 'note_attachment_cleanup_service.dart';
import 'note_file_store.dart';
import 'note_reference_index.dart';
import '../services/note_link_reference_codec.dart';
import '../services/note_log_service.dart';
import 'note_autosave_coordinator.dart';
import 'note_id_generator.dart';
import '../utils/note_page_metadata_codec.dart';

/// A stale Markdown editor attempted to overwrite a newer committed version.
class NoteContentConflictException implements Exception {
  const NoteContentConflictException({
    required this.expectedVersion,
    required this.actualVersion,
  });

  final int expectedVersion;
  final int actualVersion;

  @override
  String toString() =>
      'تغير محتوى الملاحظة منذ فتحها (الإصدار الحالي: ' +
      actualVersion.toString() +
      '). احتُفظ بالتعديلات المحلية ولم يُستبدل المحتوى الأحدث.';
}

/// Summary of legacy editor recovery diagnostics. Markdown editing no longer
/// creates or replays a competing durable draft journal.
class NoteAutosaveRecoveryReport {
  const NoteAutosaveRecoveryReport({
    required this.journalCount,
    required this.recoveredPageIds,
    required this.discardedPageIds,
    required this.failedPageIds,
    required this.cleanupFailedPageIds,
    required this.elapsedMs,
    this.scanFailed = false,
  });

  final int journalCount;
  final List<String> recoveredPageIds;
  final List<String> discardedPageIds;
  final List<String> failedPageIds;
  final List<String> cleanupFailedPageIds;
  final int elapsedMs;
  final bool scanFailed;

  int get recoveredCount => recoveredPageIds.length;
  int get discardedCount => discardedPageIds.length;
  int get failedCount => failedPageIds.length;
  int get cleanupFailedCount => cleanupFailedPageIds.length;
}

/// Local, offline-first data access for the single Observant notes library.
///
/// Cross-feature relationships are stored as typed references in note_links.
/// The repository keeps those references generic; navigation adapters live in
/// the notes presentation layer so SQLite does not depend on feature screens.
class NotesRepository {
  NotesRepository({
    LocalUserDB? localUserDB,
    Database? database,
    NoteAutosaveJournalStore? autosaveJournalStore,
    NoteFileStore? noteFileStore,
  }) : _localUserDB = localUserDB ?? LocalUserDB.instance,
       _databaseOverride = database,
       _autosaveJournalStore =
           autosaveJournalStore ?? NoteAutosaveJournalStore.instance,
       _noteFileStore = noteFileStore ?? NoteFileStore();

  final LocalUserDB _localUserDB;
  final Database? _databaseOverride;
  final NoteAutosaveJournalStore _autosaveJournalStore;
  final NoteFileStore _noteFileStore;

  static final Expando<_NotesDerivedIndexState> _derivedIndexStates =
      Expando<_NotesDerivedIndexState>('NotesRepository.derivedIndexStates');
  static const Duration _maintenanceInterval = Duration(seconds: 30);

  Future<void>? _initializeTask;

  static _NotesDerivedIndexState _stateFor(Database db) {
    var state = _derivedIndexStates[db];
    if (state == null) {
      state = _NotesDerivedIndexState();
      _derivedIndexStates[db] = state;
    }
    return state;
  }

  @visibleForTesting
  static int maintenanceRunCountForTesting(Database db) =>
      _derivedIndexStates[db]?.maintenanceRunCount ?? 0;

  bool _maintenanceIsDue(_NotesDerivedIndexState state) {
    final lastRun = state.lastMaintenanceAt;
    return lastRun == null ||
        DateTime.now().toUtc().difference(lastRun) >= _maintenanceInterval;
  }

  NoteAttachmentCleanupService _attachmentCleanupService(Database db) =>
      NoteAttachmentCleanupService(database: db, fileStore: _noteFileStore);
  NoteAutosaveRecoveryReport? get lastAutosaveRecoveryReport => null;

  static const String _libraryInitializedKey = 'library_initialized';
  static const String _permanentDeleteJournalKeyPrefix =
      'autosave_deleted_page:';

  Future<Database> get _database async =>
      _databaseOverride ?? await _localUserDB.database;

  Future<void> _ensureDerivedIndexes(Database db) async {
    final state = _stateFor(db);
    final shouldRetrySearchEnsure =
        !state.searchReady &&
        (state.searchEnsureRetryAfter == null ||
            !DateTime.now().toUtc().isBefore(state.searchEnsureRetryAfter!));

    if (state.libraryReady &&
        state.referenceReady &&
        (state.searchReady || !shouldRetrySearchEnsure)) {
      return;
    }

    final pending = state.setupTask;
    if (pending != null) {
      await pending;
      return;
    }

    final task = Future<void>(() async {
      if (!state.libraryReady) {
        await _ensureLibraryInitialized(db);
        state.libraryReady = true;
      }

      if (!state.searchReady && shouldRetrySearchEnsure) {
        state.searchReady = await NotesSearchIndex.ensure(
          db,
          rebuildPendingOnExisting: false,
        );
        state.searchEnsureRetryAfter = state.searchReady
            ? null
            : DateTime.now().toUtc().add(_maintenanceInterval);
      }

      if (!state.referenceReady) {
        await NoteReferenceIndex.ensure(db);
        state.referenceReady = true;
      }
    });
    state.setupTask = task;
    try {
      await task;
    } finally {
      state.setupTask = null;
    }
  }

  /// Initializes the local notes library. Schema/trigger setup is shared per
  /// Database object, not per screen-owned repository instance.
  Future<void> initialize({int? parentTraceId}) {
    final pending = _initializeTask;
    if (pending != null) return pending;

    late final Future<void> task;
    task = _initializeInternal(parentTraceId: parentTraceId).whenComplete(() {
      if (identical(_initializeTask, task)) _initializeTask = null;
    });
    _initializeTask = task;
    return task;
  }

  Future<void> _initializeInternal({int? parentTraceId}) async {
    final db = await _database;
    final state = _stateFor(db);
    final span = NoteLogService.instance.beginSpan(
      scope: 'notes.data.notes_repository',
      operation: 'notes_repository_initialize',
      parentTraceId: parentTraceId,
    );
    if (state.coreReady &&
        !_maintenanceIsDue(state) &&
        state.setupTask == null &&
        state.maintenanceTask == null) {
      span.succeed(
        metadata: {'maintenance_ran': false, 'initialization_skipped': true},
      );
      return;
    }

    try {
      final ensureSpan = NoteLogService.instance.beginSpan(
        scope: 'notes.data.notes_repository',
        operation: 'notes_repository_derived_index_ensure',
        parentTraceId: span.traceId,
      );
      try {
        await _ensureDerivedIndexes(db);
        ensureSpan.succeed();
      } catch (error, stackTrace) {
        ensureSpan.fail(error, stackTrace);
        rethrow;
      }
      final maintenanceRan = await _runMaintenanceIfDue(
        db,
        state,
        parentTraceId: span.traceId,
      );
      span.succeed(metadata: {'maintenance_ran': maintenanceRan});
    } catch (error, stackTrace) {
      span.fail(error, stackTrace);
      rethrow;
    }
  }

  /// Recovers disposable projections and queued file cleanup periodically,
  /// not on every autosave. The cadence is shared by all repositories that
  /// use the same open SQLite Database object.
  Future<bool> _runMaintenanceIfDue(
    Database db,
    _NotesDerivedIndexState state, {
    int? parentTraceId,
  }) async {
    final pending = state.maintenanceTask;
    if (pending != null) {
      await pending;
      return false;
    }
    if (!_maintenanceIsDue(state)) return false;

    state.lastMaintenanceAt = DateTime.now().toUtc();
    state.maintenanceRunCount++;

    final task = Future<void>(() async {
      final span = NoteLogService.instance.beginSpan(
        scope: 'notes.data.notes_repository',
        operation: 'notes_repository_maintenance',
        parentTraceId: parentTraceId,
      );
      try {
        final searchSpan = NoteLogService.instance.beginSpan(
          scope: 'notes.data.notes_repository',
          operation: 'notes_repository_maintenance_search_index',
          parentTraceId: span.traceId,
        );
        late final int searchIndexed;
        try {
          searchIndexed = await NotesSearchIndex.rebuildPending(db);
          searchSpan.succeed(metadata: {'search_indexed_count': searchIndexed});
        } catch (error, stackTrace) {
          searchSpan.fail(error, stackTrace);
          rethrow;
        }

        final referenceSpan = NoteLogService.instance.beginSpan(
          scope: 'notes.data.notes_repository',
          operation: 'notes_repository_maintenance_reference_index',
          parentTraceId: span.traceId,
        );
        late final int referencesIndexed;
        try {
          // _initializeInternal awaited _ensureDerivedIndexes for this same
          // Database object before entering maintenance, so trigger/schema
          // setup must not be repeated in this pass.
          referencesIndexed = await NoteReferenceIndex.rebuildPending(
            db,
            ensureSchema: false,
            parentTraceId: referenceSpan.traceId,
          );
          referenceSpan.succeed(
            metadata: {'reference_indexed_count': referencesIndexed},
          );
        } catch (error, stackTrace) {
          referenceSpan.fail(error, stackTrace);
          rethrow;
        }

        if (!state.cleanupQueueRecovered) {
          final cleanupSpan = NoteLogService.instance.beginSpan(
            scope: 'notes.data.notes_repository',
            operation: 'notes_repository_maintenance_attachment_cleanup',
            parentTraceId: span.traceId,
          );
          try {
            await _attachmentCleanupService(db).drainCleanupQueue();
            state.cleanupQueueRecovered = true;
            cleanupSpan.succeed();
          } catch (error, stackTrace) {
            cleanupSpan.fail(error, stackTrace);
            NoteLogService.instance.recordCaught(
              scope: 'notes.data.note_attachment_cleanup',
              event: 'cleanup_queue_recovery_failed',
              level: 'warning',
              message: 'Pending attachment cleanup could not be resumed.',
              error: error,
              stackTrace: stackTrace,
            );
          }
        }

        span.succeed(
          metadata: {
            'search_indexed_count': searchIndexed,
            'reference_indexed_count': referencesIndexed,
          },
        );
      } catch (error, stackTrace) {
        span.fail(error, stackTrace);
        rethrow;
      }
    });
    state.maintenanceTask = task;
    try {
      await task;
      return true;
    } finally {
      state.maintenanceTask = null;
    }
  }

  Future<void> _ensureLibraryInitialized(Database db) async {
    await db.transaction((txn) async {
      final meta = await txn.query(
        'note_library_meta',
        columns: ['value'],
        where: 'key = ?',
        whereArgs: [_libraryInitializedKey],
        limit: 1,
      );
      if (meta.isNotEmpty && meta.first['value'] == '1') return;

      final now = DateTime.now();
      final defaultCategory = await txn.query(
        'note_categories',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [NoteCategory.defaultJournalId],
        limit: 1,
      );

      if (defaultCategory.isEmpty) {
        final category = NoteCategory(
          id: NoteCategory.defaultJournalId,
          name: NoteCategory.defaultJournalName,
          sortOrder: 0,
          createdAt: now,
          updatedAt: now,
        );
        await txn.insert('note_categories', category.toMap());
      }

      await txn.insert('note_library_meta', {
        'key': _libraryInitializedKey,
        'value': '1',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<List<NoteCategory>> getCategories({
    bool includeArchived = false,
  }) async {
    await initialize();
    final db = await _database;
    final rows = await db.query(
      'note_categories',
      where: includeArchived ? null : 'archived_at IS NULL',
      orderBy: 'sort_order ASC, created_at ASC',
    );
    return rows.map(NoteCategory.fromMap).toList(growable: false);
  }

  Future<NoteCategory?> getCategoryById(String categoryId) async {
    final db = await _database;
    final rows = await db.query(
      'note_categories',
      where: 'id = ?',
      whereArgs: [categoryId],
      limit: 1,
    );
    return rows.isEmpty ? null : NoteCategory.fromMap(rows.first);
  }

  /// Returns a bounded list for Favorites, Pinned, Archived or Trash views.
  /// These views always use the same shared notes library and preserve the
  /// original section relationship of every page.
  Future<List<NotePageCollectionEntry>> getPageCollectionEntries({
    required NotePageCollection collection,
    String? categoryId,
    int limit = 200,
    int offset = 0,
  }) async {
    final db = await _database;
    final conditions = <String>[];
    final args = <Object?>[];

    switch (collection) {
      case NotePageCollection.favorites:
        conditions.add('p.deleted_at IS NULL AND p.archived_at IS NULL');
        conditions.add('p.is_favorite = 1');
        conditions.add('c.archived_at IS NULL');
        break;
      case NotePageCollection.pinned:
        conditions.add('p.deleted_at IS NULL AND p.archived_at IS NULL');
        conditions.add('p.is_pinned = 1');
        conditions.add('c.archived_at IS NULL');
        break;
      case NotePageCollection.archived:
        conditions.add('p.deleted_at IS NULL AND p.archived_at IS NOT NULL');
        break;
      case NotePageCollection.trash:
        conditions.add('p.deleted_at IS NOT NULL');
        break;
    }

    if (categoryId != null && categoryId.isNotEmpty) {
      conditions.add('p.category_id = ?');
      args.add(categoryId);
    }

    final orderBy = switch (collection) {
      NotePageCollection.archived =>
        'p.archived_at DESC, p.updated_at DESC, p.id ASC',
      NotePageCollection.trash => 'p.deleted_at DESC, p.id ASC',
      NotePageCollection.favorites ||
      NotePageCollection.pinned => 'p.updated_at DESC, p.id ASC',
    };

    final rows = await db.rawQuery(
      '''
      SELECT p.*,
             c.name AS collection_category_name,
             c.color_value AS collection_category_color
      FROM note_pages p
      INNER JOIN note_categories c ON c.id = p.category_id
      WHERE ${conditions.join(' AND ')}
      ORDER BY $orderBy
      LIMIT ? OFFSET ?
    ''',
      [...args, limit < 1 ? 1 : limit, offset < 0 ? 0 : offset],
    );

    return _buildCollectionEntries(rows);
  }

  /// Searches titles, summaries and every structured content block. FTS5 is
  /// used when the platform SQLite build supports it; a substring fallback is
  /// retained so search still works on SQLite builds without FTS5.
  Future<List<NotePageCollectionEntry>> searchPageEntries(
    String query, {
    String? categoryId,
    int limit = 100,
    int offset = 0,
  }) async {
    final normalized = query.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (normalized.isEmpty) return const [];

    await initialize();
    final db = await _database;
    final conditions = <String>[
      'p.deleted_at IS NULL',
      'p.archived_at IS NULL',
    ];
    if (categoryId == null || categoryId.isEmpty) {
      conditions.add('c.archived_at IS NULL');
    }
    final args = <Object?>[];
    if (categoryId != null && categoryId.isNotEmpty) {
      conditions.add('p.category_id = ?');
      args.add(categoryId);
    }

    final searchTerms = normalized
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty)
        .toList(growable: false);
    List<Map<String, Object?>> rows;
    try {
      if (!await NotesSearchIndex.isFullyCurrent(db)) {
        throw StateError('The Markdown search index is not current.');
      }
      final matchQuery = searchTerms
          .map((term) {
            final escapedTerm = term.replaceAll('"', '""');
            return '"$escapedTerm"';
          })
          .join(' AND ');
      rows = await db.rawQuery(
        '''
        SELECT p.*,
               c.name AS collection_category_name,
               c.color_value AS collection_category_color,
               bm25(note_pages_fts, 0.0, 4.0, 2.0, 1.0) AS relevance
        FROM note_pages p
        INNER JOIN note_categories c ON c.id = p.category_id
        INNER JOIN note_pages_fts f ON f.page_id = p.id
        WHERE note_pages_fts MATCH ? AND ${conditions.join(' AND ')}
        ORDER BY p.is_pinned DESC, relevance ASC, p.updated_at DESC, p.id ASC
        LIMIT ? OFFSET ?
        ''',
        [matchQuery, ...args, limit < 1 ? 1 : limit, offset < 0 ? 0 : offset],
      );
    } catch (_) {
      // FTS5 may be unavailable or pending on a platform SQLite build.
      // instr() treats user characters literally (unlike LIKE wildcards).
      final contains = <String>[];
      final fallbackArgs = <Object?>[...args];
      for (final term in searchTerms) {
        contains.add('''(
          instr(lower(COALESCE(p.title, '')), lower(?)) > 0
          OR instr(lower(COALESCE(p.summary, '')), lower(?)) > 0
          OR instr(lower(COALESCE(p.content_md, '')), lower(?)) > 0
          OR EXISTS (
            SELECT 1 FROM note_links k
            WHERE k.page_id = p.id
              AND k.target_type IN ('obsidian_alias', 'obsidian_property')
              AND (instr(lower(k.target_id), lower(?)) > 0
                   OR instr(lower(k.metadata_json), lower(?)) > 0)
          )
          OR EXISTS (
            SELECT 1 FROM note_attachments a
            WHERE a.page_id = p.id
              AND a.deleted_at IS NULL
              AND (instr(lower(a.file_name), lower(?)) > 0
                   OR instr(lower(COALESCE(a.mime_type, '')), lower(?)) > 0)
          )
        )''');
        fallbackArgs.addAll([term, term, term, term, term, term, term]);
      }
      rows = await db.rawQuery(
        '''
        SELECT p.*,
               c.name AS collection_category_name,
               c.color_value AS collection_category_color
        FROM note_pages p
        INNER JOIN note_categories c ON c.id = p.category_id
        WHERE ${conditions.join(' AND ')}
          AND ${contains.join(' AND ')}
        ORDER BY p.is_pinned DESC, p.updated_at DESC, p.id ASC
        LIMIT ? OFFSET ?
        ''',
        [...fallbackArgs, limit < 1 ? 1 : limit, offset < 0 ? 0 : offset],
      );
    }
    final entries = await _buildCollectionEntries(rows);
    return entries
        .map((entry) {
          Match? firstMatch;
          for (final term in searchTerms) {
            if (term.isEmpty) continue;
            final match = RegExp(
              RegExp.escape(term),
              caseSensitive: false,
              unicode: true,
            ).firstMatch(entry.page.contentMd);
            if (match != null &&
                (firstMatch == null || match.start < firstMatch.start)) {
              firstMatch = match;
            }
          }
          return NotePageCollectionEntry(
            page: entry.page,
            categoryName: entry.categoryName,
            categoryColorValue: entry.categoryColorValue,
            preview: entry.preview,
            sourceRangeStart: firstMatch?.start,
            sourceRangeEnd: firstMatch?.end,
            sourceContentVersion: entry.page.contentVersion,
          );
        })
        .toList(growable: false);
  }

  Future<List<NotePageCollectionEntry>> _buildCollectionEntries(
    List<Map<String, Object?>> rows,
  ) async {
    if (rows.isEmpty) return const [];
    final pageIds = rows.map((row) => row['id']?.toString() ?? '').toList();
    final previews = await getPagePreviews(pageIds);
    return rows
        .map((row) {
          final page = NotePage.fromMap(row);
          return NotePageCollectionEntry(
            page: page,
            categoryName: row['collection_category_name']?.toString() ?? '',
            categoryColorValue: (row['collection_category_color'] as num?)
                ?.toInt(),
            preview: previews[page.id] ?? '',
          );
        })
        .toList(growable: false);
  }

  /// Media paths owned by this page. Used only after permanent deletion so
  /// managed files can be cleaned up without risking data loss on DB failure.
  Future<List<String>> getPageManagedMediaPaths(String pageId) async {
    final db = await _database;
    final paths = <String>{};
    final pageRows = await db.query(
      'note_pages',
      columns: ['cover_local_path'],
      where: 'id = ?',
      whereArgs: [pageId],
      limit: 1,
    );
    if (pageRows.isNotEmpty) {
      final cover = pageRows.first['cover_local_path']?.toString();
      if (cover != null && cover.isNotEmpty) paths.add(cover);
    }

    final attachmentRows = await db.query(
      'note_attachments',
      columns: ['local_path'],
      where: 'page_id = ?',
      whereArgs: [pageId],
    );
    for (final row in attachmentRows) {
      final path = row['local_path']?.toString();
      if (path != null && path.isNotEmpty) paths.add(path);
    }

    return paths.toList(growable: false);
  }

  /// Returns the number of visible (not archived or trashed) pages per category.
  /// Counts are fetched in one grouped query to keep the library screen efficient.
  Future<Map<String, int>> getCategoryPageCounts() async {
    await initialize();
    final db = await _database;
    final rows = await db.rawQuery('''
      SELECT category_id, COUNT(*) AS page_count
      FROM note_pages
      WHERE deleted_at IS NULL AND archived_at IS NULL
      GROUP BY category_id
    ''');
    final counts = <String, int>{};
    for (final row in rows) {
      final categoryId = row['category_id']?.toString();
      if (categoryId == null || categoryId.isEmpty) continue;
      counts[categoryId] = (row['page_count'] as num?)?.toInt() ?? 0;
    }
    return counts;
  }

  Future<NoteCategory> createCategory({
    required String name,
    String? description,
    String? coverLocalPath,
    int? iconCodePoint,
    int? colorValue,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) {
      throw ArgumentError.value(
        name,
        'name',
        'اسم القسم لا يمكن أن يكون فارغًا.',
      );
    }

    await initialize();
    final db = await _database;
    final now = DateTime.now();
    late final NoteCategory category;

    await db.transaction((txn) async {
      category = NoteCategory(
        id: NoteIdGenerator.create('category'),
        name: normalizedName,
        description: _trimToNull(description),
        coverLocalPath: coverLocalPath,
        iconCodePoint: iconCodePoint,
        colorValue: colorValue,
        sortOrder: await _nextCategorySortOrder(txn),
        createdAt: now,
        updatedAt: now,
      );
      await txn.insert('note_categories', category.toMap());
    });
    return category;
  }

  Future<void> updateCategory(NoteCategory category) async {
    final normalizedName = category.name.trim();
    if (normalizedName.isEmpty) {
      throw ArgumentError.value(
        category.name,
        'name',
        'اسم القسم لا يمكن أن يكون فارغًا.',
      );
    }

    final db = await _database;
    final updated = NoteCategory(
      id: category.id,
      name: normalizedName,
      description: _trimToNull(category.description),
      coverLocalPath: category.coverLocalPath,
      iconCodePoint: category.iconCodePoint,
      colorValue: category.colorValue,
      sortOrder: category.sortOrder,
      createdAt: category.createdAt,
      updatedAt: DateTime.now(),
      archivedAt: category.archivedAt,
    );
    await db.transaction((txn) async {
      final changed = await txn.update(
        'note_categories',
        updated.toMap(),
        where: 'id = ?',
        whereArgs: [updated.id],
      );
      if (changed == 0) throw StateError('القسم المطلوب غير موجود.');
    });
  }

  /// Deletes a category only after its pages have been moved when necessary.
  /// This prevents accidental loss of pages when a user removes a category.
  Future<void> deleteCategory(
    String categoryId, {
    String? movePagesToCategoryId,
  }) async {
    final db = await _database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'note_categories',
        where: 'id = ?',
        whereArgs: [categoryId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('القسم المطلوب غير موجود.');

      final pageCount =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT COUNT(*) FROM note_pages WHERE category_id = ?',
              [categoryId],
            ),
          ) ??
          0;

      if (pageCount > 0) {
        if (movePagesToCategoryId == null ||
            movePagesToCategoryId == categoryId) {
          throw StateError('انقل صفحات القسم إلى قسم آخر قبل حذفه.');
        }
        final destination = await txn.query(
          'note_categories',
          columns: ['id'],
          where: 'id = ? AND archived_at IS NULL',
          whereArgs: [movePagesToCategoryId],
          limit: 1,
        );
        if (destination.isEmpty) {
          throw StateError(
            'القسم المستهدف لنقل الصفحات إليه غير موجود أو مؤرشف.',
          );
        }
        final pagesToMove = await txn.query(
          'note_pages',
          columns: ['id'],
          where: 'category_id = ?',
          whereArgs: [categoryId],
        );
        final movedAt = DateTime.now().toIso8601String();
        for (final pageRow in pagesToMove) {
          final pageId = pageRow['id']?.toString() ?? '';
          await txn.update(
            'note_pages',
            {'category_id': movePagesToCategoryId, 'updated_at': movedAt},
            where: 'id = ?',
            whereArgs: [pageId],
          );
        }
      }

      await txn.delete(
        'note_categories',
        where: 'id = ?',
        whereArgs: [categoryId],
      );
    });
  }

  Future<void> archiveCategory(String categoryId) async {
    if (categoryId == NoteCategory.defaultJournalId) {
      throw StateError('لا يمكن أرشفة المدونة الافتراضية.');
    }
    final db = await _database;
    final now = DateTime.now();
    await db.transaction((txn) async {
      final changed = await txn.update(
        'note_categories',
        {
          'archived_at': now.toIso8601String(),
          'updated_at': now.toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [categoryId],
      );
      if (changed == 0) throw StateError('القسم المطلوب غير موجود.');
    });
    await NoteReferenceIndex.rebuildPending(db);
  }

  Future<void> restoreCategory(String categoryId) async {
    final db = await _database;
    final now = DateTime.now();
    await db.transaction((txn) async {
      final changed = await txn.update(
        'note_categories',
        {'archived_at': null, 'updated_at': now.toIso8601String()},
        where: 'id = ?',
        whereArgs: [categoryId],
      );
      if (changed == 0) throw StateError('القسم المطلوب غير موجود.');
    });
    await NoteReferenceIndex.rebuildPending(db);
  }

  Future<void> _rebuildCreatedPageIndexes(Database db, String pageId) async {
    try {
      await NotesSearchIndex.rebuildPage(db, pageId);
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.data.notes_repository',
        event: 'created_page_search_index_rebuild_failed',
        level: 'warning',
        message:
            'The new Markdown page was saved; search indexing remains pending.',
        error: error,
        stackTrace: stackTrace,
      );
    }
    try {
      await NoteReferenceIndex.rebuildPage(db, pageId);
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.data.notes_repository',
        event: 'created_page_reference_index_rebuild_failed',
        level: 'warning',
        message: 'The new Markdown page was saved; reference indexing remains pending.',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<NotePage> createPage({
    required String categoryId,
    String title = '',
    String? summary,
    String contentMd = '',
    String propertiesJson =
        '{"version":1,"aliases":[],"properties":[],"tags":[]}',
    String? coverLocalPath,
    DateTime? entryDate,
  }) async {
    await initialize();
    final db = await _database;
    final category = await _getCategoryOrThrow(db, categoryId);
    if (category.isArchived) {
      throw StateError('لا يمكن إنشاء صفحة داخل قسم مؤرشف.');
    }
    final now = DateTime.now();
    final page = NotePage(
      id: NoteIdGenerator.create('page'),
      categoryId: categoryId,
      title: title.trim(),
      summary: _trimToNull(summary),
      propertiesJson: propertiesJson,
      contentMd: contentMd,
      coverLocalPath: coverLocalPath,
      entryDate:
          entryDate ??
          (category.id == NoteCategory.defaultJournalId ? now : null),
      createdAt: now,
      updatedAt: now,
    );

    await db.transaction((txn) async {
      await NotesSearchIndex.withPageBatch(txn, page.id, () async {
        await txn.insert('note_pages', page.toMap());
      });
    });
    await _rebuildCreatedPageIndexes(db, page.id);
    return page;
  }

  /// Atomically inserts an imported page and its page-owned attachment rows.
  Future<NotePage> createPageWithAttachments({
    required String pageId,
    required String categoryId,
    required String title,
    String? summary,
    String propertiesJson =
        '{"version":1,"aliases":[],"properties":[],"tags":[]}',
    required String contentMd,
    DateTime? entryDate,
    bool isPinned = false,
    bool isFavorite = false,
    int sortOrder = 0,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? archivedAt,
    String? coverLocalPath,
    required List<NoteAttachment> attachments,
  }) async {
    if (pageId.trim().isEmpty) throw ArgumentError.value(pageId, 'pageId');
    final properties = jsonDecode(propertiesJson);
    if (properties is! Map)
      throw const FormatException('خصائص الملاحظة المستوردة غير صالحة.');
    String? normalizedCoverPath;
    if (coverLocalPath != null && coverLocalPath.trim().isNotEmpty) {
      if (!NoteFileStore.isManagedPathForPage(coverLocalPath, pageId)) {
        throw ArgumentError('مسار غلاف الملاحظة خارج مساحة تخزين الصفحة.');
      }
      normalizedCoverPath = await _noteFileStore.resolveExistingManagedFile(
        coverLocalPath,
        pageId: pageId,
      );
      if (normalizedCoverPath == null) {
        throw StateError('ملف غلاف مستورد مفقود أو غير آمن.');
      }
    }
    final ids = <String>{};
    final normalizedAttachments = <NoteAttachment>[];
    for (final attachment in attachments) {
      if (attachment.pageId != pageId ||
          attachment.id.trim().isEmpty ||
          !ids.add(attachment.id) ||
          attachment.fileName.trim().isEmpty ||
          !_markdownAttachmentIds(contentMd).contains(attachment.id)) {
        throw ArgumentError(
          'بيانات المرفق المستورد غير صالحة أو غير مرتبطة بالمحتوى.',
        );
      }
      if (!NoteFileStore.isManagedPathForPage(attachment.localPath, pageId)) {
        throw ArgumentError('مسار المرفق المستورد خارج مساحة تخزين الصفحة.');
      }
      final safePath = await _noteFileStore.resolveExistingManagedFile(
        attachment.localPath,
        pageId: pageId,
      );
      if (safePath == null)
        throw StateError('ملف مرفق مستورد مفقود أو غير آمن.');
      normalizedAttachments.add(
        NoteAttachment(
          id: attachment.id,
          pageId: pageId,
          fileName: attachment.fileName,
          mimeType: attachment.mimeType,
          localPath: safePath,
          sizeBytes: attachment.sizeBytes,
          checksum: attachment.checksum,
          createdAt: attachment.createdAt,
          updatedAt: attachment.updatedAt,
        ),
      );
    }
    await initialize();
    final db = await _database;
    final category = await _getCategoryOrThrow(db, categoryId);
    if (category.isArchived)
      throw StateError('لا يمكن الاستيراد إلى قسم مؤرشف.');
    final now = DateTime.now();
    final importedCreatedAt = createdAt ?? now;
    final importedUpdatedAt = updatedAt ?? importedCreatedAt;
    if (sortOrder < 0 || importedUpdatedAt.isBefore(importedCreatedAt)) {
      throw ArgumentError('بيانات Metadata المستوردة غير متسقة.');
    }
    final page = NotePage(
      id: pageId,
      categoryId: categoryId,
      title: title.trim(),
      summary: _trimToNull(summary),
      propertiesJson: propertiesJson,
      contentMd: contentMd,
      coverLocalPath: normalizedCoverPath,
      entryDate: entryDate == null
          ? null
          : DateTime(entryDate.year, entryDate.month, entryDate.day),
      isPinned: isPinned,
      isFavorite: isFavorite,
      sortOrder: sortOrder,
      createdAt: importedCreatedAt,
      updatedAt: importedUpdatedAt,
      archivedAt: archivedAt,
    );
    await db.transaction((txn) async {
      await NotesSearchIndex.withPageBatch(txn, pageId, () async {
        await txn.insert('note_pages', page.toMap());
        for (final attachment in normalizedAttachments) {
          await txn.insert('note_attachments', attachment.toMap());
        }
      });
    });
    await _rebuildCreatedPageIndexes(db, pageId);
    return page;
  }

  /// Creates a note and its source relationship in one local transaction.
  /// This is used when a note is started from the Quran, dhikr, or schedule so
  /// a failed link write can never leave behind an orphaned blank page.
  /// Creates a note with its initial entity relationship in canonical
  /// Markdown. The derived reference table is rebuilt from that source.
  Future<NotePage> createPageWithLink({
    required String categoryId,
    required String targetType,
    required String targetId,
    required Map<String, dynamic> metadata,
    String title = '',
    String? summary,
    DateTime? entryDate,
  }) async {
    final normalizedType = targetType.trim();
    final normalizedId = targetId.trim();
    if (normalizedType.isEmpty || normalizedId.isEmpty) {
      throw ArgumentError('نوع العنصر المرتبط ومعرّفه مطلوبان.');
    }

    late final String destination;
    switch (normalizedType) {
      case NoteLinkReferenceCodec.quranAyah:
        if (NoteLinkReferenceCodec.parseQuranAyahId(normalizedId) == null) {
          throw ArgumentError.value(
            targetId,
            'targetId',
            'Invalid Quran reference.',
          );
        }
        destination =
            'observant://quran/ayah/' + Uri.encodeComponent(normalizedId);
        break;
      case NoteLinkReferenceCodec.dhikr:
        if (NoteLinkReferenceCodec.parseDhikrId(normalizedId) == null) {
          throw ArgumentError.value(
            targetId,
            'targetId',
            'Invalid dhikr reference.',
          );
        }
        destination = 'observant://dhikr/' + Uri.encodeComponent(normalizedId);
        break;
      case NoteLinkReferenceCodec.scheduleTask:
        if (!_isCanonicalReferenceId(normalizedId)) {
          throw ArgumentError.value(
            targetId,
            'targetId',
            'Invalid task reference.',
          );
        }
        destination =
            'observant://schedule/task/' + Uri.encodeComponent(normalizedId);
        break;
      case NoteLinkReferenceCodec.project:
        if (!_isCanonicalReferenceId(normalizedId)) {
          throw ArgumentError.value(
            targetId,
            'targetId',
            'Invalid project reference.',
          );
        }
        destination =
            'observant://project/' + Uri.encodeComponent(normalizedId);
        break;
      case 'obsidian_page':
        if (!_isCanonicalReferenceId(normalizedId)) {
          throw ArgumentError.value(
            targetId,
            'targetId',
            'Invalid note reference.',
          );
        }
        destination = 'observant://note/' + Uri.encodeComponent(normalizedId);
        break;
      case 'external_link':
        final uri = Uri.tryParse(normalizedId);
        final safe =
            uri != null &&
            uri.userInfo.isEmpty &&
            (((uri.scheme == 'https' || uri.scheme == 'http') &&
                    uri.host.isNotEmpty) ||
                (uri.scheme == 'mailto' &&
                    uri.path.isNotEmpty &&
                    !uri.hasAuthority));
        if (!safe) {
          throw ArgumentError.value(
            targetId,
            'targetId',
            'Invalid external URI.',
          );
        }
        destination = normalizedId;
        break;
      default:
        throw ArgumentError.value(
          targetType,
          'targetType',
          'This reference type has no canonical Markdown URI.',
        );
    }

    final displayLabel =
        [
              metadata['label'],
              metadata['title'],
              metadata['target_title'],
              metadata['zekr'],
            ]
            .map((value) => value?.toString().trim() ?? '')
            .firstWhere(
              (value) => value.isNotEmpty,
              orElse: () => normalizedId,
            );
    final safeLabel = displayLabel
        .replaceAll(r'\', r'\\')
        .replaceAll('[', r'\[')
        .replaceAll(']', r'\]')
        .replaceAll(RegExp(r'[\r\n]+'), ' ');
    final markdown = '[' + safeLabel + '](' + destination + ')';

    final page = await createPage(
      categoryId: categoryId,
      title: title,
      summary: summary,
      contentMd: markdown,
      entryDate: entryDate,
    );
    final db = await _database;
    await NoteReferenceIndex.rebuildPage(db, page.id);
    return page;
  }

  bool _isCanonicalReferenceId(String value) =>
      value.isNotEmpty &&
      RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$').hasMatch(value);

  /// Returns the newest Markdown snapshots for a page.
  Future<List<NoteRevision>> getPageRevisions(
    String pageId, {
    int limit = 20,
    int offset = 0,
  }) async {
    final db = await _database;
    final safeLimit = limit.clamp(1, 100).toInt();
    final rows = await db.query(
      'note_revisions',
      where: 'page_id = ?',
      whereArgs: [pageId],
      orderBy: 'revision_number DESC, created_at DESC',
      limit: safeLimit,
      offset: offset < 0 ? 0 : offset,
    );
    return rows.map(NoteRevision.fromMap).toList(growable: false);
  }

  /// Restores only the Markdown body from a historical snapshot.
  ///
  /// [expectedContentVersion] is a compare-and-swap precondition captured by
  /// the editor after its final flush. Metadata remains untouched, the current
  /// body is snapshotted first, and the new [NotePage] is returned from the
  /// committing transaction so callers do not need a racy follow-up read.
  Future<NotePage> restorePageRevision({
    required String pageId,
    required String revisionId,
    required int expectedContentVersion,
  }) async {
    await initialize();
    final db = await _database;
    final restoredPage = await db.transaction<NotePage>((txn) async {
      return NotesSearchIndex.withPageBatch(txn, pageId, () async {
        final pageRows = await txn.query(
          'note_pages',
          where: 'id = ? AND deleted_at IS NULL',
          whereArgs: [pageId],
          limit: 1,
        );
        if (pageRows.isEmpty) {
          throw StateError('الملاحظة المطلوب استعادتها غير موجودة.');
        }
        final page = NotePage.fromMap(pageRows.single);
        if (page.contentVersion != expectedContentVersion) {
          throw NoteContentConflictException(
            expectedVersion: expectedContentVersion,
            actualVersion: page.contentVersion,
          );
        }
        final revisionRows = await txn.query(
          'note_revisions',
          where: 'id = ? AND page_id = ?',
          whereArgs: [revisionId, pageId],
          limit: 1,
        );
        if (revisionRows.isEmpty) {
          throw StateError('النسخة السابقة غير موجودة.');
        }
        final revision = NoteRevision.fromMap(revisionRows.single);
        if (revision.contentMd == page.contentMd) return page;

        await _captureMarkdownRevisionIfNeeded(txn, page, force: true);
        final now = DateTime.now().toIso8601String();
        final changed = await txn.rawUpdate(
          '''
          UPDATE note_pages
          SET content_md = ?,
              content_version = content_version + 1,
              updated_at = ?
          WHERE id = ? AND deleted_at IS NULL AND content_version = ?
          ''',
          [revision.contentMd, now, pageId, expectedContentVersion],
        );
        if (changed != 1) {
          final latestRows = await txn.query(
            'note_pages',
            columns: ['content_version'],
            where: 'id = ?',
            whereArgs: [pageId],
            limit: 1,
          );
          final actualVersion = latestRows.isEmpty
              ? expectedContentVersion
              : (latestRows.single['content_version'] as num?)?.toInt() ??
                    expectedContentVersion;
          throw NoteContentConflictException(
            expectedVersion: expectedContentVersion,
            actualVersion: actualVersion,
          );
        }
        final restoredRows = await txn.query(
          'note_pages',
          where: 'id = ?',
          whereArgs: [pageId],
          limit: 1,
        );
        if (restoredRows.isEmpty) {
          throw StateError('الملاحظة المستعادة غير موجودة.');
        }
        return NotePage.fromMap(restoredRows.single);
      });
    });
    await NoteReferenceIndex.rebuildPage(db, pageId);
    return restoredPage;
  }

  Future<void> _captureMarkdownRevisionIfNeeded(
    DatabaseExecutor txn,
    NotePage page, {
    bool force = false,
  }) async {
    // Automatic autosaves intentionally omit blank source states. An
    // explicit restore uses force=true and must snapshot even an empty body
    // so the restore itself remains reversible.
    if (page.contentMd.trim().isEmpty && !force) return;

    final latestRows = await txn.query(
      'note_revisions',
      where: 'page_id = ?',
      whereArgs: [page.id],
      orderBy: 'revision_number DESC',
      limit: 1,
    );
    if (latestRows.isNotEmpty) {
      final latest = NoteRevision.fromMap(latestRows.single);
      if (latest.contentMd == page.contentMd) return;
      if (!force &&
          DateTime.now().difference(latest.createdAt) <
              const Duration(minutes: 5)) {
        return;
      }
    }

    final maximumRows = await txn.rawQuery(
      'SELECT COALESCE(MAX(revision_number), 0) AS maximum '
      'FROM note_revisions WHERE page_id = ?',
      [page.id],
    );
    final nextNumber =
        ((maximumRows.single['maximum'] as num?)?.toInt() ?? 0) + 1;
    await txn.insert('note_revisions', {
      'id': NoteIdGenerator.create('revision'),
      'page_id': page.id,
      'revision_number': nextNumber,
      'content_md': page.contentMd,
      'created_at': DateTime.now().toIso8601String(),
    });

    await txn.rawDelete(
      'DELETE FROM note_revisions '
      'WHERE page_id = ? AND id NOT IN ('
      'SELECT id FROM note_revisions '
      'WHERE page_id = ? '
      'ORDER BY revision_number DESC, created_at DESC '
      'LIMIT 20'
      ')',
      [page.id, page.id],
    );
  }

  static const NoteMarkdownEngine _templateMarkdownEngine =
      NoteMarkdownEngine();

  static Set<String> _markdownAttachmentIds(String contentMd) =>
      _templateMarkdownEngine
          .parse(contentMd)
          .references
          .where(
            (reference) =>
                reference.type == NoteMarkdownReferenceType.attachment,
          )
          .map((reference) => reference.targetId)
          .where((id) => id.isNotEmpty)
          .toSet();

  static String _removeTemplateAttachmentLinks(String contentMd) {
    final references = _templateMarkdownEngine
        .parse(contentMd)
        .references
        .where(
          (reference) => reference.type == NoteMarkdownReferenceType.attachment,
        )
        .toList(growable: false);
    final replacements = <({int start, int end, String value})>[];
    for (final reference in references) {
      final destinationStart = reference.range.start;
      final destinationEnd = reference.range.end;
      final labelEnd = contentMd.lastIndexOf('](', destinationStart);
      final destinationEndParen = contentMd.indexOf(')', destinationEnd);
      if (labelEnd < 0 || destinationEndParen < 0) continue;
      final labelStart = contentMd.lastIndexOf('[', labelEnd);
      if (labelStart < 0) continue;
      final replacementStart =
          labelStart > 0 && contentMd.codeUnitAt(labelStart - 1) == 0x21
          ? labelStart - 1
          : labelStart;
      replacements.add((
        start: replacementStart,
        end: destinationEndParen + 1,
        value: contentMd.substring(labelStart + 1, labelEnd),
      ));
    }
    replacements.sort((a, b) => b.start.compareTo(a.start));
    var result = contentMd;
    for (final replacement in replacements) {
      result = result.replaceRange(
        replacement.start,
        replacement.end,
        replacement.value,
      );
    }
    return result;
  }

  /// Stores reusable Markdown; page-owned attachment references are omitted.
  Future<NoteTemplate> createTemplate({
    required String name,
    required String title,
    String? summary,
    required String contentMd,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) throw ArgumentError('اسم القالب مطلوب.');
    final safeContent = _removeTemplateAttachmentLinks(contentMd);
    final now = DateTime.now();
    final template = NoteTemplate(
      id: NoteIdGenerator.create('template'),
      name: normalizedName,
      title: title.trim(),
      summary: _trimToNull(summary),
      contentMd: safeContent,
      createdAt: now,
      updatedAt: now,
    );
    final db = await _database;
    await db.insert('note_templates', template.toMap());
    return template;
  }

  Future<NotePage> createPageFromTemplate({
    required String categoryId,
    required String templateId,
    String? title,
    String? summary,
  }) async {
    await initialize();
    final db = await _database;
    final rows = await db.query(
      'note_templates',
      where: 'id = ?',
      whereArgs: [templateId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('القالب المطلوب غير موجود.');
    final template = NoteTemplate.fromMap(rows.single);
    final page = await createPage(
      categoryId: categoryId,
      title: title ?? template.title,
      summary: summary ?? template.summary,
      contentMd: template.contentMd,
    );
    return page;
  }

  Future<List<NoteTemplate>> getTemplates({int limit = 100}) async {
    final db = await _database;
    final rows = await db.query(
      'note_templates',
      orderBy: 'updated_at DESC, name COLLATE NOCASE ASC',
      limit: limit.clamp(1, 200).toInt(),
    );
    return rows.map(NoteTemplate.fromMap).toList(growable: false);
  }

  Future<void> deleteTemplate(String templateId) async {
    final db = await _database;
    await db.delete('note_templates', where: 'id = ?', whereArgs: [templateId]);
  }

  /// Creates a journal entry dated with the user's local calendar date.
  /// Multiple entries on the same date are intentionally supported.
  Future<NotePage> createJournalEntry({
    String title = '',
    String? summary,
    DateTime? date,
  }) {
    final value = date ?? DateTime.now();
    final localDate = DateTime(value.year, value.month, value.day);
    return createPage(
      categoryId: NoteCategory.defaultJournalId,
      title: title,
      summary: summary,
      entryDate: localDate,
    );
  }

  Future<List<NotePage>> getPagesByCategory(
    String categoryId, {
    bool includeArchived = false,
    bool includeDeleted = false,
    bool archivedOnly = false,
    bool favoritesOnly = false,
    bool pinnedOnly = false,
    int? limit = 100,
    int offset = 0,
  }) async {
    if (favoritesOnly && pinnedOnly) {
      throw ArgumentError('اختر المفضلة أو المثبتة، وليس كليهما معًا.');
    }
    final db = await _database;
    final conditions = <String>['category_id = ?'];
    final args = <Object?>[categoryId];
    if (archivedOnly) {
      conditions.add('archived_at IS NOT NULL');
    } else if (!includeArchived) {
      conditions.add('archived_at IS NULL');
    }
    if (!includeDeleted) conditions.add('deleted_at IS NULL');
    if (favoritesOnly) conditions.add('is_favorite = 1');
    if (pinnedOnly) conditions.add('is_pinned = 1');

    final rows = await db.query(
      'note_pages',
      where: conditions.join(' AND '),
      whereArgs: args,
      orderBy: 'is_pinned DESC, sort_order ASC, updated_at DESC',
      limit: limit == null ? null : (limit < 1 ? 1 : limit),
      offset: limit == null ? null : (offset < 0 ? 0 : offset),
    );
    return rows.map(NotePage.fromMap).toList(growable: false);
  }

  /// Loads one preview per page in bounded batches. SQLite selects the first
  /// readable text block through the page/order index, avoiding materializing
  /// every paragraph in Dart when a page contains hundreds of blocks.
  ///
  /// JSON1 is available on supported SQLite builds. The previous row-fetch path
  /// remains as a compatibility fallback for older SQLite builds without JSON1.
  /// Returns a compact preview derived from the canonical Markdown body.
  /// This projection is read-only and never writes back into content_md.
  Future<Map<String, String>> getPagePreviews(List<String> pageIds) async {
    if (pageIds.isEmpty) return const {};

    final db = await _database;
    final result = <String, String>{};
    const batchSize = 800;
    for (var start = 0; start < pageIds.length; start += batchSize) {
      final end = (start + batchSize < pageIds.length)
          ? start + batchSize
          : pageIds.length;
      final batch = pageIds.sublist(start, end);
      final placeholders = List.filled(batch.length, '?').join(', ');
      final rows = await db.query(
        'note_pages',
        columns: ['id', 'content_md'],
        where: 'id IN ($placeholders)',
        whereArgs: batch,
      );

      for (final row in rows) {
        final pageId = row['id']?.toString() ?? '';
        final markdown = row['content_md']?.toString() ?? '';
        if (pageId.isEmpty || markdown.trim().isEmpty) continue;
        final preview = markdown
            .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '')
            .replaceAllMapped(
              RegExp(r'!?\[([^\]]*)\]\([^)]+\)'),
              (match) => match.group(1) ?? '',
            )
            .replaceAll(RegExp(r'[*_~>#]'), '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (preview.isNotEmpty) result[pageId] = preview;
      }
    }
    return result;
  }

  /// Persists the exact visible order of all active pages in a category.
  /// The transaction rejects partial or duplicated lists so a paginated or
  /// stale UI cannot silently overwrite the order of pages it did not load.
  Future<void> reorderPages(
    String categoryId,
    List<String> orderedPageIds,
  ) async {
    final uniqueIds = orderedPageIds.toSet();
    if (uniqueIds.length != orderedPageIds.length) {
      throw ArgumentError('قائمة ترتيب الصفحات تحتوي على معرّفات مكررة.');
    }

    final db = await _database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'note_pages',
        columns: ['id'],
        where: 'category_id = ? AND archived_at IS NULL AND deleted_at IS NULL',
        whereArgs: [categoryId],
      );
      final currentIds = rows.map((row) => row['id'].toString()).toSet();
      if (currentIds.length != uniqueIds.length ||
          !currentIds.containsAll(uniqueIds)) {
        throw StateError(
          'تغيرت صفحات القسم. حدّث القائمة ثم حاول ترتيبها مجددًا.',
        );
      }

      for (var index = 0; index < orderedPageIds.length; index++) {
        final pageId = orderedPageIds[index];
        await txn.update(
          'note_pages',
          {'sort_order': index},
          where: 'id = ? AND category_id = ? AND archived_at IS NULL AND deleted_at IS NULL',
          whereArgs: [pageId, categoryId],
        );
      }
    });
  }

  /// Saves the exact Markdown source as the current note body.
  ///
  /// The optimistic version check and content write are atomic. Independent
  /// Metadata is deliberately excluded. Attachment rows are page-owned and
  /// are inserted in this same transaction, without any block association.
  Future<NotePage> saveMarkdownContent({
    required String pageId,
    required String contentMd,
    required int expectedContentVersion,
    List<NoteAttachment> attachments = const [],
  }) async {
    final normalizedPageId = pageId.trim();
    if (normalizedPageId.isEmpty) {
      throw ArgumentError.value(pageId, 'pageId', 'معرّف الصفحة مطلوب.');
    }

    final saveSpan = NoteLogService.instance.beginSpan(
      scope: 'notes.data.notes_repository',
      operation: 'notes_markdown_content_save',
      metadata: {
        'text_length': contentMd.length,
        'attachment_count': attachments.length,
      },
    );
    try {
      final initializeSpan = NoteLogService.instance.beginSpan(
        scope: 'notes.data.notes_repository',
        operation: 'notes_markdown_save_initialize',
        parentTraceId: saveSpan.traceId,
      );
      try {
        await initialize(parentTraceId: saveSpan.traceId);
        initializeSpan.succeed();
      } catch (error, stackTrace) {
        initializeSpan.fail(error, stackTrace);
        rethrow;
      }

      final attachmentPreflightSpan = NoteLogService.instance.beginSpan(
        scope: 'notes.data.notes_repository',
        operation: 'notes_markdown_save_attachment_preflight',
        parentTraceId: saveSpan.traceId,
        metadata: {'attachment_count': attachments.length},
      );
      final resolvedAttachmentPaths = <String, String>{};
      try {
        for (final attachment in attachments) {
          if (attachment.id.trim().isEmpty ||
              attachment.pageId != normalizedPageId ||
              attachment.fileName.trim().isEmpty ||
              attachment.localPath.trim().isEmpty ||
              !_markdownAttachmentIds(contentMd).contains(attachment.id)) {
            throw ArgumentError(
              'بيانات المرفق غير مكتملة أو لا يوجد مرجع له في Markdown.',
            );
          }
          if (!NoteFileStore.isManagedPathForPage(
            attachment.localPath,
            normalizedPageId,
          )) {
            throw ArgumentError('مسار المرفق خارج مساحة تخزين الملاحظة.');
          }
          final existing = await _noteFileStore.resolveExistingManagedFile(
            attachment.localPath,
            pageId: normalizedPageId,
          );
          if (existing == null) {
            throw StateError('ملف المرفق غير موجود أو غير آمن.');
          }
          final previous = resolvedAttachmentPaths[attachment.id];
          if (previous != null && previous != existing) {
            throw StateError('تكرر معرّف المرفق بمسارين مختلفين.');
          }
          resolvedAttachmentPaths[attachment.id] = existing;
        }
        attachmentPreflightSpan.succeed(
          metadata: {
            'resolved_attachment_count': resolvedAttachmentPaths.length,
          },
        );
      } catch (error, stackTrace) {
        attachmentPreflightSpan.fail(error, stackTrace);
        rethrow;
      }

      final db = await _database;
      var contentChanged = false;
      final transactionSpan = NoteLogService.instance.beginSpan(
        scope: 'notes.data.notes_repository',
        operation: 'notes_markdown_save_sql_transaction',
        parentTraceId: saveSpan.traceId,
      );
      late final NotePage savedPage;
      try {
        savedPage = await db.transaction<NotePage>((txn) async {
          return NotesSearchIndex.withPageBatch(
            txn,
            normalizedPageId,
            () async {
              final pageRows = await txn.query(
                'note_pages',
                where: 'id = ? AND deleted_at IS NULL',
                whereArgs: [normalizedPageId],
                limit: 1,
              );
              if (pageRows.isEmpty) {
                throw StateError('الملاحظة المطلوب حفظها غير موجودة.');
              }
              final current = NotePage.fromMap(pageRows.single);
              contentChanged = current.contentMd != contentMd;
              if (contentChanged &&
                  current.contentVersion != expectedContentVersion) {
                throw NoteContentConflictException(
                  expectedVersion: expectedContentVersion,
                  actualVersion: current.contentVersion,
                );
              }

              for (final attachment in attachments) {
                if (attachment.id.trim().isEmpty ||
                    attachment.pageId != normalizedPageId ||
                    attachment.fileName.trim().isEmpty ||
                    attachment.localPath.trim().isEmpty ||
                    !_markdownAttachmentIds(contentMd)
                        .contains(attachment.id)) {
                  throw ArgumentError(
                    'بيانات المرفق غير مكتملة أو لا يوجد مرجع له في Markdown.',
                  );
                }
                final owners = await txn.query(
                  'note_attachments',
                  columns: ['page_id'],
                  where: 'id = ?',
                  whereArgs: [attachment.id],
                  limit: 1,
                );
                if (owners.isNotEmpty &&
                    owners.single['page_id']?.toString() != normalizedPageId) {
                  throw StateError('معرّف المرفق مرتبط بملاحظة أخرى.');
                }
                await txn.insert('note_attachments', {
                  'id': attachment.id,
                  'page_id': normalizedPageId,
                  'file_name': attachment.fileName,
                  'mime_type': attachment.mimeType,
                  'local_path': resolvedAttachmentPaths[attachment.id]!,
                  'size_bytes': attachment.sizeBytes,
                  'checksum': attachment.checksum,
                  'created_at': attachment.createdAt.toIso8601String(),
                  'updated_at': DateTime.now().toIso8601String(),
                  'deleted_at': null,
                }, conflictAlgorithm: ConflictAlgorithm.replace);
              }

              if (!contentChanged) return current;

              await _captureMarkdownRevisionIfNeeded(txn, current);
              final now = DateTime.now().toIso8601String();
              final changed = await txn.rawUpdate(
                '''
                UPDATE note_pages
                SET content_md = ?,
                    content_version = content_version + 1,
                    updated_at = ?
                WHERE id = ?
                  AND deleted_at IS NULL
                  AND content_version = ?
                ''',
                [contentMd, now, normalizedPageId, expectedContentVersion],
              );
              if (changed != 1) {
                final latestRows = await txn.query(
                  'note_pages',
                  columns: ['content_version'],
                  where: 'id = ?',
                  whereArgs: [normalizedPageId],
                  limit: 1,
                );
                final actualVersion = latestRows.isEmpty
                    ? expectedContentVersion
                    : (latestRows.single['content_version'] as num?)?.toInt() ??
                          expectedContentVersion;
                throw NoteContentConflictException(
                  expectedVersion: expectedContentVersion,
                  actualVersion: actualVersion,
                );
              }

              final savedRows = await txn.query(
                'note_pages',
                where: 'id = ?',
                whereArgs: [normalizedPageId],
                limit: 1,
              );
              return NotePage.fromMap(savedRows.single);
            },
            parentTraceId: transactionSpan.traceId,
          );
        });
        transactionSpan.succeed(metadata: {'content_changed': contentChanged});
      } catch (error, stackTrace) {
        transactionSpan.fail(error, stackTrace);
        rethrow;
      }

      final referenceIndexSpan = NoteLogService.instance.beginSpan(
        scope: 'notes.data.notes_repository',
        operation: 'notes_markdown_save_reference_index',
        parentTraceId: saveSpan.traceId,
      );
      try {
        final indexed = await NoteReferenceIndex.rebuildPage(
          db,
          normalizedPageId,
          parentTraceId: referenceIndexSpan.traceId,
        );
        referenceIndexSpan.succeed(
          metadata: {'reference_index_succeeded': indexed},
        );
      } catch (error, stackTrace) {
        referenceIndexSpan.fail(error, stackTrace);
        rethrow;
      }

      // Reconcile only when the saved source has orphaned or soft-deleted
      // attachment metadata. Normal typing should not repeatedly scan the page's
      // entire media directory or every retained revision.
      final attachmentReconciliationSpan = NoteLogService.instance.beginSpan(
        scope: 'notes.data.notes_repository',
        operation: 'notes_markdown_save_attachment_reconciliation',
        parentTraceId: saveSpan.traceId,
      );
      try {
        final attachmentRows = await db.query(
          'note_attachments',
          columns: ['id', 'deleted_at'],
          where: 'page_id = ?',
          whereArgs: [normalizedPageId],
        );
        final shouldReconcileAttachments = attachmentRows.any((row) {
          final id = row['id']?.toString() ?? '';
          if (id.isEmpty) return false;
          final isReferenced = contentMd.contains(
            'observant-attachment://' + id,
          );
          return !isReferenced || (isReferenced && row['deleted_at'] != null);
        });
        var reconciliationFailed = false;
        if (shouldReconcileAttachments) {
          try {
            await _attachmentCleanupService(db).reconcilePage(normalizedPageId);
          } catch (error, stackTrace) {
            reconciliationFailed = true;
            NoteLogService.instance.recordCaught(
              scope: 'notes.data.note_attachment_cleanup',
              event: 'post_save_reconciliation_failed',
              level: 'warning',
              message: 'Attachment retention reconciliation will be retried.',
              error: error,
              stackTrace: stackTrace,
            );
          }
        }
        attachmentReconciliationSpan.succeed(
          metadata: {
            'attachment_row_count': attachmentRows.length,
            'reconciliation_required': shouldReconcileAttachments,
            'reconciliation_failed': reconciliationFailed,
          },
        );
      } catch (error, stackTrace) {
        attachmentReconciliationSpan.fail(error, stackTrace);
        rethrow;
      }

      saveSpan.succeed(
        metadata: {
          'content_changed': contentChanged,
          'attachment_count': attachments.length,
        },
      );
      return savedPage;
    } catch (error, stackTrace) {
      saveSpan.fail(error, stackTrace);
      rethrow;
    }
  }

  /// Updates title and summary only; it never writes content_md.
  Future<NotePage> updatePageMetadata({
    required String pageId,
    required String title,
    String? summary,
  }) async {
    final normalizedPageId = pageId.trim();
    if (normalizedPageId.isEmpty) {
      throw ArgumentError.value(pageId, 'pageId', 'معرّف الصفحة مطلوب.');
    }
    final normalizedTitle = title.trim();
    final normalizedSummary = _trimToNull(summary);

    await initialize();
    final db = await _database;
    var titleChanged = false;
    final updatedPage = await db.transaction<NotePage>((txn) async {
      return NotesSearchIndex.withPageBatch(txn, normalizedPageId, () async {
        final rows = await txn.query(
          'note_pages',
          where: 'id = ? AND deleted_at IS NULL',
          whereArgs: [normalizedPageId],
          limit: 1,
        );
        if (rows.isEmpty) {
          throw StateError('الملاحظة المطلوب تحديث بياناتها غير موجودة.');
        }

        final current = NotePage.fromMap(rows.single);
        titleChanged = current.title != normalizedTitle;
        if (current.title == normalizedTitle &&
            current.summary == normalizedSummary) {
          return current;
        }

        final changed = await txn.update(
          'note_pages',
          {
            'title': normalizedTitle,
            'summary': normalizedSummary,
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'id = ? AND deleted_at IS NULL',
          whereArgs: [normalizedPageId],
        );
        if (changed != 1) {
          throw StateError('تعذر تحديث بيانات الملاحظة.');
        }

        final updatedRows = await txn.query(
          'note_pages',
          where: 'id = ?',
          whereArgs: [normalizedPageId],
          limit: 1,
        );
        return NotePage.fromMap(updatedRows.single);
      });
    });
    if (titleChanged) await NoteReferenceIndex.rebuildPending(db);
    return updatedPage;
  }

  Future<NotePage?> getPageById(String pageId) async {
    final db = await _database;
    final rows = await db.query(
      'note_pages',
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: [pageId],
      limit: 1,
    );
    return rows.isEmpty ? null : NotePage.fromMap(rows.first);
  }

  /// Returns active page-title suggestions for the editor's `[[` completion.
  /// Prefix and infix matches are supported; the current page is excluded.
  Future<List<NotePageCollectionEntry>> suggestPageTitles(
    String query, {
    String? excludePageId,
    int limit = 8,
  }) async {
    final normalized = query.trim().toLowerCase();
    final db = await _database;
    final conditions = <String>[
      'p.deleted_at IS NULL',
      'p.archived_at IS NULL',
      'c.archived_at IS NULL',
      "TRIM(COALESCE(p.title, '')) != ''",
    ];
    final args = <Object?>[];
    if (excludePageId != null && excludePageId.isNotEmpty) {
      conditions.add('p.id != ?');
      args.add(excludePageId);
    }
    if (normalized.isNotEmpty) {
      conditions.add('''(
        instr(lower(p.title), ?) > 0
        OR EXISTS (
          SELECT 1 FROM note_links a
          WHERE a.page_id = p.id AND a.target_type = 'obsidian_alias'
            AND instr(lower(a.target_id), ?) > 0
        )
      )''');
      args.addAll([normalized, normalized]);
    }
    final rows = await db.rawQuery(
      '''
      SELECT p.*, c.name AS linked_category_name,
             c.color_value AS linked_category_color
      FROM note_pages p
      INNER JOIN note_categories c ON c.id = p.category_id
      WHERE ${conditions.join(' AND ')}
      ORDER BY p.is_pinned DESC, p.updated_at DESC, p.title COLLATE NOCASE ASC
      LIMIT ?
    ''',
      [...args, limit.clamp(1, 20).toInt()],
    );
    return rows
        .map(
          (row) => NotePageCollectionEntry(
            page: NotePage.fromMap(Map<String, Object?>.from(row)),
            categoryName: row['linked_category_name']?.toString() ?? '',
            categoryColorValue: row['linked_category_color'] is num
                ? (row['linked_category_color'] as num).toInt()
                : int.tryParse(row['linked_category_color']?.toString() ?? ''),
            preview: '',
          ),
        )
        .toList(growable: false);
  }

  /// Returns distinct tags derived from Markdown, ordered by use.
  Future<List<String>> suggestTags(String query, {int limit = 8}) async {
    await initialize();
    final normalized = query
        .trim()
        .replaceFirst(RegExp(r'^#+'), '')
        .toLowerCase();
    final db = await _database;
    final rows = await db.rawQuery(
      '''
      SELECT r.target_id, MIN(r.label) AS label,
             COUNT(DISTINCT r.source_page_id) AS usage_count
      FROM note_markdown_references r
      INNER JOIN note_index_state reference_state
        ON reference_state.page_id = r.source_page_id
       AND reference_state.index_name = 'references'
       AND reference_state.status = 'indexed'
       AND reference_state.source_content_version = r.source_content_version
      INNER JOIN note_pages p ON p.id = r.source_page_id
      INNER JOIN note_categories c ON c.id = p.category_id
      WHERE r.target_type = 'obsidian_tag'
        AND r.status = 'valid'
        AND p.deleted_at IS NULL AND p.archived_at IS NULL
        AND c.archived_at IS NULL
        AND (? = '' OR instr(lower(r.target_id), ?) > 0)
      GROUP BY r.target_id
      ORDER BY usage_count DESC, r.target_id COLLATE NOCASE ASC
      LIMIT ?
      ''',
      [normalized, normalized, limit.clamp(1, 20).toInt()],
    );
    return rows
        .map((row) {
          final label = row['label']?.toString().trim() ?? '';
          return label.isNotEmpty ? label : row['target_id']?.toString() ?? '';
        })
        .where((tag) => tag.isNotEmpty)
        .toList(growable: false);
  }

  /// Resolves a wiki-link title only when it identifies exactly one active
  /// page. Ambiguous titles are deliberately left unresolved rather than
  /// opening an arbitrary page.
  Future<NotePage?> findPageByExactTitle(
    String title, {
    String? excludePageId,
  }) async {
    final normalized = title.trim();
    if (normalized.isEmpty) return null;
    final db = await _database;
    final rows = await db.rawQuery(
      '''
      SELECT DISTINCT p.*
      FROM note_pages p
      INNER JOIN note_categories c ON c.id = p.category_id
      LEFT JOIN note_links a
        ON a.page_id = p.id AND a.target_type = 'obsidian_alias'
      WHERE p.deleted_at IS NULL AND p.archived_at IS NULL AND c.archived_at IS NULL
        AND (LOWER(TRIM(p.title)) = LOWER(?) OR LOWER(TRIM(a.target_id)) = LOWER(?))
        ${excludePageId == null ? '' : 'AND p.id != ?'}
      LIMIT 2
    ''',
      excludePageId == null
          ? [normalized, normalized]
          : [normalized, normalized, excludePageId],
    );
    if (rows.length != 1) return null;
    return NotePage.fromMap(rows.single);
  }

  /// Returns active notes that contain an Obsidian wiki-link to [pageId].
  /// Returns active source notes whose current Markdown points to [pageId].
  Future<List<NotePageCollectionEntry>> getPageBacklinks(String pageId) async {
    await initialize();
    final db = await _database;
    final rows = await db.rawQuery(
      '''
      SELECT DISTINCT source.*, c.name AS linked_category_name,
             c.color_value AS linked_category_color
      FROM note_markdown_references r
      INNER JOIN note_index_state reference_state
        ON reference_state.page_id = r.source_page_id
       AND reference_state.index_name = 'references'
       AND reference_state.status = 'indexed'
       AND reference_state.source_content_version = r.source_content_version
      INNER JOIN note_pages source ON source.id = r.source_page_id
      INNER JOIN note_categories c ON c.id = source.category_id
      INNER JOIN note_pages target ON target.id = r.target_id
      INNER JOIN note_categories target_category ON target_category.id = target.category_id
      WHERE r.target_type = 'obsidian_page'
        AND r.status IN ('resolved', 'unresolved_anchor')
        AND r.target_id = ?
        AND source.deleted_at IS NULL
        AND source.archived_at IS NULL
        AND c.archived_at IS NULL
        AND target.deleted_at IS NULL
        AND target.archived_at IS NULL
        AND target_category.archived_at IS NULL
      ORDER BY source.is_pinned DESC, source.updated_at DESC, source.created_at DESC
      ''',
      [pageId],
    );
    return rows
        .map((row) {
          final page = NotePage.fromMap(Map<String, Object?>.from(row));
          return NotePageCollectionEntry(
            page: page,
            categoryName: row['linked_category_name']?.toString() ?? '',
            categoryColorValue: row['linked_category_color'] is num
                ? (row['linked_category_color'] as num).toInt()
                : int.tryParse(row['linked_category_color']?.toString() ?? ''),
            preview: page.summary ?? '',
          );
        })
        .toList(growable: false);
  }

  /// Returns tags extracted from the current Markdown source.
  Future<List<String>> getPageTags(String pageId) async {
    await initialize();
    final db = await _database;
    final rows = await db.rawQuery(
      '''
      SELECT r.target_id, r.label
      FROM note_markdown_references r
      INNER JOIN note_index_state s
        ON s.page_id = r.source_page_id
       AND s.index_name = 'references'
       AND s.status = 'indexed'
       AND s.source_content_version = r.source_content_version
      WHERE r.source_page_id = ?
        AND r.target_type = ?
        AND r.status = ?
      ORDER BY r.target_id COLLATE NOCASE ASC
      ''',
      [pageId, 'obsidian_tag', 'valid'],
    );
    final seen = <String>{};
    final tags = <String>[];
    for (final row in rows) {
      final tagId = row['target_id']?.toString() ?? '';
      final label = row['label']?.toString().trim() ?? '';
      final value = label.isNotEmpty ? label : tagId;
      if (value.isNotEmpty && seen.add(value.toLowerCase())) tags.add(value);
    }
    return tags;
  }

  /// Finds active pages carrying [tag] in their canonical Markdown source.
  Future<List<NotePageCollectionEntry>> getPagesByTag(String tag) async {
    await initialize();
    final normalized = tag
        .trim()
        .replaceFirst(RegExp(r'^#+'), '')
        .toLowerCase();
    if (normalized.isEmpty) return const [];
    final db = await _database;
    final rows = await db.rawQuery(
      '''
      SELECT DISTINCT p.*, c.name AS linked_category_name,
             c.color_value AS linked_category_color
      FROM note_markdown_references r
      INNER JOIN note_index_state reference_state
        ON reference_state.page_id = r.source_page_id
       AND reference_state.index_name = 'references'
       AND reference_state.status = 'indexed'
       AND reference_state.source_content_version = r.source_content_version
      INNER JOIN note_pages p ON p.id = r.source_page_id
      INNER JOIN note_categories c ON c.id = p.category_id
      WHERE r.target_type = 'obsidian_tag'
        AND r.target_id = ?
        AND r.status = 'valid'
        AND p.deleted_at IS NULL
        AND p.archived_at IS NULL
        AND c.archived_at IS NULL
      ORDER BY p.is_pinned DESC, p.updated_at DESC, p.created_at DESC
      ''',
      [normalized],
    );
    return rows
        .map(
          (row) => NotePageCollectionEntry(
            page: NotePage.fromMap(Map<String, Object?>.from(row)),
            categoryName: row['linked_category_name']?.toString() ?? '',
            categoryColorValue: row['linked_category_color'] is num
                ? (row['linked_category_color'] as num).toInt()
                : int.tryParse(row['linked_category_color']?.toString() ?? ''),
            preview: '',
          ),
        )
        .toList(growable: false);
  }

  /// Returns aliases attached to a page. Aliases are typed local note-link
  /// metadata stored in the same SQLite database as the page.
  Future<List<String>> getPageAliases(String pageId) async {
    final db = await _database;
    final rows = await db.query(
      'note_links',
      columns: ['target_id', 'metadata_json'],
      where: 'page_id = ? AND target_type = ?',
      whereArgs: [pageId, 'obsidian_alias'],
      orderBy: 'target_id COLLATE NOCASE ASC',
    );
    final aliases = <String>[];
    for (final row in rows) {
      final metadata = _decodeLinkMetadata(row['metadata_json']);
      final label = metadata['label']?.toString().trim();
      final value = label?.isNotEmpty == true
          ? label!
          : row['target_id']?.toString() ?? '';
      if (value.isNotEmpty) aliases.add(value);
    }
    return NotePageMetadataCodec.normalizeAliases(aliases);
  }

  /// Returns user-defined page properties with their original YAML-like type.
  /// Legacy rows without `value_type` are treated as text.
  Future<List<NotePagePropertyValue>> getPagePropertyValues(
    String pageId,
  ) async {
    final db = await _database;
    final rows = await db.query(
      'note_links',
      columns: ['target_id', 'metadata_json'],
      where: 'page_id = ? AND target_type = ?',
      whereArgs: [pageId, 'obsidian_property'],
      orderBy: 'target_id COLLATE NOCASE ASC',
    );
    final values = <NotePagePropertyValue>[];
    for (final row in rows) {
      final metadata = _decodeLinkMetadata(row['metadata_json']);
      final label = metadata['label']?.toString().trim();
      final key = label?.isNotEmpty == true
          ? label!
          : row['target_id']?.toString() ?? '';
      final storedType =
          metadata['value_type']?.toString().toLowerCase() ?? 'text';
      final type =
          NotePageMetadataCodec.supportedPropertyTypes.contains(storedType)
          ? storedType
          : 'text';
      final value = NotePageMetadataCodec.normalizeTypedValue(
        type,
        metadata['value'],
      );
      if (key.isNotEmpty && value != null) {
        values.add(NotePagePropertyValue(key: key, type: type, value: value));
      }
    }
    return NotePageMetadataCodec.normalizeTypedProperties(values);
  }

  /// Backward-compatible text projection for older UI callers.
  Future<Map<String, String>> getPageProperties(String pageId) async {
    final values = await getPagePropertyValues(pageId);
    return Map.unmodifiable({
      for (final property in values)
        property.key: property.value is List
            ? (property.value as List).join(', ')
            : property.value?.toString() ?? '',
    });
  }

  /// Replaces aliases and typed properties atomically. No new SQLite or
  /// Supabase tables are needed: metadata remains in the existing note_links table.
  Future<void> savePageMetadata({
    required String pageId,
    required Iterable<String> aliases,
    required Map<String, String> properties,
  }) async {
    await saveTypedPageMetadata(
      pageId: pageId,
      aliases: aliases,
      properties: properties.entries.map(
        (entry) => NotePagePropertyValue(
          key: entry.key,
          type: 'text',
          value: entry.value,
        ),
      ),
    );
  }

  Future<void> saveTypedPageMetadata({
    required String pageId,
    required Iterable<String> aliases,
    required Iterable<NotePagePropertyValue> properties,
  }) async {
    final db = await _database;
    var aliasesChanged = false;
    await db.transaction((txn) async {
      final page = await _getPageOrThrow(txn, pageId);
      final currentRows = await txn.query(
        'note_links',
        where: 'page_id = ? AND target_type IN (?, ?)',
        whereArgs: [pageId, 'obsidian_alias', 'obsidian_property'],
      );
      final existingByKey = <String, NoteLink>{};
      for (final row in currentRows) {
        final link = NoteLink.fromMap(row);
        existingByKey['${link.targetType}|${link.targetId}'] = link;
      }

      final nextAliases = NotePageMetadataCodec.normalizeAliases(
        aliases,
        title: page.title,
      );
      final normalizedProperties =
          NotePageMetadataCodec.normalizeTypedProperties(properties);
      final nextAliasIds = nextAliases
          .map(NotePageMetadataCodec.normalizeIdentifier)
          .toSet();
      final currentAliasIds = existingByKey.values
          .where((link) => link.targetType == 'obsidian_alias')
          .map((link) => link.targetId.toLowerCase())
          .toSet();
      aliasesChanged =
          currentAliasIds.length != nextAliasIds.length ||
          !currentAliasIds.containsAll(nextAliasIds);

      // A duplicate alias would make [[name]] ambiguous. Reject it before
      // changing any local rows, rather than silently creating an unusable link.
      for (final aliasId in nextAliasIds) {
        final conflicts = await txn.rawQuery(
          '''
          SELECT p.id, p.title
          FROM note_pages p
          LEFT JOIN note_links a
            ON a.page_id = p.id AND a.target_type = 'obsidian_alias'
          INNER JOIN note_categories c ON c.id = p.category_id
          WHERE p.id != ? AND p.deleted_at IS NULL AND p.archived_at IS NULL
            AND c.archived_at IS NULL
            AND (LOWER(TRIM(p.title)) = ? OR LOWER(TRIM(a.target_id)) = ?)
          LIMIT 1
        ''',
          [pageId, aliasId, aliasId],
        );
        if (conflicts.isNotEmpty) {
          throw StateError('alias_conflict');
        }
      }

      final desired = <String, NoteLink>{};
      final now = DateTime.now();
      for (final alias in nextAliases) {
        final targetId = NotePageMetadataCodec.normalizeIdentifier(alias);
        final key = 'obsidian_alias|$targetId';
        final previous = existingByKey[key];
        desired[key] = NoteLink(
          id: previous?.id ?? NoteIdGenerator.create('link'),
          pageId: pageId,
          targetType: 'obsidian_alias',
          targetId: targetId,
          metadata: {'label': alias, 'source': 'page_alias'},
          createdAt: previous?.createdAt ?? now,
        );
      }
      for (final entry in normalizedProperties) {
        final targetId = NotePageMetadataCodec.normalizeIdentifier(entry.key);
        final key = 'obsidian_property|$targetId';
        final previous = existingByKey[key];
        desired[key] = NoteLink(
          id: previous?.id ?? NoteIdGenerator.create('link'),
          pageId: pageId,
          targetType: 'obsidian_property',
          targetId: targetId,
          metadata: {
            'label': entry.key,
            'value': entry.value,
            'value_type': entry.type,
            'source': 'page_property',
          },
          createdAt: previous?.createdAt ?? now,
        );
      }

      var metadataChanged = false;

      // Keep unchanged rows and IDs to avoid needless local database writes.
      for (final entry in existingByKey.entries) {
        if (desired.containsKey(entry.key)) continue;
        await txn.delete(
          'note_links',
          where: 'id = ?',
          whereArgs: [entry.value.id],
        );
        metadataChanged = true;
      }

      for (final entry in desired.entries) {
        final link = entry.value;
        final previous = existingByKey[entry.key];
        if (previous != null &&
            jsonEncode(previous.metadata) == jsonEncode(link.metadata)) {
          continue;
        }
        await txn.insert(
          'note_links',
          link.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        metadataChanged = true;
      }

      if (metadataChanged) {
        final updatedAt = DateTime.now().toIso8601String();
        await txn.update(
          'note_pages',
          {'updated_at': updatedAt},
          where: 'id = ?',
          whereArgs: [pageId],
        );
      }
    });
    if (aliasesChanged) await NoteReferenceIndex.rebuildPending(db);
  }

  /// Rebuilds Markdown-derived relationships and search projections.
  ///
  /// The relationship index is disposable and can always be recreated from
  /// note_pages.content_md. It never writes the Markdown source.
  Future<void> refreshAllObsidianReferences() async {
    final db = await _database;
    await NoteReferenceIndex.rebuildAll(db);
  }

  Future<void> refreshObsidianReferencesForPages(
    Iterable<String> pageIds,
  ) async {
    final db = await _database;
    for (final pageId
        in pageIds
            .map((id) => id.trim())
            .where((id) => id.isNotEmpty)
            .toSet()) {
      await NoteReferenceIndex.rebuildPage(db, pageId);
    }
  }

  /// Rebuilds disposable search/reference projections for one note.
  Future<bool> rebuildNoteIndex(String pageId) async {
    await initialize();
    final db = await _database;
    final searchCurrent = await NotesSearchIndex.rebuildPage(db, pageId);
    final referencesCurrent = await NoteReferenceIndex.rebuildPage(db, pageId);
    return searchCurrent && referencesCurrent;
  }

  /// Rebuilds every search and reference projection. Markdown is untouched.
  Future<bool> rebuildAllNoteIndexes() async {
    await initialize();
    final db = await _database;
    final searchRebuilt = await NotesSearchIndex.rebuildAllPages(db);
    await NoteReferenceIndex.rebuildAll(db);
    return searchRebuilt &&
        await NotesSearchIndex.isFullyCurrent(db) &&
        await NoteReferenceIndex.isFullyCurrent(db);
  }

  /// Retained for old repository call sites; references now derive from Markdown.
  Future<String?> removeIncomingReferencesForDeletedBlock(
    String blockId,
  ) async {
    return null;
  }

  /// Deleting a note never rewrites another note's Markdown source.
  Future<void> removeIncomingReferencesForDeletedPage(String pageId) async {
    final db = await _database;
    await db.rawUpdate(
      '''
      UPDATE note_index_state
      SET status = 'pending', indexed_at = NULL, last_error = NULL,
          updated_at = ?
      WHERE index_name = 'references'
        AND page_id IN (
          SELECT source_page_id FROM note_markdown_references
          WHERE target_type = 'obsidian_page' AND target_id = ?
        )
      ''',
      [DateTime.now().toIso8601String(), pageId],
    );
  }

  /// Creates a graph from active notes and their resolved internal links.
  Future<NoteKnowledgeGraphSnapshot> getKnowledgeGraphSnapshot({
    int limit = 36,
  }) async {
    await initialize();
    final db = await _database;
    final safeLimit = limit.clamp(1, 120).toInt();
    final rows = await db.rawQuery(
      '''
      SELECT p.*, c.name AS graph_category_name,
             c.color_value AS graph_category_color,
             ((SELECT COUNT(DISTINCT outgoing.target_id)
               FROM note_markdown_references outgoing
               INNER JOIN note_index_state outgoing_state
                 ON outgoing_state.page_id = outgoing.source_page_id
                AND outgoing_state.index_name = 'references'
                AND outgoing_state.status = 'indexed'
                AND outgoing_state.source_content_version = outgoing.source_content_version
               INNER JOIN note_pages target ON target.id = outgoing.target_id
               INNER JOIN note_categories target_category ON target_category.id = target.category_id
               WHERE outgoing.source_page_id = p.id
                 AND outgoing.target_id != p.id
                 AND outgoing.target_type = 'obsidian_page'
                 AND outgoing.status IN ('resolved', 'unresolved_anchor')
                 AND target.deleted_at IS NULL AND target.archived_at IS NULL
                 AND target_category.archived_at IS NULL) +
              (SELECT COUNT(DISTINCT incoming.source_page_id)
               FROM note_markdown_references incoming
               INNER JOIN note_index_state incoming_state
                 ON incoming_state.page_id = incoming.source_page_id
                AND incoming_state.index_name = 'references'
                AND incoming_state.status = 'indexed'
                AND incoming_state.source_content_version = incoming.source_content_version
               INNER JOIN note_pages source ON source.id = incoming.source_page_id
               INNER JOIN note_categories source_category ON source_category.id = source.category_id
               WHERE incoming.target_id = p.id
                 AND incoming.source_page_id != p.id
                 AND incoming.target_type = 'obsidian_page'
                 AND incoming.status IN ('resolved', 'unresolved_anchor')
                 AND source.deleted_at IS NULL AND source.archived_at IS NULL
                 AND source_category.archived_at IS NULL)) AS graph_degree
      FROM note_pages p
      INNER JOIN note_categories c ON c.id = p.category_id
      WHERE p.deleted_at IS NULL AND p.archived_at IS NULL
        AND c.archived_at IS NULL
      ORDER BY graph_degree DESC, p.is_pinned DESC, p.updated_at DESC, p.id ASC
      LIMIT ?
      ''',
      [safeLimit],
    );
    if (rows.isEmpty) {
      return const NoteKnowledgeGraphSnapshot(nodes: [], edges: []);
    }

    final pagesById = <String, NoteKnowledgeGraphNode>{};
    for (final row in rows) {
      final page = NotePage.fromMap(Map<String, Object?>.from(row));
      pagesById[page.id] = NoteKnowledgeGraphNode(
        page: page,
        categoryName: row['graph_category_name']?.toString() ?? '',
        categoryColorValue: row['graph_category_color'] is num
            ? (row['graph_category_color'] as num).toInt()
            : int.tryParse(row['graph_category_color']?.toString() ?? ''),
      );
    }
    final ids = pagesById.keys.toList(growable: false);
    final placeholders = List.filled(ids.length, '?').join(', ');
    final edgeRows = await db.rawQuery(
      '''
      SELECT r.source_page_id AS source_id, r.target_id AS target_id,
             r.metadata_json AS metadata_json
      FROM note_markdown_references r
      INNER JOIN note_index_state source_state
        ON source_state.page_id = r.source_page_id
       AND source_state.index_name = 'references'
       AND source_state.status = 'indexed'
       AND source_state.source_content_version = r.source_content_version
      INNER JOIN note_pages source ON source.id = r.source_page_id
      INNER JOIN note_pages target ON target.id = r.target_id
      INNER JOIN note_categories target_category ON target_category.id = target.category_id
      WHERE r.target_type = 'obsidian_page'
        AND r.status IN ('resolved', 'unresolved_anchor')
        AND r.source_page_id IN ($placeholders)
        AND r.target_id IN ($placeholders)
        AND target.deleted_at IS NULL AND target.archived_at IS NULL
        AND target_category.archived_at IS NULL
      ''',
      [...ids, ...ids],
    );

    final edges = <NoteKnowledgeGraphEdge>[];
    final degrees = <String, int>{for (final id in ids) id: 0};
    final seenEdges = <String>{};
    for (final row in edgeRows) {
      final source = row['source_id']?.toString() ?? '';
      final target = row['target_id']?.toString() ?? '';
      if (source.isEmpty || target.isEmpty || source == target) continue;
      final key = '$source|$target';
      if (!seenEdges.add(key)) continue;
      final metadata = _decodeLinkMetadata(row['metadata_json']);
      edges.add(
        NoteKnowledgeGraphEdge(
          sourcePageId: source,
          targetPageId: target,
          isEmbed: metadata['embed'] == true,
        ),
      );
      degrees[source] = (degrees[source] ?? 0) + 1;
      degrees[target] = (degrees[target] ?? 0) + 1;
    }
    final nodes = pagesById.values
        .map(
          (node) => NoteKnowledgeGraphNode(
            page: node.page,
            categoryName: node.categoryName,
            categoryColorValue: node.categoryColorValue,
            connectionCount: degrees[node.page.id] ?? 0,
          ),
        )
        .toList(growable: false);
    return NoteKnowledgeGraphSnapshot(nodes: nodes, edges: edges);
  }

  /// Finds active notes sharing a Markdown-derived typed reference or tag.
  Future<List<NotePageCollectionEntry>> getSmartConnections(
    String pageId, {
    int limit = 8,
  }) async {
    await initialize();
    final db = await _database;
    final rows = await db.rawQuery(
      '''
      SELECT p.*, c.name AS linked_category_name,
             c.color_value AS linked_category_color,
             COUNT(DISTINCT (other.target_type || '|' || other.target_id)) AS match_count
      FROM note_markdown_references mine
      INNER JOIN note_index_state mine_state
        ON mine_state.page_id = mine.source_page_id
       AND mine_state.index_name = 'references'
       AND mine_state.status = 'indexed'
       AND mine_state.source_content_version = mine.source_content_version
      INNER JOIN note_markdown_references other
        ON other.target_type = mine.target_type
       AND other.target_id = mine.target_id
       AND other.source_page_id != mine.source_page_id
      INNER JOIN note_index_state other_state
        ON other_state.page_id = other.source_page_id
       AND other_state.index_name = 'references'
       AND other_state.status = 'indexed'
       AND other_state.source_content_version = other.source_content_version
      INNER JOIN note_pages p ON p.id = other.source_page_id
      INNER JOIN note_categories c ON c.id = p.category_id
      WHERE mine.source_page_id = ?
        AND mine.target_type IN (
          'obsidian_tag', 'obsidian_page', 'quran_ayah',
          'dhikr', 'schedule_task', 'project', 'external_link'
        )
        AND mine.status IN ('valid', 'resolved', 'unresolved_anchor')
        AND other.status IN ('valid', 'resolved', 'unresolved_anchor')
        AND p.deleted_at IS NULL AND p.archived_at IS NULL
        AND c.archived_at IS NULL
      GROUP BY p.id
      ORDER BY match_count DESC, p.is_pinned DESC, p.updated_at DESC
      LIMIT ?
      ''',
      [pageId, limit.clamp(1, 30).toInt()],
    );
    return rows
        .map(
          (row) => NotePageCollectionEntry(
            page: NotePage.fromMap(Map<String, Object?>.from(row)),
            categoryName: row['linked_category_name']?.toString() ?? '',
            categoryColorValue: row['linked_category_color'] is num
                ? (row['linked_category_color'] as num).toInt()
                : int.tryParse(row['linked_category_color']?.toString() ?? ''),
            preview: row['match_count']?.toString() ?? '1',
          ),
        )
        .toList(growable: false);
  }

  /// Updates page Metadata without writing the Markdown source or content version.
  Future<void> updatePage(NotePage page) async {
    final db = await _database;
    final updated = page.copyWith(updatedAt: DateTime.now());
    final values = updated.toMap()
      ..remove('id')
      ..remove('created_at')
      ..remove('last_opened_at')
      ..remove('content_md')
      ..remove('content_version');
    await db.transaction((txn) async {
      await _getPageOrThrow(txn, updated.id);
      final destination = await _getCategoryOrThrow(txn, updated.categoryId);
      if (destination.isArchived) {
        throw StateError('لا يمكن حفظ الصفحة داخل قسم مؤرشف.');
      }
      final changed = await txn.update(
        'note_pages',
        values,
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [updated.id],
      );
      if (changed != 1) throw StateError('الصفحة المطلوبة غير موجودة.');
    });
  }

  Future<void> movePage(String pageId, String destinationCategoryId) async {
    final db = await _database;
    final now = DateTime.now();
    await db.transaction((txn) async {
      final destination = await _getCategoryOrThrow(txn, destinationCategoryId);
      if (destination.isArchived) {
        throw StateError('لا يمكن نقل الصفحة إلى قسم مؤرشف.');
      }
      final changed = await txn.update(
        'note_pages',
        {
          'category_id': destinationCategoryId,
          'updated_at': now.toIso8601String(),
        },
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [pageId],
      );
      if (changed == 0) throw StateError('الصفحة المطلوبة غير موجودة.');
    });
  }

  Future<void> markPageOpened(String pageId) async {
    final db = await _database;
    final now = DateTime.now().toIso8601String();
    await db.update(
      'note_pages',
      {'last_opened_at': now},
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: [pageId],
    );
  }

  Future<void> setPinned(String pageId, bool isPinned) =>
      _setPageFlag(pageId, 'is_pinned', isPinned);

  Future<void> setFavorite(String pageId, bool isFavorite) =>
      _setPageFlag(pageId, 'is_favorite', isFavorite);

  Future<void> archivePage(String pageId) =>
      _setPageTimestamp(pageId, 'archived_at', DateTime.now());

  Future<void> restoreArchivedPage(String pageId) =>
      _setPageTimestamp(pageId, 'archived_at', null);

  Future<void> deletePage(String pageId) =>
      _setPageTimestamp(pageId, 'deleted_at', DateTime.now());

  Future<void> restoreDeletedPage(String pageId) =>
      _setPageTimestamp(pageId, 'deleted_at', null);

  /// Permanently removes a page. SQLite cascades its revisions, attachments,
  /// and source-owned derived links. References from other notes are retained
  /// as unresolved relationships; their Markdown text is never rewritten.
  Future<void> permanentlyDeletePage(String pageId) async {
    final db = await _database;
    final cleanup = _attachmentCleanupService(db);
    await db.transaction((txn) async {
      final rows = await txn.query(
        'note_pages',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [pageId],
        limit: 1,
      );
      if (rows.isEmpty) {
        await txn.insert('note_library_meta', {
          'key': '$_permanentDeleteJournalKeyPrefix$pageId',
          'value': '1',
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        return;
      }
      // Queue managed page media before SQLite cascades attachment/revision
      // rows. The cleanup queue itself intentionally survives that cascade.
      await cleanup.queuePageFilesForPermanentDeletion(txn, pageId);
      await txn.insert('note_library_meta', {
        'key': '$_permanentDeleteJournalKeyPrefix$pageId',
        'value': '1',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.delete('note_pages', where: 'id = ?', whereArgs: [pageId]);
    });
    await cleanup.drainCleanupQueue();
    await NoteReferenceIndex.rebuildPending(db);

    // This marker remains for compatibility with the retired block editor's
    // old recovery artifacts. The Markdown editor creates no durable drafts.
    try {
      await _autosaveJournalStore.remove(pageId);
    } catch (_) {
      // A stale journal cannot recreate a page because recovery is disabled.
    }
  }

  Future<List<NotePage>> searchPages(
    String query, {
    String? categoryId,
    int limit = 100,
  }) async {
    final entries = await searchPageEntries(
      query,
      categoryId: categoryId,
      limit: limit,
    );
    return entries.map((entry) => entry.page).toList(growable: false);
  }

  /// Persists metadata only after the binary has been committed to managed storage.
  Future<NoteAttachment> addAttachment(NoteAttachment attachment) async {
    if (attachment.id.trim().isEmpty ||
        attachment.pageId.trim().isEmpty ||
        attachment.fileName.trim().isEmpty ||
        attachment.localPath.trim().isEmpty) {
      throw ArgumentError('معرّف المرفق والصفحة والاسم والمسار المحلي مطلوبة.');
    }
    if (!NoteFileStore.isManagedPathForPage(
      attachment.localPath,
      attachment.pageId,
    )) {
      throw ArgumentError('مسار المرفق يجب أن يكون داخل مساحة تخزين الصفحة.');
    }
    final safePath = await _noteFileStore.resolveExistingManagedFile(
      attachment.localPath,
      pageId: attachment.pageId,
    );
    if (safePath == null) throw StateError('ملف المرفق غير موجود أو غير آمن.');
    final db = await _database;
    return db.transaction<NoteAttachment>((txn) async {
      return NotesSearchIndex.withPageBatch(txn, attachment.pageId, () async {
        await _getPageOrThrow(txn, attachment.pageId);
        final owners = await txn.query(
          'note_attachments',
          columns: ['page_id'],
          where: 'id = ?',
          whereArgs: [attachment.id],
          limit: 1,
        );
        if (owners.isNotEmpty &&
            owners.single['page_id']?.toString() != attachment.pageId) {
          throw StateError('معرّف المرفق مستخدم في صفحة أخرى.');
        }
        final now = DateTime.now();
        final persisted = NoteAttachment(
          id: attachment.id,
          pageId: attachment.pageId,
          fileName: attachment.fileName.trim(),
          mimeType: attachment.mimeType,
          localPath: safePath,
          sizeBytes: attachment.sizeBytes,
          checksum: attachment.checksum,
          createdAt: attachment.createdAt,
          updatedAt: now,
        );
        await txn.insert(
          'note_attachments',
          persisted.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await txn.update(
          'note_pages',
          {'updated_at': now.toIso8601String()},
          where: 'id = ?',
          whereArgs: [attachment.pageId],
        );
        return persisted;
      });
    });
  }

  /// Marks an attachment as removed without dropping its metadata immediately.
  /// The local file can be deleted after this transaction succeeds.
  Future<NoteAttachment?> markAttachmentDeleted(String attachmentId) async {
    final db = await _database;
    return db.transaction<NoteAttachment?>((txn) async {
      final rows = await txn.query(
        'note_attachments',
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [attachmentId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      final attachment = NoteAttachment.fromMap(rows.first);
      final now = DateTime.now();
      final updated = NoteAttachment(
        id: attachment.id,
        pageId: attachment.pageId,
        fileName: attachment.fileName,
        mimeType: attachment.mimeType,
        localPath: attachment.localPath,
        sizeBytes: attachment.sizeBytes,
        checksum: attachment.checksum,
        createdAt: attachment.createdAt,
        updatedAt: now,
        deletedAt: now,
      );
      await txn.update(
        'note_attachments',
        updated.toMap(),
        where: 'id = ?',
        whereArgs: [attachmentId],
      );
      await txn.update(
        'note_pages',
        {'updated_at': now.toIso8601String()},
        where: 'id = ?',
        whereArgs: [attachment.pageId],
      );

      return updated;
    });
  }

  /// Reads authoritative attachment metadata by globally unique ID.
  /// The owning page is validated by callers before the path is opened.
  Future<NoteAttachment?> getAttachmentById(String attachmentId) async {
    final normalizedId = attachmentId.trim();
    if (normalizedId.isEmpty) return null;
    final db = await _database;
    final rows = await db.query(
      'note_attachments',
      where: 'id = ?',
      whereArgs: [normalizedId],
      limit: 1,
    );
    return rows.isEmpty ? null : NoteAttachment.fromMap(rows.single);
  }

  /// Explicit maintenance entry point for one Markdown page.
  Future<NoteAttachmentCleanupReport> cleanupPageAttachments(
    String pageId,
  ) async {
    await initialize();
    final db = await _database;
    return _attachmentCleanupService(db).reconcilePage(pageId);
  }

  /// Runs retention checks for the active note library and resumes queued
  /// deletions. It is suitable for a low-priority maintenance action.
  Future<int> runAttachmentMaintenance({int limit = 1000}) async {
    await initialize();
    final db = await _database;
    return _attachmentCleanupService(db).runAllPages(limit: limit);
  }

  Future<List<NoteAttachment>> getAttachments(String pageId) async {
    final db = await _database;
    final rows = await db.query(
      'note_attachments',
      where: 'page_id = ? AND deleted_at IS NULL',
      whereArgs: [pageId],
      orderBy: 'created_at ASC, id ASC',
    );
    return rows.map(NoteAttachment.fromMap).toList(growable: false);
  }

  /// Includes soft-deleted metadata so startup migration can distinguish a
  /// deliberately removed attachment from a legacy embed without a DB row.
  Future<List<NoteAttachment>> getAllAttachments(String pageId) async {
    final db = await _database;
    final rows = await db.query(
      'note_attachments',
      where: 'page_id = ?',
      whereArgs: [pageId],
      orderBy: 'created_at ASC, id ASC',
    );
    return rows.map(NoteAttachment.fromMap).toList(growable: false);
  }

  /// Finds visible note pages linked to a Quran, dhikr, task, or future entity.
  /// The source entity remains owned by its original feature; only the link and
  /// note metadata are read here.
  Future<List<NotePageCollectionEntry>> getPagesLinkedToTarget({
    required String targetType,
    required String targetId,
  }) async {
    if (targetType.trim().isEmpty || targetId.trim().isEmpty) {
      throw ArgumentError('نوع العنصر ومعرّفه مطلوبان.');
    }
    await initialize();
    final db = await _database;
    final rows = await db.rawQuery(
      '''
      SELECT DISTINCT p.*, c.name AS linked_category_name,
             c.color_value AS linked_category_color
      FROM note_markdown_references r
      INNER JOIN note_index_state reference_state
        ON reference_state.page_id = r.source_page_id
       AND reference_state.index_name = 'references'
       AND reference_state.status = 'indexed'
       AND reference_state.source_content_version = r.source_content_version
      INNER JOIN note_pages p ON p.id = r.source_page_id
      INNER JOIN note_categories c ON c.id = p.category_id
      WHERE r.target_type = ?
        AND r.target_id = ?
        AND r.status IN ('valid', 'resolved', 'unresolved_anchor', 'reserved')
        AND p.deleted_at IS NULL
        AND p.archived_at IS NULL
        AND c.archived_at IS NULL
      ORDER BY p.is_pinned DESC, p.updated_at DESC, p.created_at DESC
      ''',
      [targetType, targetId],
    );
    return rows
        .map((row) {
          final page = NotePage.fromMap(Map<String, Object?>.from(row));
          return NotePageCollectionEntry(
            page: page,
            categoryName: row['linked_category_name']?.toString() ?? '',
            categoryColorValue: row['linked_category_color'] is num
                ? (row['linked_category_color'] as num).toInt()
                : int.tryParse(row['linked_category_color']?.toString() ?? ''),
            preview: page.summary ?? '',
          );
        })
        .toList(growable: false);
  }

  /// Returns references extracted from the source Markdown. These rows are
  /// disposable and cannot be manually added or removed.
  Future<List<NoteLink>> getLinks(String pageId) async {
    await initialize();
    final db = await _database;
    final rows = await db.rawQuery(
      '''
      SELECT r.*
      FROM note_markdown_references r
      INNER JOIN note_index_state s
        ON s.page_id = r.source_page_id
       AND s.index_name = 'references'
       AND s.status = 'indexed'
       AND s.source_content_version = r.source_content_version
      WHERE r.source_page_id = ?
        AND r.target_type != 'anchor_definition'
      ORDER BY r.source_start ASC, r.target_type ASC
      ''',
      [pageId],
    );
    return rows
        .map((row) {
          final metadata = _decodeLinkMetadata(row['metadata_json']);
          return NoteLink(
            id: row['id']?.toString() ?? '',
            pageId: row['source_page_id']?.toString() ?? pageId,
            targetType: row['target_type']?.toString() ?? '',
            targetId: row['target_id']?.toString() ?? '',
            metadata: metadata,
            createdAt:
                DateTime.tryParse(row['indexed_at']?.toString() ?? '') ??
                DateTime.fromMillisecondsSinceEpoch(0),
          );
        })
        .toList(growable: false);
  }

  /// A Markdown reference is edited in the source text, never as an
  /// independently persisted relationship.
  Future<void> addLink(NoteLink link) async {
    if (link.pageId.trim().isEmpty || link.targetType.trim().isEmpty) {
      throw ArgumentError('The source page and reference type are required.');
    }
    throw UnsupportedError(
      'References are derived from Markdown. Edit the note source to add a link.',
    );
  }

  Future<void> removeLink(String linkId) async {
    if (linkId.trim().isEmpty) {
      throw ArgumentError.value(
        linkId,
        'linkId',
        'A reference id is required.',
      );
    }
    throw UnsupportedError(
      'References are derived from Markdown. Edit the note source to remove a link.',
    );
  }

  Future<void> _setPageFlag(String pageId, String column, bool value) async {
    const allowed = {'is_pinned', 'is_favorite'};
    if (!allowed.contains(column)) throw ArgumentError.value(column, 'column');
    final db = await _database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'note_pages',
        columns: ['id'],
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [pageId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('الصفحة المطلوبة غير موجودة.');
      // Pinning and favoriting are organizational metadata, not edits to the
      // note body. Preserve updated_at so the displayed edit date stays true.
      await txn.update(
        'note_pages',
        {column: value ? 1 : 0},
        where: 'id = ?',
        whereArgs: [pageId],
      );
    });
  }

  Future<void> _setPageTimestamp(
    String pageId,
    String column,
    DateTime? value,
  ) async {
    const allowed = {'archived_at', 'deleted_at'};
    if (!allowed.contains(column)) throw ArgumentError.value(column, 'column');
    final db = await _database;
    final serializedValue = value?.toIso8601String();
    var referencesChanged = false;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'note_pages',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [pageId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('الصفحة المطلوبة غير موجودة.');
      // Archive/trash state is also organizational metadata. Do not rewrite
      // the note's last-content-edit timestamp when moving it between views.
      final changed = await txn.update(
        'note_pages',
        {column: serializedValue},
        where: 'id = ?',
        whereArgs: [pageId],
      );
      referencesChanged = changed > 0;

      // Archive/trash/restore changes affect whether other pages can resolve
      // this page as an active Wiki Link or embed target.
    });
    if (referencesChanged) await NoteReferenceIndex.rebuildPending(db);
  }

  Future<NoteCategory> _getCategoryOrThrow(
    DatabaseExecutor db,
    String categoryId,
  ) async {
    final rows = await db.query(
      'note_categories',
      where: 'id = ?',
      whereArgs: [categoryId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('القسم المطلوب غير موجود.');
    return NoteCategory.fromMap(rows.first);
  }

  Future<NotePage> _getPageOrThrow(DatabaseExecutor db, String pageId) async {
    final rows = await db.query(
      'note_pages',
      where: 'id = ?',
      whereArgs: [pageId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('الصفحة المطلوبة غير موجودة.');
    return NotePage.fromMap(rows.first);
  }

  Future<int> _nextCategorySortOrder(DatabaseExecutor db) async {
    return Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COALESCE(MAX(sort_order), -1) + 1 FROM note_categories',
          ),
        ) ??
        0;
  }

  String? _trimToNull(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}

Map<String, dynamic> _decodeLinkMetadata(Object? rawValue) {
  final raw = rawValue?.toString() ?? '';
  if (raw.isEmpty) return <String, dynamic>{};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    }
  } on FormatException {
    // Malformed optional metadata must not prevent note access.
  }
  return <String, dynamic>{};
}

class _NotesDerivedIndexState {
  bool libraryReady = false;
  bool searchReady = false;
  bool referenceReady = false;
  bool cleanupQueueRecovered = false;
  DateTime? searchEnsureRetryAfter;
  DateTime? lastMaintenanceAt;
  int maintenanceRunCount = 0;
  Future<void>? setupTask;
  Future<void>? maintenanceTask;

  bool get coreReady =>
      libraryReady &&
      referenceReady &&
      (searchReady || searchEnsureRetryAfter != null);
}
