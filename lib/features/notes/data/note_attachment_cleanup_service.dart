import 'package:sqflite/sqflite.dart';

import '../markdown/note_markdown_ast.dart';
import '../markdown/note_markdown_engine.dart';
import '../models/note_attachment.dart';
import 'note_file_store.dart';
import 'note_id_generator.dart';
import '../services/note_log_service.dart';

/// Result of a retention-aware attachment reconciliation pass.
class NoteAttachmentCleanupReport {
  const NoteAttachmentCleanupReport({
    this.currentAttachmentIds = const [],
    this.retainedRevisionOnlyAttachmentIds = const [],
    this.missingMetadataIds = const [],
    this.missingFileAttachmentIds = const [],
    this.duplicateReferenceIds = const [],
    this.reactivatedAttachmentIds = const [],
    this.deletedAttachmentIds = const [],
    this.orphanedFilePaths = const [],
    this.unsafePaths = const [],
    this.storageScanFailed = false,
  });

  final List<String> currentAttachmentIds;
  final List<String> retainedRevisionOnlyAttachmentIds;
  final List<String> missingMetadataIds;
  final List<String> missingFileAttachmentIds;
  final List<String> duplicateReferenceIds;
  final List<String> reactivatedAttachmentIds;
  final List<String> deletedAttachmentIds;
  final List<String> orphanedFilePaths;

  /// Paths outside this page's managed directory, or paths that cannot safely
  /// be deleted (for example because a symlink is present). They are retained.
  final List<String> unsafePaths;
  final bool storageScanFailed;

  bool get hasBrokenReferences =>
      missingMetadataIds.isNotEmpty || missingFileAttachmentIds.isNotEmpty;
}

/// Reconciles page-owned attachment rows and files against the current Markdown
/// source and all retained Markdown revisions.
///
/// The attachment row and binary are separate resources. A file is queued for
/// deletion only when neither the current source nor any retained revision
/// references its ID. Queue insertion and attachment-row deletion are atomic;
/// file I/O happens afterward and can be retried after process termination.
class NoteAttachmentCleanupService {
  NoteAttachmentCleanupService({
    required Database database,
    required NoteFileStore fileStore,
    Duration orphanFileGracePeriod = const Duration(days: 7),
    DateTime Function()? clock,
  }) : _database = database,
       _fileStore = fileStore,
       _orphanFileGracePeriod = orphanFileGracePeriod,
       _clock = clock ?? DateTime.now;

  final Database _database;
  final NoteFileStore _fileStore;
  final Duration _orphanFileGracePeriod;
  final DateTime Function() _clock;
  static const NoteMarkdownEngine _engine = NoteMarkdownEngine();

  static Map<String, int> _attachmentReferenceCounts(String markdown) {
    final counts = <String, int>{};
    final document = _engine.parse(markdown);
    for (final reference in document.references) {
      if (reference.type != NoteMarkdownReferenceType.attachment) continue;
      final id = reference.targetId.trim();
      if (id.isEmpty) continue;
      counts[id] = (counts[id] ?? 0) + 1;
    }
    return counts;
  }

  Future<NoteAttachmentCleanupReport> reconcilePage(String pageId) async {
    if (pageId.trim().isEmpty) {
      throw ArgumentError.value(pageId, 'pageId', 'A page ID is required.');
    }

    final currentIds = <String>{};
    final revisionOnlyIds = <String>{};
    final missingMetadataIds = <String>{};
    final missingFileIds = <String>{};
    final duplicateIds = <String>{};
    final reactivatedIds = <String>{};
    final deletedIds = <String>{};
    final orphanedPaths = <String>{};
    final unsafePaths = <String>{};
    var storageScanFailed = false;

    final queuedPaths = <String>{};
    final trackedPaths = <String>{};
    final now = _clock();

    await _database.transaction((txn) async {
      final pageRows = await txn.query(
        'note_pages',
        columns: ['content_md', 'cover_local_path'],
        where: 'id = ?',
        whereArgs: [pageId],
        limit: 1,
      );
      if (pageRows.isEmpty) return;

      final currentMarkdown = pageRows.single['content_md']?.toString() ?? '';
      final currentCounts = _attachmentReferenceCounts(currentMarkdown);
      currentIds.addAll(currentCounts.keys);
      final coverPath = pageRows.single['cover_local_path']?.toString() ?? '';
      if (coverPath.isNotEmpty) trackedPaths.add(coverPath);

      final revisionRows = await txn.query(
        'note_revisions',
        columns: ['content_md'],
        where: 'page_id = ?',
        whereArgs: [pageId],
      );
      final revisionCounts = <String, int>{};
      for (final revision in revisionRows) {
        final markdown = revision['content_md']?.toString() ?? '';
        for (final entry in _attachmentReferenceCounts(markdown).entries) {
          revisionCounts[entry.key] =
              (revisionCounts[entry.key] ?? 0) + entry.value;
        }
      }

      final attachmentRows = await txn.query(
        'note_attachments',
        where: 'page_id = ?',
        whereArgs: [pageId],
        orderBy: 'created_at ASC, id ASC',
      );
      final attachmentsById = <String, NoteAttachment>{
        for (final row in attachmentRows)
          row['id']?.toString() ?? '': NoteAttachment.fromMap(row),
      };
      for (final attachment in attachmentsById.values) {
        trackedPaths.add(attachment.localPath);
      }

      final referencedIds = <String>{
        ...currentCounts.keys,
        ...revisionCounts.keys,
      };
      missingMetadataIds.addAll(
        referencedIds.where((id) => !attachmentsById.containsKey(id)),
      );

      for (final attachment in attachmentsById.values) {
        final inCurrent = currentCounts.containsKey(attachment.id);
        final inRevision = revisionCounts.containsKey(attachment.id);
        if (inCurrent && (currentCounts[attachment.id] ?? 0) > 1 ||
            inRevision && (revisionCounts[attachment.id] ?? 0) > 1) {
          duplicateIds.add(attachment.id);
        }

        if (inCurrent || inRevision) {
          if (!inCurrent && inRevision) {
            revisionOnlyIds.add(attachment.id);
          }
          if (attachment.deletedAt != null) {
            await txn.update(
              'note_attachments',
              {'deleted_at': null, 'updated_at': now.toIso8601String()},
              where: 'id = ? AND page_id = ?',
              whereArgs: [attachment.id, pageId],
            );
            reactivatedIds.add(attachment.id);
          }
          if (!NoteFileStore.isManagedPathForPage(
            attachment.localPath,
            pageId,
          )) {
            unsafePaths.add(attachment.localPath);
            continue;
          }
          final existingPath = await _fileStore.resolveExistingManagedFile(
            attachment.localPath,
            pageId: pageId,
          );
          if (existingPath == null) {
            missingFileIds.add(attachment.id);
          }
          continue;
        }

        // No current or retained revision references this attachment. Only
        // page-owned managed paths may enter the cleanup queue.
        if (!NoteFileStore.isManagedPathForPage(attachment.localPath, pageId)) {
          unsafePaths.add(attachment.localPath);
          continue;
        }
        await _enqueuePath(
          txn,
          pageId: pageId,
          attachmentId: attachment.id,
          path: attachment.localPath,
          requestedAt: now,
        );
        queuedPaths.add(attachment.localPath);
        deletedIds.add(attachment.id);
        await txn.delete(
          'note_attachments',
          where: 'id = ? AND page_id = ?',
          whereArgs: [attachment.id, pageId],
        );
      }
    });

    // Unknown files are not immediately removed. They must be older than the
    // configured grace period, which prevents racing a newly copied picker file.
    try {
      final managedFiles = await _fileStore.listManagedFilesForPage(pageId);
      await _database.transaction((txn) async {
        for (final file in managedFiles) {
          if (trackedPaths.contains(file.path) ||
              queuedPaths.contains(file.path) ||
              now.difference(file.lastModified) < _orphanFileGracePeriod) {
            continue;
          }
          final knownRows = await txn.query(
            'note_attachments',
            columns: ['id'],
            where: 'page_id = ? AND local_path = ?',
            whereArgs: [pageId, file.path],
            limit: 1,
          );
          if (knownRows.isNotEmpty) continue;
          await _enqueuePath(
            txn,
            pageId: pageId,
            attachmentId: null,
            path: file.path,
            requestedAt: now,
          );
          queuedPaths.add(file.path);
          orphanedPaths.add(file.path);
        }
      });
    } catch (error, stackTrace) {
      storageScanFailed = true;
      NoteLogService.instance.recordCaught(
        scope: 'notes.data.note_attachment_cleanup',
        event: 'orphan_scan_failed',
        level: 'warning',
        message: 'Managed note attachment storage could not be scanned.',
        error: error,
        stackTrace: stackTrace,
      );
    }

    await drainCleanupQueue();
    return NoteAttachmentCleanupReport(
      currentAttachmentIds: currentIds.toList()..sort(),
      retainedRevisionOnlyAttachmentIds: revisionOnlyIds.toList()..sort(),
      missingMetadataIds: missingMetadataIds.toList()..sort(),
      missingFileAttachmentIds: missingFileIds.toList()..sort(),
      duplicateReferenceIds: duplicateIds.toList()..sort(),
      reactivatedAttachmentIds: reactivatedIds.toList()..sort(),
      deletedAttachmentIds: deletedIds.toList()..sort(),
      orphanedFilePaths: orphanedPaths.toList()..sort(),
      unsafePaths: unsafePaths.toList()..sort(),
      storageScanFailed: storageScanFailed,
    );
  }

  /// Queues all known and orphaned managed files before a page's cascade
  /// deletion. The queue intentionally has no page foreign key and survives
  /// deletion of note_pages/note_attachments.
  Future<void> queuePageFilesForPermanentDeletion(
    DatabaseExecutor txn,
    String pageId,
  ) async {
    final pageRows = await txn.query(
      'note_pages',
      columns: ['cover_local_path'],
      where: 'id = ?',
      whereArgs: [pageId],
      limit: 1,
    );
    if (pageRows.isEmpty) return;

    final attachmentRows = await txn.query(
      'note_attachments',
      columns: ['id', 'local_path'],
      where: 'page_id = ?',
      whereArgs: [pageId],
    );
    final paths = <String, String?>{};
    final cover = pageRows.single['cover_local_path']?.toString() ?? '';
    if (cover.isNotEmpty) paths[cover] = null;
    for (final row in attachmentRows) {
      final path = row['local_path']?.toString() ?? '';
      if (path.isNotEmpty) paths[path] = row['id']?.toString();
    }

    try {
      for (final file in await _fileStore.listManagedFilesForPage(pageId)) {
        paths.putIfAbsent(file.path, () => null);
      }
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.data.note_attachment_cleanup',
        event: 'permanent_delete_storage_scan_failed',
        level: 'warning',
        message:
            'Some orphaned page media could not be enumerated for deletion.',
        error: error,
        stackTrace: stackTrace,
      );
    }

    final now = _clock();
    for (final entry in paths.entries) {
      if (!NoteFileStore.isManagedPathForPage(entry.key, pageId)) continue;
      await _enqueuePath(
        txn,
        pageId: pageId,
        attachmentId: entry.value,
        path: entry.key,
        requestedAt: now,
      );
    }
  }

  /// Retries durable deletion requests. A missing file is already clean; an
  /// unsafe path remains queued and is never deleted outside managed storage.
  Future<int> drainCleanupQueue({int limit = 100}) async {
    final rows = await _database.query(
      'note_file_cleanup_queue',
      orderBy: 'requested_at ASC, id ASC',
      limit: limit.clamp(1, 1000).toInt(),
    );
    var cleaned = 0;
    for (final row in rows) {
      final id = row['id']?.toString() ?? '';
      final pageId = row['page_id']?.toString();
      final path = row['local_path']?.toString() ?? '';
      if (id.isEmpty || path.isEmpty) continue;
      try {
        final deleted = await _fileStore.deleteManagedFile(
          path,
          pageId: pageId?.isNotEmpty == true ? pageId : null,
        );
        if (deleted) {
          await _database.delete(
            'note_file_cleanup_queue',
            where: 'id = ?',
            whereArgs: [id],
          );
          cleaned++;
        } else {
          await _recordCleanupFailure(id, 'unsafe_or_unavailable_path');
        }
      } catch (error, stackTrace) {
        NoteLogService.instance.recordCaught(
          scope: 'notes.data.note_attachment_cleanup',
          event: 'managed_file_delete_failed',
          level: 'warning',
          message: 'A queued managed note file could not be deleted.',
          error: error,
          stackTrace: stackTrace,
        );
        await _recordCleanupFailure(id, error.runtimeType.toString());
      }
    }
    return cleaned;
  }

  Future<int> runAllPages({int limit = 1000}) async {
    final rows = await _database.query(
      'note_pages',
      columns: ['id'],
      orderBy: 'updated_at ASC, id ASC',
      limit: limit.clamp(1, 100000).toInt(),
    );
    for (final row in rows) {
      final id = row['id']?.toString() ?? '';
      if (id.isNotEmpty) await reconcilePage(id);
    }
    await drainCleanupQueue();
    return rows.length;
  }

  Future<void> _enqueuePath(
    DatabaseExecutor txn, {
    required String pageId,
    required String? attachmentId,
    required String path,
    required DateTime requestedAt,
  }) async {
    await txn.insert('note_file_cleanup_queue', {
      'id': NoteIdGenerator.create('cleanup'),
      'page_id': pageId,
      'attachment_id': attachmentId,
      'local_path': path,
      'requested_at': requestedAt.toIso8601String(),
      'attempt_count': 0,
      'last_error': null,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> _recordCleanupFailure(String id, String errorClass) async {
    await _database.rawUpdate(
      '''
      UPDATE note_file_cleanup_queue
      SET attempt_count = attempt_count + 1,
          last_error = ?
      WHERE id = ?
      ''',
      [errorClass, id],
    );
  }
}
