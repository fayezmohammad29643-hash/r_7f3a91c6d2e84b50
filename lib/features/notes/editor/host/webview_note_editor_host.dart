import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'note_editor_asset_manifest.dart';
import 'note_editor_host.dart';
import 'note_editor_host_security.dart';
import 'note_editor_presentation.dart';
import 'note_editor_webview_driver.dart';

/// Local-asset production host. Platform WebView objects remain private.
class WebViewNoteEditorHost implements NoteEditorHost {
  WebViewNoteEditorHost({NoteEditorWebViewDriverFactory? driverFactory})
    : _driverFactory = driverFactory ?? createDefaultNoteEditorWebViewDriver,
      _events = StreamController<NoteEditorHostEvent>.broadcast(sync: true);

  static const _maxAutomaticRecoveries = 1;

  final NoteEditorWebViewDriverFactory _driverFactory;
  final StreamController<NoteEditorHostEvent> _events;
  final Map<String, Completer<NoteEditorSnapshot>> _pending = {};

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
      _recoveryAttempts = 0,
      _revision = 0;
  String? _documentId, _sessionId, _editorId;
  String _markdown = '';
  NoteEditorPresentation _presentation = NoteEditorPresentation.defaults;

  @override
  bool get isReady => _ready && _pageReady && !_disposed;

  @override
  String? get activeDocumentId => _documentId;

  @override
  String? get activeSessionId => _sessionId;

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
    try {
      await NoteEditorAssetManifest.verify(rootBundle);
    } catch (_) {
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

    try {
      final driver = _driverFactory(
        surfaceKey: ValueKey<String>('observant-note-editor-$pageGeneration'),
      );
      _driver = driver;
      _emit(NoteEditorHostEventType.surfaceChanged);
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
      await driver.loadEditorAsset();
    } catch (_) {
      await _handlePageFailure(
        hostGeneration,
        pageGeneration,
        'webview_initialization_failed',
      );
    }
  }

  void _onPageStarted(int hostGeneration, int pageGeneration) {
    if (!_currentPage(hostGeneration, pageGeneration)) return;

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

    _pageReady = false;
    _ready = false;
    _recovering = false;
    _retirePending('editor_page_unavailable');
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
    if (documentId.isEmpty ||
        documentId.length > 256 ||
        sessionId.isEmpty ||
        sessionId.length > 256) {
      throw ArgumentError('invalid_document_or_session_id');
    }
    if (utf8.encode(markdown).length >
        NoteEditorHostSecurity.maxDocumentBytes) {
      throw ArgumentError('document_too_large');
    }

    _documentGeneration++;
    _ready = false;
    _documentId = documentId;
    _sessionId = sessionId;
    _editorId = 'observant-$sessionId-$_documentGeneration';
    _markdown = markdown;
    _revision = 0;
    if (_pageReady || !_recovering) {
      _recoveryAttempts = 0;
    }
    _retirePending('editor_session_replaced');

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
    final payload = jsonEncode({
      'editorId': editorId,
      'document': _markdown,
      'revision': _revision,
      'presentation': _presentation.toJson(),
    });
    try {
      await driver.runJavaScript(
        'window.ObservantCodeMirror.initialize($payload);',
      );
    } catch (_) {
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
      _rejectBridgeMessage('bridge_message_too_large');
      return;
    }
    final messageBytes = utf8.encode(raw).length;
    if (messageBytes > NoteEditorHostSecurity.maxBridgeMessageBytes) {
      _rejectBridgeMessage('bridge_message_too_large');
      return;
    }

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
        // Messages from an older editor identity are stale, not a protocol
        // error. They must never mutate the current document mirror.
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
          _recovering = false;
          _recoveryAttempts = 0;
          _emit(NoteEditorHostEventType.ready, revision: _revision);
          break;

        case 'change':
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
          final changes = decoded['changes'];
          if (!_ready ||
              !NoteEditorHostSecurity.isSafeJavaScriptInteger(sequence) ||
              !NoteEditorHostSecurity.isSafeJavaScriptInteger(baseRevision) ||
              sequence != _revision + 1 ||
              baseRevision != _revision ||
              changes is! List ||
              changes.isEmpty ||
              changes.length > NoteEditorHostSecurity.maxChangesPerBatch) {
            throw const FormatException('invalid_change_batch');
          }

          final typedChanges = <NoteEditorDocumentChange>[];
          var previousEnd = 0;
          for (final item in changes) {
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

            final from = item['from'] as int;
            final to = item['to'] as int;
            final insert = item['insert'] as String;
            if (from < previousEnd || to < from || to > _markdown.length) {
              throw const FormatException(
                'change_range_invalid_or_overlapping',
              );
            }
            previousEnd = to;
            typedChanges.add(
              NoteEditorDocumentChange(from: from, to: to, insert: insert),
            );
          }

          // Validate every range against the same pre-transaction UTF-16
          // document before applying any item. Apply from right to left so
          // earlier offsets remain stable.
          var updatedMarkdown = _markdown;
          for (final change in typedChanges.reversed) {
            updatedMarkdown = updatedMarkdown.replaceRange(
              change.from,
              change.to,
              change.insert,
            );
          }
          if (utf8.encode(updatedMarkdown).length >
              NoteEditorHostSecurity.maxDocumentBytes) {
            throw const FormatException('updated_document_too_large');
          }

          _markdown = updatedMarkdown;
          _revision = sequence as int;
          _emit(
            NoteEditorHostEventType.documentChanged,
            revision: _revision,
            changes: typedChanges,
          );
          break;

        case 'selection':
          final rawAnchor = decoded['anchor'];
          final rawHead = decoded['head'];
          if (!NoteEditorHostSecurity.hasOnlyKeys(decoded, {
                'protocolVersion',
                'editorId',
                'type',
                'anchor',
                'head',
                'hasFocus',
              }) ||
              !_ready ||
              !NoteEditorHostSecurity.isSafeJavaScriptInteger(rawAnchor) ||
              !NoteEditorHostSecurity.isSafeJavaScriptInteger(rawHead) ||
              decoded['hasFocus'] is! bool) {
            throw const FormatException('invalid_selection_message');
          }
          final anchor = rawAnchor as int;
          final head = rawHead as int;
          if (anchor > _markdown.length || head > _markdown.length) {
            throw const FormatException('selection_out_of_bounds');
          }
          _emit(
            NoteEditorHostEventType.selectionChanged,
            payload: {
              'anchor': anchor,
              'head': head,
              'hasFocus': decoded['hasFocus'],
            },
          );
          break;

        case 'snapshot':
          final rawSequence = decoded['sequence'];
          final rawDocument = decoded['document'];
          final rawSelection = decoded['selection'];
          if (!NoteEditorHostSecurity.hasOnlyKeys(decoded, {
                'protocolVersion',
                'editorId',
                'type',
                'requestId',
                'sequence',
                'document',
                'selection',
              }) ||
              !_ready ||
              !NoteEditorHostSecurity.isSafeSnapshotRequestId(
                decoded['requestId'],
              ) ||
              !NoteEditorHostSecurity.isSafeJavaScriptInteger(rawSequence) ||
              rawDocument is! String ||
              rawSelection is! Map<String, dynamic> ||
              !NoteEditorHostSecurity.hasOnlyKeys(rawSelection, {
                'anchor',
                'head',
              })) {
            throw const FormatException('invalid_snapshot_message');
          }

          final sequence = rawSequence as int;
          final document = rawDocument;
          final rawAnchor = rawSelection['anchor'];
          final rawHead = rawSelection['head'];
          if (sequence < _revision ||
              utf8.encode(document).length >
                  NoteEditorHostSecurity.maxDocumentBytes ||
              !NoteEditorHostSecurity.isSafeJavaScriptInteger(rawAnchor) ||
              !NoteEditorHostSecurity.isSafeJavaScriptInteger(rawHead)) {
            throw const FormatException('invalid_snapshot_payload');
          }
          final anchor = rawAnchor as int;
          final head = rawHead as int;
          if (anchor > document.length || head > document.length) {
            throw const FormatException('snapshot_selection_out_of_bounds');
          }

          final requestId = decoded['requestId'] as String;
          final completer = _pending.remove(requestId);
          if (completer == null) return;
          final documentId = _documentId;
          final sessionId = _sessionId;
          if (documentId == null || sessionId == null) return;

          _revision = sequence;
          _markdown = document;
          completer.complete(
            NoteEditorSnapshot(
              documentId: documentId,
              sessionId: sessionId,
              revision: sequence,
              document: document,
            ),
          );
          _emit(NoteEditorHostEventType.snapshot, revision: sequence);
          break;

        case 'error':
          if (!NoteEditorHostSecurity.hasOnlyKeys(decoded, {
                'protocolVersion',
                'editorId',
                'type',
                'code',
              }) ||
              !NoteEditorHostSecurity.isSafeErrorCode(decoded['code'])) {
            throw const FormatException('invalid_editor_error');
          }
          _emit(
            NoteEditorHostEventType.error,
            errorCode: decoded['code'] as String,
          );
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
    } catch (_) {
      // Never include untrusted bridge data in diagnostics or UI messages.
      _rejectBridgeMessage('bridge_message_rejected');
    }
  }

  void _rejectBridgeMessage(String errorCode) {
    _emit(NoteEditorHostEventType.error, errorCode: errorCode);
  }

  @override
  Future<void> updatePresentation(
    NoteEditorPresentation presentation,
  ) async {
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
    required String markdown,
    required int selectionAnchor,
    required int selectionHead,
  }) async {
    _readyCheck();
    if (utf8.encode(markdown).length >
        NoteEditorHostSecurity.maxDocumentBytes) {
      throw ArgumentError('document_too_large');
    }
    if (selectionAnchor < 0 ||
        selectionHead < 0 ||
        selectionAnchor > markdown.length ||
        selectionHead > markdown.length) {
      throw RangeError('selection_out_of_bounds');
    }
    final payload = jsonEncode({
      'document': markdown,
      'selection': {'anchor': selectionAnchor, 'head': selectionHead},
    });
    await _runEditorScript(
      'window.ObservantCodeMirror.replaceDocument($payload);',
    );
  }

  @override
  Future<void> executeCommand(NoteEditorCommand command) async {
    _readyCheck();
    final method = switch (command) {
      NoteEditorCommand.selectAll => 'selectAll',
      NoteEditorCommand.focus => 'focusEditor',
      NoteEditorCommand.blur => 'blurEditor',
    };
    await _runEditorScript('window.ObservantCodeMirror.$method();');
  }

  Future<void> setFontSize(int value) async {
    _readyCheck();
    if (value < 14 || value > 32) {
      throw ArgumentError.value(value, 'value', 'must be between 14 and 32');
    }
    await _runEditorScript('window.ObservantCodeMirror.setFontSize($value);');
  }

  Future<void> _runEditorScript(String script) async {
    _readyCheck();
    final driver = _driver!;
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    try {
      await driver.runJavaScript(script);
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
    _snapshotCounter++;
    final requestId = 'host-snapshot-$_snapshotCounter';
    final completer = Completer<NoteEditorSnapshot>();
    final response = completer.future.timeout(timeout);
    _pending[requestId] = completer;
    final driver = _driver!;
    final hostGeneration = _generation;
    final pageGeneration = _pageGeneration;
    try {
      await driver.runJavaScript(
        'window.ObservantCodeMirror.requestSnapshot(${jsonEncode(requestId)});',
      );
      return await response;
    } catch (_) {
      unawaited(
        _handlePageFailure(
          hostGeneration,
          pageGeneration,
          'editor_snapshot_failed',
        ),
      );
      rethrow;
    } finally {
      _pending.remove(requestId);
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
    final documentId = _documentId;
    final sessionId = _sessionId;
    final driver = _driver;
    if (isReady && driver != null) {
      try {
        await driver.runJavaScript(
          'window.ObservantCodeMirror?.closeDocument();',
        );
      } catch (_) {
        // Closing the native surface must still retire this document session.
      }
    }

    _documentGeneration++;
    _ready = false;
    _documentId = null;
    _sessionId = null;
    _editorId = null;
    _markdown = '';
    _revision = 0;
    _retirePending('editor_session_closed');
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
    for (final completer in items) {
      if (!completer.isCompleted) {
        completer.completeError(StateError(reason));
      }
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
    _pageReady = false;
    _recovering = false;
    _retirePending('host_disposed');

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
    if (driver != null) await driver.dispose();
    await _events.close();
  }
}
