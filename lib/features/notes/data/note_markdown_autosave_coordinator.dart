import 'dart:async';

typedef NoteMarkdownSnapshotCapture<T> = T Function();
typedef NoteMarkdownSnapshotPersist<T> = Future<void> Function(T snapshot);
typedef NoteMarkdownSnapshotSerializationKey<T> = Object? Function(T snapshot);
typedef NoteMarkdownRetryPolicy = bool Function(Object error);

/// In-memory, serialized autosave for the Markdown source buffer.
///
/// The coordinator owns no editing buffer or durable draft representation.
/// Each drain captures through [captureSnapshot] and persists that source via
/// the repository's SQLite transaction. The TextField fallback may capture its
/// controller; a CodeMirror Host captures its accepted document mirror. Neither
/// DOM nor parser/decorations state is a persistence source. Debounce, maxWait,
/// serialization, and retry keep the source dirty until the latest accepted
/// generation has been persisted.
class NoteMarkdownAutosaveCoordinator<T> {
  NoteMarkdownAutosaveCoordinator({
    required this.captureSnapshot,
    required this.persistSnapshot,
    this.serializationKey,
    this.debounce = const Duration(milliseconds: 600),
    this.maxWait = const Duration(seconds: 2),
    this.retryBase = const Duration(milliseconds: 500),
    this.retryMaximum = const Duration(seconds: 30),
    this.shouldRetry,
    this.onError,
    this.onStateChanged,
    this.onRetryScheduled,
  });

  final NoteMarkdownSnapshotCapture<T> captureSnapshot;
  final NoteMarkdownSnapshotPersist<T> persistSnapshot;

  /// Optional key for serializing persistence across coordinators that target
  /// the same durable entity (for Markdown, the stable note/page ID).
  final NoteMarkdownSnapshotSerializationKey<T>? serializationKey;
  final Duration debounce;
  final Duration maxWait;
  final Duration retryBase;
  final Duration retryMaximum;
  final NoteMarkdownRetryPolicy? shouldRetry;
  final void Function(Object error, StackTrace stackTrace)? onError;
  final void Function(bool isDirty, bool isSaving)? onStateChanged;
  final void Function(int attempt, Duration delay)? onRetryScheduled;

  // Each editor owns its own debounce/generation state, but multiple editor
  // routes can target one note. This shared tail prevents their repository
  // writes from overlapping in the same Dart isolate.
  static final Map<Object, Future<void>> _keyedPersistenceTails = {};

  Timer? _debounceTimer;
  Timer? _maxWaitTimer;
  Timer? _retryTimer;
  Future<void>? _drainFuture;
  int _generation = 0;
  int _retryAttempt = 0;
  bool _dirty = false;
  bool _retryBlocked = false;
  bool _disposed = false;

  bool get isDirty => _dirty;
  bool get isSaving => _drainFuture != null;

  /// Marks the current source generation as newer than the last persisted one.
  void markDirty() {
    if (_disposed) return;
    _generation++;
    _dirty = true;
    _retryBlocked = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, _drainInBackground);
    _maxWaitTimer ??= Timer(maxWait, _drainInBackground);
    _notify();
  }

  /// Forces the latest in-memory source to SQLite and waits for completion.
  ///
  /// Errors are propagated to the caller. A failed write leaves [isDirty]
  /// true and schedules a bounded exponential retry while the editor lives.
  Future<void> flush() {
    if (_disposed) {
      return Future<void>.error(
        StateError('The Markdown autosave coordinator has been disposed.'),
      );
    }
    _cancelTimers();
    _retryBlocked = false;
    if (!_dirty) return _drainFuture ?? Future<void>.value();
    return _startDrain();
  }

  void dispose() {
    _disposed = true;
    _cancelTimers();
  }

  void _drainInBackground() {
    if (_disposed || !_dirty) return;
    _cancelTimers(exceptRetry: true);
    unawaited(_startDrain().catchError((Object _) {}));
  }

  Future<void> _startDrain() {
    final active = _drainFuture;
    if (active != null) return active;

    late final Future<void> task;
    task = _drain().whenComplete(() {
      if (identical(_drainFuture, task)) _drainFuture = null;
      if (_dirty && !_disposed && !_retryBlocked && _retryTimer == null) {
        _scheduleDebounce();
      }
      _notify();
    });
    _drainFuture = task;
    _notify();
    return task;
  }

  Future<void> _persist(T snapshot) async {
    final key = serializationKey?.call(snapshot);
    if (key == null) {
      await persistSnapshot(snapshot);
      return;
    }

    final previous = _keyedPersistenceTails[key];
    final release = Completer<void>();
    final tail = release.future;
    _keyedPersistenceTails[key] = tail;
    try {
      if (previous != null) await previous;
      await persistSnapshot(snapshot);
    } finally {
      // The tail is a completion signal, not the persistence result: a failed
      // save must release the next waiter without hiding its own error.
      if (identical(_keyedPersistenceTails[key], tail)) {
        _keyedPersistenceTails.remove(key);
      }
      release.complete();
    }
  }

  Future<void> _drain() async {
    while (_dirty && !_disposed) {
      final capturedGeneration = _generation;
      try {
        final snapshot = captureSnapshot();
        await _persist(snapshot);
      } catch (error, stackTrace) {
        onError?.call(error, stackTrace);
        final retry = shouldRetry?.call(error) ?? true;
        if (retry) {
          _scheduleRetry();
        } else {
          _retryBlocked = true;
        }
        rethrow;
      }

      _retryAttempt = 0;
      if (capturedGeneration == _generation) {
        _dirty = false;
      }
      _notify();
    }
    _cancelTimers();
  }

  void _scheduleDebounce() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, _drainInBackground);
    _maxWaitTimer ??= Timer(maxWait, _drainInBackground);
  }

  void _scheduleRetry() {
    if (_disposed || _retryTimer != null) return;
    final exponent = _retryAttempt.clamp(0, 20);
    final multiplier = 1 << exponent;
    final retryMillis = (retryBase.inMilliseconds * multiplier)
        .clamp(0, retryMaximum.inMilliseconds)
        .toInt();
    _retryAttempt++;
    final delay = Duration(milliseconds: retryMillis);
    try {
      onRetryScheduled?.call(_retryAttempt, delay);
    } catch (_) {
      // Telemetry callbacks must never interrupt the persistence retry path.
    }
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      _drainInBackground();
    });
  }

  void _cancelTimers({bool exceptRetry = false}) {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _maxWaitTimer?.cancel();
    _maxWaitTimer = null;
    if (!exceptRetry) {
      _retryTimer?.cancel();
      _retryTimer = null;
    }
  }

  void _notify() => onStateChanged?.call(_dirty, isSaving);
}
