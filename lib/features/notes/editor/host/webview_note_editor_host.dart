import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'note_editor_asset_manifest.dart';
import 'note_editor_host.dart';
import 'note_editor_host_security.dart';

/// Local-asset production host. WebViewController is never exposed.
class WebViewNoteEditorHost implements NoteEditorHost {
  WebViewNoteEditorHost()
    : _controller = WebViewController(),
      _events = StreamController<NoteEditorHostEvent>.broadcast(sync: true);

  final WebViewController _controller;
  final StreamController<NoteEditorHostEvent> _events;
  final Map<String, Completer<NoteEditorSnapshot>> _pending = {};
  bool _initialized = false,
      _pageReady = false,
      _ready = false,
      _disposed = false;
  int _generation = 0,
      _documentGeneration = 0,
      _snapshotCounter = 0,
      _revision = 0;
  String? _documentId, _sessionId, _editorId;
  String _markdown = '';

  @override
  bool get isReady => _ready && !_disposed;

  @override
  String? get activeDocumentId => _documentId;

  @override
  String? get activeSessionId => _sessionId;

  @override
  Stream<NoteEditorHostEvent> get events => _events.stream;

  @override
  Future<void> initialize() async {
    _check();
    if (_initialized) return;
    _initialized = true;
    final generation = _generation;
    try {
      await NoteEditorAssetManifest.verify(rootBundle);
    } catch (_) {
      if (_current(generation)) {
        _emit(
          NoteEditorHostEventType.error,
          errorCode: 'local_asset_manifest_invalid',
        );
      }
      return;
    }
    if (!_current(generation)) return;
    try {
      await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!_current(generation)) return;
      await _controller.setBackgroundColor(const Color(0x00000000));
      if (!_current(generation)) return;
      await _controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (r) =>
              NoteEditorHostSecurity.allowsNavigation(r.url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onWebResourceError: (e) {
            if (_current(generation)) {
              _emit(
                NoteEditorHostEventType.error,
                errorCode: 'local_asset_load_failed',
                payload: {
                  'errorCode': e.errorCode,
                  'description': e.description,
                },
              );
            }
          },
        ),
      );
      if (!_current(generation)) return;
      await _controller.addJavaScriptChannel(
        'ObservantBridge',
        onMessageReceived: (m) => _onMessage(m.message, generation),
      );
      if (!_current(generation)) return;
      // onPageFinished is not editorReady; only the JS ready/initialized messages are.
      await _controller.loadFlutterAsset(
        'assets/notes_editor/codemirror6/index.html',
      );
    } catch (_) {
      if (_current(generation)) {
        _emit(
          NoteEditorHostEventType.error,
          errorCode: 'webview_initialization_failed',
        );
      }
    }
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
    _retirePending();
    if (_pageReady) await _sendInitialize();
  }

  Future<void> _sendInitialize() async {
    final id = _editorId;
    if (!_pageReady || id == null || _documentId == null) return;
    final payload = jsonEncode({
      'editorId': id,
      'document': _markdown,
      'revision': _revision,
    });
    try {
      await _controller.runJavaScript(
        'window.ObservantCodeMirror.initialize($payload);',
      );
    } catch (_) {
      _ready = false;
      _emit(
        NoteEditorHostEventType.error,
        errorCode: 'editor_initialize_failed',
      );
    }
  }

  void _onMessage(String raw, int generation) {
    if (!_current(generation)) return;
    if (utf8.encode(raw).length >
        NoteEditorHostSecurity.maxBridgeMessageBytes) {
      _emit(
        NoteEditorHostEventType.error,
        errorCode: 'bridge_message_too_large',
      );
      return;
    }
    try {
      final data = jsonDecode(raw);
      if (data is! Map<String, dynamic> ||
          data['protocolVersion'] != 1 ||
          !NoteEditorHostSecurity.isAllowedMessageType(
            data['type'] as String?,
          )) {
        throw const FormatException('invalid_bridge_envelope');
      }
      final type = data['type'] as String;
      if (type == 'ready') {
        _pageReady = true;
        if (_documentId != null) unawaited(_sendInitialize());
        return;
      }
      if (data['editorId'] != _editorId || _editorId == null) {
        return; // stale document/session event
      }
      switch (type) {
        case 'initialized':
          if (data['sequence'] is! int || data['sequence'] != _revision) {
            throw const FormatException('invalid_initialized_revision');
          }
          _ready = true;
          _emit(NoteEditorHostEventType.ready, revision: _revision);
          break;
        case 'change':
          final seq = data['sequence'],
              base = data['baseRevision'],
              changes = data['changes'];
          if (seq is! int ||
              base is! int ||
              seq != _revision + 1 ||
              base != _revision ||
              changes is! List ||
              changes.isEmpty ||
              changes.length > NoteEditorHostSecurity.maxChangesPerBatch) {
            throw const FormatException('invalid_change_batch');
          }
          for (final item in changes) {
            if (item is! Map<String, dynamic> ||
                item['from'] is! int ||
                item['to'] is! int ||
                item['insert'] is! String) {
              throw const FormatException('invalid_change_item');
            }
          }
          final typedChanges = changes
              .map(
                (item) => NoteEditorDocumentChange(
                  from: item['from'] as int,
                  to: item['to'] as int,
                  insert: item['insert'] as String,
                ),
              )
              .toList(growable: false);
          for (final change in typedChanges.reversed) {
            if (change.from < 0 ||
                change.to < change.from ||
                change.to > _markdown.length) {
              throw const FormatException('change_out_of_bounds');
            }
            _markdown = _markdown.replaceRange(
              change.from,
              change.to,
              change.insert,
            );
          }
          _revision = seq;
          _emit(
            NoteEditorHostEventType.documentChanged,
            revision: _revision,
            changes: typedChanges,
          );
          break;
        case 'selection':
          if (data['anchor'] is! int ||
              data['head'] is! int ||
              data['hasFocus'] is! bool) {
            throw const FormatException('invalid_selection');
          }
          _emit(
            NoteEditorHostEventType.selectionChanged,
            payload: {
              'anchor': data['anchor'],
              'head': data['head'],
              'hasFocus': data['hasFocus'],
            },
          );
          break;
        case 'snapshot':
          final id = data['requestId'],
              seq = data['sequence'],
              doc = data['document'];
          if (id is! String ||
              seq is! int ||
              doc is! String ||
              seq < _revision ||
              utf8.encode(doc).length >
                  NoteEditorHostSecurity.maxDocumentBytes) {
            throw const FormatException('invalid_snapshot');
          }
          final completer = _pending.remove(id);
          if (completer == null) return;
          _revision = seq;
          _markdown = doc;
          completer.complete(
            NoteEditorSnapshot(
              documentId: _documentId!,
              sessionId: _sessionId!,
              revision: seq,
              document: doc,
            ),
          );
          _emit(NoteEditorHostEventType.snapshot, revision: seq);
          break;
        case 'error':
          _emit(
            NoteEditorHostEventType.error,
            errorCode: (data['code'] as String?) ?? 'javascript_error',
          );
          break;
        case 'heartbeat':
          break;
        default:
          throw const FormatException('unsupported_message_type');
      }
    } catch (_) {
      _emit(
        NoteEditorHostEventType.error,
        errorCode: 'bridge_message_rejected',
      );
    }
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
    await _controller.runJavaScript(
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
    await _controller.runJavaScript('window.ObservantCodeMirror.$method();');
  }

  Future<void> setFontSize(int value) async {
    _readyCheck();
    if (value < 14 || value > 32) {
      throw ArgumentError.value(value, 'value', 'must be between 14 and 32');
    }
    await _controller.runJavaScript(
      'window.ObservantCodeMirror.setFontSize($value);',
    );
  }

  @override
  Future<NoteEditorSnapshot> requestSnapshot({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    _readyCheck();
    _snapshotCounter++;
    final id = 'host-snapshot-$_snapshotCounter';
    final completer = Completer<NoteEditorSnapshot>();
    _pending[id] = completer;
    try {
      await _controller.runJavaScript(
        'window.ObservantCodeMirror.requestSnapshot(' + jsonEncode(id) + ');',
      );
      return await completer.future.timeout(timeout);
    } finally {
      _pending.remove(id);
    }
  }

  @override
  Future<void> closeDocument() async {
    _check();
    final d = _documentId, s = _sessionId;
    _documentGeneration++;
    _ready = false;
    _documentId = null;
    _sessionId = null;
    _editorId = null;
    _markdown = '';
    _revision = 0;
    _retirePending();
    _events.add(
      NoteEditorHostEvent(
        type: NoteEditorHostEventType.terminated,
        documentId: d,
        sessionId: s,
      ),
    );
  }

  void _retirePending() {
    final items = _pending.values.toList();
    _pending.clear();
    for (final c in items) {
      if (!c.isCompleted)
        c.completeError(StateError('editor_session_replaced'));
    }
  }

  bool _current(int generation) => !_disposed && generation == _generation;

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
  Widget buildSurface() => WebViewWidget(controller: _controller);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _generation++;
    _disposed = true;
    _ready = false;
    _retirePending();
    _events.add(
      NoteEditorHostEvent(
        type: NoteEditorHostEventType.terminated,
        documentId: _documentId,
        sessionId: _sessionId,
      ),
    );
    await _events.close();
  }
}
