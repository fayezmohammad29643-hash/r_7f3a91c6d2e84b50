import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

/// Local, privacy-conscious diagnostics for the notes feature.
///
/// Events are kept in a bounded in-memory ring and appended to JSONL in small
/// asynchronous batches. No note body, title, raw Delta, clipboard content,
/// formula source, diagram source, attachment path, or stable database ID is
/// written to the log.
class NoteLogService extends ChangeNotifier with WidgetsBindingObserver {
  NoteLogService._({Future<Directory> Function()? directoryProvider})
      : _directoryProvider =
            directoryProvider ?? getApplicationSupportDirectory;

  static final NoteLogService instance = NoteLogService._();

  @visibleForTesting
  factory NoteLogService.forTesting(
    Future<Directory> Function() directoryProvider,
  ) {
    return NoteLogService._(directoryProvider: directoryProvider);
  }

  static const int maxEntries = 5000;
  static const int _maxFileBytes = 8 * 1024 * 1024;
  static const int _maxPendingEntries = 6000;
  static const int _maxStackLines = 24;
  static const int _persistBatchSize = 48;
  static const Duration _persistInterval = Duration(milliseconds: 250);
  static const int _fallbackFrameBudgetMicros = 16667;
  static const int _slowFrameLogIntervalMicros = 1000000;
  static const int _maxFlushPasses = 8;
  static const int _maximumPersistenceRetrySeconds = 30;

  final Future<Directory> Function() _directoryProvider;
  final ListQueue<NoteLogEntry> _entries = ListQueue<NoteLogEntry>();
  final List<NoteLogEntry> _pendingEntries = <NoteLogEntry>[];
  final Stopwatch _monotonicClock = Stopwatch()..start();

  Future<void> _writeQueue = Future<void>.value();
  Future<void>? _initializing;
  File? _logFile;
  bool _initialized = false;
  bool _handlersInstalled = false;
  bool _frameObserverInstalled = false;
  bool _lifecycleObserverInstalled = false;
  bool _notifyScheduled = false;
  bool _disposed = false;
  // Only allowlisted technical metadata is captured; note and clipboard text
  // are never recorded. Keep diagnostics enabled in Profile builds too.
  bool _detailedTracingEnabled = true;
  int _lastSlowFrameLogAtMicros = 0;
  int _suppressedSlowFrameCount = 0;
  String? _activeRoute;
  String? _activeRouteFamily;
  String? _activeSessionId;
  int? _activeSessionStartedAtMicros;
  final List<String> _activeSessionStack = <String>[];
  final Map<String, int> _sessionStartedAtMicros = <String, int>{};
  String? _storageError;
  String? _privacySalt;
  int _sequence = 0;
  int _traceSequence = 0;
  int _sessionSequence = 0;
  int _droppedPendingEvents = 0;
  int _droppedEntriesTotal = 0;
  int _corruptRecordCount = 0;
  int _persistenceFailureCount = 0;
  int _persistedEntriesSinceStart = 0;
  DateTime? _lastPersistAt;
  AppLifecycleState? _lastLifecycleState;
  Timer? _persistTimer;
  FlutterExceptionHandler? _previousFlutterErrorHandler;
  bool Function(Object, StackTrace)? _previousPlatformErrorHandler;

  List<NoteLogEntry> get entries => List<NoteLogEntry>.unmodifiable(_entries);
  int get count => _entries.length;
  int get errorCount =>
      _entries.where((entry) => entry.level == 'error').length;
  int get uniqueErrorCount => _entries
      .map((entry) => entry.errorFingerprint)
      .whereType<String>()
      .toSet()
      .length;
  Map<String, int> get errorFingerprintCounts {
    final counts = <String, int>{};
    for (final entry in _entries) {
      final fingerprint = entry.errorFingerprint;
      if (fingerprint != null) {
        counts[fingerprint] = (counts[fingerprint] ?? 0) + 1;
      }
    }
    return Map<String, int>.unmodifiable(counts);
  }
  int get pendingEntryCount => _pendingEntries.length;
  int get droppedEntryCount => _droppedEntriesTotal;
  int get corruptRecordCount => _corruptRecordCount;
  int get persistenceFailureCount => _persistenceFailureCount;
  int get persistedEntryCount => _persistedEntriesSinceStart;
  DateTime? get lastPersistAt => _lastPersistAt;
  int get sessionCount =>
      _entries.map((entry) => entry.sessionId).whereType<String>().toSet().length;

  /// Number of recent sessions that started but have no durable end marker.
  /// This is a useful signal after a process was killed or the app crashed.
  int get unclosedSessionCount {
    final openSessions = <String>{};
    for (final entry in _entries) {
      if (entry.event == 'unclean_previous_sessions_detected') {
        openSessions.clear();
        continue;
      }
      final sessionId = entry.sessionId;
      if (sessionId == null) continue;
      if (entry.event == 'session_started') {
        openSessions.add(sessionId);
      } else if (entry.event == 'session_ended') {
        openSessions.remove(sessionId);
      }
    }
    return openSessions.length;
  }

  String? get storageError => _storageError;
  bool get isStorageReady => _initialized && _logFile != null;
  bool get detailedTracingEnabled => _detailedTracingEnabled;
  String? get activeSessionId => _activeSessionId;

  int _frameBudgetMicrosForCurrentDisplay() {
    final views = ui.PlatformDispatcher.instance.views;
    if (views.isEmpty) return _fallbackFrameBudgetMicros;
    final refreshRate = views.first.display.refreshRate;
    if (!refreshRate.isFinite || refreshRate <= 0) {
      return _fallbackFrameBudgetMicros;
    }
    return (1000000 / refreshRate).round().clamp(1, 1000000).toInt();
  }

  double _currentDisplayRefreshRate() {
    final views = ui.PlatformDispatcher.instance.views;
    if (views.isEmpty) return 60;
    final refreshRate = views.first.display.refreshRate;
    return refreshRate.isFinite && refreshRate > 0 ? refreshRate : 60;
  }

  String _flutterBuildMode() {
    if (kReleaseMode) return 'release';
    if (kProfileMode) return 'profile';
    return 'debug';
  }

  Map<String, Object?> _unclosedSessionRecoverySummary() {
    final started = <String, int>{};
    final ended = <String>{};
    final lastChange = <String, int>{};
    final lastPersist = <String, int>{};
    String? previousLifecycleState;

    for (final entry in _entries) {
      if (entry.event == 'unclean_previous_sessions_detected') {
        started.clear();
        ended.clear();
        lastChange.clear();
        lastPersist.clear();
      }

      if (entry.event == 'application_lifecycle_changed') {
        final state = entry.metadata['lifecycle_state'];
        if (state is String) previousLifecycleState = state;
      }

      final sessionId = entry.sessionId;
      if (sessionId == null) continue;
      if (entry.event == 'session_started') {
        started[sessionId] = entry.sequence;
        ended.remove(sessionId);
      } else if (entry.event == 'session_ended') {
        ended.add(sessionId);
      } else if (entry.event == 'editor_host_documentChanged' ||
          entry.event == 'markdown_save_scheduled') {
        lastChange[sessionId] = entry.sequence;
      } else if (entry.event == 'markdown_snapshot_persist_succeeded' ||
          entry.event == 'editor_exit_flush_succeeded') {
        lastPersist[sessionId] = entry.sequence;
      }
    }

    final unclosedIds =
        started.keys.where((id) => !ended.contains(id)).toList(growable: false);
    var checkpointed = 0;
    var unflushed = 0;
    var unknown = 0;
    for (final id in unclosedIds) {
      final changedAt = lastChange[id];
      final persistedAt = lastPersist[id];
      if (changedAt == null) {
        unknown++;
      } else if (persistedAt != null && persistedAt >= changedAt) {
        checkpointed++;
      } else {
        unflushed++;
      }
    }

    final recoveryStatus = unflushed > 0
        ? 'possible_unflushed_changes'
        : unknown > 0
            ? 'unknown'
            : unclosedIds.isNotEmpty
                ? 'all_changes_persisted'
                : 'unknown';

    return {
      'unclosed_session_count': unclosedIds.length,
      'checkpointed_unclosed_session_count': checkpointed,
      'unflushed_unclosed_session_count': unflushed,
      'unknown_unclosed_session_count': unknown,
      'recovery_status': recoveryStatus,
      if (previousLifecycleState != null)
        'previous_process_lifecycle_state': previousLifecycleState,
    };
  }

  Future<void> initialize() {
    if (_initialized) return Future<void>.value();
    final pending = _initializing;
    if (pending != null) return pending;
    final future = _initializeInternal();
    _initializing = future;
    return future.whenComplete(() {
      _initializing = null;
    });
  }

  Future<void> _initializeInternal() async {
    try {
      final supportDirectory = await _directoryProvider();
      final directory = Directory(
        '${supportDirectory.path}${Platform.pathSeparator}notes'
        '${Platform.pathSeparator}logs',
      );
      await directory.create(recursive: true);
      final file = File(
        '${directory.path}${Platform.pathSeparator}notes-debug.jsonl',
      );

      await _loadOrCreatePrivacySalt(directory);
      await _loadDetailedTracingPreference(directory);
      _sequence = 0;
      final loadedEntries = <NoteLogEntry>[];
      var corruptRecords = 0;
      if (await file.exists()) {
        final lines = await file.readAsLines();
        final start = lines.length > maxEntries ? lines.length - maxEntries : 0;
        for (final line in lines.skip(start)) {
          if (line.trim().isEmpty) continue;
          try {
            final decoded = jsonDecode(line);
            if (decoded is Map<String, dynamic>) {
              final entry = NoteLogEntry.fromJson(decoded);
              loadedEntries.add(entry);
              _sequence = math.max(_sequence, entry.sequence);
              _traceSequence = math.max(
                _traceSequence,
                math.max(entry.traceId ?? 0, entry.parentTraceId ?? 0),
              );
            }
          } catch (_) {
            // A damaged record must not hide valid records after it.
            corruptRecords++;
          }
        }
      }

      // Events may have arrived before or during initialization. Re-sequence
      // them after the persisted history so monotonic sequence order remains
      // valid when a process emits logs before its logger is ready.
      final bufferedEntries = List<NoteLogEntry>.of(_pendingEntries)
        ..sort((a, b) => (a.monotonicMicros ?? 0).compareTo(b.monotonicMicros ?? 0));
      _pendingEntries.clear();
      _entries
        ..clear()
        ..addAll(loadedEntries);
      for (final buffered in bufferedEntries) {
        _traceSequence = math.max(
          _traceSequence,
          math.max(buffered.traceId ?? 0, buffered.parentTraceId ?? 0),
        );
        final entry = buffered.withSequence(++_sequence);
        _pendingEntries.add(entry);
        _entries.addLast(entry);
        while (_entries.length > maxEntries) {
          _entries.removeFirst();
        }
      }

      _logFile = file;
      _initialized = true;
      _storageError = null;
      _persistenceFailureCount = 0;
      _corruptRecordCount += corruptRecords;
      if (corruptRecords > 0) {
        log(
          level: 'warning',
          scope: 'diagnostics.storage',
          event: 'diagnostics_corrupt_records_skipped',
          metadata: {'corrupt_record_count': corruptRecords},
        );
      }
      // Events captured before storage became ready stay in memory and are
      // scheduled only after initialization succeeds.
      if (_pendingEntries.isNotEmpty) _schedulePersist();
      _scheduleNotify();
    } catch (error, stackTrace) {
      _initialized = false;
      _logFile = null;
      _persistenceFailureCount++;
      _storageError =
          'تعذر تهيئة التخزين المحلي لسجل الملاحظات (${error.runtimeType}).';
      log(
        level: 'error',
        scope: 'diagnostics.storage',
        event: 'diagnostics_storage_initialization_failed',
        error: error,
        stackTrace: stackTrace,
        metadata: {'persistence_failure_count': _persistenceFailureCount},
      );
      _schedulePersistenceRetry();
      _scheduleNotify();
    }
  }

  Future<void> _loadOrCreatePrivacySalt(Directory directory) async {
    final saltFile = File(
      '${directory.path}${Platform.pathSeparator}.notes-trace-salt',
    );
    try {
      if (await saltFile.exists()) {
        final value = (await saltFile.readAsString()).trim();
        if (RegExp(r'^[a-f0-9]{32}$').hasMatch(value)) {
          _privacySalt = value;
          return;
        }
      }
      final random = math.Random.secure();
      final salt = List<int>.generate(16, (_) => random.nextInt(256))
          .map((value) => value.toRadixString(16).padLeft(2, '0'))
          .join();
      await saltFile.writeAsString(salt, flush: true);
      _privacySalt = salt;
    } catch (_) {
      // The service remains usable with an ephemeral salt if file creation is
      // blocked. Stable references then last only for this process.
      _privacySalt ??=
          DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    }
  }

  /// Stable opaque reference for correlating one note or block across opens.
  /// The original identifier and the local salt are never exported.
  String privateReference(String namespace, String rawIdentifier) {
    if (rawIdentifier.isEmpty) return '';
    final input = utf8.encode(
      '${_privacySalt ?? 'ephemeral'}|$namespace|$rawIdentifier',
    );
    var first = 0x811c9dc5;
    var second = 0x9e3779b9;
    for (final byte in input) {
      first = ((first ^ byte) * 0x01000193) & 0xffffffff;
      second = ((second ^ byte) * 0x85ebca6b) & 0xffffffff;
    }
    final firstHex = first.toRadixString(16).padLeft(8, '0');
    final secondHex = second.toRadixString(16).padLeft(8, '0');
    final prefix = _safeLabel(namespace, fallback: 'ref');
    return '${prefix}_$firstHex$secondHex';
  }

  int nextTraceId() => ++_traceSequence;

  NoteDiagnosticSpan beginSpan({
    required String scope,
    required String operation,
    Map<String, Object?> metadata = const <String, Object?>{},
    int? parentTraceId,
    String? sessionId,
  }) {
    final traceId = nextTraceId();
    final safeOperation = _safeLabel(operation, fallback: 'operation');
    log(level: 'info', scope: scope, event: '${safeOperation}_started',
        traceId: traceId, parentTraceId: parentTraceId,
        sessionId: sessionId, metadata: metadata);
    return NoteDiagnosticSpan._(service: this, scope: scope,
        operation: safeOperation, traceId: traceId,
        parentTraceId: parentTraceId, sessionId: sessionId);
  }

  Future<T> traceOperation<T>({
    required String scope,
    required String operation,
    required Future<T> Function() action,
    Map<String, Object?> metadata = const <String, Object?>{},
    int? parentTraceId,
    String? sessionId,
  }) async {
    final span = beginSpan(scope: scope, operation: operation,
        metadata: metadata, parentTraceId: parentTraceId, sessionId: sessionId);
    try {
      final result = await action();
      span.succeed();
      return result;
    } catch (error, stackTrace) {
      span.fail(error, stackTrace);
      rethrow;
    }
  }

  Future<void> runHealthCheck() async {
    final span = beginSpan(
      scope: 'diagnostics.health',
      operation: 'diagnostics_health_check',
    );
    try {
      if (!_initialized) await initialize();
      await flush();
      final file = _logFile;
      if (!_initialized || file == null) {
        throw StateError('diagnostics_storage_unavailable');
      }
      if (_storageError != null || _pendingEntries.isNotEmpty) {
        throw StateError('diagnostics_storage_not_drained');
      }
      await file.parent.create(recursive: true);
      await file.writeAsString('', mode: FileMode.append, flush: true);
      span.succeed(metadata: {
        'storage_ready': true,
        'pending_count': _pendingEntries.length,
        'dropped_entry_count': _droppedEntriesTotal,
        'corrupt_record_count': _corruptRecordCount,
        'persisted_entry_count': _persistedEntriesSinceStart,
        'persistence_failure_count': _persistenceFailureCount,
      });
      // Persist the successful self-check result as well as the events that
      // preceded it, so the UI's healthy state refers to a durable record.
      await flush();
    } catch (error, stackTrace) {
      span.fail(error, stackTrace, metadata: {
        'storage_ready': _initialized && _logFile != null,
        'pending_count': _pendingEntries.length,
        'dropped_entry_count': _droppedEntriesTotal,
        'corrupt_record_count': _corruptRecordCount,
        'persistence_failure_count': _persistenceFailureCount,
      });
    }
  }

  /// Starts a correlated editor session. The page reference is a salted
  /// pseudonym, not the database page ID or title.
  String startSession({
    required String scope,
    String? noteReference,
  }) {
    final recovery = _unclosedSessionRecoverySummary();
    final unclosed = recovery['unclosed_session_count'] as int;
    if (_activeSessionStack.isEmpty && unclosed > 0) {
      log(
        level: 'warning',
        scope: scope,
        event: 'unclean_previous_sessions_detected',
        message: 'A prior note editor session has no recorded clean exit.',
        metadata: recovery,
      );
    }
    if (_activeSessionStack.isEmpty) {
      _lastSlowFrameLogAtMicros = 0;
      _suppressedSlowFrameCount = 0;
    }
    final now = DateTime.now().microsecondsSinceEpoch;
    final sessionId =
        'ns_${now.toRadixString(36)}_${++_sessionSequence}';
    _activeSessionId = sessionId;
    _activeSessionStartedAtMicros = _monotonicClock.elapsedMicroseconds;
    _activeSessionStack.add(sessionId);
    _sessionStartedAtMicros[sessionId] = _activeSessionStartedAtMicros!;
    log(
      level: 'info',
      scope: scope,
      event: 'session_started',
      message: 'A notes editing session started.',
      sessionId: sessionId,
      metadata: {
        if (noteReference != null && noteReference.isNotEmpty)
          'note_ref': privateReference('note', noteReference),
      },
    );
    unawaited(flush());
    return sessionId;
  }

  void endSession(
    String sessionId, {
    String result = 'closed',
    String scope = 'note_editor',
  }) {
    final startedAt = _sessionStartedAtMicros.remove(sessionId) ??
        (_activeSessionId == sessionId ? _activeSessionStartedAtMicros : null);
    log(
      level: 'info',
      scope: scope,
      event: 'session_ended',
      message: 'The notes editing session ended.',
      sessionId: sessionId,
      metadata: {
        'result': result,
        if (startedAt != null)
          'duration_ms':
              ((_monotonicClock.elapsedMicroseconds - startedAt) / 1000)
                  .round(),
      },
    );
    _activeSessionStack.remove(sessionId);
    if (_activeSessionStack.isEmpty) {
      _activeSessionId = null;
      _activeSessionStartedAtMicros = null;
    } else {
      _activeSessionId = _activeSessionStack.last;
      _activeSessionStartedAtMicros =
          _sessionStartedAtMicros[_activeSessionId];
    }
    unawaited(flush());
  }

  Future<void> setDetailedTracingEnabled(bool enabled) async {
    if (!_initialized) await initialize();
    _detailedTracingEnabled = enabled;
    log(
      level: 'info',
      scope: 'diagnostics',
      event: 'detailed_tracing_changed',
      message: 'Detailed interaction tracing preference changed.',
      metadata: {'enabled': enabled},
    );
    _scheduleNotify();
    await _persistDetailedTracingPreference(enabled);
  }

  Future<void> _loadDetailedTracingPreference(Directory directory) async {
    final file = File(
      '${directory.path}${Platform.pathSeparator}.notes-trace-settings.json',
    );
    try {
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map &&
          decoded['detailed_tracing_enabled'] is bool) {
        _detailedTracingEnabled =
            decoded['detailed_tracing_enabled'] as bool;
      }
    } catch (_) {
      // A damaged preference falls back to the build-mode default.
    }
  }

  Future<void> _persistDetailedTracingPreference(bool enabled) async {
    try {
      final file = _logFile;
      if (file == null) return;
      final settingsFile = File(
        '${file.parent.path}${Platform.pathSeparator}.notes-trace-settings.json',
      );
      await settingsFile.writeAsString(
        jsonEncode({'detailed_tracing_enabled': enabled}),
        flush: true,
      );
    } catch (_) {
      // A failed preference write must not affect editing or log capture.
    }
  }

  /// Captures only a safe route family, never route parameters or note IDs.
  void setActiveRoute(String? routeName) {
    _activeRoute = routeName;
    _activeRouteFamily = null;
    final normalized = (routeName ?? '').toLowerCase();
    if (normalized.startsWith('/notes')) {
      final parts = normalized.split('/').where((part) => part.isNotEmpty).toList();
      final family = parts.length <= 1
          ? '/notes'
          : switch (parts[1]) {
              'library' || 'logs' || 'editor' || 'calendar' || 'connections' =>
                '/notes/${parts[1]}',
              _ => '/notes/other',
            };
      _activeRouteFamily = family;
      log(
        level: 'debug',
        scope: 'navigation',
        event: 'notes_route_active',
        message: 'A notes route became active.',
        metadata: {'route_family': family},
      );
    }
  }

  /// Installs global handlers without removing the application's existing
  /// Flutter/framework error reporting behavior.
  void installGlobalHandlers() {
    if (_handlersInstalled) return;
    _handlersInstalled = true;

    _previousFlutterErrorHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      if (_isNotesRelated(details.stack)) {
        log(
          level: 'error',
          scope: 'framework',
          event: 'flutter_framework_exception',
          message: 'A Flutter framework exception occurred in the notes feature.',
          error: details.exception,
          stackTrace: details.stack,
          metadata: {'library': details.library ?? 'unknown'},
        );
      }
      final previous = _previousFlutterErrorHandler;
      if (previous != null) {
        previous(details);
      } else {
        FlutterError.presentError(details);
      }
    };

    _previousPlatformErrorHandler = ui.PlatformDispatcher.instance.onError;
    ui.PlatformDispatcher.instance.onError = (error, stackTrace) {
      if (_isNotesRelated(stackTrace)) {
        log(
          level: 'error',
          scope: 'async',
          event: 'uncaught_async_exception',
          message: 'An uncaught asynchronous exception occurred in the notes feature.',
          error: error,
          stackTrace: stackTrace,
        );
      }
      return _previousPlatformErrorHandler?.call(error, stackTrace) ?? false;
    };
  }

  void installFrameTimingsObserver() {
    if (_frameObserverInstalled) return;
    _frameObserverInstalled = true;
    SchedulerBinding.instance.addTimingsCallback(_handleFrameTimings);
  }

  void installLifecycleObserver() {
    if (_lifecycleObserverInstalled) return;
    _lifecycleObserverInstalled = true;
    WidgetsBinding.instance.addObserver(this);
    log(level: 'info', scope: 'diagnostics.lifecycle',
        event: 'diagnostics_lifecycle_observer_installed');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_lastLifecycleState == state) return;
    final previous = _lastLifecycleState;
    _lastLifecycleState = state;
    log(level: 'info', scope: 'application.lifecycle',
        event: 'application_lifecycle_changed', metadata: {
          'lifecycle_state': state.name,
          if (previous != null) 'previous_lifecycle_state': previous.name,
          'has_active_session': _activeSessionStack.isNotEmpty,
        });
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(flush());
    }
  }

  void _handleFrameTimings(List<ui.FrameTiming> timings) {
    if (_activeSessionId == null) return;
    final refreshRate = _currentDisplayRefreshRate();
    final frameBudgetUs = _frameBudgetMicrosForCurrentDisplay();
    for (final timing in timings) {
      final totalUs = timing.totalSpan.inMicroseconds;
      if (totalUs < frameBudgetUs) continue;
      final now = _monotonicClock.elapsedMicroseconds;
      if (_lastSlowFrameLogAtMicros != 0 &&
          now - _lastSlowFrameLogAtMicros < _slowFrameLogIntervalMicros) {
        _suppressedSlowFrameCount++;
        continue;
      }

      final suppressed = _suppressedSlowFrameCount;
      _suppressedSlowFrameCount = 0;
      _lastSlowFrameLogAtMicros = now;
      final buildUs = timing.buildDuration.inMicroseconds;
      final rasterUs = timing.rasterDuration.inMicroseconds;
      final vsyncUs = timing.vsyncOverhead.inMicroseconds;
      final buildOverBudget = buildUs >= frameBudgetUs;
      final rasterOverBudget = rasterUs >= frameBudgetUs;
      final vsyncOverBudget = vsyncUs >= frameBudgetUs;
      final bottleneck = buildOverBudget && rasterOverBudget
          ? 'mixed'
          : buildOverBudget
              ? 'build'
              : rasterOverBudget
                  ? 'raster'
                  : vsyncOverBudget
                      ? 'vsync'
                      : 'pipeline';

      log(
        level: 'warning',
        scope: 'performance',
        event: 'frame_over_budget',
        message: 'A notes screen frame exceeded the active display frame budget.',
        metadata: {
          'frame_budget_us': frameBudgetUs,
          'frame_total_us': totalUs,
          'frame_build_us': buildUs,
          'frame_raster_us': rasterUs,
          'frame_vsync_overhead_us': vsyncUs,
          'frame_number': timing.frameNumber,
          'frame_refresh_rate_hz': refreshRate,
          'frame_build_over_budget': buildOverBudget,
          'frame_raster_over_budget': rasterOverBudget,
          'frame_vsync_over_budget': vsyncOverBudget,
          'frame_bottleneck': bottleneck,
          'flutter_mode': _flutterBuildMode(),
          'route_family': _activeRouteFamily ?? '/notes/other',
          'layer_cache_count': timing.layerCacheCount,
          'layer_cache_bytes': timing.layerCacheBytes,
          'picture_cache_count': timing.pictureCacheCount,
          'picture_cache_bytes': timing.pictureCacheBytes,
          'suppressed_frame_count': suppressed,
        },
      );
    }
  }

  bool _isNotesRelated(StackTrace? stackTrace) {
    final route = (_activeRoute ?? '').toLowerCase();
    if (route.startsWith('/notes')) return true;
    final value = (stackTrace?.toString() ?? '').toLowerCase();
    return value.contains('features/notes/') ||
        value.contains('features\\\\notes\\\\') ||
        value.contains('note_unified_editor') ||
        value.contains('note_page_editor');
  }

  /// Adds a structured entry. Metadata uses a strict technical-field allowlist.
  /// Error messages are intentionally omitted because exception strings can
  /// contain user text or storage paths; the exception type and sanitized stack
  /// retain the useful diagnostic signal without copying that data.
  void log({
    required String level,
    required String scope,
    required String event,
    String? message,
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?> metadata = const <String, Object?>{},
    String? sessionId,
    int? traceId,
    int? parentTraceId,
    int? durationMs,
  }) {
    final normalizedLevel =
        const {'debug', 'info', 'warning', 'error'}.contains(level)
            ? level
            : 'info';
    if (normalizedLevel == 'debug' && !_detailedTracingEnabled) return;

    final pendingDrops = _droppedPendingEvents;
    _droppedPendingEvents = 0;
    final safeValues = <String, Object?>{
      ...metadata,
      if (pendingDrops > 0) 'dropped_event_count': pendingDrops,
    };
    final safeEvent = _safeLabel(event, fallback: 'event');
    final entry = NoteLogEntry(
      schemaVersion: 2,
      sequence: ++_sequence,
      timestamp: DateTime.now().toUtc().toIso8601String(),
      monotonicMicros: _monotonicClock.elapsedMicroseconds,
      level: normalizedLevel,
      scope: _safeLabel(scope, fallback: 'notes'),
      event: safeEvent,
      // Never persist caller-supplied free text. Event names are controlled
      // technical identifiers; they provide a useful label without a path
      // or note-content disclosure channel.
      message: _eventMessage(safeEvent),
      sessionId: _safeSessionId(sessionId ?? _activeSessionId),
      traceId: traceId,
      parentTraceId: parentTraceId,
      durationMs: durationMs,
      errorType: error == null
          ? null
          : _safeLabel(error.runtimeType.toString(), fallback: 'Exception'),
      stackTrace: stackTrace == null ? null : _sanitizeStack(stackTrace),
      metadata: _safeMetadata(safeValues),
    );

    _entries.addLast(entry);
    while (_entries.length > maxEntries) {
      _entries.removeFirst();
      _droppedEntriesTotal++;
    }
    if (_pendingEntries.length >= _maxPendingEntries) {
      final overflow = _pendingEntries.length - _maxPendingEntries + 1;
      _pendingEntries.removeRange(0, overflow);
      _droppedPendingEvents += overflow;
      _droppedEntriesTotal += overflow;
    }
    _pendingEntries.add(entry);
    _scheduleNotify();
    _schedulePersist();
  }

  void recordCaught({
    required String scope,
    required Object error,
    required StackTrace stackTrace,
    String event = 'handled_exception',
    String message = 'A notes operation handled an exception locally.',
    String level = 'warning',
    String? sessionId,
    int? traceId,
    int? parentTraceId,
    Map<String, Object?> metadata = const <String, Object?>{},
  }) {
    log(
      level: level,
      scope: scope,
      event: event,
      message: message,
      error: error,
      stackTrace: stackTrace,
      sessionId: sessionId,
      traceId: traceId,
      parentTraceId: parentTraceId,
      metadata: metadata,
    );
  }

  void _schedulePersist() {
    // Widget tests and early startup may emit diagnostics before the local
    // store is initialized. Keep those entries in the bounded ring/queue;
    // initialize() or an explicit flush will persist them later. In
    // particular, do not leave fake-async timers behind in editor tests.
    if (!_initialized || _disposed) return;
    if (_pendingEntries.length >= _persistBatchSize) {
      _enqueuePersistBatch();
      return;
    }
    _persistTimer ??= Timer(_persistInterval, _enqueuePersistBatch);
  }

  void _enqueuePersistBatch() {
    _persistTimer?.cancel();
    _persistTimer = null;
    if (_pendingEntries.isEmpty) return;

    final batch = List<NoteLogEntry>.of(_pendingEntries);
    _pendingEntries.clear();
    _writeQueue = _writeQueue.then((_) async {
      if (!_initialized) await initialize();
      final file = _logFile;
      if (file == null) throw StateError('diagnostics_storage_unavailable');
final contents = batch.map((entry) => jsonEncode(entry.toJson())).join('\n');
      await file.writeAsString(
        '$contents\n',
        mode: FileMode.append,
        flush: false,
      );
      _persistedEntriesSinceStart += batch.length;
      _lastPersistAt = DateTime.now().toUtc();
      _persistenceFailureCount = 0;
      if (_storageError != null) {
        _storageError = null;
        _scheduleNotify();
      }
      try {
        if (await file.length() > _maxFileBytes) {
          await _trimLogFile(file);
        }
      } catch (error, stackTrace) {
        // Compaction is maintenance; a completed append must never be replayed.
        log(level: 'warning', scope: 'diagnostics.storage',
            event: 'diagnostics_log_trim_failed', error: error,
            stackTrace: stackTrace);
      }
    }).catchError((Object error, StackTrace stackTrace) {
      _persistenceFailureCount++;
      _storageError =
          'تعذرت كتابة سجل الملاحظات (${error.runtimeType}).';
      _pendingEntries.insertAll(0, batch);
      if (_pendingEntries.length > _maxPendingEntries) {
        final overflow = _pendingEntries.length - _maxPendingEntries;
        _pendingEntries.removeRange(0, overflow);
        _droppedPendingEvents += overflow;
        _droppedEntriesTotal += overflow;
      }
      _schedulePersistenceRetry();
      _scheduleNotify();
    });
  }

  void _schedulePersistenceRetry() {
    if (_disposed || _persistTimer != null) return;
    final exponent = (_persistenceFailureCount - 1).clamp(0, 5);
    final seconds =
        (1 << exponent).clamp(1, _maximumPersistenceRetrySeconds).toInt();
    _persistTimer = Timer(Duration(seconds: seconds), () {
      _persistTimer = null;
      unawaited(_retryDiagnosticsPersistence());
    });
  }

  Future<void> _retryDiagnosticsPersistence() async {
    if (_disposed) return;
    if (!_initialized) await initialize();
    if (_initialized && _pendingEntries.isNotEmpty) {
      _enqueuePersistBatch();
    }
  }

  Future<void> _trimLogFile(File file) async {
    final lines = await file.readAsLines();
    var start = lines.length > maxEntries ? lines.length - maxEntries : 0;
    var byteCount = utf8.encode(lines.skip(start).join('\n')).length;
    while (start < lines.length - 1 && byteCount > _maxFileBytes) {
      byteCount -= utf8.encode(lines[start]).length + 1;
      start++;
    }
    final retained = lines.skip(start).join('\n');
    await file.writeAsString(
      retained.isEmpty ? '' : '$retained\n',
      flush: true,
    );
  }

  void _scheduleNotify() {
    if (_notifyScheduled || _disposed) return;
    _notifyScheduled = true;
    // A microtask coalesces notifications without introducing a timer into
    // the frame/test lifecycle. It also keeps listener work off the log call.
    scheduleMicrotask(() {
      _notifyScheduled = false;
      _notifySafely();
    });
  }

  Future<void> flush() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    var passes = 0;
    while (passes < _maxFlushPasses) {
      _enqueuePersistBatch();
      final queuedWrite = _writeQueue;
      await queuedWrite;
      passes++;
      if (_storageError != null) break;
      if (_pendingEntries.isEmpty && identical(queuedWrite, _writeQueue)) break;
    }
    final file = _logFile;
    if (file != null && _pendingEntries.isEmpty && _storageError == null) {
      try {
        await file.writeAsString('', mode: FileMode.append, flush: true);
      } catch (error, stackTrace) {
        _persistenceFailureCount++;
        _storageError =
            'تعذر تأكيد حفظ سجل الملاحظات (${error.runtimeType}).';
        _schedulePersistenceRetry();
        _scheduleNotify();
        debugPrintStack(stackTrace: stackTrace);
      }
    }
  }

  /// Creates a shareable JSONL snapshot from the sanitized in-memory ring.
  Future<File> exportToFile() async {
    await flush();
    if (!_initialized) await initialize();
    final temporaryDirectory = await getTemporaryDirectory();
    final now = DateTime.now();
    String twoDigits(int value) => value.toString().padLeft(2, '0');
    final stamp = '${now.year}${twoDigits(now.month)}${twoDigits(now.day)}_'
        '${twoDigits(now.hour)}${twoDigits(now.minute)}${twoDigits(now.second)}';
    final exportFile = File(
      '${temporaryDirectory.path}${Platform.pathSeparator}notes-debug-$stamp.jsonl',
    );
    final contents = _entries.map((entry) => jsonEncode(entry.toJson())).join('\n');
    await exportFile.writeAsString(
      contents.isEmpty ? '' : '$contents\n',
      flush: true,
    );
    return exportFile;
  }

  Future<void> clear() async {
    await flush();
    _entries.clear();
    _pendingEntries.clear();
    _droppedPendingEvents = 0;
    _droppedEntriesTotal = 0;
    _corruptRecordCount = 0;
    try {
      final file = _logFile;
      if (file != null && await file.exists()) {
        await file.writeAsString('', flush: true);
      }
      _storageError = null;
    } catch (error) {
      _storageError =
          'تعذر حذف سجل الملاحظات (${error.runtimeType}).';
    }
    _scheduleNotify();
  }

  static const Set<String> _numericMetadataKeys = <String>{
    'block_count',
    'anchor_count',
    'available_width',
    'column_count',
    'computed_column_width',
    'computed_table_width',
    'content_width',
    'end',
    'insertion_offset_count',
    'physical_column',
    'previous_column',
    'previous_row',
    'row_count',
    'row_anchor_count',
    'start',
    'table_grid_height_memo',
    'text_length',

    'canvas_rotation',
    'canvas_width',
    'offset_x',
    'offset_y',
    'pointer_count',
    'source_char_count',
    'target_title_char_count',
    'journal_count',
    'unclosed_session_count',
    'recovered_count',
    'discarded_count',
    'failed_count',
    'cleanup_failed_count',
    'attachment_count',
    'legacy_attachment_count',
    'deleted_attachment_count',
    'elapsed_ms',
    'duration_ms',
    'snapshot_bytes',
    'title_char_count',
    'summary_char_count',
    'text_bytes',
    'html_bytes',
    'line_count',
    'op_count',
    'insert_count',
    'delete_count',
    'retain_count',
    'inserted_length',
    'deleted_length',
    'previous_caret',
    'current_caret',
    'previous_selection_base',
    'previous_selection_extent',
    'current_selection_base',
    'current_selection_extent',
    'requested_level',
    'applied_level',
    'clipboard_line_count',
    'table_count',
    'math_count',
    'diagram_count',
    'chart_count',
    'callout_count',
    'footnote_count',
    'delta_creation_duration_ms',
    'parse_duration_ms',
    'total_duration_ms',
    'frame_budget_us',
    'suppressed_frame_count',
    'attribute_change_count',
    'selection_base',
    'selection_extent',
    'document_length',
    'old_length',
    'new_length',
    'caret',
    'caret_offset',
    'row',
    'column',
    'rows',
    'columns',
    'old_rows',
    'old_columns',
    'requested_rows',
    'requested_columns',
    'selected_row',
    'selected_column',
    'focused_row',
    'focused_column',
    'focused_table_count',
    'focused_table_count_before',
    'registered_tables',
    'pointer',
    'distance',
    'embed_offset',
    'target_row',
    'target_column',
    'cell_length',
    'table_width',
    'table_height',
    'column_width',
    'frame_total_us',
    'frame_build_us',
    'frame_raster_us',
    'frame_vsync_overhead_us',
    'frame_number',
    'frame_refresh_rate_hz',
    'layer_cache_count',
    'layer_cache_bytes',
    'picture_cache_count',
    'picture_cache_bytes',
    'sqlite_result_code',
    'sqlite_primary_code',
    'checkpointed_unclosed_session_count',
    'unflushed_unclosed_session_count',
    'unknown_unclosed_session_count',
    'page_query_duration_ms',
    'preview_duration_ms',
    'generation',
    'dirty_generation',
    'saved_generation',
    'journaled_generation',
    'attempt',
    'dropped_event_count',
    'queue_depth',
    'build_count',
    'raster_count',
    'revision',
    'sequence',
    'message_bytes',
    'pending_count',
    'pending_entry_count',
    'persisted_entry_count',
    'persistence_failure_count',
    'dropped_entry_count',
    'corrupt_record_count',
    'unique_error_count',
    'change_count',
    'change_inserted_bytes',
    'change_deleted_length',
    'utf16_length',
    'utf8_byte_length',
    'viewport_width',
    'viewport_height',
    'selection_anchor',
    'selection_head',
    'retry_attempt',
    'retry_delay_ms',
  };

  static const Set<String> _booleanMetadataKeys = <String>{
    'enabled',
    'success',
    'handled',
    'mounted',
    'read_only',
    'has_focus',
    'focus_node_has_focus',
    'force',
    'long_press',
    'activate_cell',
    'shift',
    'selection_valid',
    'selection_collapsed',
    'at_start',
    'at_end',
    'pointer_matches',
    'row_matches',
    'column_matches',
    'action_registered',
    'activate',
    'attached',
    'focus_before',
    'has_context',
    'has_focus_after_request',
    'has_size',
    'menu_already_open',
    'size_is_empty',
    'persisted',
    'moved',
    'truncated_table',
    'is_structured',
    'requires_code_confirmation',
    'native_clipboard_has_uri',
    'table_flush_changed',
    'table_flush_successful',
    'is_existing_page',
    'page_found',
    'reconciliation_changed',
    'attachment_links_need_repair',
    'editor_ready',
    'has_page',
    'has_pending_changes',
    'frame_build_over_budget',
    'frame_raster_over_budget',
    'frame_vsync_over_budget',
    'sqlite_fts5_compile_option_present',
    'fts_table_exists',
    'timed_out',
    'scan_failed',

    'target_missing',
    'heading_present',
    'link_available',
    'was_transforming',
    'was_repositioning',
    'collapsed',
    'self_reference',
    'initial_block_found',
    'same_as_current_page',
    'existing_page_found',
    'detailed_tracing_enabled',
    'caret_moved',
    'focus_changed',
    'selection_restored',
    'same_controller',
    'source_visible',
    'dirty',
    'saving',
    'storage_ready',
    'is_ready',
    'is_composing',
    'has_active_session',
    'diagnostics_handlers_installed',
  };

  static const Map<String, Set<String>> _enumMetadataValues =
      <String, Set<String>>{
    'operation': <String>{'insert', 'delete', 'format', 'mixed', 'unknown'},
    'sqlite_error_family': <String>{
      'sqlite_error',
      'sqlite_internal',
      'sqlite_permission',
      'sqlite_abort',
      'busy',
      'locked',
      'out_of_memory',
      'read_only',
      'interrupted',
      'io_error',
      'corrupt',
      'not_found',
      'full',
      'cannot_open',
      'protocol',
      'empty',
      'schema_changed',
      'too_big',
      'constraint',
      'type_mismatch',
      'misuse',
      'no_large_file_support',
      'authorization',
      'format',
      'range',
      'not_a_database',
      'unknown',
      'non_sqlite_exception',
      'sqlite_code_unavailable',
      'fts5_unavailable',
    },
    'sqlite_operation_stage': <String>{
      'begin_transaction',
      'read_page_version',
      'check_fts_table',
      'check_fts_table_for_deleted_page',
      'fts_table_unavailable',
      'delete_existing_projection',
      'insert_projection',
      'write_index_state',
      'ensure_batch_table',
      'ensure_derived_schema',
      'create_fts_table',
      'replace_fts_triggers',
      'ensure_search_state',
      'initial_rebuild',
      'rebuild_existing_pending_pages',
      'mark_search_pending',
      'clear_fts_table',
      'load_page_ids',
      'query_pending_pages',
      'persist_retry_control',
    },
    'recovery_status': <String>{
      'possible_unflushed_changes',
      'all_changes_persisted',
      'unknown',
    },
    'previous_process_lifecycle_state': <String>{
      'inactive',
      'hidden',
      'paused',
      'resumed',
      'detached',
    },
    'frame_bottleneck': <String>{
      'build',
      'raster',
      'mixed',
      'vsync',
      'pipeline',
    },
    'flutter_mode': <String>{'debug', 'profile', 'release'},
    'clipboard_source': <String>{'plain_text', 'html', 'plain_text_and_html', 'native_uri', 'none'},
    'parser_type': <String>{'markdown_text', 'html_markdown', 'mixed_markdown', 'native_quill'},
    'previous_state': <String>{'rendered', 'markdown_source', 'checked', 'unchecked', 'enabled', 'disabled'},
    'new_state': <String>{'rendered', 'markdown_source', 'checked', 'unchecked', 'enabled', 'disabled', 'cleared'},
    'previous_block_type': <String>{'paragraph', 'heading', 'list', 'bullet_list', 'numbered_list', 'checklist', 'quote', 'code', 'table', 'toggle', 'divider', 'link', 'page_link', 'note_embed', 'callout', 'math', 'diagram', 'chart', 'properties', 'tags', 'image', 'file', 'footnote_definition', 'markdown_source', 'unknown'},
    'new_block_type': <String>{'paragraph', 'heading', 'list', 'bullet_list', 'numbered_list', 'checklist', 'quote', 'code', 'table', 'toggle', 'divider', 'link', 'page_link', 'note_embed', 'callout', 'math', 'diagram', 'chart', 'properties', 'tags', 'image', 'file', 'footnote_definition', 'markdown_source', 'unknown'},
    'controller': <String>{'main_editor', 'embed_internal'},
    'focus_transfer': <String>{'none', 'main_editor', 'internal_editor'},
    'result': <String>{
      'success',
      'failure',
      'closed',
      'closed_before_ready',
      'exit_journaled',
      'exit_journal_unconfirmed',
      'journal_checkpointed',
      'journal_not_confirmed',
      'empty_draft',
      'saved',
      'table_flush_failed',
      'coordinator_reported_failure',
      'restored_to_sqlite',
      'page_deletion_won',
      'retained_for_retry',
      'journal_remains_after_sqlite_recovery',
      'handled',
      'ignored',
      'skipped',
      'completed',
      'cancelled',
      'revealed_local_target',
      'revealed_local_block',
      'route_returned',
      'no_effective_change',
    },
    'reason': <String>{
      'invalid_selection',
      'unsupported_block_type',
      'missing_block_range',
      'empty_block_range',
      'native_uri',
      'not_structured',
      'no_selected_cell',
      'read_only',
      'selection_out_of_range',
      'selection_not_collapsed_or_invalid',
      'key_not_actionable_at_caret',
      'horizontal_boundary',
      'empty_rows_or_columns',
      'no_matching_control',
      'no_active_table',
      'empty_draft',
      'coordinator_reported_failure',
      'empty_target',
      'current_note_save_failed',
      'editor_unmounted',
      'missing_target_page_id',
      'stale_target_id',
      'stale_target_without_title',
      'target_category_unavailable',
      'referenced_block_not_found',
      'no_effective_change',
    },
    'source': <String>{
      'document_surface',
      'local',
      'remote',
      'keyboard',
      'clipboard',
      'table',
      'editor',
      'system',
      'quill.onTapDown',
      'quill.onTapUp',
      'quill.onSingleLongTapStart',
    },
    'direction': <String>{'ltr', 'rtl'},
    'action': <String>{
      'undo',
      'redo',
      'bold',
      'italic',
      'underline',
      'strike',
      'heading',
      'bullet',
      'numbered',
      'checklist',
      'quote',
      'code',
      'link',
      'table',
      'image',
      'file',
      'math',
      'diagram',
      'chart',
      'links',
      'templates',
      'save_template',
      'page_metadata',
      'history',
      'copy_markdown',
      'share_markdown',
      'share_pdf',
      'set_heading',
      'set_paragraph',
      'set_bullet',
      'set_numbered',
      'set_checklist',
      'set_quote',
      'set_code',
      'set_bold',
      'set_italic',
      'set_underline',
      'set_strikethrough',
      'set_inline_code',
      'set_superscript',
      'set_subscript',
      'set_highlight',
      'clear_formatting',
      'enter_edit_mode',
      'exit_edit_mode',
      'set_callout',
      'set_toggle',
    },
    'pointer_kind': <String>{
      'touch',
      'mouse',
      'stylus',
      'invertedStylus',
      'trackpad',
      'unknown',
    },
    'platform': <String>{
      'android',
      'ios',
      'linux',
      'macos',
      'windows',
      'fuchsia',
    },
    'state': <String>{
      'resumed',
      'inactive',
      'paused',
      'detached',
      'hidden',
    },
    'change_source': <String>{'local', 'remote'},
    'flush_reason': <String>{
      'manual',
      'exit',
      'lifecycle',
      'debounce',
      'max_wait',
      'retry',
      'restore',
    },
    'event_type': <String>{
      'pointeradded',
      'pointerremoved',
      'pointerhover',
      'pointerdown',
      'pointermove',
      'pointerup',
      'pointercancel',
      'PointerAddedEvent',
      'PointerRemovedEvent',
      'PointerHoverEvent',
      'PointerDownEvent',
      'PointerMoveEvent',
      'PointerUpEvent',
      'PointerCancelEvent',
    },
    'render_type': <String>{
      'RenderBox',
      'RenderParagraph',
      'RenderFlex',
      'RenderConstrainedBox',
      'RenderPointerListener',
    },

    'block_type': <String>{
      'paragraph',
      'heading',
      'list',
      'bullet_list',
      'numbered_list',
      'checklist',
      'quote',
      'code',
      'table',
      'toggle',
      'divider',
      'link',
      'page_link',
      'note_embed',
      'callout',
      'math',
      'diagram',
      'chart',
      'properties',
      'tags',
      'image',
      'file',
      'footnote_definition',
      'markdown_source',
    },
    'callout_type': <String>{
      'note',
      'info',
      'abstract',
      'summary',
      'tldr',
      'todo',
      'tip',
      'success',
      'question',
      'warning',
      'failure',
      'danger',
      'bug',
      'example',
      'quote',
      'important',
      'caution',
      'check',
      'help',
      'faq',
      'attention',
    },
    'media_type': <String>{
      'image',
      'application',
      'text',
      'audio',
      'video',
      'font',
      'model',
      'unknown',
    },
  };

  static final RegExp _safeEnumValue =
      RegExp(r'^[A-Za-z0-9_./-]{1,64}$');
  static final RegExp _safeLocaleValue =
      RegExp(r'^[a-z]{2,3}(?:[-_][A-Z]{2})?$');
  static const Set<String> _safeKeys = <String>{
    'backspace',
    'delete',
    'enter',
    'numpadenter',
    'tab',
    'escape',
    'arrowleft',
    'arrowright',
    'arrowup',
    'arrowdown',
    'home',
    'end',
    'pageup',
    'pagedown',
    'shift',
    'control',
    'alt',
    'meta',
  };

  static Map<String, Object?> _safeMetadata(
    Map<String, Object?> values,
  ) {
    final safe = <String, Object?>{};
    const routeFamilies = <String>{
      '/notes',
      '/notes/library',
      '/notes/logs',
      '/notes/editor',
      '/notes/calendar',
      '/notes/connections',
      '/notes/other',
    };
    for (final entry in values.entries) {
      final key = _normalizeKey(entry.key);
      final value = entry.value;
      if (_numericMetadataKeys.contains(key) && value is num) {
        safe[key] = value;
      } else if (_booleanMetadataKeys.contains(key) && value is bool) {
        safe[key] = value;
      } else if (value is String) {
        final normalized = value.trim();
        if (key == 'key') {
          if (_safeKeys.contains(normalized.toLowerCase())) {
            safe[key] = normalized;
          }
        } else if (key == 'route_family') {
          if (routeFamilies.contains(normalized)) safe[key] = normalized;
        } else if (key == 'note_ref' ||
            key == 'table_ref' ||
            key == 'block_ref' ||
            key == 'target_note_ref' ||
            key == 'source_block_ref') {
          if (RegExp(r'^(?:note|table|block)_[a-f0-9]{16}$')
              .hasMatch(normalized)) {
            safe[key] = normalized;
          }
        } else if (key == 'locale') {
          if (_safeLocaleValue.hasMatch(normalized)) safe[key] = normalized;
        } else if (key == 'error_type') {
          if (RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,63}
            _safeEnumValue.hasMatch(normalized)) {
          safe[key] = normalized;
        } else if (const {
              'operation',
              'component',
              'phase',
              'error_code',
              'failure_code',
              'editor_mode',
              'bridge_message_type',
              'lifecycle_state',
              'previous_lifecycle_state',
              'storage_state',
              'outcome',
              'save_state',
            }.contains(key) &&
            _safeEnumValue.hasMatch(normalized)) {
          safe[key] = normalized;
        }
      }
    }
    return safe;
  }

  static String _fingerprintError(String errorType, String? stackTrace) {
    final frames = (stackTrace ?? '').split('\n').take(5).join('\n');
    final value = '$errorType|$frames';
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return 'err_${hash.toRadixString(16).padLeft(8, '0')}';
  }

  static String _eventMessage(String event) {
    final label = event.replaceAll(RegExp(r'[_./-]+'), ' ').trim();
    if (label.isEmpty) return 'diagnostic event';
    return label.length > 160 ? label.substring(0, 160) : label;
  }

  static String _normalizeKey(String value) => value
      .replaceAllMapped(
        RegExp(r'[A-Z]'),
        (match) => '_${match.group(0)!.toLowerCase()}',
      )
      .replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_')
      .toLowerCase()
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');

  static String _safeLabel(String value, {required String fallback}) {
    final normalized =
        value.trim().replaceAll(RegExp(r'[^A-Za-z0-9_./-]'), '_');
    if (normalized.isEmpty) return fallback;
    return normalized.length > 80 ? normalized.substring(0, 80) : normalized;
  }

  static String? _safeSessionId(String? value) {
    if (value == null) return null;
    final parts = value.split('_');
    if (parts.length != 3 ||
        parts[0] != 'ns' ||
        parts[1].isEmpty ||
        parts[2].isEmpty ||
        int.tryParse(parts[2]) == null ||
        RegExp(r'[^a-z0-9]').hasMatch(parts[1])) {
      return null;
    }
    return value;
  }

  static String _sanitizeText(String value) {
    var result = value.replaceAll(
      RegExp(
        r'[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}',
        caseSensitive: false,
      ),
      '[redacted-email]',
    );
    result = result.replaceAll(
      RegExp(r'''(["'])[^"']{24,}(["'])'''),
      '[redacted-value]',
    );
    result = result.replaceAll(
      RegExp(r'(?<![A-Za-z0-9._-])(?:(?:[A-Za-z]:)?[\\/](?:[^\s:]+[\\/])+[^\s:]*)'),
      '[redacted-path]',
    );
    result = result.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (result.length > 240) result = '${result.substring(0, 240)}…';
    return result;
  }

  static String _sanitizeStack(StackTrace stackTrace) {
    final lines = stackTrace
        .toString()
        .split('\n')
        .where((line) => line.trim().isNotEmpty);
    return lines
        .take(_maxStackLines)
        .map(_sanitizeText)
        .where((line) => line.isNotEmpty)
        .join('\n');
  }

  void _notifySafely() {
    if (_disposed) return;
    try {
      notifyListeners();
    } catch (_) {
      // Diagnostics must never become a reason for the application to fail.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _persistTimer?.cancel();
    if (_frameObserverInstalled) {
      SchedulerBinding.instance.removeTimingsCallback(_handleFrameTimings);
    }
    if (_lifecycleObserverInstalled) {
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }
}

class NoteLogEntry {
  const NoteLogEntry({
    required this.timestamp,
    required this.level,
    required this.scope,
    required this.event,
    required this.message,
    required this.metadata,
    this.schemaVersion = 1,
    this.sequence = 0,
    this.monotonicMicros,
    this.sessionId,
    this.traceId,
    this.parentTraceId,
    this.durationMs,
    this.errorType,
    this.errorMessage,
    this.stackTrace,
  });

  final int schemaVersion;
  final int sequence;
  final String timestamp;
  final int? monotonicMicros;
  final String level;
  final String scope;
  final String event;
  final String message;
  final String? sessionId;
  final int? traceId;
  final int? parentTraceId;
  final int? durationMs;
  final String? errorType;

  /// Kept as a nullable compatibility field for callers reading older records.
  /// New entries never serialize exception text.
  final String? errorMessage;
  final String? stackTrace;
  String? get errorFingerprint => errorType == null
      ? null
      : NoteLogService._fingerprintError(errorType!, stackTrace);
  final Map<String, Object?> metadata;

  NoteLogEntry withSequence(int nextSequence) => NoteLogEntry(
        schemaVersion: schemaVersion,
        sequence: nextSequence,
        timestamp: timestamp,
        monotonicMicros: monotonicMicros,
        level: level,
        scope: scope,
        event: event,
        message: message,
        sessionId: sessionId,
        traceId: traceId,
        parentTraceId: parentTraceId,
        durationMs: durationMs,
        errorType: errorType,
        errorMessage: errorMessage,
        stackTrace: stackTrace,
        metadata: metadata,
      );

  factory NoteLogEntry.fromJson(Map<String, dynamic> json) {
    final rawMetadata = json['metadata'];
    final schemaVersion = (json['schema_version'] as num?)?.toInt() ?? 1;
    final sessionId = NoteLogService._safeSessionId(
      json['session_id']?.toString(),
    );
    final event = NoteLogService._safeLabel(
      json['event']?.toString() ?? 'unknown',
      fallback: 'unknown',
    );
    final rawErrorType = json['error_type'];
    final errorType = rawErrorType is String &&
            rawErrorType.isNotEmpty &&
            rawErrorType.length <= 64 &&
            RegExp(r'[^A-Za-z0-9_]').hasMatch(rawErrorType) == false
        ? rawErrorType
        : null;
    return NoteLogEntry(
      schemaVersion: schemaVersion,
      sequence: (json['sequence'] as num?)?.toInt() ?? 0,
      timestamp: json['timestamp']?.toString() ??
          DateTime.now().toUtc().toIso8601String(),
      monotonicMicros: (json['monotonic_micros'] as num?)?.toInt(),
      level: json['level']?.toString() ?? 'info',
      scope: NoteLogService._safeLabel(
        json['scope']?.toString() ?? 'notes',
        fallback: 'notes',
      ),
      event: event,
      // Older JSONL versions accepted arbitrary messages. Rebuild a display
      // label from the controlled event identifier instead of re-exporting
      // potentially sensitive legacy text.
      message: NoteLogService._eventMessage(event),
      sessionId: sessionId,
      traceId: (json['trace_id'] as num?)?.toInt(),
      parentTraceId: (json['parent_trace_id'] as num?)?.toInt(),
      durationMs: (json['duration_ms'] as num?)?.toInt(),
      errorType: errorType,
      // Deliberately discard legacy exception text; prior versions could
      // persist arbitrary exception strings supplied by platform libraries.
      errorMessage: null,
      stackTrace: json['stack_trace'] == null
          ? null
          : NoteLogService._sanitizeText(json['stack_trace'].toString()),
      metadata: rawMetadata is Map
          ? NoteLogService._safeMetadata(
              rawMetadata.map(
                (key, value) => MapEntry(key.toString(), value),
              ),
            )
          : const <String, Object?>{},
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'schema_version': schemaVersion,
        'sequence': sequence,
        'timestamp': timestamp,
        if (monotonicMicros != null) 'monotonic_micros': monotonicMicros,
        'level': level,
        'scope': scope,
        'event': event,
        'message': message,
        if (sessionId != null) 'session_id': sessionId,
        if (traceId != null) 'trace_id': traceId,
        if (parentTraceId != null) 'parent_trace_id': parentTraceId,
        if (durationMs != null) 'duration_ms': durationMs,
        if (errorType != null) 'error_type': errorType,
        if (stackTrace != null) 'stack_trace': stackTrace,
        if (errorFingerprint != null) 'error_fingerprint': errorFingerprint,
        if (metadata.isNotEmpty) 'metadata': metadata,
      };
}

/// Single-use operation span used to build causal diagnostic timelines.
class NoteDiagnosticSpan {
  NoteDiagnosticSpan._({required NoteLogService service, required this.scope,
    required this.operation, required this.traceId, required this.parentTraceId,
    required this.sessionId}) : _service = service, _stopwatch = Stopwatch()..start();
  final NoteLogService _service;
  final String scope;
  final String operation;
  final int traceId;
  final int? parentTraceId;
  final String? sessionId;
  final Stopwatch _stopwatch;
  bool _completed = false;
  void succeed({Map<String, Object?> metadata = const <String, Object?>{}}) {
    if (_completed) return;
    _completed = true;
    _stopwatch.stop();
    _service.log(level: 'info', scope: scope, event: '${operation}_succeeded',
      traceId: traceId, parentTraceId: parentTraceId, sessionId: sessionId,
      durationMs: _stopwatch.elapsedMilliseconds, metadata: metadata);
  }
  void fail(Object error, StackTrace stackTrace, {
    Map<String, Object?> metadata = const <String, Object?>{}, String level = 'error'}) {
    if (_completed) return;
    _completed = true;
    _stopwatch.stop();
    _service.recordCaught(scope: scope, event: '${operation}_failed', error: error,
      stackTrace: stackTrace, level: level, sessionId: sessionId,
      traceId: traceId, parentTraceId: parentTraceId, metadata: metadata);
  }
}
)
              .hasMatch(normalized)) {
            safe[key] = normalized;
          }
        } else if (key == 'sqlite_version') {
          if (RegExp(r'^\d{1,3}\.\d{1,3}\.\d{1,3}
            _safeEnumValue.hasMatch(normalized)) {
          safe[key] = normalized;
        } else if (const {
              'operation',
              'component',
              'phase',
              'error_code',
              'failure_code',
              'editor_mode',
              'bridge_message_type',
              'lifecycle_state',
              'previous_lifecycle_state',
              'storage_state',
              'outcome',
              'save_state',
            }.contains(key) &&
            _safeEnumValue.hasMatch(normalized)) {
          safe[key] = normalized;
        }
      }
    }
    return safe;
  }

  static String _fingerprintError(String errorType, String? stackTrace) {
    final frames = (stackTrace ?? '').split('\n').take(5).join('\n');
    final value = '$errorType|$frames';
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return 'err_${hash.toRadixString(16).padLeft(8, '0')}';
  }

  static String _eventMessage(String event) {
    final label = event.replaceAll(RegExp(r'[_./-]+'), ' ').trim();
    if (label.isEmpty) return 'diagnostic event';
    return label.length > 160 ? label.substring(0, 160) : label;
  }

  static String _normalizeKey(String value) => value
      .replaceAllMapped(
        RegExp(r'[A-Z]'),
        (match) => '_${match.group(0)!.toLowerCase()}',
      )
      .replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_')
      .toLowerCase()
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');

  static String _safeLabel(String value, {required String fallback}) {
    final normalized =
        value.trim().replaceAll(RegExp(r'[^A-Za-z0-9_./-]'), '_');
    if (normalized.isEmpty) return fallback;
    return normalized.length > 80 ? normalized.substring(0, 80) : normalized;
  }

  static String? _safeSessionId(String? value) {
    if (value == null) return null;
    final parts = value.split('_');
    if (parts.length != 3 ||
        parts[0] != 'ns' ||
        parts[1].isEmpty ||
        parts[2].isEmpty ||
        int.tryParse(parts[2]) == null ||
        RegExp(r'[^a-z0-9]').hasMatch(parts[1])) {
      return null;
    }
    return value;
  }

  static String _sanitizeText(String value) {
    var result = value.replaceAll(
      RegExp(
        r'[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}',
        caseSensitive: false,
      ),
      '[redacted-email]',
    );
    result = result.replaceAll(
      RegExp(r'''(["'])[^"']{24,}(["'])'''),
      '[redacted-value]',
    );
    result = result.replaceAll(
      RegExp(r'(?<![A-Za-z0-9._-])(?:(?:[A-Za-z]:)?[\\/](?:[^\s:]+[\\/])+[^\s:]*)'),
      '[redacted-path]',
    );
    result = result.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (result.length > 240) result = '${result.substring(0, 240)}…';
    return result;
  }

  static String _sanitizeStack(StackTrace stackTrace) {
    final lines = stackTrace
        .toString()
        .split('\n')
        .where((line) => line.trim().isNotEmpty);
    return lines
        .take(_maxStackLines)
        .map(_sanitizeText)
        .where((line) => line.isNotEmpty)
        .join('\n');
  }

  void _notifySafely() {
    if (_disposed) return;
    try {
      notifyListeners();
    } catch (_) {
      // Diagnostics must never become a reason for the application to fail.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _persistTimer?.cancel();
    if (_frameObserverInstalled) {
      SchedulerBinding.instance.removeTimingsCallback(_handleFrameTimings);
    }
    if (_lifecycleObserverInstalled) {
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }
}

class NoteLogEntry {
  const NoteLogEntry({
    required this.timestamp,
    required this.level,
    required this.scope,
    required this.event,
    required this.message,
    required this.metadata,
    this.schemaVersion = 1,
    this.sequence = 0,
    this.monotonicMicros,
    this.sessionId,
    this.traceId,
    this.parentTraceId,
    this.durationMs,
    this.errorType,
    this.errorMessage,
    this.stackTrace,
  });

  final int schemaVersion;
  final int sequence;
  final String timestamp;
  final int? monotonicMicros;
  final String level;
  final String scope;
  final String event;
  final String message;
  final String? sessionId;
  final int? traceId;
  final int? parentTraceId;
  final int? durationMs;
  final String? errorType;

  /// Kept as a nullable compatibility field for callers reading older records.
  /// New entries never serialize exception text.
  final String? errorMessage;
  final String? stackTrace;
  String? get errorFingerprint => errorType == null
      ? null
      : NoteLogService._fingerprintError(errorType!, stackTrace);
  final Map<String, Object?> metadata;

  NoteLogEntry withSequence(int nextSequence) => NoteLogEntry(
        schemaVersion: schemaVersion,
        sequence: nextSequence,
        timestamp: timestamp,
        monotonicMicros: monotonicMicros,
        level: level,
        scope: scope,
        event: event,
        message: message,
        sessionId: sessionId,
        traceId: traceId,
        parentTraceId: parentTraceId,
        durationMs: durationMs,
        errorType: errorType,
        errorMessage: errorMessage,
        stackTrace: stackTrace,
        metadata: metadata,
      );

  factory NoteLogEntry.fromJson(Map<String, dynamic> json) {
    final rawMetadata = json['metadata'];
    final schemaVersion = (json['schema_version'] as num?)?.toInt() ?? 1;
    final sessionId = NoteLogService._safeSessionId(
      json['session_id']?.toString(),
    );
    final event = NoteLogService._safeLabel(
      json['event']?.toString() ?? 'unknown',
      fallback: 'unknown',
    );
    final rawErrorType = json['error_type'];
    final errorType = rawErrorType is String &&
            rawErrorType.isNotEmpty &&
            rawErrorType.length <= 64 &&
            RegExp(r'[^A-Za-z0-9_]').hasMatch(rawErrorType) == false
        ? rawErrorType
        : null;
    return NoteLogEntry(
      schemaVersion: schemaVersion,
      sequence: (json['sequence'] as num?)?.toInt() ?? 0,
      timestamp: json['timestamp']?.toString() ??
          DateTime.now().toUtc().toIso8601String(),
      monotonicMicros: (json['monotonic_micros'] as num?)?.toInt(),
      level: json['level']?.toString() ?? 'info',
      scope: NoteLogService._safeLabel(
        json['scope']?.toString() ?? 'notes',
        fallback: 'notes',
      ),
      event: event,
      // Older JSONL versions accepted arbitrary messages. Rebuild a display
      // label from the controlled event identifier instead of re-exporting
      // potentially sensitive legacy text.
      message: NoteLogService._eventMessage(event),
      sessionId: sessionId,
      traceId: (json['trace_id'] as num?)?.toInt(),
      parentTraceId: (json['parent_trace_id'] as num?)?.toInt(),
      durationMs: (json['duration_ms'] as num?)?.toInt(),
      errorType: errorType,
      // Deliberately discard legacy exception text; prior versions could
      // persist arbitrary exception strings supplied by platform libraries.
      errorMessage: null,
      stackTrace: json['stack_trace'] == null
          ? null
          : NoteLogService._sanitizeText(json['stack_trace'].toString()),
      metadata: rawMetadata is Map
          ? NoteLogService._safeMetadata(
              rawMetadata.map(
                (key, value) => MapEntry(key.toString(), value),
              ),
            )
          : const <String, Object?>{},
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'schema_version': schemaVersion,
        'sequence': sequence,
        'timestamp': timestamp,
        if (monotonicMicros != null) 'monotonic_micros': monotonicMicros,
        'level': level,
        'scope': scope,
        'event': event,
        'message': message,
        if (sessionId != null) 'session_id': sessionId,
        if (traceId != null) 'trace_id': traceId,
        if (parentTraceId != null) 'parent_trace_id': parentTraceId,
        if (durationMs != null) 'duration_ms': durationMs,
        if (errorType != null) 'error_type': errorType,
        if (stackTrace != null) 'stack_trace': stackTrace,
        if (errorFingerprint != null) 'error_fingerprint': errorFingerprint,
        if (metadata.isNotEmpty) 'metadata': metadata,
      };
}

/// Single-use operation span used to build causal diagnostic timelines.
class NoteDiagnosticSpan {
  NoteDiagnosticSpan._({required NoteLogService service, required this.scope,
    required this.operation, required this.traceId, required this.parentTraceId,
    required this.sessionId}) : _service = service, _stopwatch = Stopwatch()..start();
  final NoteLogService _service;
  final String scope;
  final String operation;
  final int traceId;
  final int? parentTraceId;
  final String? sessionId;
  final Stopwatch _stopwatch;
  bool _completed = false;
  void succeed({Map<String, Object?> metadata = const <String, Object?>{}}) {
    if (_completed) return;
    _completed = true;
    _stopwatch.stop();
    _service.log(level: 'info', scope: scope, event: '${operation}_succeeded',
      traceId: traceId, parentTraceId: parentTraceId, sessionId: sessionId,
      durationMs: _stopwatch.elapsedMilliseconds, metadata: metadata);
  }
  void fail(Object error, StackTrace stackTrace, {
    Map<String, Object?> metadata = const <String, Object?>{}, String level = 'error'}) {
    if (_completed) return;
    _completed = true;
    _stopwatch.stop();
    _service.recordCaught(scope: scope, event: '${operation}_failed', error: error,
      stackTrace: stackTrace, level: level, sessionId: sessionId,
      traceId: traceId, parentTraceId: parentTraceId, metadata: metadata);
  }
}
)
              .hasMatch(normalized)) {
            safe[key] = normalized;
          }
        } else if (_enumMetadataValues[key]?.contains(normalized) == true &&
            _safeEnumValue.hasMatch(normalized)) {
          safe[key] = normalized;
        } else if (const {
              'operation',
              'component',
              'phase',
              'error_code',
              'failure_code',
              'editor_mode',
              'bridge_message_type',
              'lifecycle_state',
              'previous_lifecycle_state',
              'storage_state',
              'outcome',
              'save_state',
            }.contains(key) &&
            _safeEnumValue.hasMatch(normalized)) {
          safe[key] = normalized;
        }
      }
    }
    return safe;
  }

  static String _fingerprintError(String errorType, String? stackTrace) {
    final frames = (stackTrace ?? '').split('\n').take(5).join('\n');
    final value = '$errorType|$frames';
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return 'err_${hash.toRadixString(16).padLeft(8, '0')}';
  }

  static String _eventMessage(String event) {
    final label = event.replaceAll(RegExp(r'[_./-]+'), ' ').trim();
    if (label.isEmpty) return 'diagnostic event';
    return label.length > 160 ? label.substring(0, 160) : label;
  }

  static String _normalizeKey(String value) => value
      .replaceAllMapped(
        RegExp(r'[A-Z]'),
        (match) => '_${match.group(0)!.toLowerCase()}',
      )
      .replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_')
      .toLowerCase()
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');

  static String _safeLabel(String value, {required String fallback}) {
    final normalized =
        value.trim().replaceAll(RegExp(r'[^A-Za-z0-9_./-]'), '_');
    if (normalized.isEmpty) return fallback;
    return normalized.length > 80 ? normalized.substring(0, 80) : normalized;
  }

  static String? _safeSessionId(String? value) {
    if (value == null) return null;
    final parts = value.split('_');
    if (parts.length != 3 ||
        parts[0] != 'ns' ||
        parts[1].isEmpty ||
        parts[2].isEmpty ||
        int.tryParse(parts[2]) == null ||
        RegExp(r'[^a-z0-9]').hasMatch(parts[1])) {
      return null;
    }
    return value;
  }

  static String _sanitizeText(String value) {
    var result = value.replaceAll(
      RegExp(
        r'[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}',
        caseSensitive: false,
      ),
      '[redacted-email]',
    );
    result = result.replaceAll(
      RegExp(r'''(["'])[^"']{24,}(["'])'''),
      '[redacted-value]',
    );
    result = result.replaceAll(
      RegExp(r'(?<![A-Za-z0-9._-])(?:(?:[A-Za-z]:)?[\\/](?:[^\s:]+[\\/])+[^\s:]*)'),
      '[redacted-path]',
    );
    result = result.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (result.length > 240) result = '${result.substring(0, 240)}…';
    return result;
  }

  static String _sanitizeStack(StackTrace stackTrace) {
    final lines = stackTrace
        .toString()
        .split('\n')
        .where((line) => line.trim().isNotEmpty);
    return lines
        .take(_maxStackLines)
        .map(_sanitizeText)
        .where((line) => line.isNotEmpty)
        .join('\n');
  }

  void _notifySafely() {
    if (_disposed) return;
    try {
      notifyListeners();
    } catch (_) {
      // Diagnostics must never become a reason for the application to fail.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _persistTimer?.cancel();
    if (_frameObserverInstalled) {
      SchedulerBinding.instance.removeTimingsCallback(_handleFrameTimings);
    }
    if (_lifecycleObserverInstalled) {
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }
}

class NoteLogEntry {
  const NoteLogEntry({
    required this.timestamp,
    required this.level,
    required this.scope,
    required this.event,
    required this.message,
    required this.metadata,
    this.schemaVersion = 1,
    this.sequence = 0,
    this.monotonicMicros,
    this.sessionId,
    this.traceId,
    this.parentTraceId,
    this.durationMs,
    this.errorType,
    this.errorMessage,
    this.stackTrace,
  });

  final int schemaVersion;
  final int sequence;
  final String timestamp;
  final int? monotonicMicros;
  final String level;
  final String scope;
  final String event;
  final String message;
  final String? sessionId;
  final int? traceId;
  final int? parentTraceId;
  final int? durationMs;
  final String? errorType;

  /// Kept as a nullable compatibility field for callers reading older records.
  /// New entries never serialize exception text.
  final String? errorMessage;
  final String? stackTrace;
  String? get errorFingerprint => errorType == null
      ? null
      : NoteLogService._fingerprintError(errorType!, stackTrace);
  final Map<String, Object?> metadata;

  NoteLogEntry withSequence(int nextSequence) => NoteLogEntry(
        schemaVersion: schemaVersion,
        sequence: nextSequence,
        timestamp: timestamp,
        monotonicMicros: monotonicMicros,
        level: level,
        scope: scope,
        event: event,
        message: message,
        sessionId: sessionId,
        traceId: traceId,
        parentTraceId: parentTraceId,
        durationMs: durationMs,
        errorType: errorType,
        errorMessage: errorMessage,
        stackTrace: stackTrace,
        metadata: metadata,
      );

  factory NoteLogEntry.fromJson(Map<String, dynamic> json) {
    final rawMetadata = json['metadata'];
    final schemaVersion = (json['schema_version'] as num?)?.toInt() ?? 1;
    final sessionId = NoteLogService._safeSessionId(
      json['session_id']?.toString(),
    );
    final event = NoteLogService._safeLabel(
      json['event']?.toString() ?? 'unknown',
      fallback: 'unknown',
    );
    final rawErrorType = json['error_type'];
    final errorType = rawErrorType is String &&
            rawErrorType.isNotEmpty &&
            rawErrorType.length <= 64 &&
            RegExp(r'[^A-Za-z0-9_]').hasMatch(rawErrorType) == false
        ? rawErrorType
        : null;
    return NoteLogEntry(
      schemaVersion: schemaVersion,
      sequence: (json['sequence'] as num?)?.toInt() ?? 0,
      timestamp: json['timestamp']?.toString() ??
          DateTime.now().toUtc().toIso8601String(),
      monotonicMicros: (json['monotonic_micros'] as num?)?.toInt(),
      level: json['level']?.toString() ?? 'info',
      scope: NoteLogService._safeLabel(
        json['scope']?.toString() ?? 'notes',
        fallback: 'notes',
      ),
      event: event,
      // Older JSONL versions accepted arbitrary messages. Rebuild a display
      // label from the controlled event identifier instead of re-exporting
      // potentially sensitive legacy text.
      message: NoteLogService._eventMessage(event),
      sessionId: sessionId,
      traceId: (json['trace_id'] as num?)?.toInt(),
      parentTraceId: (json['parent_trace_id'] as num?)?.toInt(),
      durationMs: (json['duration_ms'] as num?)?.toInt(),
      errorType: errorType,
      // Deliberately discard legacy exception text; prior versions could
      // persist arbitrary exception strings supplied by platform libraries.
      errorMessage: null,
      stackTrace: json['stack_trace'] == null
          ? null
          : NoteLogService._sanitizeText(json['stack_trace'].toString()),
      metadata: rawMetadata is Map
          ? NoteLogService._safeMetadata(
              rawMetadata.map(
                (key, value) => MapEntry(key.toString(), value),
              ),
            )
          : const <String, Object?>{},
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'schema_version': schemaVersion,
        'sequence': sequence,
        'timestamp': timestamp,
        if (monotonicMicros != null) 'monotonic_micros': monotonicMicros,
        'level': level,
        'scope': scope,
        'event': event,
        'message': message,
        if (sessionId != null) 'session_id': sessionId,
        if (traceId != null) 'trace_id': traceId,
        if (parentTraceId != null) 'parent_trace_id': parentTraceId,
        if (durationMs != null) 'duration_ms': durationMs,
        if (errorType != null) 'error_type': errorType,
        if (stackTrace != null) 'stack_trace': stackTrace,
        if (errorFingerprint != null) 'error_fingerprint': errorFingerprint,
        if (metadata.isNotEmpty) 'metadata': metadata,
      };
}

/// Single-use operation span used to build causal diagnostic timelines.
class NoteDiagnosticSpan {
  NoteDiagnosticSpan._({required NoteLogService service, required this.scope,
    required this.operation, required this.traceId, required this.parentTraceId,
    required this.sessionId}) : _service = service, _stopwatch = Stopwatch()..start();
  final NoteLogService _service;
  final String scope;
  final String operation;
  final int traceId;
  final int? parentTraceId;
  final String? sessionId;
  final Stopwatch _stopwatch;
  bool _completed = false;
  void succeed({Map<String, Object?> metadata = const <String, Object?>{}}) {
    if (_completed) return;
    _completed = true;
    _stopwatch.stop();
    _service.log(level: 'info', scope: scope, event: '${operation}_succeeded',
      traceId: traceId, parentTraceId: parentTraceId, sessionId: sessionId,
      durationMs: _stopwatch.elapsedMilliseconds, metadata: metadata);
  }
  void fail(Object error, StackTrace stackTrace, {
    Map<String, Object?> metadata = const <String, Object?>{}, String level = 'error'}) {
    if (_completed) return;
    _completed = true;
    _stopwatch.stop();
    _service.recordCaught(scope: scope, event: '${operation}_failed', error: error,
      stackTrace: stackTrace, level: level, sessionId: sessionId,
      traceId: traceId, parentTraceId: parentTraceId, metadata: metadata);
  }
}
