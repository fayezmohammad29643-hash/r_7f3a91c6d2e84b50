import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/note_log_service.dart';

import '../bridge/note_editor_changes.dart';
import '../bridge/note_editor_document_mirror.dart';
import '../bridge/note_editor_bridge_error_contract.dart';
import 'note_editor_attachment_descriptor.dart';
import 'note_editor_asset_manifest.dart';
import 'note_editor_host.dart';
import 'note_editor_host_security.dart';
import 'note_editor_presentation.dart';
import 'note_editor_webview_driver.dart';

bool _isWellFormedUtf16(String value) {
  for (var index = 0; index < value.length;) {
    final unit = value.codeUnitAt(index);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      if (index + 1 >= value.length) return false;
      final next = value.codeUnitAt(index + 1);
      if (next < 0xdc00 || next > 0xdfff) return false;
      index += 2;
    } else {
      if (unit >= 0xdc00 && unit <= 0xdfff) return false;
      index++;
    }
  }
  return true;
}

bool _isSafeUtf16Boundary(String value, int offset) =>
    offset >= 0 &&
    offset <= value.length &&
    !(offset > 0 &&
        offset < value.length &&
        value.codeUnitAt(offset - 1) >= 0xd800 &&
        value.codeUnitAt(offset - 1) <= 0xdbff &&
        value.codeUnitAt(offset) >= 0xdc00 &&
        value.codeUnitAt(offset) <= 0xdfff);

/// Local-asset production host. Platform WebView objects remain private.
class WebViewNoteEditorHost implements NoteEditorHost {
  WebViewNoteEditorHost({NoteEditorWebViewDriverFactory? driverFactory})
    : _driverFactory = driverFactory ?? createDefaultNoteEditorWebViewDriver,
      _events = StreamController<NoteEditorHostEvent>.broadcast(sync: true);

  static const _maxAutomaticRecoveries = 1;
  static const _maxSnapshotResyncAttempts = 3;

  final NoteEditorWebViewDriverFactory _driverFactory;
  final StreamController<NoteEditorHostEvent> _events;
  final Map<String, _PendingNoteEditorSnapshot> _pending = {};
  final Map<String, _PendingAttachmentRequest> _pendingAttachmentRequests = {};
  _PendingNoteEditorReplacement? _pendingReplacement;

  NoteEditorWebViewDriver? _driver;
  Future<void>? _initialization;
  bool _initialized = false,
      _pageReady = false,
      _ready = false,
      _recovering = false,
      _disposed = false;
  int _generation = 0,
      _pageGeneration = 0,
      _documentGeneration = 0,
      _snapshotCounter = 0,
      _recoveryAttempts = 0;
  String? _editorId;
  NoteEditorDocumentMirror? _mirror;
  bool _resyncRequired = false;
  bool _readOnly = false;
  bool _compositionActive = false;
  Stopwatch? _pageLoadWatch;
  Stopwatch? _editorHandshakeWatch;
  Stopwatch? _editorReadyTotalWatch;
  int _compositionSequence = 0;
  int _selectionSequence = 0;
  Map<String, Object?>? _pendingSelection;
  int _compositionRevisionFence = 0;
  Stopwatch? _compositionActiveWatch;
  Completer<void>? _compositionEndedWaiter;
  Completer<void>? _compositionSettledWaiter;
  bool _mirrorResyncInFlight = false;
  int _resyncObservedRevision = 0;
  NoteEditorPresentation _presentation = NoteEditorPresentation.defaults;

  String? get _documentId => _mirror?.documentId;
  String? get _sessionId => _mirror?.sessionId;
  String get _markdown => _mirror?.document ?? '';
  int get _revision => _mirror?.revision ?? 0;

  @override
  bool get isComposing =>
      _compositionActive || _compositionRevisionFence > _revision;

  void _resetSelectionState() {
    _selectionSequence = 0;
    _pendingSelection = null;
  }

  void _handleSelectionMessage(Map<String, dynamic> decoded) {
    if (!NoteEditorHostSecurity.hasOnlyKeys(decoded, {
          'protocolVersion',
          'editorId',
          'type',
          'revision',
          'selectionSequence',
          'anchor',
          'head',
          'hasFocus',
        }) ||
        !_pageReady ||
        _mirror == null ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(decoded['revision']) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(
          decoded['selectionSequence'],
        ) ||
        (decoded['selectionSequence'] as int) == 0 ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(decoded['anchor']) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(decoded['head']) ||
        decoded['hasFocus'] is! bool) {
      throw const FormatException('invalid_selection_message');
    }

    final sequence = decoded['selectionSequence'] as int;
    if (sequence <= _selectionSequence) return;
    _selectionSequence = sequence;

    final revision = decoded['revision'] as int;
    if (revision < _revision ||
        revision - _revision > NoteEditorHostSecurity.maxOutboxPendingBatches) {
      _pendingSelection = null;
      return;
    }

    // Keep only the newest selection. Its source revision may be ahead of the
    // Flutter mirror because change and selection callbacks cross the WebView
    // bridge independently; never validate offsets against an older document.
    _pendingSelection = {
      'revision': revision,
      'selectionSequence': sequence,
      'anchor': decoded['anchor'] as int,
      'head': decoded['head'] as int,
      'hasFocus': decoded['hasFocus'] as bool,
    };
    _flushPendingSelection();
  }

  void _flushPendingSelection() {
    final pending = _pendingSelection;
    if (pending == null || !_ready || _resyncRequired) return;

    final revision = pending['revision'] as int;
    if (revision > _revision) return;
    _pendingSelection = null;
    if (revision != _revision) return;

    final anchor = pending['anchor'] as int;
    final head = pending['head'] as int;
    final markdown = _markdown;
    if (anchor > markdown.length ||
        head > markdown.length ||
        !_isSafeUtf16Boundary(markdown, anchor) ||
        !_isSafeUtf16Boundary(markdown, head)) {
      return;
    }

    _emit(
      NoteEditorHostEventType.selectionChanged,
      revision: revision,
      payload: {
        'anchor': anchor,
        'head': head,
        'hasFocus': pending['hasFocus'],
        'selectionSequence': pending['selectionSequence'],
      },
    );
  }

  void _resetCompositionState() {
    _compositionActive = false;
    _compositionActiveWatch?.stop();
    _compositionActiveWatch = null;
    _compositionSequence = 0;
    _compositionRevisionFence = _revision;
    final endedWaiter = _compositionEndedWaiter;
    _compositionEndedWaiter = null;
    if (endedWaiter != null && !endedWaiter.isCompleted) {
      endedWaiter.complete();
    }
    final settledWaiter = _compositionSettledWaiter;
    _compositionSettledWaiter = null;
    if (settledWaiter != null && !settledWaiter.isCompleted) {
      settledWaiter.complete();
    }
  }

  void _refreshCompositionSettlement() {
    if (!_compositionActive) {
      final endedWaiter = _compositionEndedWaiter;
      _compositionEndedWaiter = null;
      if (endedWaiter != null && !endedWaiter.isCompleted) {
        endedWaiter.complete();
      }
    }
    if (isComposing) {
      if (_resyncRequired && !_compositionActive) {
        _scheduleMirrorResyncSnapshot();
      }
      return;
    }
    final settledWaiter = _compositionSettledWaiter;
    _compositionSettledWaiter = null;
    if (settledWaiter != null && !settledWaiter.isCompleted) {
      settledWaiter.complete();
    }
    if (_resyncRequired) _scheduleMirrorResyncSnapshot();
  }

  Future<void> _waitForImeEnd({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!_compositionActive) return;
    final waiter = _compositionEndedWaiter ??= Completer<void>();
    try {
      await waiter.future.timeout(timeout);
    } on TimeoutException {
      throw StateError('editor_composition_active_timeout');
    }
    if (_compositionActive) {
      throw StateError('editor_composition_active_timeout');
    }
  }

  Future<void> _waitForComposition({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!isComposing) return;
    final stopwatch = Stopwatch()..start();
    final span = NoteLogService.instance.beginSpan(
      scope: 'notes.editor.webview.ime',
      operation: 'ime_composition_wait',
      sessionId: _sessionId,
      metadata: {
        'revision': _revision,
        'composition_revision_fence': _compositionRevisionFence,
        'is_composing': _compositionActive,
        'resync_required': _resyncRequired,
        'timeout_ms': timeout.inMilliseconds,
      },
    );

    try {
      while (isComposing) {
        final remaining = timeout - stopwatch.elapsed;
        if (remaining <= Duration.zero) {
          throw StateError('editor_composition_active_timeout');
        }

        if (_compositionActive) {
          await _waitForImeEnd(timeout: remaining);
          continue;
        }

        if (_resyncRequired) {
          final waiter = _compositionSettledWaiter ??= Completer<void>();
          try {
            await waiter.future.timeout(remaining);
          } on TimeoutException {
            throw StateError('editor_composition_active_timeout');
          }
          continue;
        }

        // compositionend may carry a revision that has not reached the
        // incremental mirror. Reconcile from CodeMirror before releasing
        // a Flutter replacement/undo/selection operation.
        await _requestSnapshotInternal(timeout: remaining, isResync: false);
      }
      span.succeed(
        metadata: {
          'wait_duration_ms': stopwatch.elapsedMilliseconds,
          'revision': _revision,
          'composition_revision_fence': _compositionRevisionFence,
          'is_composing': _compositionActive,
          'resync_required': _resyncRequired,
          'outcome': 'settled',
        },
      );
    } catch (error, stackTrace) {
      span.fail(
        error,
        stackTrace,
        metadata: {
          'wait_duration_ms': stopwatch.elapsedMilliseconds,
          'revision': _revision,
          'composition_revision_fence': _compositionRevisionFence,
          'is_composing': _compositionActive,
          'resync_required': _resyncRequired,
          'timeout_ms': timeout.inMilliseconds,
          'outcome': 'timeout_or_failure',
        },
      );
      rethrow;
    }
  }

  void _handleCompositionMessage(Map<String, dynamic> decoded) {
    if (!NoteEditorHostSecurity.hasOnlyKeys(decoded, {
          'protocolVersion',
          'editorId',
          'type',
          'documentId',
          'sessionId',
          'revision',
          'compositionSequence',
          'composing',
        }) ||
        !_pageReady ||
        _mirror == null ||
        decoded['documentId'] != _documentId ||
        decoded['sessionId'] != _sessionId ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(decoded['revision']) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(
          decoded['compositionSequence'],
        ) ||
        (decoded['compositionSequence'] as int) == 0 ||
        decoded['composing'] is! bool) {
      throw const FormatException('invalid_composition_message');
    }

    final sequence = decoded['compositionSequence'] as int;
    if (sequence <= _compositionSequence) return;
    if (sequence != _compositionSequence + 1) {
      throw const FormatException('composition_sequence_discontinuity');
    }

    final revision = decoded['revision'] as int;
    _compositionSequence = sequence;
    if (revision > _compositionRevisionFence) {
      _compositionRevisionFence = revision;
    }
    final wasComposing = _compositionActive;
    final isComposingNow = decoded['composing'] as bool;
    if (!wasComposing && isComposingNow) {
      _compositionActiveWatch = Stopwatch()..start();
    }
    final compositionDurationMs = wasComposing && !isComposingNow
        ? _compositionActiveWatch?.elapsedMilliseconds
        : null;
    if (wasComposing && !isComposingNow) {
      _compositionActiveWatch?.stop();
      _compositionActiveWatch = null;
    }
    _compositionActive = isComposingNow;
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'notes.editor.webview.ime',
      event: 'ime_composition_state_changed',
      sessionId: _sessionId,
      metadata: {
        'composition_sequence': sequence,
        'revision': revision,
        'composition_revision_fence': _compositionRevisionFence,
        'composing': isComposingNow,
        if (compositionDurationMs != null)
          'composition_duration_ms': compositionDurationMs,
      },
    );
    _refreshCompositionSettlement();
  }

  void _scheduleMirrorResyncSnapshot() {
    if (!_resyncRequired ||
        _mirrorResyncInFlight ||
        _compositionActive ||
        _disposed ||
        !_pageReady ||
        _mirror == null) {
      return;
    }

    _mirrorResyncInFlight = true;
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    final documentGeneration = _documentGeneration;
    unawaited(
      _requestMirrorSnapshot(
        hostGeneration,
        pageGeneration,
        documentGeneration,
      ).whenComplete(() {
        _mirrorResyncInFlight = false;
        if (_currentPage(hostGeneration, pageGeneration) &&
            documentGeneration == _documentGeneration &&
            _resyncRequired &&
            !_compositionActive) {
          _scheduleMirrorResyncSnapshot();
        }
      }),
    );
  }

  /// Last fully accepted in-memory document state for the active session.
  /// It is intentionally distinct from the Repository's durable saved copy.
  NoteEditorDocumentMirrorSnapshot? get documentMirrorSnapshot =>
      _mirror?.snapshot;

  @override
  bool get isReady => _ready && _pageReady && !_disposed;

  @override
  bool get isReadOnly => _readOnly;

  @override
  String? get activeDocumentId => _documentId;

  @override
  String? get activeSessionId => _sessionId;

  @override
  NoteEditorSnapshot? get acceptedSnapshot {
    final mirror = _mirror;
    if (_disposed || mirror == null) return null;
    return NoteEditorSnapshot(
      documentId: mirror.documentId,
      sessionId: mirror.sessionId,
      revision: mirror.revision,
      document: mirror.document,
    );
  }

  @override
  Stream<NoteEditorHostEvent> get events => _events.stream;

  @override
  Future<void> initialize() {
    _check();
    if (_recovering) return _initialization ?? Future<void>.value();
    final pendingInitialization = _initialization;
    if (pendingInitialization != null) return pendingInitialization;

    final initialization = _initialize();
    _initialization = initialization;
    return initialization;
  }

  Future<void> _initialize() async {
    _recoveryAttempts = 0;
    final generation = _generation;
    final assetVerificationWatch = Stopwatch()..start();
    try {
      await NoteEditorAssetManifest.verify(rootBundle);
      NoteLogService.instance.log(
        level: 'info',
        scope: 'notes.editor.webview.init',
        event: 'editor_init_assets_verified',
        durationMs: assetVerificationWatch.elapsedMilliseconds,
        metadata: {'revision': _revision},
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.editor.webview.init',
        event: 'editor_init_assets_verification_failed',
        level: 'error',
        error: error,
        stackTrace: stackTrace,
      );
      if (_current(generation)) {
        _emit(
          NoteEditorHostEventType.error,
          errorCode: 'local_asset_manifest_invalid',
        );
        _initialization = null;
      }
      return;
    }
    if (!_current(generation)) return;

    _initialized = true;
    await _createDriverAndLoad(generation);
  }

  Future<void> _createDriverAndLoad(int hostGeneration) async {
    if (!_current(hostGeneration)) return;
    final pageGeneration = ++_pageGeneration;
    _resetSelectionState();
    _resetCompositionState();
    _mirrorResyncInFlight = false;
    if (pageGeneration > 1 && _documentId != null && _sessionId != null) {
      // A replacement JavaScript realm gets a fresh editor identity even when
      // it restores the same document and accepted revision.
      _documentGeneration++;
      _editorId = 'observant-$_sessionId-$_documentGeneration';
    }
    _pageReady = false;
    _ready = false;
    final previousDriver = _driver;
    _driver = null;
    if (previousDriver != null) unawaited(previousDriver.dispose());

    var initializationStage = 'driver_factory';
    final initializationWatch = Stopwatch()..start();
    try {
      final driver = _driverFactory(
        surfaceKey: ValueKey<String>('observant-note-editor-$pageGeneration'),
      );
      _driver = driver;
      _emit(NoteEditorHostEventType.surfaceChanged);
      initializationStage = 'driver_configure';
      await driver.configure(
        onPageStarted: () => _onPageStarted(hostGeneration, pageGeneration),
        onMainFrameError: (code, description) => unawaited(
          _handlePageFailure(
            hostGeneration,
            pageGeneration,
            'local_asset_load_failed',
            details: {'errorCode': code, 'description': description},
          ),
        ),
        onRendererGone: () => unawaited(
          _handlePageFailure(
            hostGeneration,
            pageGeneration,
            'webview_renderer_terminated',
          ),
        ),
        onMessage: (message) =>
            _onMessage(message, hostGeneration, pageGeneration),
      );
      if (!_currentPage(hostGeneration, pageGeneration)) return;
      initializationStage = 'load_editor_asset';
      await driver.loadEditorAsset();
      NoteLogService.instance.log(
        level: 'info',
        scope: 'notes.editor.webview.init',
        event: 'editor_init_page_load_requested',
        durationMs: initializationWatch.elapsedMilliseconds,
        metadata: {'revision': _revision},
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.editor.webview.init',
        event: 'editor_init_driver_failed_${initializationStage}',
        level: 'error',
        error: error,
        stackTrace: stackTrace,
      );
      await _handlePageFailure(
        hostGeneration,
        pageGeneration,
        'webview_initialization_failed',
      );
    }
  }

  void _onPageStarted(int hostGeneration, int pageGeneration) {
    if (!_currentPage(hostGeneration, pageGeneration)) return;
    _pageLoadWatch = Stopwatch()..start();
    _editorHandshakeWatch = null;
    _editorReadyTotalWatch = Stopwatch()..start();

    // A second main-frame load means the current JavaScript realm is no longer
    // authoritative. Replace the platform WebView instead of reusing it.
    if (_pageReady || _ready) {
      unawaited(
        _handlePageFailure(
          hostGeneration,
          pageGeneration,
          'editor_page_reloaded',
        ),
      );
    }
  }

  Future<void> _handlePageFailure(
    int hostGeneration,
    int pageGeneration,
    String errorCode, {
    Map<String, Object?>? details,
  }) async {
    if (!_currentPage(hostGeneration, pageGeneration)) return;

    NoteLogService.instance.recordCaught(
      scope: 'notes.editor.webview',
      event: 'webview_page_failure',
      level: 'error',
      error: StateError(errorCode),
      stackTrace: StackTrace.current,
      metadata: {
        'revision': _revision,
        'recovery_attempt': _recoveryAttempts,
        'has_active_session': _sessionId != null,
      },
    );
    _pageReady = false;
    _ready = false;
    _recovering = false;
    _resetCompositionState();
    _mirrorResyncInFlight = false;
    _clearPendingAttachmentRequests();
    _retirePending('editor_page_unavailable');
    _retirePendingReplacement('editor_page_unavailable');
    _emit(
      NoteEditorHostEventType.error,
      errorCode: errorCode,
      payload: details,
    );

    if (_recoveryAttempts >= _maxAutomaticRecoveries) {
      // Let the screen's Retry action request a fresh controller explicitly.
      _initialization = null;
      return;
    }
    _recoveryAttempts++;
    _recovering = true;
    _emit(
      NoteEditorHostEventType.recovering,
      revision: _revision,
      errorCode: errorCode,
    );
    await _createDriverAndLoad(hostGeneration);
  }

  @override
  Future<void> openDocument({
    required String documentId,
    required String sessionId,
    required String markdown,
  }) async {
    _check();
    if (!_initialized) throw StateError('host_not_initialized');
    final previousDocumentGeneration = _documentGeneration;
    final previousDocumentId = _documentId;
    final previousSessionId = _sessionId;
    await _waitForComposition();
    _check();
    if (previousDocumentGeneration != _documentGeneration ||
        previousDocumentId != _documentId ||
        previousSessionId != _sessionId) {
      throw StateError('stale_session');
    }
    if (documentId.isEmpty ||
        documentId.length > 256 ||
        sessionId.isEmpty ||
        sessionId.length > 256) {
      throw ArgumentError('invalid_document_or_session_id');
    }
    if (!_isWellFormedUtf16(markdown) ||
        utf8.encode(markdown).length >
            NoteEditorHostSecurity.maxDocumentBytes) {
      throw ArgumentError('document_too_large_or_malformed');
    }

    final nextMirror = NoteEditorDocumentMirror.open(
      documentId: documentId,
      sessionId: sessionId,
      document: markdown,
    );
    _documentGeneration++;
    _clearPendingAttachmentRequests();
    _ready = false;
    _readOnly = false;
    _mirror = nextMirror;
    _editorId = 'observant-$sessionId-$_documentGeneration';
    _resetCompositionState();
    _resetSelectionState();
    _resyncRequired = false;
    _resyncObservedRevision = 0;
    if (_pageReady || !_recovering) {
      _recoveryAttempts = 0;
    }
    _retirePending('editor_session_replaced');
    _retirePendingReplacement('editor_session_replaced');

    if (_pageReady) {
      await _sendInitialize(_generation, _pageGeneration);
    }
  }

  Future<void> _sendInitialize(int hostGeneration, int pageGeneration) async {
    final driver = _driver;
    final editorId = _editorId;
    if (!_currentPage(hostGeneration, pageGeneration) ||
        !_pageReady ||
        driver == null ||
        editorId == null ||
        _documentId == null) {
      return;
    }

    final documentGeneration = _documentGeneration;
    _editorHandshakeWatch = Stopwatch()..start();
    final payload = jsonEncode({
      'editorId': editorId,
      'documentId': _documentId,
      'sessionId': _sessionId,
      'document': _markdown,
      'revision': _revision,
      'readOnly': _readOnly,
      'presentation': _presentation.toJson(),
    });
    try {
      await driver.runJavaScript(
        'window.ObservantCodeMirror.initialize($payload);',
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.editor.webview',
        event: 'webview_document_initialize_failed',
        level: 'error',
        error: error,
        stackTrace: stackTrace,
        metadata: {'revision': _revision},
      );
      if (_currentPage(hostGeneration, pageGeneration) &&
          documentGeneration == _documentGeneration) {
        await _handlePageFailure(
          hostGeneration,
          pageGeneration,
          'editor_initialize_failed',
        );
      }
    }
  }

  void _onMessage(String raw, int hostGeneration, int pageGeneration) {
    if (!_currentPage(hostGeneration, pageGeneration)) return;

    if (raw.length > NoteEditorHostSecurity.maxBridgeMessageBytes) {
      _applyBridgeError('message_too_large', hostGeneration, pageGeneration);
      return;
    }
    final messageBytes = utf8.encode(raw).length;
    if (messageBytes > NoteEditorHostSecurity.maxBridgeMessageBytes) {
      _applyBridgeError('message_too_large', hostGeneration, pageGeneration);
      return;
    }

    String? messageType;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> ||
          decoded['protocolVersion'] is! int ||
          decoded['protocolVersion'] != 1 ||
          decoded['type'] is! String ||
          !NoteEditorHostSecurity.isAllowedMessageType(
            decoded['type'] as String,
          )) {
        throw const FormatException('invalid_bridge_envelope');
      }

      final type = decoded['type'] as String;
      messageType = type;
      final messageLevel = switch (type) {
        'change' || 'snapshot' || 'initialized' => 'info',
        'error' || 'outboxOverflow' => 'warning',
        _ => 'debug',
      };
      NoteLogService.instance.log(
        level: messageLevel,
        scope: 'notes.editor.webview.bridge',
        event: 'webview_bridge_${type}',
        metadata: {
          'message_bytes': messageBytes,
          if (decoded['sequence'] is int)
            'revision': decoded['sequence'] as int,
          if (decoded['timestamp'] is int)
            'bridge_timestamp': decoded['timestamp'] as int,
        },
      );
      if (type != 'snapshot' &&
          type != 'change' &&
          messageBytes > NoteEditorHostSecurity.maxEventMessageBytes) {
        throw const FormatException('bridge_event_too_large');
      }

      if (type == 'ready') {
        if (!NoteEditorHostSecurity.hasOnlyKeys(decoded, {
              'protocolVersion',
              'editorId',
              'type',
            }) ||
            decoded['editorId'] != null) {
          throw const FormatException('invalid_ready_message');
        }
        if (!_pageReady) {
          _pageReady = true;
          final pageLoadMs = _pageLoadWatch?.elapsedMilliseconds;
          _pageLoadWatch?.stop();
          _pageLoadWatch = null;
          NoteLogService.instance.log(
            level: 'info',
            scope: 'notes.editor.webview.init',
            event: 'editor_page_loaded',
            sessionId: _sessionId,
            durationMs: pageLoadMs,
            metadata: {
              'page_generation': pageGeneration,
              'editor_ready': false,
              'phase': 'page_bridge_ready',
            },
          );
          if (_documentId != null) {
            unawaited(_sendInitialize(hostGeneration, pageGeneration));
          }
        }
        return;
      }

      final messageEditorId = decoded['editorId'];
      if (messageEditorId is! String) {
        throw const FormatException('invalid_editor_identity');
      }
      if (!_pageReady || messageEditorId != _editorId || _editorId == null) {
        // Retired editor/session messages are ignored: no mirror mutation,
        // resync, or ACK is allowed to affect the current session.
        _applyBridgeError('stale_session', hostGeneration, pageGeneration);
        return;
      }

      switch (type) {
        case 'initialized':
          if (!NoteEditorHostSecurity.hasOnlyKeys(
                decoded,
                {'protocolVersion', 'editorId', 'type', 'sequence'},
                optionalKeys: {'jsHeapUsedBytes', 'jsHeapTotalBytes'},
              ) ||
              !NoteEditorHostSecurity.isSafeJavaScriptInteger(
                decoded['sequence'],
              ) ||
              decoded['sequence'] != _revision) {
            throw const FormatException('invalid_initialized_message');
          }
          for (final metric in ['jsHeapUsedBytes', 'jsHeapTotalBytes']) {
            final value = decoded[metric];
            if (decoded.containsKey(metric) &&
                value != null &&
                !NoteEditorHostSecurity.isSafeJavaScriptInteger(value)) {
              throw const FormatException('invalid_runtime_metric');
            }
          }
          _ready = true;
          _resyncRequired = false;
          _resyncObservedRevision = _revision;
          _recovering = false;
          _recoveryAttempts = 0;
          final handshakeMs = _editorHandshakeWatch?.elapsedMilliseconds;
          final readyTotalMs = _editorReadyTotalWatch?.elapsedMilliseconds;
          _editorHandshakeWatch?.stop();
          _editorReadyTotalWatch?.stop();
          _editorHandshakeWatch = null;
          _editorReadyTotalWatch = null;
          NoteLogService.instance.log(
            level: 'info',
            scope: 'notes.editor.webview.init',
            event: 'editor_initialized',
            sessionId: _sessionId,
            durationMs: handshakeMs,
            metadata: {
              'page_generation': pageGeneration,
              'revision': _revision,
              'editor_ready': true,
              'phase': 'initialized_message_accepted',
              if (readyTotalMs != null) 'editor_ready_total_ms': readyTotalMs,
            },
          );
          _emit(NoteEditorHostEventType.ready, revision: _revision);
          _flushPendingSelection();
          break;

        case 'change':
          _handleChangeBatch(decoded);
          break;

        case 'composition':
          _handleCompositionMessage(decoded);
          break;

        case 'outboxOverflow':
          _handleOutboxOverflow(decoded);
          break;

        case 'selection':
          _handleSelectionMessage(decoded);
          break;

        case 'resolveAttachment':
          _handleAttachmentRequest(decoded, hostGeneration, pageGeneration);
          break;

        case 'snapshot':
          _handleSnapshotMessage(decoded);
          break;

        case 'error':
          _handleEditorError(decoded);
          break;

        case 'heartbeat':
          if (!NoteEditorHostSecurity.hasOnlyKeys(decoded, {
                'protocolVersion',
                'editorId',
                'type',
                'timestamp',
              }) ||
              !NoteEditorHostSecurity.isSafeJavaScriptInteger(
                decoded['timestamp'],
              )) {
            throw const FormatException('invalid_heartbeat');
          }
          break;

        default:
          throw const FormatException('unsupported_message_type');
      }
    } on FormatException catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.editor.webview.bridge',
        event: 'webview_bridge_message_rejected',
        level: 'warning',
        error: error,
        stackTrace: stackTrace,
        metadata: {
          'message_bytes': messageBytes,
          if (messageType != null) 'bridge_message_type': messageType,
          'error_code': error.message.toString(),
        },
      );
      _applyBridgeError(
        error.message.toString(),
        hostGeneration,
        pageGeneration,
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.editor.webview.bridge',
        event: 'webview_bridge_handler_failed',
        level: 'error',
        error: error,
        stackTrace: stackTrace,
        metadata: {
          'message_bytes': messageBytes,
          if (messageType != null) 'bridge_message_type': messageType,
        },
      );
      _applyBridgeError('protocol_mismatch', hostGeneration, pageGeneration);
    }
  }

  void _applyBridgeError(
    Object? reportedCode,
    int hostGeneration,
    int pageGeneration, {
    int? observedRevision,
  }) {
    if (!_currentPage(hostGeneration, pageGeneration)) return;
    final decision = NoteEditorBridgeErrorContract.resolve(reportedCode);
    NoteLogService.instance.log(
      level: decision.action == NoteEditorBridgeErrorAction.ignore
          ? 'debug'
          : 'warning',
      scope: 'notes.editor.webview.bridge',
      event:
          'bridge_recovery_${decision.canonicalCode}_${decision.action.name}',
      metadata: {
        'revision': _revision,
        if (observedRevision != null) 'observed_revision': observedRevision,
      },
    );
    switch (decision.action) {
      case NoteEditorBridgeErrorAction.ignore:
        return;
      case NoteEditorBridgeErrorAction.requestSnapshot:
      case NoteEditorBridgeErrorAction.retrySnapshot:
        _beginMirrorResync(
          decision.canonicalCode,
          observedRevision: observedRevision ?? _revision,
          diagnostics: {
            'category': decision.category.name,
            'action': decision.action.name,
          },
        );
        return;
      case NoteEditorBridgeErrorAction.recreatePage:
        unawaited(
          _handlePageFailure(
            hostGeneration,
            pageGeneration,
            decision.canonicalCode,
            details: {
              'category': decision.category.name,
              'action': decision.action.name,
            },
          ),
        );
        return;
    }
  }

  void _handleAttachmentRequest(
    Map<String, dynamic> decoded,
    int hostGeneration,
    int pageGeneration,
  ) {
    if (!_ready ||
        _resyncRequired ||
        !NoteEditorHostSecurity.hasOnlyKeys(decoded, {
          'protocolVersion',
          'editorId',
          'type',
          'requestId',
          'attachmentId',
          'revision',
        }) ||
        !NoteEditorHostSecurity.isSafeAttachmentRequestId(
          decoded['requestId'],
        ) ||
        !NoteEditorHostSecurity.isSafeAttachmentId(decoded['attachmentId']) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(decoded['revision']) ||
        decoded['revision'] != _revision) {
      throw const FormatException('invalid_attachment_request');
    }
    final requestId = decoded['requestId'] as String;
    final attachmentId = decoded['attachmentId'] as String;
    if (_pendingAttachmentRequests.length >= 32 ||
        _pendingAttachmentRequests.containsKey(requestId)) {
      throw const FormatException('attachment_request_backpressure');
    }
    final documentId = _documentId;
    final sessionId = _sessionId;
    final editorId = _editorId;
    if (documentId == null || sessionId == null || editorId == null) {
      throw const FormatException('attachment_request_unbound');
    }
    _pendingAttachmentRequests[requestId] = _PendingAttachmentRequest(
      attachmentId: attachmentId,
      revision: _revision,
      documentId: documentId,
      sessionId: sessionId,
      editorId: editorId,
      hostGeneration: hostGeneration,
      pageGeneration: pageGeneration,
      documentGeneration: _documentGeneration,
    );
    _emit(
      NoteEditorHostEventType.attachmentRequested,
      revision: _revision,
      payload: {'requestId': requestId, 'attachmentId': attachmentId},
    );
  }

  void _clearPendingAttachmentRequests() => _pendingAttachmentRequests.clear();

  @override
  Future<bool> respondToAttachmentRequest({
    required String requestId,
    required NoteEditorAttachmentDescriptor result,
  }) async {
    _check();
    final pending = _pendingAttachmentRequests.remove(requestId);
    final driver = _driver;
    if (pending == null ||
        driver == null ||
        !isReady ||
        pending.documentId != _documentId ||
        pending.sessionId != _sessionId ||
        pending.editorId != _editorId ||
        pending.revision != _revision ||
        pending.hostGeneration != _generation ||
        pending.pageGeneration != _pageGeneration ||
        pending.documentGeneration != _documentGeneration ||
        (result.isAvailable && result.attachmentId != pending.attachmentId)) {
      return false;
    }
    final payload = jsonEncode(
      result.toBridgePayload(requestId: requestId, revision: pending.revision),
    );
    try {
      final response = await driver.runJavaScriptReturningResult(
        'window.ObservantCodeMirror?.resolveAttachment($payload) === true',
      );
      return response == true || response == 'true';
    } catch (_) {
      return false;
    }
  }

  void _handleChangeBatch(Map<String, dynamic> decoded) {
    final observedRevision = _observedRevisionFromChange(decoded);
    if (_resyncRequired) {
      if (observedRevision != null &&
          observedRevision > _resyncObservedRevision) {
        _resyncObservedRevision = observedRevision;
      }
      return;
    }
    if (!_ready) return;
    try {
      if (!NoteEditorHostSecurity.hasOnlyKeys(decoded, {
        'protocolVersion',
        'editorId',
        'type',
        'sequence',
        'baseRevision',
        'changes',
      })) {
        throw const FormatException('invalid_change_message_shape');
      }

      final sequence = decoded['sequence'];
      final baseRevision = decoded['baseRevision'];
      final rawChanges = decoded['changes'];
      if (!NoteEditorHostSecurity.isSafeJavaScriptInteger(sequence) ||
          !NoteEditorHostSecurity.isSafeJavaScriptInteger(baseRevision) ||
          rawChanges is! List ||
          rawChanges.isEmpty ||
          rawChanges.length > NoteEditorHostSecurity.maxChangesPerBatch) {
        throw const FormatException('invalid_change_batch');
      }

      final typedChanges = <NoteEditorChange>[];
      for (final item in rawChanges) {
        if (item is! Map<String, dynamic> ||
            !NoteEditorHostSecurity.hasOnlyKeys(item, {
              'from',
              'to',
              'insert',
            }) ||
            !NoteEditorHostSecurity.isSafeJavaScriptInteger(item['from']) ||
            !NoteEditorHostSecurity.isSafeJavaScriptInteger(item['to']) ||
            item['insert'] is! String) {
          throw const FormatException('invalid_change_item');
        }
        typedChanges.add(
          NoteEditorChange(
            from: item['from'] as int,
            to: item['to'] as int,
            insert: item['insert'] as String,
          ),
        );
      }

      final mirror = _mirror;
      if (mirror == null) throw const FormatException('mirror_unavailable');
      final result = mirror.applyChangeBatch(
        // Protocol v1 has no batchId. Scope a synthetic ID to this renderer
        // generation; v2 will provide its own stable wire batchId.
        batchId: 'v1-$_pageGeneration-$sequence',
        baseRevision: baseRevision,
        revision: sequence,
        changes: typedChanges,
      );

      switch (result.disposition) {
        case NoteEditorDocumentMirrorDisposition.applied:
          NoteLogService.instance.log(
            level: 'info',
            scope: 'notes.editor.webview',
            event: 'bridge_document_change_applied',
            metadata: {
              'revision': result.currentRevision,
              'change_count': typedChanges.length,
              'change_inserted_bytes': typedChanges.fold<int>(
                0,
                (total, change) => total + utf8.encode(change.insert).length,
              ),
              'change_deleted_length': typedChanges.fold<int>(
                0,
                (total, change) => total + change.to - change.from,
              ),
            },
          );
          _refreshCompositionSettlement();
          _clearPendingAttachmentRequests();
          _emit(
            NoteEditorHostEventType.documentChanged,
            revision: result.currentRevision,
            changes: typedChanges
                .map(
                  (change) => NoteEditorDocumentChange(
                    from: change.from,
                    to: change.to,
                    insert: change.insert,
                  ),
                )
                .toList(growable: false),
          );
          _flushPendingSelection();
          _completePendingReplacementFromChangeBatch(sequence);
          _acknowledgeChangeBatch(sequence);
          return;
        case NoteEditorDocumentMirrorDisposition.duplicate:
          _acknowledgeChangeBatch(sequence);
          return;
        case NoteEditorDocumentMirrorDisposition.stale:
        case NoteEditorDocumentMirrorDisposition.gap:
          _applyBridgeError(
            'revision_gap',
            _generation,
            _pageGeneration,
            observedRevision: observedRevision ?? sequence,
          );
          return;
        case NoteEditorDocumentMirrorDisposition.rejected:
          _applyBridgeError(result.reasonCode, _generation, _pageGeneration);
          return;
        case NoteEditorDocumentMirrorDisposition.snapshotReconciled:
          _applyBridgeError(
            'protocol_mismatch',
            _generation,
            _pageGeneration,
            observedRevision: sequence as int,
          );
          return;
      }
    } on FormatException catch (error) {
      _applyBridgeError(
        error.message.toString(),
        _generation,
        _pageGeneration,
        observedRevision: observedRevision,
      );
    } catch (_) {
      _applyBridgeError(
        'protocol_mismatch',
        _generation,
        _pageGeneration,
        observedRevision: observedRevision,
      );
    }
  }

  void _handleOutboxOverflow(Map<String, dynamic> decoded) {
    if (!NoteEditorHostSecurity.hasOnlyKeys(
          decoded,
          {
            'protocolVersion',
            'editorId',
            'type',
            'sequence',
            'observedRevision',
            'lastSentRevision',
            'acknowledgedRevision',
            'queueDepth',
            'queuedBytes',
            'pendingBatches',
            'pendingBytes',
            'inFlight',
            'lastAckLatencyMs',
            'queueAgeMs',
            'inFlightAgeMs',
            'reason',
            'documentId',
            'sessionId',
          },
          optionalKeys: {'failureStage', 'failureCode'},
        ) ||
        decoded.containsKey('failureStage') !=
            decoded.containsKey('failureCode') ||
        (decoded.containsKey('failureStage') &&
            !NoteEditorHostSecurity.isSafeChangeBatchDiagnosticStage(
              decoded['failureStage'],
            )) ||
        (decoded.containsKey('failureCode') &&
            !NoteEditorHostSecurity.isSafeChangeBatchFailureCode(
              decoded['failureCode'],
            )) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(decoded['sequence']) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(
          decoded['observedRevision'],
        ) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(
          decoded['lastSentRevision'],
        ) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(
          decoded['acknowledgedRevision'],
        ) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(
          decoded['queueAgeMs'],
        ) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(
          decoded['inFlightAgeMs'],
        ) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(
          decoded['queueDepth'],
        ) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(
          decoded['queuedBytes'],
        ) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(
          decoded['pendingBatches'],
        ) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(
          decoded['pendingBytes'],
        ) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(
          decoded['lastAckLatencyMs'],
        ) ||
        decoded['inFlight'] is! bool ||
        !NoteEditorHostSecurity.isSafeOutboxOverflowReason(decoded['reason'])) {
      throw const FormatException('invalid_outbox_overflow_message');
    }

    final sequence = decoded['sequence'] as int;
    final observedRevision = decoded['observedRevision'] as int;
    final lastSentRevision = decoded['lastSentRevision'] as int;
    final acknowledgedRevision = decoded['acknowledgedRevision'] as int;
    final queueDepth = decoded['queueDepth'] as int;
    final queuedBytes = decoded['queuedBytes'] as int;
    final pendingBatches = decoded['pendingBatches'] as int;
    final pendingBytes = decoded['pendingBytes'] as int;
    final inFlight = decoded['inFlight'] as bool;
    final lastAckLatencyMs = decoded['lastAckLatencyMs'] as int;
    final queueAgeMs = decoded['queueAgeMs'] as int;
    final inFlightAgeMs = decoded['inFlightAgeMs'] as int;
    final mirror = _mirror;
    if (mirror == null) return;

    if (decoded['documentId'] != mirror.documentId ||
        decoded['sessionId'] != mirror.sessionId ||
        observedRevision != sequence ||
        acknowledgedRevision > lastSentRevision ||
        lastSentRevision > sequence ||
        acknowledgedRevision > mirror.revision ||
        queueDepth > NoteEditorHostSecurity.maxOutboxPendingBatches + 1 ||
        pendingBatches > NoteEditorHostSecurity.maxOutboxPendingBatches ||
        pendingBytes > NoteEditorHostSecurity.maxOutboxPendingBytes ||
        queuedBytes > NoteEditorHostSecurity.maxBridgeMessageBytes ||
        lastAckLatencyMs > 24 * 60 * 60 * 1000 ||
        (decoded['reason'] == 'max_pending_batches' &&
            queueDepth <= NoteEditorHostSecurity.maxOutboxPendingBatches) ||
        (decoded['reason'] == 'max_pending_bytes' &&
            queuedBytes <= NoteEditorHostSecurity.maxOutboxPendingBytes) ||
        (decoded['reason'] == 'batch_too_large' &&
            queuedBytes <= NoteEditorHostSecurity.maxOutboxBatchBytes) ||
        (decoded['reason'] == 'ack_timeout' && !inFlight) ||
        queueAgeMs > 24 * 60 * 60 * 1000 ||
        inFlightAgeMs > 24 * 60 * 60 * 1000) {
      throw const FormatException('invalid_outbox_overflow_metrics');
    }
    if (sequence < mirror.revision) {
      NoteLogService.instance.log(
        level: 'debug',
        scope: 'notes.editor.webview',
        event: 'editor_outbox_overflow_stale_ignored',
        sessionId: mirror.sessionId,
        metadata: {
          'reason': decoded['reason'] as String,
          'observed_revision': observedRevision,
          'mirror_revision': mirror.revision,
          'last_sent_revision': lastSentRevision,
          'acknowledged_revision': acknowledgedRevision,
          'queue_depth': queueDepth,
          'queued_bytes': queuedBytes,
          'pending_batches': pendingBatches,
          'pending_bytes': pendingBytes,
          'in_flight': inFlight,
          'last_ack_latency_ms': lastAckLatencyMs,
          'queue_age_ms': queueAgeMs,
          'in_flight_age_ms': inFlightAgeMs,
          'phase': decoded['failureStage'] ?? 'outbox_queue',
          'failure_code': decoded['failureCode'] ?? decoded['reason'],
        },
      );
      return;
    }

    _beginMirrorResync(
      'editor_outbox_overflow',
      observedRevision: sequence,
      diagnostics: {
        'reason': decoded['reason'] as String,
        'lastSentRevision': lastSentRevision,
        'acknowledgedRevision': acknowledgedRevision,
        'observedRevision': observedRevision,
        'queueDepth': queueDepth,
        'queuedBytes': queuedBytes,
        'pendingBatches': pendingBatches,
        'pendingBytes': pendingBytes,
        'inFlight': inFlight,
        'lastAckLatencyMs': lastAckLatencyMs,
        'queueAgeMs': queueAgeMs,
        'inFlightAgeMs': inFlightAgeMs,
        'phase': decoded['failureStage'] ?? 'outbox_queue',
        'failure_code': decoded['failureCode'] ?? decoded['reason'],
      },
    );
  }

  void _acknowledgeChangeBatch(int revision) {
    final driver = _driver;
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    final documentGeneration = _documentGeneration;
    if (driver == null || !_currentPage(hostGeneration, pageGeneration)) {
      NoteLogService.instance.log(
        level: 'warning',
        scope: 'notes.editor.webview.ack',
        event: 'change_batch_ack_unavailable',
        sessionId: _sessionId,
        metadata: {'revision': revision},
      );
      _beginMirrorResync('change_ack_unavailable', observedRevision: revision);
      return;
    }

    unawaited(() async {
      final watch = Stopwatch()..start();
      try {
        final result = await driver.runJavaScriptReturningResult(
          'window.ObservantCodeMirror.acknowledgeChangeBatchWithDiagnostics($revision);',
        );
        watch.stop();
        if (!_currentPage(hostGeneration, pageGeneration) ||
            documentGeneration != _documentGeneration)
          return;
        if (result is! String) {
          NoteLogService.instance.log(
            level: 'warning',
            scope: 'notes.editor.webview.ack',
            event: 'change_batch_ack_invalid_response',
            sessionId: _sessionId,
            durationMs: watch.elapsedMilliseconds,
            metadata: {
              'revision': revision,
              'ack_call_round_trip_ms': watch.elapsedMilliseconds,
              'result_type': result.runtimeType.toString(),
            },
          );
          _beginMirrorResync(
            'change_ack_invalid_response',
            observedRevision: revision,
          );
          return;
        }

        final decoded = jsonDecode(result);
        if (decoded is! Map<String, dynamic> ||
            decoded['accepted'] is! bool ||
            !NoteEditorHostSecurity.isSafeJavaScriptInteger(
              decoded['pendingBatches'],
            ) ||
            !NoteEditorHostSecurity.isSafeJavaScriptInteger(
              decoded['pendingBytes'],
            ) ||
            !NoteEditorHostSecurity.isSafeJavaScriptInteger(
              decoded['lastSentRevision'],
            ) ||
            !NoteEditorHostSecurity.isSafeJavaScriptInteger(
              decoded['lastAcknowledgedRevision'],
            ) ||
            !NoteEditorHostSecurity.isSafeJavaScriptInteger(
              decoded['observedRevision'],
            ) ||
            !NoteEditorHostSecurity.isSafeJavaScriptInteger(
              decoded['lastAckLatencyMs'],
            ) ||
            !NoteEditorHostSecurity.isSafeJavaScriptInteger(
              decoded['oldestPendingAgeMs'],
            ) ||
            !NoteEditorHostSecurity.isSafeJavaScriptInteger(
              decoded['inFlightAgeMs'],
            ) ||
            decoded['inFlight'] is! bool ||
            decoded['blocked'] is! bool ||
            decoded['awaitingSnapshotAck'] is! bool ||
            (decoded['pendingBatches'] as int) >
                NoteEditorHostSecurity.maxOutboxPendingBatches ||
            (decoded['pendingBytes'] as int) >
                NoteEditorHostSecurity.maxOutboxPendingBytes ||
            (decoded['lastAckLatencyMs'] as int) > 24 * 60 * 60 * 1000 ||
            (decoded['oldestPendingAgeMs'] as int) > 24 * 60 * 60 * 1000 ||
            (decoded['inFlightAgeMs'] as int) > 24 * 60 * 60 * 1000 ||
            (decoded['accepted'] == true &&
                decoded['lastAcknowledgedRevision'] != revision)) {
          NoteLogService.instance.log(
            level: 'warning',
            scope: 'notes.editor.webview.ack',
            event: 'change_batch_ack_invalid_response',
            sessionId: _sessionId,
            durationMs: watch.elapsedMilliseconds,
            metadata: {
              'revision': revision,
              'ack_call_round_trip_ms': watch.elapsedMilliseconds,
            },
          );
          _beginMirrorResync(
            'change_ack_invalid_response',
            observedRevision: revision,
          );
          return;
        }

        final accepted = decoded['accepted'] as bool;
        final ackMetadata = {
          'revision': revision,
          'accepted': accepted,
          'ack_call_round_trip_ms': watch.elapsedMilliseconds,
          'last_ack_latency_ms': decoded['lastAckLatencyMs'] as int,
          'last_sent_revision': decoded['lastSentRevision'] as int,
          'last_acknowledged_revision':
              decoded['lastAcknowledgedRevision'] as int,
          'pending_batches': decoded['pendingBatches'] as int,
          'pending_bytes': decoded['pendingBytes'] as int,
          'oldest_pending_age_ms': decoded['oldestPendingAgeMs'] as int,
          'in_flight_age_ms': decoded['inFlightAgeMs'] as int,
          'in_flight': decoded['inFlight'] == true,
          'blocked': decoded['blocked'] == true,
          'awaiting_snapshot_ack': decoded['awaitingSnapshotAck'] == true,
        };
        NoteLogService.instance.log(
          level: accepted ? 'debug' : 'warning',
          scope: 'notes.editor.webview.ack',
          event: accepted
              ? 'change_batch_acknowledged'
              : 'change_batch_ack_rejected',
          sessionId: _sessionId,
          durationMs: watch.elapsedMilliseconds,
          metadata: ackMetadata,
        );
        final supersededBySnapshot =
            !accepted &&
            (decoded['lastAcknowledgedRevision'] as int) >= revision &&
            (decoded['lastSentRevision'] as int) >= revision &&
            (decoded['observedRevision'] as int) >= revision &&
            decoded['blocked'] == false &&
            decoded['awaitingSnapshotAck'] == false &&
            _revision >= revision;
        if (supersededBySnapshot) {
          NoteLogService.instance.log(
            level: 'debug',
            scope: 'notes.editor.webview.ack',
            event: 'change_batch_ack_superseded_by_snapshot',
            sessionId: _sessionId,
            durationMs: watch.elapsedMilliseconds,
            metadata: ackMetadata,
          );
          return;
        }
        if (!accepted) {
          _beginMirrorResync(
            'change_ack_rejected',
            observedRevision: revision,
            diagnostics: ackMetadata,
          );
        }
      } catch (error, stackTrace) {
        watch.stop();
        if (_currentPage(hostGeneration, pageGeneration) &&
            documentGeneration == _documentGeneration) {
          NoteLogService.instance.recordCaught(
            scope: 'notes.editor.webview.ack',
            event: 'change_batch_ack_call_failed',
            level: 'error',
            error: error,
            stackTrace: stackTrace,
            sessionId: _sessionId,
            metadata: {
              'revision': revision,
              'ack_call_round_trip_ms': watch.elapsedMilliseconds,
            },
          );
          _beginMirrorResync(
            'change_ack_failed',
            observedRevision: revision,
            diagnostics: {
              'revision': revision,
              'ack_call_round_trip_ms': watch.elapsedMilliseconds,
            },
          );
        }
      }
    }());
  }

  int? _observedRevisionFromChange(Map<String, dynamic> decoded) {
    if (!NoteEditorHostSecurity.hasOnlyKeys(decoded, {
      'protocolVersion',
      'editorId',
      'type',
      'sequence',
      'baseRevision',
      'changes',
    })) {
      return null;
    }

    final sequence = decoded['sequence'];
    final baseRevision = decoded['baseRevision'];
    final rawChanges = decoded['changes'];
    if (!NoteEditorHostSecurity.isSafeJavaScriptInteger(sequence) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(baseRevision) ||
        baseRevision >= NoteEditorHostSecurity.maxSafeJavaScriptInteger ||
        sequence != baseRevision + 1 ||
        rawChanges is! List ||
        rawChanges.isEmpty ||
        rawChanges.length > NoteEditorHostSecurity.maxChangesPerBatch) {
      return null;
    }

    var previousFrom = -1;
    var previousTo = -1;
    var insertedByteLength = 0;
    try {
      for (var index = 0; index < rawChanges.length; index += 1) {
        final item = rawChanges[index];
        if (item is! Map<String, dynamic> ||
            !NoteEditorHostSecurity.hasOnlyKeys(item, {
              'from',
              'to',
              'insert',
            }) ||
            !NoteEditorHostSecurity.isSafeJavaScriptInteger(item['from']) ||
            !NoteEditorHostSecurity.isSafeJavaScriptInteger(item['to']) ||
            item['insert'] is! String) {
          return null;
        }

        final from = item['from'] as int;
        final to = item['to'] as int;
        final insert = item['insert'] as String;
        if (to < from ||
            from > NoteEditorHostSecurity.maxDocumentBytes ||
            to > NoteEditorHostSecurity.maxDocumentBytes ||
            (from == to && insert.isEmpty) ||
            (index > 0 && (from <= previousFrom || from < previousTo))) {
          return null;
        }

        final fingerprint = NoteEditorChangeSet.inspectDocument(
          document: insert,
        );
        insertedByteLength += fingerprint.utf8ByteLength;
        if (insertedByteLength > NoteEditorHostSecurity.maxDocumentBytes) {
          return null;
        }
        previousFrom = from;
        previousTo = to;
      }
    } on NoteEditorChangeException {
      return null;
    }

    // Only structurally sound, ordered and bounded batches may advance the
    // resync high-water mark. Their ranges are not applied here because the
    // missing base revision is exactly what the snapshot is repairing.
    return sequence as int;
  }

  void _beginMirrorResync(
    String reasonCode, {
    int? observedRevision,
    Map<String, Object?>? diagnostics,
  }) {
    if (_disposed) return;
    if (_resyncRequired) {
      NoteLogService.instance.log(
        level: 'warning',
        scope: 'notes.editor.webview',
        event: 'mirror_resync_additional_signal_${reasonCode}',
        sessionId: _sessionId,
        metadata: {
          'revision': _revision,
          'observed_revision': observedRevision ?? _revision,
          if (diagnostics != null) ...diagnostics,
        },
      );
      if (observedRevision != null &&
          observedRevision > _resyncObservedRevision) {
        _resyncObservedRevision = observedRevision;
      }
      return;
    }
    if (_mirror == null ||
        !_pageReady ||
        _editorId == null ||
        _driver == null) {
      NoteLogService.instance.log(
        level: 'error',
        scope: 'notes.editor.webview',
        event: 'mirror_resync_unavailable_${reasonCode}',
        sessionId: _sessionId,
        metadata: {
          'revision': _revision,
          'observed_revision': observedRevision ?? _revision,
          'reason_code': reasonCode,
          if (diagnostics != null) ...diagnostics,
        },
      );
      _ready = false;
      _emit(NoteEditorHostEventType.error, errorCode: reasonCode);
      unawaited(
        _handlePageFailure(
          _generation,
          _pageGeneration,
          'editor_resync_unavailable',
        ),
      );
      return;
    }

    NoteLogService.instance.log(
      level: 'warning',
      scope: 'notes.editor.webview',
      event: 'mirror_resync_started_${reasonCode}',
      metadata: {
        'revision': _revision,
        'observed_revision': observedRevision ?? _revision,
        'reason_code': reasonCode,
        if (diagnostics != null) ...diagnostics,
      },
    );
    _resyncRequired = true;
    _pendingSelection = null;
    _resyncObservedRevision = _revision;
    if (observedRevision != null &&
        observedRevision > _resyncObservedRevision) {
      _resyncObservedRevision = observedRevision;
    }
    _ready = false;
    _retirePending('mirror_resync_started');
    _emit(NoteEditorHostEventType.error, errorCode: reasonCode);
    _emit(
      NoteEditorHostEventType.recovering,
      revision: _revision,
      errorCode: reasonCode,
      payload: diagnostics,
    );

    _scheduleMirrorResyncSnapshot();
  }

  Future<void> _requestMirrorSnapshot(
    int hostGeneration,
    int pageGeneration,
    int documentGeneration,
  ) async {
    try {
      for (
        var attempt = 0;
        attempt < _maxSnapshotResyncAttempts;
        attempt += 1
      ) {
        try {
          await _requestSnapshotInternal(
            timeout: const Duration(seconds: 5),
            isResync: true,
          );
          return;
        } on StateError catch (error) {
          // A change message can overtake its snapshot response on the
          // platform bridge. The observed revision is a high-water mark:
          // retry rather than installing a snapshot that predates an event
          // already delivered to the host.
          final action = NoteEditorBridgeErrorContract.resolve(error.message)
              .action;
          if (action == NoteEditorBridgeErrorAction.retrySnapshot &&
              attempt + 1 < _maxSnapshotResyncAttempts &&
              _currentPage(hostGeneration, pageGeneration) &&
              documentGeneration == _documentGeneration) {
            continue;
          }
          rethrow;
        }
      }
      throw StateError('snapshot_resync_retry_limit');
    } on StateError catch (error) {
      if (error.message == 'editor_composition_active_timeout') return;
      if (_currentPage(hostGeneration, pageGeneration) &&
          documentGeneration == _documentGeneration) {
        await _handlePageFailure(
          hostGeneration,
          pageGeneration,
          'editor_resync_failed',
        );
      }
    } catch (_) {
      if (_currentPage(hostGeneration, pageGeneration) &&
          documentGeneration == _documentGeneration) {
        await _handlePageFailure(
          hostGeneration,
          pageGeneration,
          'editor_resync_failed',
        );
      }
    }
  }

  void _handleEditorError(Map<String, dynamic> decoded) {
    const baseKeys = {'protocolVersion', 'editorId', 'type', 'code'};
    const diagnosticKeys = {
      'diagnosticStage',
      'exceptionType',
      'exceptionStack',
    };
    final rawCode = decoded['code'];
    final hasDiagnostics = diagnosticKeys.any(decoded.containsKey);
    if (hasDiagnostics) {
      if (!NoteEditorHostSecurity.hasOnlyKeys(decoded, {
        ...baseKeys,
        ...diagnosticKeys,
      })) {
        throw const FormatException('invalid_editor_diagnostic_shape');
      }
      final stage = decoded['diagnosticStage'];
      final exceptionType = decoded['exceptionType'];
      final exceptionStack = decoded['exceptionStack'];
      if (stage is! String ||
          stage.length > 80 ||
          (exceptionType != null &&
              (exceptionType is! String || exceptionType.length > 80)) ||
          (exceptionStack != null &&
              (exceptionStack is! String || exceptionStack.length > 6000))) {
        throw const FormatException('invalid_editor_diagnostic_fields');
      }
      NoteLogService.instance.recordCaught(
        scope: 'notes.editor.webview.init',
        event: 'editor_init_javascript_failed_${stage}',
        level: 'error',
        error: StateError(
          exceptionType is String ? exceptionType : 'JavaScriptException',
        ),
        stackTrace: exceptionStack is String && exceptionStack.isNotEmpty
            ? StackTrace.fromString(exceptionStack)
            : StackTrace.current,
      );
    }
    if (!NoteEditorHostSecurity.isSafeErrorCode(rawCode) ||
        !NoteEditorBridgeErrorContract.isKnownCode(rawCode)) {
      _applyBridgeError('protocol_mismatch', _generation, _pageGeneration);
      return;
    }
    final decision = NoteEditorBridgeErrorContract.resolve(rawCode);

    final hasRequestId = decoded.containsKey('requestId');
    final hasDocumentId = decoded.containsKey('documentId');
    final hasSessionId = decoded.containsKey('sessionId');
    final hasCorrelation = hasRequestId || hasDocumentId || hasSessionId;
    if (!hasCorrelation) {
      if (!NoteEditorHostSecurity.hasOnlyKeys(
        decoded,
        hasDiagnostics ? {...baseKeys, ...diagnosticKeys} : baseKeys,
      )) {
        throw const FormatException('invalid_editor_error');
      }
      _applyBridgeError(decision.canonicalCode, _generation, _pageGeneration);
      return;
    }

    if (!hasRequestId ||
        !hasDocumentId ||
        !hasSessionId ||
        !NoteEditorHostSecurity.hasOnlyKeys(decoded, {
          ...baseKeys,
          'requestId',
          'documentId',
          'sessionId',
        }) ||
        !NoteEditorHostSecurity.isSafeSnapshotRequestId(decoded['requestId'])) {
      throw const FormatException('invalid_correlated_snapshot_error');
    }

    final requestId = decoded['requestId'] as String;
    final pending = _pending.remove(requestId);
    // Unknown, duplicated and timed-out correlated errors cannot fail a
    // different request or alter the active document mirror.
    if (pending == null) return;
    if (!_pendingSnapshotMatchesCurrent(pending) ||
        decoded['documentId'] != pending.documentId ||
        decoded['sessionId'] != pending.sessionId) {
      if (!pending.completer.isCompleted) {
        pending.completer.completeError(StateError('stale_session'));
      }
      return;
    }

    if (!pending.completer.isCompleted) {
      pending.completer.completeError(StateError(decision.canonicalCode));
    }
    if (decision.action == NoteEditorBridgeErrorAction.recreatePage) {
      _applyBridgeError(decision.canonicalCode, _generation, _pageGeneration);
    }
  }

  void _handleSnapshotMessage(Map<String, dynamic> decoded) {
    if (!NoteEditorHostSecurity.hasOnlyKeys(decoded, {
          'protocolVersion',
          'editorId',
          'type',
          'requestId',
          'documentId',
          'sessionId',
          'sequence',
          'document',
          'checksum',
          'selection',
        }) ||
        !_pageReady ||
        !NoteEditorHostSecurity.isSafeSnapshotRequestId(decoded['requestId'])) {
      throw const FormatException('invalid_snapshot_message');
    }

    final requestId = decoded['requestId'] as String;
    final pending = _pending.remove(requestId);
    // Duplicate, timed-out, retired and unknown requests are single-use.
    // Once their pending entry is gone, no later response may mutate a mirror.
    if (pending == null) return;
    if (!_pendingSnapshotMatchesCurrent(pending)) {
      if (!pending.completer.isCompleted) {
        pending.completer.completeError(StateError('stale_session'));
      }
      return;
    }

    // Echoed document and session identity are part of the correlation key.
    // editorId is checked by the bridge envelope before reaching this handler.
    if (decoded['documentId'] != pending.documentId ||
        decoded['sessionId'] != pending.sessionId) {
      pending.completer.completeError(StateError('stale_session'));
      return;
    }

    final rawSequence = decoded['sequence'];
    final rawDocument = decoded['document'];
    final rawChecksum = decoded['checksum'];
    final rawSelection = decoded['selection'];
    if (!NoteEditorHostSecurity.isSafeJavaScriptInteger(rawSequence) ||
        rawDocument is! String ||
        !NoteEditorHostSecurity.isSafeSnapshotChecksum(rawChecksum) ||
        rawSelection is! Map<String, dynamic> ||
        !NoteEditorHostSecurity.hasOnlyKeys(rawSelection, {'anchor', 'head'})) {
      pending.completer.completeError(StateError('protocol_mismatch'));
      return;
    }

    final sequence = rawSequence as int;
    final document = rawDocument;
    final checksum = rawChecksum as String;
    final rawAnchor = rawSelection['anchor'];
    final rawHead = rawSelection['head'];
    if (!NoteEditorHostSecurity.isSafeJavaScriptInteger(rawAnchor) ||
        !NoteEditorHostSecurity.isSafeJavaScriptInteger(rawHead)) {
      pending.completer.completeError(StateError('protocol_mismatch'));
      return;
    }
    final anchor = rawAnchor as int;
    final head = rawHead as int;
    if (anchor > document.length || head > document.length) {
      pending.completer.completeError(StateError('protocol_mismatch'));
      return;
    }

    final mirror = _mirror;
    if (mirror == null ||
        sequence < mirror.revision ||
        (pending.isResync && sequence < _resyncObservedRevision)) {
      pending.completer.completeError(StateError('snapshot_mismatch'));
      return;
    }
    final reconciliation = mirror.reconcileSnapshot(
      documentId: pending.documentId,
      sessionId: pending.sessionId,
      revision: sequence,
      document: document,
      checksum: checksum,
    );
    if (!reconciliation.accepted) {
      final decision = NoteEditorBridgeErrorContract.resolve(
        reconciliation.reasonCode,
      );
      pending.completer.completeError(StateError(decision.canonicalCode));
      return;
    }

    final snapshot = NoteEditorSnapshot(
      documentId: mirror.documentId,
      sessionId: mirror.sessionId,
      revision: mirror.revision,
      document: mirror.document,
    );
    _completePendingReplacementFromSnapshot(snapshot);
    final wasResync = pending.isResync || _resyncRequired;
    if (wasResync) {
      _resyncRequired = false;
      _resyncObservedRevision = mirror.revision;
      _ready = true;
      _recovering = false;
      _recoveryAttempts = 0;
    }
    _refreshCompositionSettlement();
    if (!pending.completer.isCompleted) {
      pending.completer.complete(snapshot);
    }
    _emit(
      NoteEditorHostEventType.snapshot,
      revision: snapshot.revision,
      payload: {
        // A resync snapshot is forwarded as an in-process Host event so the
        // screen can atomically adopt the recovered document. Normal explicit
        // snapshot requests return the document through their Future instead.
        if (wasResync) 'document': snapshot.document,
        'utf16Length': reconciliation.snapshot.utf16Length,
        'utf8ByteLength': reconciliation.snapshot.utf8ByteLength,
        'sha256': reconciliation.snapshot.sha256,
      },
    );
    if (wasResync) {
      _emit(NoteEditorHostEventType.ready, revision: _revision);
      _flushPendingSelection();
      unawaited(
        _resumeOutboxFromSnapshot(
          requestId: requestId,
          documentId: mirror.documentId,
          sessionId: mirror.sessionId,
          revision: mirror.revision,
          hostGeneration: _generation,
          pageGeneration: _pageGeneration,
          documentGeneration: _documentGeneration,
        ),
      );
    }
  }

  Future<void> _resumeOutboxFromSnapshot({
    required String requestId,
    required String documentId,
    required String sessionId,
    required int revision,
    required int hostGeneration,
    required int pageGeneration,
    required int documentGeneration,
  }) async {
    final driver = _driver;
    if (driver == null ||
        !_currentPage(hostGeneration, pageGeneration) ||
        documentGeneration != _documentGeneration) {
      return;
    }
    try {
      final result = await driver
          .runJavaScriptReturningResult(
            'window.ObservantCodeMirror.resumeOutboxFromSnapshot('
            '${jsonEncode(requestId)}, $revision, '
            '${jsonEncode(documentId)}, ${jsonEncode(sessionId)});',
          )
          .timeout(const Duration(seconds: 5));
      if (result != true &&
          result != 'true' &&
          !_resyncRequired &&
          _currentPage(hostGeneration, pageGeneration) &&
          documentGeneration == _documentGeneration) {
        _beginMirrorResync(
          'outbox_resume_rejected',
          observedRevision: revision,
        );
      }
    } catch (_) {
      if (_currentPage(hostGeneration, pageGeneration) &&
          documentGeneration == _documentGeneration) {
        _beginMirrorResync('outbox_resume_failed', observedRevision: revision);
      }
    }
  }

  bool _pendingSnapshotMatchesCurrent(_PendingNoteEditorSnapshot pending) =>
      _currentPage(pending.hostGeneration, pending.pageGeneration) &&
      pending.documentGeneration == _documentGeneration &&
      pending.documentId == _documentId &&
      pending.sessionId == _sessionId &&
      pending.editorId == _editorId &&
      _mirror != null;

  Future<NoteEditorSnapshot> _requestSnapshotInternal({
    required Duration timeout,
    required bool isResync,
  }) async {
    _check();
    final driver = _driver;
    final mirror = _mirror;
    final editorId = _editorId;
    if (!_pageReady ||
        driver == null ||
        mirror == null ||
        editorId == null ||
        (!isResync && !_ready)) {
      throw StateError('editor_not_ready_for_snapshot');
    }
    await _waitForImeEnd(timeout: timeout);
    if (!_currentPage(_generation, _pageGeneration) ||
        !identical(_mirror, mirror) ||
        _editorId != editorId) {
      throw StateError('stale_session');
    }
    if (_pending.length >= 4) {
      throw StateError('too_many_pending_snapshot_requests');
    }

    if (_snapshotCounter >= NoteEditorHostSecurity.maxSafeJavaScriptInteger) {
      throw StateError('snapshot_request_id_exhausted');
    }
    _snapshotCounter++;
    final requestId = 'host-snapshot-$_snapshotCounter';
    final completer = Completer<NoteEditorSnapshot>();
    final pending = _PendingNoteEditorSnapshot(
      completer: completer,
      documentId: mirror.documentId,
      sessionId: mirror.sessionId,
      editorId: editorId,
      hostGeneration: _generation,
      pageGeneration: _pageGeneration,
      documentGeneration: _documentGeneration,
      isResync: isResync,
    );
    _pending[requestId] = pending;
    try {
      await driver.runJavaScript(
        'window.ObservantCodeMirror.requestSnapshot('
        '${jsonEncode(requestId)}, '
        '${jsonEncode(mirror.documentId)}, '
        '${jsonEncode(mirror.sessionId)}, '
        '$isResync);',
      );
      return await completer.future.timeout(timeout);
    } finally {
      if (identical(_pending[requestId], pending)) {
        _pending.remove(requestId);
      }
    }
  }

  @override
  Future<void> updatePresentation(NoteEditorPresentation presentation) async {
    _check();
    if (!presentation.isValid) {
      throw ArgumentError.value(presentation, 'presentation');
    }

    // Keep the latest presentation even before the page/document is ready.
    // _sendInitialize applies it before the first document transaction.
    _presentation = presentation;
    final driver = _driver;
    // The local JavaScript API exists as soon as the page emits "ready".
    // Apply presentation changes during document initialization too; waiting
    // for editorReady can lose an update that races with the first initialize.
    if (!_pageReady || driver == null) return;

    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    final payload = jsonEncode(presentation.toJson());
    await driver.runJavaScript(
      'window.ObservantCodeMirror?.setPresentation($payload);',
    );
    if (!_currentPage(hostGeneration, pageGeneration)) return;
  }

  @override
  Future<void> replaceDocument({
    required String expectedDocumentId,
    required String expectedSessionId,
    required int expectedRevision,
    required String markdown,
    required int selectionAnchor,
    required int selectionHead,
  }) async {
    _readyCheck();
    if (expectedDocumentId != _documentId || expectedSessionId != _sessionId) {
      throw StateError('stale_editor_session');
    }
    if (expectedRevision < 0 ||
        expectedRevision > NoteEditorHostSecurity.maxSafeJavaScriptInteger) {
      throw ArgumentError.value(expectedRevision, 'expectedRevision');
    }
    if (!_isWellFormedUtf16(markdown) ||
        utf8.encode(markdown).length >
            NoteEditorHostSecurity.maxDocumentBytes) {
      throw ArgumentError('document_too_large_or_malformed');
    }
    if (!_isSafeUtf16Boundary(markdown, selectionAnchor) ||
        !_isSafeUtf16Boundary(markdown, selectionHead)) {
      throw RangeError('selection_out_of_bounds_or_surrogate_split');
    }
    if (expectedRevision != _revision) {
      throw StateError('stale_editor_revision');
    }
    await _waitForComposition();
    _readyCheck();
    if (expectedDocumentId != _documentId || expectedSessionId != _sessionId) {
      throw StateError('stale_editor_session');
    }
    if (expectedRevision != _revision) {
      throw StateError('stale_editor_revision');
    }
    if (_pendingReplacement != null) {
      throw StateError('editor_transaction_pending');
    }

    final documentChanged = markdown != _markdown;
    if (documentChanged &&
        expectedRevision >= NoteEditorHostSecurity.maxSafeJavaScriptInteger) {
      throw StateError('editor_revision_exhausted');
    }

    final driver = _driver!;
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    final documentGeneration = _documentGeneration;
    final editorId = _editorId!;
    final documentId = _documentId!;
    final sessionId = _sessionId!;
    final targetRevision = documentChanged
        ? expectedRevision + 1
        : expectedRevision;
    final pending = documentChanged
        ? _PendingNoteEditorReplacement(
            document: markdown,
            targetRevision: targetRevision,
            documentId: documentId,
            sessionId: sessionId,
            editorId: editorId,
            hostGeneration: hostGeneration,
            pageGeneration: pageGeneration,
            documentGeneration: documentGeneration,
          )
        : null;
    if (pending != null) _pendingReplacement = pending;

    final payload = jsonEncode({
      'expectedRevision': expectedRevision,
      'editorId': editorId,
      'documentId': documentId,
      'sessionId': sessionId,
      'document': markdown,
      'selection': {'anchor': selectionAnchor, 'head': selectionHead},
    });

    try {
      Object? result;
      try {
        result = await driver
            .runJavaScriptReturningResult(
              'window.ObservantCodeMirror.replaceDocument($payload)',
            )
            .timeout(const Duration(seconds: 5));
      } catch (_) {
        if (_currentPage(hostGeneration, pageGeneration)) {
          unawaited(
            _handlePageFailure(
              hostGeneration,
              pageGeneration,
              'editor_command_failed',
            ),
          );
        }
        rethrow;
      }
      if (!_currentPage(hostGeneration, pageGeneration) ||
          documentGeneration != _documentGeneration ||
          !_ready) {
        throw StateError('stale_session');
      }
      if (result == 'composition_active') {
        if (pending != null && identical(_pendingReplacement, pending)) {
          _pendingReplacement = null;
        }
        throw StateError('editor_composition_active');
      }
      if (result != true && result != 'true') {
        // The replacement waiter is deliberately not awaited until JavaScript
        // confirms acceptance. On a compare-and-swap rejection, retire it
        // without completing an unobserved Future with an error; this method
        // reports the rejection directly to its caller below.
        if (pending != null && identical(_pendingReplacement, pending)) {
          _pendingReplacement = null;
        }
        // The JavaScript realm has advanced beyond the last Host-accepted
        // revision. Reconcile from its immutable snapshot; do not retry this
        // command against a different source.
        _beginMirrorResync('revision_gap', observedRevision: targetRevision);
        throw StateError('stale_editor_revision');
      }

      if (pending == null) return;

      try {
        await pending.completer.future.timeout(const Duration(seconds: 5));
      } on TimeoutException {
        if (identical(_pendingReplacement, pending) &&
            _currentPage(hostGeneration, pageGeneration) &&
            documentGeneration == _documentGeneration) {
          _beginMirrorResync('revision_gap', observedRevision: targetRevision);
        }
        await pending.completer.future.timeout(const Duration(seconds: 5));
      }
    } finally {
      if (pending != null && identical(_pendingReplacement, pending)) {
        _pendingReplacement = null;
      }
    }
  }

  @override
  Future<void> executeToolbarCommand({
    required NoteEditorToolbarCommand command,
    required int expectedRevision,
  }) async {
    _readyCheck();
    if (expectedRevision < 0 ||
        expectedRevision >= NoteEditorHostSecurity.maxSafeJavaScriptInteger) {
      throw ArgumentError.value(expectedRevision, 'expectedRevision');
    }
    final documentGeneration = _documentGeneration;
    final documentId = _documentId;
    final sessionId = _sessionId;
    await _waitForComposition();
    _readyCheck();
    if (documentGeneration != _documentGeneration ||
        documentId != _documentId ||
        sessionId != _sessionId) {
      throw StateError('stale_editor_session');
    }
    if (expectedRevision != _revision) {
      throw StateError('stale_editor_revision');
    }
    if (_pendingReplacement != null) {
      throw StateError('editor_transaction_pending');
    }

    final driver = _driver!;
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    final payload = jsonEncode({
      'command': command.name,
      'expectedRevision': expectedRevision,
    });
    final result = await driver
        .runJavaScriptReturningResult(
          'window.ObservantCodeMirror?.applyToolbarCommand($payload)',
        )
        .timeout(const Duration(seconds: 5));
    if (result == 'composition_active') {
      throw StateError('editor_composition_active');
    }
    if (result == 'stale_editor_revision') {
      throw StateError('stale_editor_revision');
    }
    if (result != true && result != 'true') {
      throw StateError('editor_toolbar_command_rejected');
    }
    if (!_currentPage(hostGeneration, pageGeneration) ||
        documentGeneration != _documentGeneration) {
      throw StateError('stale_editor_session');
    }

    // The transaction must be reflected in the correlated Host mirror before
    // this command is acknowledged to Flutter.
    final snapshot = await requestSnapshot(timeout: const Duration(seconds: 5));
    if (snapshot.documentId != documentId ||
        snapshot.sessionId != sessionId ||
        snapshot.revision < expectedRevision + 1) {
      throw StateError('editor_toolbar_revision_mismatch');
    }
  }

  @override
  Future<bool> findInDocument({
    required String query,
    required int expectedRevision,
    bool backwards = false,
  }) async {
    _readyCheck();
    if (query.isEmpty) return false;
    final documentGeneration = _documentGeneration;
    final documentId = _documentId;
    final sessionId = _sessionId;
    await _waitForComposition();
    _readyCheck();
    if (documentGeneration != _documentGeneration ||
        documentId != _documentId ||
        sessionId != _sessionId) {
      throw StateError('stale_editor_session');
    }
    if (expectedRevision != _revision)
      throw StateError('stale_editor_revision');
    final driver = _driver!;
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    await driver.requestNativeFocus();
    final payload = jsonEncode({
      'query': query,
      'expectedRevision': expectedRevision,
      'backwards': backwards,
    });
    final result = await driver
        .runJavaScriptReturningResult(
          'window.ObservantCodeMirror?.findNext($payload)',
        )
        .timeout(const Duration(seconds: 5));
    if (result == 'composition_active') {
      throw StateError('editor_composition_active');
    }
    if (!_currentPage(hostGeneration, pageGeneration) ||
        documentGeneration != _documentGeneration) {
      throw StateError('stale_editor_session');
    }
    if (result == true || result == 'true') return true;
    if (result == false || result == 'false' || result == null) return false;
    throw StateError('editor_find_rejected');
  }

  @override
  Future<bool> replaceNextInDocument({
    required String query,
    required String replacement,
    required int expectedRevision,
  }) async {
    _readyCheck();
    if (query.isEmpty) return false;
    final documentGeneration = _documentGeneration;
    final documentId = _documentId;
    final sessionId = _sessionId;
    await _waitForComposition();
    _readyCheck();
    if (documentGeneration != _documentGeneration ||
        documentId != _documentId ||
        sessionId != _sessionId) {
      throw StateError('stale_editor_session');
    }
    if (expectedRevision != _revision)
      throw StateError('stale_editor_revision');
    if (_readOnly) throw StateError('editor_read_only');
    if (_pendingReplacement != null) {
      throw StateError('editor_transaction_pending');
    }
    final originalDocument = _markdown;
    final driver = _driver!;
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    final payload = jsonEncode({
      'query': query,
      'replacement': replacement,
      'expectedRevision': expectedRevision,
    });
    final result = await driver
        .runJavaScriptReturningResult(
          'window.ObservantCodeMirror?.replaceNext($payload)',
        )
        .timeout(const Duration(seconds: 5));
    if (result == 'composition_active') {
      throw StateError('editor_composition_active');
    }
    if (result == 'editor_read_only') throw StateError('editor_read_only');
    if (result == 'document_too_large') throw StateError('document_too_large');
    if (!_currentPage(hostGeneration, pageGeneration) ||
        documentGeneration != _documentGeneration) {
      throw StateError('stale_editor_session');
    }
    if (result == false || result == 'false' || result == null) return false;
    if (result != true && result != 'true') {
      throw StateError('editor_replace_next_rejected');
    }
    final snapshot = await requestSnapshot(timeout: const Duration(seconds: 5));
    if (snapshot.documentId != documentId ||
        snapshot.sessionId != sessionId ||
        (snapshot.revision < expectedRevision + 1 &&
            !(snapshot.revision == expectedRevision &&
                snapshot.document == originalDocument))) {
      throw StateError('editor_replace_revision_mismatch');
    }
    return true;
  }

  @override
  Future<int> replaceAllInDocument({
    required String query,
    required String replacement,
    required int expectedRevision,
  }) async {
    _readyCheck();
    if (query.isEmpty) return 0;
    final documentGeneration = _documentGeneration;
    final documentId = _documentId;
    final sessionId = _sessionId;
    await _waitForComposition();
    _readyCheck();
    if (documentGeneration != _documentGeneration ||
        documentId != _documentId ||
        sessionId != _sessionId) {
      throw StateError('stale_editor_session');
    }
    if (expectedRevision != _revision)
      throw StateError('stale_editor_revision');
    if (_readOnly) throw StateError('editor_read_only');
    if (_pendingReplacement != null) {
      throw StateError('editor_transaction_pending');
    }
    final originalDocument = _markdown;
    final driver = _driver!;
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    final payload = jsonEncode({
      'query': query,
      'replacement': replacement,
      'expectedRevision': expectedRevision,
    });
    final result = await driver
        .runJavaScriptReturningResult(
          'window.ObservantCodeMirror?.replaceAll($payload)',
        )
        .timeout(const Duration(seconds: 5));
    if (result == 'composition_active') {
      throw StateError('editor_composition_active');
    }
    if (result == 'editor_read_only') throw StateError('editor_read_only');
    if (result == 'document_too_large') throw StateError('document_too_large');
    if (!_currentPage(hostGeneration, pageGeneration) ||
        documentGeneration != _documentGeneration) {
      throw StateError('stale_editor_session');
    }
    if (result is! num || result < 0 || result != result.toInt()) {
      if (result == 0 || result == '0') return 0;
      throw StateError('editor_replace_all_rejected');
    }
    final count = result.toInt();
    if (count > 0) {
      final snapshot = await requestSnapshot(
        timeout: const Duration(seconds: 5),
      );
      if (snapshot.documentId != documentId ||
          snapshot.sessionId != sessionId ||
          (snapshot.revision < expectedRevision + 1 &&
              !(snapshot.revision == expectedRevision &&
                  snapshot.document == originalDocument))) {
        throw StateError('editor_replace_revision_mismatch');
      }
    }
    return count;
  }

  @override
  Future<void> goToSourceRange({
    required int from,
    required int to,
    required int expectedRevision,
  }) async {
    _readyCheck();
    if (from < 0 ||
        to <= from ||
        to > _markdown.length ||
        !_isSafeUtf16Boundary(_markdown, from) ||
        !_isSafeUtf16Boundary(_markdown, to)) {
      throw RangeError('invalid_source_range');
    }
    final documentGeneration = _documentGeneration;
    final documentId = _documentId;
    final sessionId = _sessionId;
    await _waitForComposition();
    _readyCheck();
    if (documentGeneration != _documentGeneration ||
        documentId != _documentId ||
        sessionId != _sessionId) {
      throw StateError('stale_editor_session');
    }
    if (expectedRevision != _revision)
      throw StateError('stale_editor_revision');
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    await _driver!.requestNativeFocus();
    final payload = jsonEncode({
      'from': from,
      'to': to,
      'expectedRevision': expectedRevision,
    });
    final result = await _driver!
        .runJavaScriptReturningResult(
          'window.ObservantCodeMirror?.goToSourceRange($payload)',
        )
        .timeout(const Duration(seconds: 5));
    if (result == 'composition_active') {
      throw StateError('editor_composition_active');
    }
    if (!_currentPage(hostGeneration, pageGeneration) ||
        documentGeneration != _documentGeneration) {
      throw StateError('stale_editor_session');
    }
    if (result != true && result != 'true') {
      throw StateError('editor_source_range_rejected');
    }
  }

  @override
  Future<NoteEditorCommandResult> executeCommand(
    NoteEditorCommand command,
  ) async {
    _readyCheck();
    final documentGeneration = _documentGeneration;
    final documentId = _documentId!;
    final sessionId = _sessionId!;
    final editorId = _editorId!;
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    final driver = _driver!;
    final isHistoryCommand =
        command == NoteEditorCommand.undo || command == NoteEditorCommand.redo;

    bool commandSessionIsCurrent() =>
        _currentPage(hostGeneration, pageGeneration) &&
        documentGeneration == _documentGeneration &&
        documentId == _documentId &&
        sessionId == _sessionId &&
        editorId == _editorId &&
        identical(_driver, driver) &&
        _ready &&
        !_resyncRequired;

    var commandBaseRevision = _revision;
    NoteEditorCommandResult buildResult({
      required bool applied,
      required NoteEditorCommandSynchronization synchronization,
      required int commandRevision,
      required int mirroredRevision,
    }) => NoteEditorCommandResult(
      applied: applied,
      synchronization: synchronization,
      documentId: documentId,
      sessionId: sessionId,
      commandRevision: commandRevision,
      mirroredRevision: mirroredRevision,
    );

    if (isHistoryCommand) {
      // Preserve focus unless an actual pre-edit composition must be ended.
      // A revision fence without active composition is reconciled below.
      final compositionWasActive = _compositionActive;
      if (compositionWasActive) {
        final blurWatch = Stopwatch()..start();
        await _runEditorScript(
          'window.ObservantCodeMirror.blurEditor();',
          waitForExecution: true,
        );
        if (!commandSessionIsCurrent()) {
          throw StateError('stale_editor_session');
        }
        await driver.hideKeyboard();
        if (!commandSessionIsCurrent()) {
          throw StateError('stale_editor_session');
        }
        NoteLogService.instance.log(
          level: 'debug',
          scope: 'notes.editor.webview.ime',
          event: 'ime_blur_requested_for_active_history_composition',
          sessionId: sessionId,
          durationMs: blurWatch.elapsedMilliseconds,
          metadata: {
            'component': command.name,
            'ime_blur_duration_ms': blurWatch.elapsedMilliseconds,
            'is_composing': compositionWasActive,
            'revision': _revision,
            'composition_revision_fence': _compositionRevisionFence,
            'outcome': 'composition_end_requested',
          },
        );
      } else {
        NoteLogService.instance.log(
          level: 'debug',
          scope: 'notes.editor.webview.history',
          event: 'editor_history_focus_preserved',
          sessionId: sessionId,
          metadata: {
            'component': command.name,
            'is_composing': false,
            'composition_revision_fence': _compositionRevisionFence,
            'revision': _revision,
          },
        );
      }
      await _waitForComposition();
      _readyCheck();
      if (!commandSessionIsCurrent()) {
        throw StateError('stale_editor_session');
      }
      commandBaseRevision = _revision;
      if (commandBaseRevision >=
          NoteEditorHostSecurity.maxSafeJavaScriptInteger) {
        throw StateError('editor_revision_exhausted');
      }
    } else if (command == NoteEditorCommand.selectAll) {
      await _waitForComposition();
      _readyCheck();
      if (!commandSessionIsCurrent()) {
        throw StateError('stale_editor_session');
      }
      commandBaseRevision = _revision;
    }

    if (command == NoteEditorCommand.focus) {
      // Android WebView must own native input focus before its contenteditable
      // DOM node is focused; never send the page command to a retired driver.
      try {
        await driver.requestNativeFocus();
      } catch (_) {
        if (_currentPage(hostGeneration, pageGeneration)) {
          unawaited(
            _handlePageFailure(
              hostGeneration,
              pageGeneration,
              'editor_native_focus_failed',
            ),
          );
        }
        rethrow;
      }
      if (!commandSessionIsCurrent()) {
        throw StateError('stale_editor_session');
      }
    }

    final method = switch (command) {
      NoteEditorCommand.selectAll => 'selectAll',
      NoteEditorCommand.focus => 'focusEditor',
      NoteEditorCommand.blur => 'blurEditor',
      NoteEditorCommand.undo => 'undo',
      NoteEditorCommand.redo => 'redo',
    };

    if (command == NoteEditorCommand.focus ||
        command == NoteEditorCommand.blur) {
      await _runEditorScript(
        'window.ObservantCodeMirror.$method();',
        waitForExecution: true,
      );
      if (command == NoteEditorCommand.focus) {
        await driver.showKeyboard();
      } else {
        await driver.hideKeyboard();
      }
      return buildResult(
        applied: true,
        synchronization: NoteEditorCommandSynchronization.notRequired,
        commandRevision: _revision,
        mirroredRevision: _revision,
      );
    }

    final rawResult = await driver.runJavaScriptReturningResult(
      'window.ObservantCodeMirror.$method();',
    );
    if (rawResult == 'composition_active') {
      throw StateError('editor_composition_active');
    }

    if (isHistoryCommand) {
      final bool applied;
      if (rawResult is bool) {
        applied = rawResult;
      } else if (rawResult == 'true') {
        applied = true;
      } else if (rawResult == 'false') {
        applied = false;
      } else {
        if (commandSessionIsCurrent()) {
          _applyBridgeError(
            'protocol_mismatch',
            hostGeneration,
            pageGeneration,
          );
        }
        throw StateError('editor_command_invalid_result');
      }

      if (!applied) {
        NoteLogService.instance.log(
          level: 'debug',
          scope: 'notes.editor.webview.history',
          event: 'editor_history_no_change',
          sessionId: sessionId,
          metadata: {
            'component': command.name,
            'revision': commandBaseRevision,
          },
        );
        return buildResult(
          applied: false,
          synchronization: NoteEditorCommandSynchronization.notRequired,
          commandRevision: commandBaseRevision,
          mirroredRevision: commandSessionIsCurrent()
              ? _revision
              : commandBaseRevision,
        );
      }

      final targetRevision = commandBaseRevision + 1;
      if (!commandSessionIsCurrent()) {
        return buildResult(
          applied: true,
          synchronization: NoteEditorCommandSynchronization.incomplete,
          commandRevision: targetRevision,
          mirroredRevision: commandBaseRevision,
        );
      }

      // A successful CodeMirror history command is not yet a synchronized
      // Host command. Reconcile the captured session before returning.
      try {
        final snapshot = await requestSnapshot(
          timeout: const Duration(seconds: 5),
        );
        final synchronized = commandSessionIsCurrent() &&
            snapshot.documentId == documentId &&
            snapshot.sessionId == sessionId &&
            snapshot.revision >= targetRevision;
        if (!synchronized && commandSessionIsCurrent()) {
          _beginMirrorResync(
            'revision_gap',
            observedRevision: targetRevision,
          );
        }
        return buildResult(
          applied: true,
          synchronization: synchronized
              ? NoteEditorCommandSynchronization.complete
              : NoteEditorCommandSynchronization.incomplete,
          commandRevision: targetRevision,
          mirroredRevision: commandSessionIsCurrent()
              ? _revision
              : commandBaseRevision,
        );
      } catch (error, stackTrace) {
        NoteLogService.instance.recordCaught(
          scope: 'notes.editor.webview.history',
          event: 'editor_history_mirror_sync_incomplete',
          level: 'warning',
          error: error,
          stackTrace: stackTrace,
          sessionId: sessionId,
          metadata: {
            'component': command.name,
            'command_revision': targetRevision,
            'mirror_revision': commandSessionIsCurrent()
                ? _revision
                : commandBaseRevision,
          },
        );
        return buildResult(
          applied: true,
          synchronization: NoteEditorCommandSynchronization.incomplete,
          commandRevision: targetRevision,
          mirroredRevision: commandSessionIsCurrent()
              ? _revision
              : commandBaseRevision,
        );
      }
    }

    return buildResult(
      applied: true,
      synchronization: NoteEditorCommandSynchronization.notRequired,
      commandRevision: _revision,
      mirroredRevision: _revision,
    );
  }

  @override
  Future<void> setReadOnly({required bool readOnly}) async {
    _readyCheck();
    if (_readOnly == readOnly) return;
    final documentGeneration = _documentGeneration;
    final documentId = _documentId;
    final sessionId = _sessionId;
    await _waitForComposition();
    _readyCheck();
    if (documentGeneration != _documentGeneration ||
        documentId != _documentId ||
        sessionId != _sessionId) {
      throw StateError('stale_session');
    }
    if (_readOnly == readOnly) return;

    final driver = _driver!;
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    try {
      final result = await driver
          .runJavaScriptReturningResult(
            'window.ObservantCodeMirror?.setReadOnly($readOnly)',
          )
          .timeout(const Duration(seconds: 5));
      if (result == 'composition_active') {
        throw StateError('editor_composition_active');
      }
      if (result != true && result != 'true') {
        throw StateError('editor_read_only_update_failed');
      }
      if (!_currentPage(hostGeneration, pageGeneration) || !_ready) {
        throw StateError('stale_session');
      }
      _readOnly = readOnly;
    } on StateError catch (error) {
      if (error.message == 'editor_composition_active' ||
          error.message == 'editor_composition_active_timeout') {
        rethrow;
      }
      if (_currentPage(hostGeneration, pageGeneration)) {
        unawaited(
          _handlePageFailure(
            hostGeneration,
            pageGeneration,
            'editor_command_failed',
          ),
        );
      }
      rethrow;
    } catch (_) {
      if (_currentPage(hostGeneration, pageGeneration)) {
        unawaited(
          _handlePageFailure(
            hostGeneration,
            pageGeneration,
            'editor_command_failed',
          ),
        );
      }
      rethrow;
    }
  }

  Future<void> setFontSize(int value) async {
    _readyCheck();
    if (value < 14 || value > 32) {
      throw ArgumentError.value(value, 'value', 'must be between 14 and 32');
    }
    await _runEditorScript('window.ObservantCodeMirror.setFontSize($value);');
  }

  Future<void> _runEditorScript(
    String script, {
    bool waitForExecution = false,
  }) async {
    _readyCheck();
    final driver = _driver!;
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    try {
      if (waitForExecution) {
        // JavaScript evaluation's result callback is the ordering fence: the
        // native IME is shown/hidden only after CodeMirror has focused/blurred.
        await driver.runJavaScriptReturningResult('$script true;');
      } else {
        await driver.runJavaScript(script);
      }
    } catch (_) {
      unawaited(
        _handlePageFailure(
          hostGeneration,
          pageGeneration,
          'editor_command_failed',
        ),
      );
      rethrow;
    }
  }

  @override
  Future<NoteEditorSnapshot> requestSnapshot({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    _readyCheck();
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    final documentGeneration = _documentGeneration;
    try {
      for (
        var attempt = 0;
        attempt < _maxSnapshotResyncAttempts;
        attempt += 1
      ) {
        try {
          return await _requestSnapshotInternal(
            timeout: timeout,
            isResync: false,
          );
        } on StateError catch (error) {
          final action = NoteEditorBridgeErrorContract.resolve(error.message)
              .action;
          if (action == NoteEditorBridgeErrorAction.retrySnapshot &&
              attempt + 1 < _maxSnapshotResyncAttempts &&
              _currentPage(hostGeneration, pageGeneration) &&
              documentGeneration == _documentGeneration &&
              !_resyncRequired) {
            continue;
          }
          rethrow;
        }
      }
      throw StateError('snapshot_retry_limit');
    } catch (error) {
      final compositionBusy =
          error is StateError &&
          error.message == 'editor_composition_active_timeout';
      final staleSession =
          error is StateError &&
          NoteEditorBridgeErrorContract.resolve(error.message).action ==
              NoteEditorBridgeErrorAction.ignore;
      if (!compositionBusy &&
          !staleSession &&
          _currentPage(hostGeneration, pageGeneration) &&
          documentGeneration == _documentGeneration &&
          !_resyncRequired) {
        unawaited(
          _handlePageFailure(
            hostGeneration,
            pageGeneration,
            'editor_snapshot_failed',
          ),
        );
      }
      rethrow;
    }
  }

  /// QA-only hook. The native Android driver rejects it outside a debuggable
  /// application, and production screens never expose this action.
  Future<void> simulateRendererTerminationForTesting() async {
    _readyCheck();
    final driver = _driver;
    if (driver == null || driver is! NoteEditorRendererTestHooks) {
      throw UnsupportedError('renderer_termination_test_hook_unavailable');
    }
    await (driver as NoteEditorRendererTestHooks)
        .simulateRendererTerminationForTesting();
  }

  @override
  Future<void> handleAppResume() async {
    if (!_ready || _disposed || _driver == null) return;

    final driver = _driver!;
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    try {
      final result = await driver.runJavaScriptReturningResult(
        'window.ObservantCodeMirror?.healthCheck() === true',
      );
      if (result != true && result != 'true') {
        await _handlePageFailure(
          hostGeneration,
          pageGeneration,
          'webview_unresponsive_after_resume',
        );
      }
    } catch (_) {
      await _handlePageFailure(
        hostGeneration,
        pageGeneration,
        'webview_unresponsive_after_resume',
      );
    }
  }

  @override
  Future<void> closeDocument() async {
    _check();
    final documentGeneration = _documentGeneration;
    final documentId = _documentId;
    final sessionId = _sessionId;
    await _waitForComposition();
    if (documentGeneration != _documentGeneration ||
        documentId != _documentId ||
        sessionId != _sessionId) {
      throw StateError('stale_session');
    }
    final driver = _driver;
    if (isReady && driver != null) {
      try {
        final result = await driver.runJavaScriptReturningResult(
          'window.ObservantCodeMirror?.closeDocument()',
        );
        if (result == 'composition_active') {
          throw StateError('editor_composition_active');
        }
      } on StateError catch (error) {
        if (error.message == 'editor_composition_active') rethrow;
        // Closing the native surface must still retire this document session.
      } catch (_) {
        // Closing the native surface must still retire this document session.
      }
    }

    _resetCompositionState();
    _resetSelectionState();
    _clearPendingAttachmentRequests();
    _documentGeneration++;
    _ready = false;
    _readOnly = false;
    _mirror = null;
    _editorId = null;
    _resyncRequired = false;
    _resyncObservedRevision = 0;
    _retirePending('editor_session_closed');
    _retirePendingReplacement('editor_session_closed');
    if (!_events.isClosed) {
      _events.add(
        NoteEditorHostEvent(
          type: NoteEditorHostEventType.terminated,
          documentId: documentId,
          sessionId: sessionId,
        ),
      );
    }
  }

  void _retirePending(String reason) {
    final items = _pending.values.toList();
    _pending.clear();
    for (final pending in items) {
      if (!pending.completer.isCompleted) {
        pending.completer.completeError(StateError(reason));
      }
    }
  }

  bool _pendingReplacementIsCurrent(_PendingNoteEditorReplacement pending) =>
      !_disposed &&
      pending.hostGeneration == _generation &&
      pending.pageGeneration == _pageGeneration &&
      pending.documentGeneration == _documentGeneration &&
      pending.documentId == _documentId &&
      pending.sessionId == _sessionId &&
      pending.editorId == _editorId &&
      _mirror != null;

  void _completePendingReplacementFromChangeBatch(int acceptedRevision) {
    final pending = _pendingReplacement;
    if (pending == null) return;
    if (!_pendingReplacementIsCurrent(pending)) {
      _retirePendingReplacement('stale_session');
      return;
    }
    if (acceptedRevision < pending.targetRevision) return;

    _pendingReplacement = null;
    if (acceptedRevision != pending.targetRevision ||
        _markdown != pending.document) {
      if (!pending.completer.isCompleted) {
        pending.completer.completeError(
          StateError('editor_transaction_mismatch'),
        );
      }
      _beginMirrorResync('revision_gap', observedRevision: acceptedRevision);
      return;
    }
    if (!pending.completer.isCompleted) pending.completer.complete();
  }

  void _completePendingReplacementFromSnapshot(NoteEditorSnapshot snapshot) {
    final pending = _pendingReplacement;
    if (pending == null) return;
    if (!_pendingReplacementIsCurrent(pending)) {
      _retirePendingReplacement('stale_session');
      return;
    }
    if (snapshot.revision < pending.targetRevision) return;

    _pendingReplacement = null;
    if (snapshot.revision == pending.targetRevision &&
        snapshot.document != pending.document) {
      if (!pending.completer.isCompleted) {
        pending.completer.completeError(
          StateError('editor_transaction_mismatch'),
        );
      }
      return;
    }
    // A later snapshot includes the replacement transaction followed by any
    // subsequent edits; its higher revision proves the requested operation
    // crossed the editor transaction boundary.
    if (!pending.completer.isCompleted) pending.completer.complete();
  }

  void _retirePendingReplacement(String reason) {
    final pending = _pendingReplacement;
    _pendingReplacement = null;
    if (pending != null && !pending.completer.isCompleted) {
      pending.completer.completeError(StateError(reason));
    }
  }

  bool _current(int generation) => !_disposed && generation == _generation;

  bool _currentPage(int hostGeneration, int pageGeneration) =>
      _current(hostGeneration) && pageGeneration == _pageGeneration;

  void _emit(
    NoteEditorHostEventType type, {
    int? revision,
    String? errorCode,
    Map<String, Object?>? payload,
    List<NoteEditorDocumentChange>? changes,
  }) {
    if (_disposed || _events.isClosed) return;
    _events.add(
      NoteEditorHostEvent(
        type: type,
        documentId: _documentId,
        sessionId: _sessionId,
        revision: revision,
        errorCode: errorCode,
        payload: payload,
        changes: changes,
      ),
    );
  }

  void _check() {
    if (_disposed) throw StateError('host_disposed');
  }

  void _readyCheck() {
    _check();
    if (!isReady) throw StateError('editor_not_ready');
  }

  @override
  Widget buildSurface() => ClipRect(
    child: SizedBox.expand(
      child: _driver?.buildSurface() ?? const SizedBox.shrink(),
    ),
  );

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    final driver = _driver;
    // closeDocument clears _ready; the page may still own an EditorView.
    final destroyEditor = _pageReady && driver != null;

    _generation++;
    _pageGeneration++;
    _disposed = true;
    _ready = false;
    _readOnly = false;
    _pageReady = false;
    _recovering = false;
    _clearPendingAttachmentRequests();
    _retirePending('host_disposed');
    _retirePendingReplacement('host_disposed');

    if (!_events.isClosed) {
      _events.add(
        NoteEditorHostEvent(
          type: NoteEditorHostEventType.terminated,
          documentId: _documentId,
          sessionId: _sessionId,
        ),
      );
    }

    if (destroyEditor) {
      try {
        await driver.runJavaScript(
          'window.ObservantCodeMirror?.disposeEditor();',
        );
      } catch (_) {
        // The WebView widget is being removed; native teardown is best-effort.
      }
    }
    _driver = null;
    _mirror = null;
    if (driver != null) await driver.dispose();
    await _events.close();
  }
}

class _PendingAttachmentRequest {
  const _PendingAttachmentRequest({
    required this.attachmentId,
    required this.revision,
    required this.documentId,
    required this.sessionId,
    required this.editorId,
    required this.hostGeneration,
    required this.pageGeneration,
    required this.documentGeneration,
  });
  final String attachmentId, documentId, sessionId, editorId;
  final int revision, hostGeneration, pageGeneration, documentGeneration;
}

class _PendingNoteEditorReplacement {
  _PendingNoteEditorReplacement({
    required this.document,
    required this.targetRevision,
    required this.documentId,
    required this.sessionId,
    required this.editorId,
    required this.hostGeneration,
    required this.pageGeneration,
    required this.documentGeneration,
  });

  final Completer<void> completer = Completer<void>();
  final String document;
  final int targetRevision;
  final String documentId;
  final String sessionId;
  final String editorId;
  final int hostGeneration;
  final int pageGeneration;
  final int documentGeneration;
}

class _PendingNoteEditorSnapshot {
  const _PendingNoteEditorSnapshot({
    required this.completer,
    required this.documentId,
    required this.sessionId,
    required this.editorId,
    required this.hostGeneration,
    required this.pageGeneration,
    required this.documentGeneration,
    required this.isResync,
  });

  final Completer<NoteEditorSnapshot> completer;
  final String documentId;
  final String sessionId;
  final String editorId;
  final int hostGeneration;
  final int pageGeneration;
  final int documentGeneration;
  final bool isResync;
}
