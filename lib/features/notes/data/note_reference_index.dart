import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../../core/database/notes_schema.dart';
import '../markdown/note_markdown_ast.dart';
import '../markdown/note_markdown_engine.dart';
import '../services/note_log_service.dart';

/// Rebuildable references extracted from the canonical Markdown source.
///
/// No reference row is authoritative. Every row is replaced from the current
/// source version and can be recreated after deletion or an indexing failure.
class NoteReferenceIndex {
  NoteReferenceIndex._();

  static const String _indexName = 'references';
  static const NoteMarkdownEngine _engine = NoteMarkdownEngine();

  static Future<void> ensure(DatabaseExecutor db) async {
    await NotesSchema.ensureDerivedIndexSchema(db);

    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_note_references_page_insert
      AFTER INSERT ON note_pages
      BEGIN
        INSERT OR REPLACE INTO note_index_state(
          page_id, index_name, source_content_version, indexed_at,
          status, last_error, updated_at
        ) VALUES (
          new.id, 'references', new.content_version, NULL, 'pending', NULL,
          strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        );
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_note_references_content_update
      AFTER UPDATE OF content_md, content_version ON note_pages
      WHEN old.content_md IS NOT new.content_md
        OR old.content_version IS NOT new.content_version
      BEGIN
        INSERT OR REPLACE INTO note_index_state(
          page_id, index_name, source_content_version, indexed_at,
          status, last_error, updated_at
        ) VALUES (
          new.id, 'references', new.content_version, NULL, 'pending', NULL,
          strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        );
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_note_references_title_update
      AFTER UPDATE OF title ON note_pages
      WHEN old.title IS NOT new.title
      BEGIN
        UPDATE note_index_state
        SET status = 'pending', indexed_at = NULL, last_error = NULL,
            updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        WHERE index_name = 'references';
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_note_references_alias_insert
      AFTER INSERT ON note_links
      WHEN new.target_type = 'obsidian_alias'
      BEGIN
        UPDATE note_index_state
        SET status = 'pending', indexed_at = NULL, last_error = NULL,
            updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        WHERE index_name = 'references';
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_note_references_alias_update
      AFTER UPDATE OF target_type, target_id, metadata_json ON note_links
      WHEN old.target_type = 'obsidian_alias'
        OR new.target_type = 'obsidian_alias'
      BEGIN
        UPDATE note_index_state
        SET status = 'pending', indexed_at = NULL, last_error = NULL,
            updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        WHERE index_name = 'references';
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_note_references_alias_delete
      AFTER DELETE ON note_links
      WHEN old.target_type = 'obsidian_alias'
      BEGIN
        UPDATE note_index_state
        SET status = 'pending', indexed_at = NULL, last_error = NULL,
            updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        WHERE index_name = 'references';
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_note_references_target_update
      AFTER UPDATE OF archived_at, deleted_at ON note_pages
      WHEN old.archived_at IS NOT new.archived_at
        OR old.deleted_at IS NOT new.deleted_at
      BEGIN
        UPDATE note_index_state
        SET status = 'pending', indexed_at = NULL, last_error = NULL,
            updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        WHERE index_name = 'references'
          AND page_id IN (
            SELECT source_page_id FROM note_markdown_references
            WHERE target_type = 'obsidian_page' AND target_id = new.id
          );
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_note_references_target_delete
      BEFORE DELETE ON note_pages
      BEGIN
        UPDATE note_index_state
        SET status = 'pending', indexed_at = NULL, last_error = NULL,
            updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        WHERE index_name = 'references'
          AND page_id IN (
            SELECT source_page_id FROM note_markdown_references
            WHERE target_type = 'obsidian_page' AND target_id = old.id
          );
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_note_references_category_update
      AFTER UPDATE OF archived_at ON note_categories
      WHEN old.archived_at IS NOT new.archived_at
      BEGIN
        UPDATE note_index_state
        SET status = 'pending', indexed_at = NULL, last_error = NULL,
            updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        WHERE index_name = 'references'
          AND page_id IN (
            SELECT r.source_page_id
            FROM note_markdown_references r
            INNER JOIN note_pages target ON target.id = r.target_id
            WHERE r.target_type = 'obsidian_page'
              AND target.category_id = new.id
          );
      END
    ''');

    final now = DateTime.now().toIso8601String();
    await db.rawInsert(
      '''
      INSERT OR IGNORE INTO note_index_state(
        page_id, index_name, source_content_version, indexed_at,
        status, last_error, updated_at
      )
      SELECT id, 'references', content_version, NULL, 'pending', NULL, ?
      FROM note_pages
      ''',
      [now],
    );
  }

  static Future<void> _markPending(
    DatabaseExecutor db,
    String pageId, {
    int? version,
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
    final sourceVersion =
        version ?? (rows.single['content_version'] as num?)?.toInt() ?? 1;
    final now = DateTime.now().toIso8601String();
    await db.insert('note_index_state', {
      'page_id': pageId,
      'index_name': _indexName,
      'source_content_version': sourceVersion,
      'indexed_at': null,
      'status': 'pending',
      'last_error': errorCode,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Set<String> _anchorsIn(String markdown) {
    final document = _engine.parse(markdown);
    return document.references
        .where(
          (reference) =>
              reference.type == NoteMarkdownReferenceType.anchor &&
              reference.uri.isEmpty &&
              reference.status == NoteMarkdownReferenceStatus.validSyntax,
        )
        .map((reference) => reference.targetId)
        .where((id) => id.isNotEmpty)
        .toSet();
  }

  static Future<Set<String>> _anchorsForPage(
    DatabaseExecutor db,
    String pageId,
    Map<String, Set<String>> cache,
  ) async {
    final cached = cache[pageId];
    if (cached != null) return cached;
    final rows = await db.query(
      'note_pages',
      columns: ['content_md'],
      where: 'id = ? AND deleted_at IS NULL AND archived_at IS NULL',
      whereArgs: [pageId],
      limit: 1,
    );
    if (rows.isEmpty) return cache[pageId] = <String>{};
    final content = rows.single['content_md']?.toString() ?? '';
    return cache[pageId] = _anchorsIn(content);
  }

  static Future<List<Map<String, Object?>>> _resolveReferences(
    DatabaseExecutor db,
    String sourcePageId,
    int sourceVersion,
    NoteMarkdownDocument document,
    String indexedAt,
  ) async {
    final rows = <Map<String, Object?>>[];
    final anchorCache = <String, Set<String>>{};
    final ownAnchors = _anchorsIn(document.source);

    for (final reference in document.references) {
      var targetType = '';
      var targetId = reference.targetId;
      var status = 'unresolved';
      var anchorId = reference.anchorId;
      final uri = reference.uri;
      final metadata = <String, dynamic>{
        'source': 'markdown',
        'syntax': reference.type.name,
        if (reference.isEmbed) 'embed': true,
      };

      switch (reference.type) {
        case NoteMarkdownReferenceType.note:
        case NoteMarkdownReferenceType.noteEmbed:
          targetType = 'obsidian_page';
          final targetRows = await db.rawQuery(
            '''
            SELECT p.id
            FROM note_pages p
            INNER JOIN note_categories c ON c.id = p.category_id
            WHERE p.id = ?
              AND p.deleted_at IS NULL
              AND p.archived_at IS NULL
              AND c.archived_at IS NULL
            LIMIT 1
            ''',
            [targetId],
          );
          if (targetRows.isEmpty) {
            status = 'broken';
          } else {
            status = 'resolved';
            if (anchorId.isNotEmpty) {
              final anchors = await _anchorsForPage(db, targetId, anchorCache);
              if (!anchors.contains(anchorId)) status = 'unresolved_anchor';
            }
          }
          if (anchorId.isNotEmpty) metadata['anchor_id'] = anchorId;
          break;

        case NoteMarkdownReferenceType.legacyWikiLink:
          final rawTarget = reference.targetId.trim();
          final hash = rawTarget.indexOf('#');
          final title = (hash < 0 ? rawTarget : rawTarget.substring(0, hash))
              .trim();
          final fragment = hash < 0 ? '' : rawTarget.substring(hash + 1).trim();
          final matches = title.isEmpty
              ? const <Map<String, Object?>>[]
              : await db.rawQuery(
                  '''
                  SELECT DISTINCT p.id
                  FROM note_pages p
                  INNER JOIN note_categories c ON c.id = p.category_id
                  LEFT JOIN note_links a
                    ON a.page_id = p.id AND a.target_type = 'obsidian_alias'
                  WHERE p.deleted_at IS NULL
                    AND p.archived_at IS NULL
                    AND c.archived_at IS NULL
                    AND (
                      LOWER(TRIM(p.title)) = LOWER(?)
                      OR LOWER(TRIM(a.target_id)) = LOWER(?)
                    )
                  LIMIT 2
                  ''',
                  [title, title],
                );
          if (matches.length == 1) {
            targetType = 'obsidian_page';
            targetId = matches.single['id']?.toString() ?? '';
            status = 'resolved';
            if (fragment.isNotEmpty) {
              anchorId = fragment.startsWith('^')
                  ? fragment.substring(1)
                  : fragment;
              final anchors = await _anchorsForPage(db, targetId, anchorCache);
              if (!anchors.contains(anchorId)) status = 'unresolved_anchor';
              metadata['anchor_id'] = anchorId;
            }
          } else {
            targetType = 'legacy_wiki_link';
            targetId = rawTarget;
            status = matches.length > 1 ? 'ambiguous' : 'broken';
          }
          metadata['legacy_target'] = rawTarget;
          break;

        case NoteMarkdownReferenceType.quranAyah:
          targetType = 'quran_ayah';
          status = 'valid';
          break;
        case NoteMarkdownReferenceType.dhikr:
          targetType = 'dhikr';
          status = 'valid';
          break;
        case NoteMarkdownReferenceType.scheduleTask:
          targetType = 'schedule_task';
          status = 'valid';
          break;
        case NoteMarkdownReferenceType.project:
          targetType = 'project';
          status = 'reserved';
          break;
        case NoteMarkdownReferenceType.externalLink:
          targetType = 'external_link';
          targetId = reference.targetId.isNotEmpty
              ? reference.targetId
              : reference.uri;
          status = 'valid';
          break;
        case NoteMarkdownReferenceType.attachment:
          targetType = 'attachment';
          status = 'unresolved';
          break;
        case NoteMarkdownReferenceType.tag:
          targetType = 'obsidian_tag';
          targetId = reference.targetId.trim().toLowerCase();
          status = 'valid';
          break;
        case NoteMarkdownReferenceType.anchor:
          if (reference.uri.isEmpty) {
            // Explicit block anchor definition. It is indexed so other
            // references can resolve against Markdown, but is not a link.
            targetType = 'anchor_definition';
            status = 'valid';
          } else {
            targetType = 'anchor';
            status = ownAnchors.contains(targetId) ? 'resolved' : 'broken';
          }
          break;
        case NoteMarkdownReferenceType.invalid:
          targetType = 'invalid';
          status = 'inert';
          break;
      }

      if (targetType.isEmpty) continue;
      final displayLabel =
          reference.type == NoteMarkdownReferenceType.tag &&
              reference.label.startsWith('#')
          ? reference.label.substring(1)
          : reference.label;
      metadata['label'] = displayLabel;
      metadata['uri'] = uri;
      metadata['status'] = status;
      metadata['source_start'] = reference.range.start;
      metadata['source_end'] = reference.range.end;
      if (anchorId.isNotEmpty) metadata['anchor_id'] = anchorId;

      final id =
          sourcePageId +
          ':' +
          sourceVersion.toString() +
          ':' +
          reference.range.start.toString() +
          ':' +
          reference.range.end.toString() +
          ':' +
          targetType;
      rows.add({
        'id': id,
        'source_page_id': sourcePageId,
        'source_content_version': sourceVersion,
        'target_type': targetType,
        'target_id': targetId,
        'uri': uri,
        'label': displayLabel,
        'anchor_id': anchorId,
        'is_embed': reference.isEmbed ? 1 : 0,
        'status': status,
        'source_start': reference.range.start,
        'source_end': reference.range.end,
        'metadata_json': jsonEncode(metadata),
        'indexed_at': indexedAt,
      });
    }
    return rows;
  }

  /// Parse is performed from a snapshot. The final transaction rechecks the
  /// source version before replacing rows, so a stale parse can never win.
  ///
  /// [beforeCommit] is a deterministic concurrency seam used by acceptance
  /// tests; production callers should leave it unset.
  static Future<bool> rebuildPage(
    Database db,
    String pageId, {
    Future<void> Function()? beforeCommit,
    int? parentTraceId,
  }) async {
    final log = NoteLogService.instance;
    final rebuildSpan = log.beginSpan(
      scope: 'notes.data.note_reference_index',
      operation: 'notes_reference_index_page_rebuild',
      parentTraceId: parentTraceId,
    );
    try {
      final sourceLoadSpan = log.beginSpan(
        scope: 'notes.data.note_reference_index',
        operation: 'notes_reference_index_source_load',
        parentTraceId: rebuildSpan.traceId,
      );
      late final List<Map<String, Object?>> pageRows;
      try {
        pageRows = await db.query(
          'note_pages',
          columns: ['content_md', 'content_version'],
          where: 'id = ? AND deleted_at IS NULL',
          whereArgs: [pageId],
          limit: 1,
        );
        sourceLoadSpan.succeed(
          metadata: {'source_found': pageRows.isNotEmpty},
        );
      } catch (error, stackTrace) {
        sourceLoadSpan.fail(error, stackTrace);
        rethrow;
      }

      if (pageRows.isEmpty) {
        await db.delete(
          'note_markdown_references',
          where: 'source_page_id = ?',
          whereArgs: [pageId],
        );
        rebuildSpan.succeed(metadata: {'indexed': false});
        return false;
      }

      final source = pageRows.single;
      final sourceVersion = (source['content_version'] as num?)?.toInt() ?? 1;
      final markdown = source['content_md']?.toString() ?? '';
      final parseSpan = log.beginSpan(
        scope: 'notes.data.note_reference_index',
        operation: 'notes_reference_index_markdown_parse',
        parentTraceId: rebuildSpan.traceId,
      );
      late final NoteMarkdownDocument document;
      try {
        document = _engine.parse(markdown);
        parseSpan.succeed(
          metadata: {
            'markdown_length': markdown.length,
            'reference_count': document.references.length,
          },
        );
      } catch (error, stackTrace) {
        parseSpan.fail(error, stackTrace);
        rethrow;
      }

      final indexedAt = DateTime.now().toIso8601String();
      if (beforeCommit != null) await beforeCommit();

      var staleSnapshot = false;
      final indexed = await db.transaction((txn) async {
        final latestRows = await txn.query(
          'note_pages',
          columns: ['content_version'],
          where: 'id = ? AND deleted_at IS NULL',
          whereArgs: [pageId],
          limit: 1,
        );
        if (latestRows.isEmpty) {
          await txn.delete(
            'note_markdown_references',
            where: 'source_page_id = ?',
            whereArgs: [pageId],
          );
          return false;
        }
        final latestVersion =
            (latestRows.single['content_version'] as num?)?.toInt() ?? 1;
        if (latestVersion != sourceVersion) {
          staleSnapshot = true;
          await _markPending(
            txn,
            pageId,
            version: latestVersion,
            errorCode: 'stale_snapshot',
          );
          return false;
        }

        final resolveSpan = log.beginSpan(
          scope: 'notes.data.note_reference_index',
          operation: 'notes_reference_index_resolve_targets',
          parentTraceId: rebuildSpan.traceId,
        );
        late final List<Map<String, Object?>> indexedRows;
        try {
          indexedRows = await _resolveReferences(
            txn,
            pageId,
            sourceVersion,
            document,
            indexedAt,
          );
          resolveSpan.succeed(
            metadata: {'reference_count': indexedRows.length},
          );
        } catch (error, stackTrace) {
          resolveSpan.fail(error, stackTrace);
          rethrow;
        }

        final replaceSpan = log.beginSpan(
          scope: 'notes.data.note_reference_index',
          operation: 'notes_reference_index_replace_projection',
          parentTraceId: rebuildSpan.traceId,
        );
        try {
          await txn.delete(
            'note_markdown_references',
            where: 'source_page_id = ?',
            whereArgs: [pageId],
          );
          for (final row in indexedRows) {
            await txn.insert(
              'note_markdown_references',
              row,
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
          await txn.insert('note_index_state', {
            'page_id': pageId,
            'index_name': _indexName,
            'source_content_version': sourceVersion,
            'indexed_at': indexedAt,
            'status': 'indexed',
            'last_error': null,
            'updated_at': indexedAt,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          replaceSpan.succeed(
            metadata: {'indexed_row_count': indexedRows.length},
          );
        } catch (error, stackTrace) {
          replaceSpan.fail(error, stackTrace);
          rethrow;
        }
        return true;
      });

      rebuildSpan.succeed(
        metadata: {'indexed': indexed, 'stale_snapshot': staleSnapshot},
      );
      return indexed;
    } catch (error, stackTrace) {
      rebuildSpan.fail(error, stackTrace);
      // Persist only the error class. Never write note content to diagnostics.
      log.recordCaught(
        scope: 'notes.data.note_reference_index',
        event: 'reference_index_rebuild_failed',
        level: 'error',
        message: 'Markdown reference indexing failed; the projection remains pending.',
        error: error,
        stackTrace: stackTrace,
      );
      try {
        await db.transaction(
          (txn) => _markPending(
            txn,
            pageId,
            errorCode: error.runtimeType.toString(),
          ),
        );
      } catch (_) {
        // Keep canonical Markdown untouched even if the state table is unavailable.
      }
      return false;
    }
  }

  /// Rebuilds stale reference projections.
  ///
  /// The repository passes [ensureSchema] as false only after it has awaited
  /// [ensure] for this same Database connection during repository setup.
  /// Standalone callers retain the safe default and always ensure the schema.
  static Future<int> rebuildPending(
    Database db, {
    int limit = 1000,
    bool ensureSchema = true,
    int? parentTraceId,
  }) async {
    final log = NoteLogService.instance;
    final rebuildSpan = log.beginSpan(
      scope: 'notes.data.note_reference_index',
      operation: 'notes_reference_index_pending_rebuild',
      parentTraceId: parentTraceId,
    );
    try {
      if (ensureSchema) {
        final ensureSpan = log.beginSpan(
          scope: 'notes.data.note_reference_index',
          operation: 'notes_reference_index_schema_ensure',
          parentTraceId: rebuildSpan.traceId,
        );
        try {
          await ensure(db);
          ensureSpan.succeed();
        } catch (error, stackTrace) {
          ensureSpan.fail(error, stackTrace);
          rethrow;
        }
      }

      final safeLimit = limit.clamp(1, 1000000).toInt();
      final querySpan = log.beginSpan(
        scope: 'notes.data.note_reference_index',
        operation: 'notes_reference_index_pending_query',
        parentTraceId: rebuildSpan.traceId,
      );
      late final List<Map<String, Object?>> rows;
      try {
        rows = await db.rawQuery(
          '''
          SELECT p.id
          FROM note_pages p
          LEFT JOIN note_index_state s
            ON s.page_id = p.id AND s.index_name = 'references'
          WHERE p.deleted_at IS NULL
            AND (
              s.page_id IS NULL
              OR s.status != 'indexed'
              OR s.source_content_version != p.content_version
            )
          ORDER BY p.updated_at ASC, p.id ASC
          LIMIT ?
          ''',
          [safeLimit],
        );
        querySpan.succeed(
          metadata: {
            'pending_page_count': rows.length,
            'rebuild_limit': safeLimit,
          },
        );
      } catch (error, stackTrace) {
        querySpan.fail(error, stackTrace);
        rethrow;
      }

      var rebuilt = 0;
      for (final row in rows) {
        final pageId = row['id']?.toString() ?? '';
        if (pageId.isNotEmpty &&
            await rebuildPage(db, pageId, parentTraceId: rebuildSpan.traceId)) {
          rebuilt++;
        }
      }
      rebuildSpan.succeed(
        metadata: {
          'pending_page_count': rows.length,
          'reference_indexed_count': rebuilt,
          'rebuild_limit': safeLimit,
        },
      );
      return rebuilt;
    } catch (error, stackTrace) {
      rebuildSpan.fail(error, stackTrace);
      return 0;
    }
  }

  /// Returns true only when every active page has a reference projection
  /// built from its currently stored content_version.
  static Future<bool> isFullyCurrent(DatabaseExecutor db) async {
    try {
      final rows = await db.rawQuery('''
        SELECT COUNT(*) AS stale_count
        FROM note_pages p
        LEFT JOIN note_index_state s
          ON s.page_id = p.id AND s.index_name = 'references'
        WHERE p.deleted_at IS NULL
          AND (
            s.page_id IS NULL
            OR s.status != 'indexed'
            OR s.source_content_version != p.content_version
          )
        ''');
      return ((rows.single['stale_count'] as num?)?.toInt() ?? 0) == 0;
    } catch (_) {
      return false;
    }
  }

  static Future<int> rebuildAll(Database db) async {
    try {
      await ensure(db);
      await db.update(
        'note_index_state',
        {
          'status': 'pending',
          'indexed_at': null,
          'last_error': null,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'index_name = ?',
        whereArgs: [_indexName],
      );
      return await rebuildPending(
        db,
        limit: 1000000,
        ensureSchema: false,
      );
    } catch (_) {
      return 0;
    }
  }
}
