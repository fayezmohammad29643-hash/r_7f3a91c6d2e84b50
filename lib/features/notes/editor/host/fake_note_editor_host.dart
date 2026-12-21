import 'dart:async';

import 'package:flutter/widgets.dart';

import 'note_editor_host.dart';

/// Deterministic in-memory host for widget and state-machine tests.
class FakeNoteEditorHost implements NoteEditorHost {
  final _events = StreamController<NoteEditorHostEvent>.broadcast(sync: true);
  bool _initialized = false, _disposed = false, _ready = false;
  String? _documentId, _sessionId;
  String _markdown = '';
  int _revision = 0;
  final commands = <NoteEditorCommand>[];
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
    _initialized = true;
    _emit(NoteEditorHostEventType.ready);
  }

  @override
  Future<void> openDocument({
    required String documentId,
    required String sessionId,
    required String markdown,
  }) async {
    _check();
    if (!_initialized) throw StateError('host_not_initialized');
    if (documentId.isEmpty || sessionId.isEmpty)
      throw ArgumentError('document_and_session_ids_required');
    _documentId = documentId;
    _sessionId = sessionId;
    _markdown = markdown;
    _revision = 0;
    _ready = true;
    _emit(NoteEditorHostEventType.ready);
  }

  void emitDocumentChange(String markdown) {
    _readyCheck();
    _markdown = markdown;
    _revision++;
    _emit(
      NoteEditorHostEventType.documentChanged,
      revision: _revision,
      payload: {'document': markdown},
    );
  }

  @override
  Future<void> closeDocument() async {
    _check();
    final d = _documentId, s = _sessionId;
    _ready = false;
    _documentId = null;
    _sessionId = null;
    _markdown = '';
    _revision = 0;
    _events.add(
      NoteEditorHostEvent(
        type: NoteEditorHostEventType.terminated,
        documentId: d,
        sessionId: s,
      ),
    );
  }

  @override
  Future<void> executeCommand(
    NoteEditorCommand command, {
    int? fontSize,
  }) async {
    _readyCheck();
    commands.add(command);
  }

  @override
  Future<NoteEditorSnapshot> requestSnapshot({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    _readyCheck();
    return NoteEditorSnapshot(
      documentId: _documentId!,
      sessionId: _sessionId!,
      revision: _revision,
      document: _markdown,
    );
  }

  @override
  Widget buildSurface() => Center(
    child: Text(
      isReady ? 'Fake editor ready' : 'Fake editor idle',
      key: const ValueKey('fake-note-editor-surface'),
    ),
  );
  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _ready = false;
    await _events.close();
  }

  void _emit(
    NoteEditorHostEventType t, {
    int? revision,
    Map<String, Object?>? payload,
  }) => _events.add(
    NoteEditorHostEvent(
      type: t,
      documentId: _documentId,
      sessionId: _sessionId,
      revision: revision,
      payload: payload,
    ),
  );
  void _readyCheck() {
    _check();
    if (!isReady) throw StateError('editor_not_ready');
  }

  void _check() {
    if (_disposed) throw StateError('host_disposed');
  }
}
