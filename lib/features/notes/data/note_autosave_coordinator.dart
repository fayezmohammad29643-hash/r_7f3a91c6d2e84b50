import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/note_attachment.dart';
import '../models/note_block.dart';
import 'note_media_resolver.dart';

/// Immutable editor state that can be journaled before it reaches SQLite.
class NoteAutosaveSnapshot {
  const NoteAutosaveSnapshot({
    required this.pageId,
    required this.categoryId,
    required this.title,
    required this.blocks,
    this.summary,
    this.entryDate,
    this.coverLocalPath,
    this.clearCoverLocalPath = false,
    this.attachments = const <NoteAttachment>[],
  });

  final String pageId;
  final String categoryId;
  final String title;
  final String? summary;
  final DateTime? entryDate;
  final String? coverLocalPath;
  final bool clearCoverLocalPath;
  final List<NoteBlock> blocks;
  final List<NoteAttachment> attachments;

  Map<String, Object?> toJson() => {
        'schema_version': 1,
        'page_id': pageId,
        'category_id': categoryId,
        'title': title,
        'summary': summary,
        'entry_date': entryDate?.toIso8601String(),
        'cover_local_path': coverLocalPath,
        'clear_cover_local_path': clearCoverLocalPath,
        'blocks': NoteMediaResolver.persistableBlocks(blocks)
            .map((block) => block.toMap())
            .toList(growable: false),
        'attachments': attachments
            .map((attachment) => attachment.toMap())
            .toList(growable: false),
      };

  factory NoteAutosaveSnapshot.fromJson(Map<String, Object?> json) {
    if (json['schema_version'] != 1) {
      throw const FormatException('Unsupported note autosave journal version.');
    }

    final pageId = json['page_id']?.toString().trim() ?? '';
    final categoryId = json['category_id']?.toString().trim() ?? '';
    if (pageId.isEmpty || categoryId.isEmpty) {
      throw const FormatException('The autosave journal is missing its page or category id.');
    }

    List<NoteBlock> readBlocks(Object? raw) {
      if (raw is! List) throw const FormatException('Invalid autosave blocks.');
      return raw.map((item) {
        if (item is! Map) throw const FormatException('Invalid autosave block.');
        final map = item.map(
          (key, value) => MapEntry(key.toString(), value),
        );
        return NoteBlock.fromMap(Map<String, Object?>.from(map));
      }).toList(growable: false);
    }

    List<NoteAttachment> readAttachments(Object? raw) {
      if (raw == null) return const <NoteAttachment>[];
      if (raw is! List) {
        throw const FormatException('Invalid autosave attachments.');
      }
      return raw.map((item) {
        if (item is! Map) {
          throw const FormatException('Invalid autosave attachment.');
        }
        final map = item.map(
          (key, value) => MapEntry(key.toString(), value),
        );
        return NoteAttachment.fromMap(Map<String, Object?>.from(map));
      }).toList(growable: false);
    }

    final rawEntryDate = json['entry_date'];
    return NoteAutosaveSnapshot(
      pageId: pageId,
      categoryId: categoryId,
      title: json['title']?.toString() ?? '',
      summary: json['summary']?.toString(),
      entryDate: rawEntryDate == null
          ? null
          : DateTime.tryParse(rawEntryDate.toString()),
      coverLocalPath: json['cover_local_path']?.toString(),
      clearCoverLocalPath: json['clear_cover_local_path'] == true,
      blocks: readBlocks(json['blocks']),
      attachments: readAttachments(json['attachments']),
    );
  }
}

/// File-backed, atomic journal for editor snapshots.
///
/// The journal lives in application support storage, separate from SQLite. A
/// flushed temporary file is renamed over the previous journal so interruption
/// cannot leave a half-written JSON document as the only recoverable snapshot.
class NoteAutosaveJournalStore {
  NoteAutosaveJournalStore({
    Future<Directory> Function()? rootDirectoryProvider,
  }) : _rootDirectoryProvider =
           rootDirectoryProvider ?? getApplicationSupportDirectory;

  static final NoteAutosaveJournalStore instance = NoteAutosaveJournalStore();

  final Future<Directory> Function() _rootDirectoryProvider;

  Future<Directory> _journalDirectory() async {
    final root = await _rootDirectoryProvider();
    final directory = Directory(p.join(root.path, 'notes', 'autosave'));
    await directory.create(recursive: true);
    return directory;
  }

  Future<void> write(
    NoteAutosaveSnapshot snapshot, {
    required int generation,
  }) async {
    _validatePageId(snapshot.pageId);
    final directory = await _journalDirectory();
    final target = File(p.join(directory.path, '${snapshot.pageId}.json'));
    final now = DateTime.now();
    final temporary = File(
      '${target.path}.${now.microsecondsSinceEpoch}.$generation.pending',
    );
    final payload = snapshot.toJson()
      ..['generation'] = generation
      ..['journaled_at'] = now.toIso8601String();

    await temporary.writeAsString(jsonEncode(payload), flush: true);
    try {
      await temporary.rename(target.path);
    } on FileSystemException {
      // Windows cannot replace an existing destination using rename. Rotate
      // the previous complete journal through a backup and restore on failure.
      if (!await target.exists()) rethrow;
      final backup = File('${target.path}.bak');
      if (await backup.exists()) await backup.delete();
      await target.rename(backup.path);
      try {
        await temporary.rename(target.path);
        if (await backup.exists()) await backup.delete();
      } catch (_) {
        if (!await target.exists() && await backup.exists()) {
          await backup.rename(target.path);
        }
        rethrow;
      }
    } catch (_) {
      if (await temporary.exists()) {
        await temporary.delete().catchError((_) => temporary);
      }
      rethrow;
    }
  }

  Future<NoteAutosaveSnapshot?> read(String pageId) async {
    _validatePageId(pageId);
    for (final snapshot in await readAll()) {
      if (snapshot.pageId == pageId) return snapshot;
    }
    return null;
  }

  /// Reads the newest complete journal for each page, including a flushed
  /// temporary or backup left by an interrupted atomic rename.
  Future<List<NoteAutosaveSnapshot>> readAll() async {
    final directory = await _journalDirectory();
    final newestByPage = <String, _JournalEntry>{};
    final entities = await directory.list(followLinks: false).toList();

    for (final entity in entities) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!name.endsWith('.json') &&
          !name.endsWith('.pending') &&
          !name.endsWith('.bak')) {
        continue;
      }

      try {
        final decoded = jsonDecode(await entity.readAsString());
        if (decoded is! Map) continue;
        final json = decoded.map(
          (key, value) => MapEntry(key.toString(), value),
        );
        final snapshot = NoteAutosaveSnapshot.fromJson(
          Map<String, Object?>.from(json),
        );
        final journaledAt = DateTime.tryParse(
              json['journaled_at']?.toString() ?? '',
            ) ??
            await entity.lastModified();
        final previous = newestByPage[snapshot.pageId];
        if (previous == null || journaledAt.isAfter(previous.journaledAt)) {
          newestByPage[snapshot.pageId] = _JournalEntry(
            snapshot: snapshot,
            journaledAt: journaledAt,
          );
        }
      } catch (_) {
        // A malformed journal must not prevent other notes from opening.
      }
    }

    final entries = newestByPage.values.toList()
      ..sort((left, right) => left.journaledAt.compareTo(right.journaledAt));
    return entries
        .map((entry) => entry.snapshot)
        .toList(growable: false);
  }

  Future<void> remove(String pageId) async {
    _validatePageId(pageId);
    final directory = await _journalDirectory();
    final prefix = '$pageId.';
    final entities = await directory.list(followLinks: false).toList();
    for (final entity in entities) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name == '$pageId.json' || name.startsWith(prefix)) {
        await entity.delete();
      }
    }
  }

  static void _validatePageId(String pageId) {
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(pageId)) {
      throw ArgumentError.value(pageId, 'pageId', 'Invalid note page id.');
    }
  }
}

class _JournalEntry {
  const _JournalEntry({
    required this.snapshot,
    required this.journaledAt,
  });

  final NoteAutosaveSnapshot snapshot;
  final DateTime journaledAt;
}

typedef NoteAutosaveCapture = Future<NoteAutosaveSnapshot> Function();
typedef NoteAutosavePersist = Future<void> Function(
  NoteAutosaveSnapshot snapshot,
);
typedef NoteAutosaveErrorHandler = void Function(
  Object error,
  StackTrace stackTrace,
);
typedef NoteAutosaveTraceHandler = void Function(
  String event,
  Map<String, Object?> metadata,
);

/// Serial autosave scheduler, independent of Flutter widget lifecycle.
///
/// Edits are debounced, but max-wait prevents continuous typing from starving
/// persistence. Failed SQLite writes keep their journal and retry silently with
/// bounded exponential backoff.
class NoteAutosaveCoordinator {
  NoteAutosaveCoordinator({
    required this.captureSnapshot,
    required this.persistSnapshot,
    NoteAutosaveJournalStore? journalStore,
    this.debounce = const Duration(milliseconds: 600),
    this.maxWait = const Duration(seconds: 2),
    this.retryBase = const Duration(milliseconds: 500),
    this.retryMaximum = const Duration(seconds: 30),
    this.onError,
    this.onTrace,
  }) : _journalStore = journalStore ?? NoteAutosaveJournalStore.instance;

  final NoteAutosaveCapture captureSnapshot;
  final NoteAutosavePersist persistSnapshot;
  final NoteAutosaveJournalStore _journalStore;
  final NoteAutosaveErrorHandler? onError;
  final NoteAutosaveTraceHandler? onTrace;

  final Duration debounce;
  final Duration maxWait;
  final Duration retryBase;
  final Duration retryMaximum;

  Timer? _debounceTimer;
  Timer? _maxWaitTimer;
  Timer? _retryTimer;
  Future<bool>? _drainFuture;
  Object? _drainToken;
  Future<void> _journalQueue = Future<void>.value();
  int _journaledGeneration = 0;
  int _dirtyGeneration = 0;
  int _savedGeneration = 0;
  int _retryAttempt = 0;
  bool _disposed = false;

  bool get hasPendingChanges => _dirtyGeneration > _savedGeneration;

  void _trace(String event, [Map<String, Object?> metadata = const {}]) {
    try {
      onTrace?.call(event, metadata);
    } catch (_) {
      // Diagnostics must never become part of the autosave critical path.
    }
  }

  void markDirty() {
    if (_disposed) return;
    _dirtyGeneration++;
    _trace('autosave_dirty_marked', {'dirty_generation': _dirtyGeneration});
    _retryTimer?.cancel();
    _retryTimer = null;

    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, () {
      _debounceTimer = null;
      unawaited(_drain());
    });
    _maxWaitTimer ??= Timer(maxWait, () {
      _maxWaitTimer = null;
      unawaited(_drain());
    });
  }

  Future<bool> flush() {
    if (_disposed) return Future<bool>.value(false);
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _maxWaitTimer?.cancel();
    _maxWaitTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;

    // A drain advances _savedGeneration immediately before it removes the
    // recovery journal. During that small window hasPendingChanges is already
    // false, but the durable cleanup is still in flight. A flush caller must
    // join the active drain rather than report completion before journal
    // removal has finished.
    final activeDrain = _drainFuture;
    if (activeDrain != null) return activeDrain;
    if (!hasPendingChanges) return Future<bool>.value(true);
    return _drain();
  }

  /// Durably journals the latest editor snapshot without waiting for SQLite.
  ///
  /// This deliberately does not join the SQLite drain: that drain may already
  /// be blocked on a previous write. The journal queue is serialized separately
  /// so an older in-flight snapshot can never replace this newer checkpoint.
  Future<bool> flushJournal() async {
    if (_disposed) return false;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _maxWaitTimer?.cancel();
    _maxWaitTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    if (!hasPendingChanges) return true;

    final generation = _dirtyGeneration;
    final flushWatch = Stopwatch()..start();
    _trace('journal_flush_started', {'generation': generation});
    try {
      final captureWatch = Stopwatch()..start();
      final snapshot = await captureSnapshot();
      captureWatch.stop();
      _trace('journal_snapshot_captured', {
        'generation': generation,
        'elapsed_ms': captureWatch.elapsedMilliseconds,
        'block_count': snapshot.blocks.length,
        'attachment_count': snapshot.attachments.length,
      });
      final journaled = await _queueJournalWrite(snapshot, generation);
      flushWatch.stop();
      _trace('journal_flush_completed', {
        'generation': generation,
        'result': journaled ? 'success' : 'failure',
        'elapsed_ms': flushWatch.elapsedMilliseconds,
      });
      unawaited(_drain());
      return journaled;
    } catch (error, stackTrace) {
      flushWatch.stop();
      _trace('journal_flush_failed', {
        'generation': generation,
        'error_type': error.runtimeType.toString(),
        'elapsed_ms': flushWatch.elapsedMilliseconds,
      });
      _report(error, stackTrace);
      _scheduleRetry();
      return false;
    }
  }

  /// Call after an external atomic operation (for example revision restore)
  /// has already persisted the exact state now displayed by the editor.
  Future<void> markClean({String? pageId}) async {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _maxWaitTimer?.cancel();
    _maxWaitTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _savedGeneration = _dirtyGeneration;
    _journaledGeneration = math.max(_journaledGeneration, _savedGeneration);
    _retryAttempt = 0;
    if (pageId == null) return;
    await _queueJournalRemoval(pageId);
  }

  Future<bool> _queueJournalWrite(
    NoteAutosaveSnapshot snapshot,
    int generation,
  ) {
    final completer = Completer<bool>();
    final queued = _journalQueue.then((_) async {
      // A newer generation may have been journaled while an older capture was
      // still in flight. Never let the stale snapshot replace that recovery.
      if (generation <= _journaledGeneration) {
        _trace('journal_write_skipped_stale', {
          'generation': generation,
          'journaled_generation': _journaledGeneration,
        });
        completer.complete(true);
        return;
      }

      final stopwatch = Stopwatch()..start();
      _trace('journal_write_started', {'generation': generation});
      try {
        await _journalStore.write(snapshot, generation: generation);
        _journaledGeneration = math.max(_journaledGeneration, generation);
        stopwatch.stop();
        _trace('journal_write_completed', {
          'generation': generation,
          'result': 'success',
          'elapsed_ms': stopwatch.elapsedMilliseconds,
        });
        completer.complete(true);
      } catch (error, stackTrace) {
        stopwatch.stop();
        _trace('journal_write_completed', {
          'generation': generation,
          'result': 'failure',
          'error_type': error.runtimeType.toString(),
          'elapsed_ms': stopwatch.elapsedMilliseconds,
        });
        _report(error, stackTrace);
        completer.complete(false);
      }
    });
    _journalQueue = queued;
    return completer.future;
  }

  Future<void> _queueJournalRemoval(String pageId) {
    final queued = _journalQueue.then((_) async {
      final stopwatch = Stopwatch()..start();
      _trace('journal_remove_started');
      try {
        await _journalStore.remove(pageId);
        stopwatch.stop();
        _trace('journal_remove_completed', {
          'result': 'success',
          'elapsed_ms': stopwatch.elapsedMilliseconds,
        });
      } catch (error, stackTrace) {
        stopwatch.stop();
        _trace('journal_remove_completed', {
          'result': 'failure',
          'error_type': error.runtimeType.toString(),
          'elapsed_ms': stopwatch.elapsedMilliseconds,
        });
        _report(error, stackTrace);
      }
    });
    _journalQueue = queued;
    return queued;
  }

  Future<bool> _drain() {
    if (_disposed) return Future<bool>.value(false);
    final active = _drainFuture;
    if (active != null) return active;

    final token = Object();
    _drainToken = token;
    late final Future<bool> tracked;
    tracked = _runDrain().whenComplete(() {
      if (identical(_drainToken, token)) {
        _drainFuture = null;
        _drainToken = null;
        if (!_disposed &&
            hasPendingChanges &&
            _retryTimer == null &&
            _debounceTimer == null) {
          unawaited(_drain());
        }
      }
    });
    _drainFuture = tracked;
    return tracked;
  }

  Future<bool> _runDrain() async {
    _trace('autosave_drain_started', {
      'dirty_generation': _dirtyGeneration,
      'saved_generation': _savedGeneration,
    });
    while (!_disposed && hasPendingChanges) {
      final generation = _dirtyGeneration;
      late final NoteAutosaveSnapshot snapshot;
      final captureWatch = Stopwatch()..start();
      try {
        snapshot = await captureSnapshot();
        captureWatch.stop();
        _trace('autosave_snapshot_captured', {
          'generation': generation,
          'elapsed_ms': captureWatch.elapsedMilliseconds,
          'block_count': snapshot.blocks.length,
          'attachment_count': snapshot.attachments.length,
        });
      } catch (error, stackTrace) {
        captureWatch.stop();
        _trace('autosave_snapshot_capture_failed', {
          'generation': generation,
          'error_type': error.runtimeType.toString(),
          'elapsed_ms': captureWatch.elapsedMilliseconds,
        });
        _report(error, stackTrace);
        _scheduleRetry();
        return false;
      }

      // Journal failure does not block the primary SQLite attempt. A separate
      // exit checkpoint can write a newer generation while SQLite is busy.
      await _queueJournalWrite(snapshot, generation);

      final persistWatch = Stopwatch()..start();
      _trace('sqlite_persistence_started', {'generation': generation});
      try {
        await persistSnapshot(snapshot);
        persistWatch.stop();
        _trace('sqlite_persistence_completed', {
          'generation': generation,
          'result': 'success',
          'elapsed_ms': persistWatch.elapsedMilliseconds,
        });
        _savedGeneration = math.max(_savedGeneration, generation);
        _retryAttempt = 0;

        if (!hasPendingChanges) {
          _debounceTimer?.cancel();
          _debounceTimer = null;
          _maxWaitTimer?.cancel();
          _maxWaitTimer = null;
          await _queueJournalRemoval(snapshot.pageId);
          if (!hasPendingChanges) {
            _trace('autosave_drain_completed', {
              'result': 'success',
              'saved_generation': _savedGeneration,
            });
            return true;
          }
        }
      } catch (error, stackTrace) {
        persistWatch.stop();
        _trace('sqlite_persistence_completed', {
          'generation': generation,
          'result': 'failure',
          'error_type': error.runtimeType.toString(),
          'elapsed_ms': persistWatch.elapsedMilliseconds,
        });
        _report(error, stackTrace);
        _scheduleRetry();
        return false;
      }
    }
    _trace('autosave_drain_completed', {
      'result': 'success',
      'saved_generation': _savedGeneration,
    });
    return true;
  }

  void _scheduleRetry() {
    if (_disposed) return;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _maxWaitTimer?.cancel();
    _maxWaitTimer = null;
    _retryTimer?.cancel();

    _retryAttempt++;
    var milliseconds = retryBase.inMilliseconds.clamp(
      1,
      retryMaximum.inMilliseconds,
    ).toInt();
    for (var index = 1; index < _retryAttempt; index++) {
      milliseconds = milliseconds >= retryMaximum.inMilliseconds ~/ 2
          ? retryMaximum.inMilliseconds
          : milliseconds * 2;
    }
    final delay = Duration(
      milliseconds: milliseconds.clamp(1, retryMaximum.inMilliseconds).toInt(),
    );
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      unawaited(_drain());
    });
  }

  void _report(Object error, StackTrace stackTrace) {
    try {
      onError?.call(error, stackTrace);
    } catch (_) {
      // Diagnostics must never interrupt the autosave queue.
    }
  }

  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _maxWaitTimer?.cancel();
    _retryTimer?.cancel();
    _debounceTimer = null;
    _maxWaitTimer = null;
    _retryTimer = null;
  }
}
