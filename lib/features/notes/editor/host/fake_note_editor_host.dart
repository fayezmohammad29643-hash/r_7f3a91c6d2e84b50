import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'note_editor_host.dart';
import 'note_editor_attachment_descriptor.dart';
import 'note_editor_host_security.dart';
import 'note_editor_presentation.dart';

bool _isWellFormedFakeUtf16(String value) {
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

bool _isSafeFakeSelectionBoundary(String value, int offset) =>
    offset >= 0 &&
    offset <= value.length &&
    !(offset > 0 &&
        offset < value.length &&
        value.codeUnitAt(offset - 1) >= 0xd800 &&
        value.codeUnitAt(offset - 1) <= 0xdbff &&
        value.codeUnitAt(offset) >= 0xdc00 &&
        value.codeUnitAt(offset) <= 0xdfff);

void _validateFakeMarkdown(String markdown) {
  if (!_isWellFormedFakeUtf16(markdown)) {
    throw ArgumentError('malformed_utf16');
  }
  if (utf8.encode(markdown).length > NoteEditorHostSecurity.maxDocumentBytes) {
    throw ArgumentError('document_too_large');
  }
}

/// Deterministic in-memory host for widget and state-machine tests.
class FakeNoteEditorHost implements NoteEditorHost {
  final _events = StreamController<NoteEditorHostEvent>.broadcast(sync: true);
  bool _initialized = false, _disposed = false, _ready = false;
  bool _readOnly = false;
  bool _isComposing = false;
  String? _documentId, _sessionId;
  String _markdown = '';
  final List<String> _undoHistory = <String>[];
  final List<String> _redoHistory = <String>[];
  int _revision = 0;
  int _selectionAnchor = 0, _selectionHead = 0;
  bool _hasFocus = false;
  int snapshotRequests = 0, replaceDocumentRequests = 0, resumeChecks = 0;
  int presentationUpdates = 0;
  NoteEditorPresentation _presentation = NoteEditorPresentation.defaults;
  final commands = <NoteEditorCommand>[];
  final toolbarCommands = <NoteEditorToolbarCommand>[];

  String get currentMarkdown => _markdown;
  NoteEditorPresentation get currentPresentation => _presentation;
  bool get currentReadOnly => _readOnly;
  bool get currentHasFocus => _hasFocus;
  int get currentSelectionAnchor => _selectionAnchor;
  int get currentSelectionHead => _selectionHead;

  @override
  bool get isReadOnly => _readOnly;

  @override
  bool get isComposing => _isComposing;

  @override
  bool get isReady => _ready && !_disposed;

  @override
  String? get activeDocumentId => _documentId;

  @override
  String? get activeSessionId => _sessionId;

  @override
  NoteEditorSnapshot? get acceptedSnapshot {
    if (_disposed || _documentId == null || _sessionId == null) return null;
    return NoteEditorSnapshot(
      documentId: _documentId!,
      sessionId: _sessionId!,
      revision: _revision,
      document: _markdown,
    );
  }

  @override
  Stream<NoteEditorHostEvent> get events => _events.stream;

  @override
  Future<void> initialize() async {
    _check();
    _initialized = true;
    emitSurfaceChanged();
    // The WebView may be initialized while no document is open. Do not emit
    // "ready" here: ready is reserved for an initialized document session.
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
    _validateFakeMarkdown(markdown);

    _documentId = documentId;
    _sessionId = sessionId;
    _isComposing = false;
    _markdown = markdown;
    _undoHistory.clear();
    _redoHistory.clear();
    _revision = 0;
    _readOnly = false;
    _selectionAnchor = markdown.length;
    _selectionHead = markdown.length;
    _ready = true;
    _emit(NoteEditorHostEventType.ready, revision: _revision);
    emitSelectionChange(_selectionAnchor, _selectionHead, hasFocus: false);
  }

  void simulatePageFailure(String errorCode) {
    _ready = false;
    _isComposing = false;
    _emit(NoteEditorHostEventType.error, errorCode: errorCode);
  }

  /// Models the native IME pre-edit state for deterministic Host tests.
  void setCompositionActiveForTesting(bool active) {
    _readyCheck();
    _isComposing = active;
  }

  /// Simulates the start of renderer/page recovery for screen-level tests.
  void simulateRecoveryStart() {
    _ready = false;
    _isComposing = false;
    _emit(NoteEditorHostEventType.recovering, revision: _revision);
  }

  /// Completes a simulated recovery using the last accepted in-memory mirror.
  void simulateRecoveryComplete() {
    _ready = true;
    _emit(NoteEditorHostEventType.ready, revision: _revision);
  }

  /// Simulates a renderer becoming unavailable before its recovery finishes.
  void setReadyForTesting(bool ready) {
    _check();
    _ready = ready;
  }

  /// Signals that the host surface must be mounted/replaced independently
  /// of whether a document session has become ready.
  void emitSurfaceChanged() {
    if (_disposed || _events.isClosed) return;
    _events.add(
      const NoteEditorHostEvent(type: NoteEditorHostEventType.surfaceChanged),
    );
  }

  void emitDocumentChange(String markdown) {
    _readyCheck();
    if (_readOnly) throw StateError('editor_read_only');
    _validateFakeMarkdown(markdown);
    if (markdown != _markdown &&
        _revision >= NoteEditorHostSecurity.maxSafeJavaScriptInteger) {
      throw StateError('editor_revision_exhausted');
    }
    _applyDocumentChange(markdown);
  }

  void _applyDocumentChange(String markdown, {bool recordHistory = true}) {
    if (_markdown == markdown) return;
    if (recordHistory) {
      _undoHistory.add(_markdown);
      _redoHistory.clear();
    }
    final previousLength = _markdown.length;
    _markdown = markdown;
    _revision++;
    _selectionAnchor = _selectionAnchor.clamp(0, markdown.length).toInt();
    _selectionHead = _selectionHead.clamp(0, markdown.length).toInt();
    _emit(
      NoteEditorHostEventType.documentChanged,
      revision: _revision,
      changes: [
        NoteEditorDocumentChange(from: 0, to: previousLength, insert: markdown),
      ],
    );
  }

  void emitSelectionChange(int anchor, int head, {required bool hasFocus}) {
    _readyCheck();
    if (!_isSafeFakeSelectionBoundary(_markdown, anchor) ||
        !_isSafeFakeSelectionBoundary(_markdown, head)) {
      throw RangeError('selection_out_of_bounds_or_surrogate_split');
    }
    _selectionAnchor = anchor;
    _selectionHead = head;
    _hasFocus = hasFocus;
    _emit(
      NoteEditorHostEventType.selectionChanged,
      revision: _revision,
      payload: {'anchor': anchor, 'head': head, 'hasFocus': hasFocus},
    );
  }

  void setDocumentWithoutEvent(String markdown) {
    _readyCheck();
    _validateFakeMarkdown(markdown);
    _markdown = markdown;
  }

  @override
  @override
  Future<bool> respondToAttachmentRequest({
    required String requestId,
    required NoteEditorAttachmentDescriptor result,
  }) async {
    _check();
    return isReady &&
        NoteEditorHostSecurity.isSafeAttachmentRequestId(requestId);
  }

  @override
  Future<void> closeDocument() async {
    _check();
    if (_isComposing) throw StateError('editor_composition_active');
    final d = _documentId, s = _sessionId;
    _isComposing = false;
    _ready = false;
    _readOnly = false;
    _documentId = null;
    _sessionId = null;
    _markdown = '';
    _undoHistory.clear();
    _redoHistory.clear();
    _revision = 0;
    _selectionAnchor = 0;
    _selectionHead = 0;
    _events.add(
      NoteEditorHostEvent(
        type: NoteEditorHostEventType.terminated,
        documentId: d,
        sessionId: s,
      ),
    );
  }

  @override
  Future<void> updatePresentation(NoteEditorPresentation presentation) async {
    _check();
    if (!presentation.isValid) {
      throw ArgumentError.value(presentation, 'presentation');
    }
    _presentation = presentation;
    presentationUpdates++;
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
    if (expectedRevision != _revision) {
      throw StateError('stale_editor_revision');
    }
    if (_isComposing) throw StateError('editor_composition_active');
    _validateFakeMarkdown(markdown);
    if (!_isSafeFakeSelectionBoundary(markdown, selectionAnchor) ||
        !_isSafeFakeSelectionBoundary(markdown, selectionHead)) {
      throw RangeError('selection_out_of_bounds_or_surrogate_split');
    }
    if (markdown != _markdown &&
        _revision >= NoteEditorHostSecurity.maxSafeJavaScriptInteger) {
      throw StateError('editor_revision_exhausted');
    }
    replaceDocumentRequests++;
    _applyDocumentChange(markdown);
    _selectionAnchor = selectionAnchor;
    _selectionHead = selectionHead;
    emitSelectionChange(selectionAnchor, selectionHead, hasFocus: true);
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
    if (_isComposing) throw StateError('editor_composition_active');
    if (expectedRevision != _revision) {
      throw StateError('stale_editor_revision');
    }
    if (_readOnly) throw StateError('editor_read_only');
    toolbarCommands.add(command);
    final from = _selectionAnchor < _selectionHead
        ? _selectionAnchor
        : _selectionHead;
    final to = _selectionAnchor < _selectionHead
        ? _selectionHead
        : _selectionAnchor;
    final selected = _markdown.substring(from, to);
    var next = _markdown;
    var anchor = from;
    var head = from;
    switch (command) {
      case NoteEditorToolbarCommand.bold:
      case NoteEditorToolbarCommand.italic:
      case NoteEditorToolbarCommand.code:
      case NoteEditorToolbarCommand.link:
        final prefix = switch (command) {
          NoteEditorToolbarCommand.bold => '**',
          NoteEditorToolbarCommand.italic => '*',
          NoteEditorToolbarCommand.code => '~~~\n',
          NoteEditorToolbarCommand.link => '[',
          _ => '',
        };
        final suffix = switch (command) {
          NoteEditorToolbarCommand.bold => '**',
          NoteEditorToolbarCommand.italic => '*',
          NoteEditorToolbarCommand.code => '\n~~~',
          NoteEditorToolbarCommand.link => '](https://example.com)',
          _ => '',
        };
        final inner = selected.isEmpty
            ? (command == NoteEditorToolbarCommand.link
                  ? 'Link text'
                  : command == NoteEditorToolbarCommand.code
                  ? 'code'
                  : command == NoteEditorToolbarCommand.bold
                  ? 'bold text'
                  : 'italic text')
            : selected;
        next = _markdown.replaceRange(from, to, '$prefix$inner$suffix');
        if (selected.isEmpty) {
          anchor = from + prefix.length;
          head = anchor + inner.length;
        } else {
          anchor = from + prefix.length;
          head = anchor + inner.length;
        }
      case NoteEditorToolbarCommand.heading:
      case NoteEditorToolbarCommand.bulletList:
      case NoteEditorToolbarCommand.numberedList:
      case NoteEditorToolbarCommand.checklist:
      case NoteEditorToolbarCommand.quote:
        final prefix = switch (command) {
          NoteEditorToolbarCommand.heading => '## ',
          NoteEditorToolbarCommand.bulletList => '- ',
          NoteEditorToolbarCommand.numberedList => '1. ',
          NoteEditorToolbarCommand.checklist => '- [ ] ',
          NoteEditorToolbarCommand.quote => '> ',
          _ => '',
        };
        final lineStart = from == 0
            ? 0
            : _markdown.lastIndexOf('\n', from - 1) + 1;
        final endsAtNextLineStart =
            to > from && to > 0 && _markdown.codeUnitAt(to - 1) == 10;
        final lineEnd = endsAtNextLineStart
            ? to - 1
            : _markdown.indexOf('\n', to);
        final end = lineEnd < 0 ? _markdown.length : lineEnd;
        final block = _markdown.substring(lineStart, end);
        final lines = block.split('\n');
        final transformed = lines.map((line) => '$prefix$line').join('\n');
        next = _markdown.replaceRange(lineStart, end, transformed);
        anchor = from + prefix.length;
        head = to + prefix.length * lines.length;
    }
    _validateFakeMarkdown(next);
    if (next != _markdown) {
      _applyDocumentChange(next);
    }
    _selectionAnchor = anchor;
    _selectionHead = head;
    emitSelectionChange(anchor, head, hasFocus: true);
  }

  @override
  Future<bool> findInDocument({
    required String query,
    required int expectedRevision,
    bool backwards = false,
  }) async {
    _readyCheck();
    if (_isComposing) throw StateError('editor_composition_active');
    if (expectedRevision != _revision)
      throw StateError('stale_editor_revision');
    if (query.isEmpty) return false;
    final matches = RegExp(
      RegExp.escape(query),
      caseSensitive: false,
    ).allMatches(_markdown).toList(growable: false);
    if (matches.isEmpty) return false;
    final match = backwards
        ? matches.reversed.firstWhere(
            (item) => item.end <= _selectionAnchor,
            orElse: () => matches.last,
          )
        : matches.firstWhere(
            (item) => item.start >= _selectionHead,
            orElse: () => matches.first,
          );
    _selectionAnchor = match.start;
    _selectionHead = match.end;
    emitSelectionChange(match.start, match.end, hasFocus: true);
    return true;
  }

  @override
  Future<bool> replaceNextInDocument({
    required String query,
    required String replacement,
    required int expectedRevision,
  }) async {
    _readyCheck();
    if (_isComposing) throw StateError('editor_composition_active');
    if (_readOnly) throw StateError('editor_read_only');
    if (expectedRevision != _revision)
      throw StateError('stale_editor_revision');
    if (query.isEmpty) return false;
    final matches = RegExp(
      RegExp.escape(query),
      caseSensitive: false,
    ).allMatches(_markdown).toList(growable: false);
    if (matches.isEmpty) return false;
    final selectionStart = _selectionAnchor < _selectionHead
        ? _selectionAnchor
        : _selectionHead;
    final match = matches.firstWhere(
      (item) => item.start >= selectionStart,
      orElse: () => matches.first,
    );
    if (_revision >= NoteEditorHostSecurity.maxSafeJavaScriptInteger) {
      throw StateError('editor_revision_exhausted');
    }
    final next = _markdown.replaceRange(match.start, match.end, replacement);
    _validateFakeMarkdown(next);
    _applyDocumentChange(next);
    final caret = match.start + replacement.length;
    final nextMatches = RegExp(
      RegExp.escape(query),
      caseSensitive: false,
    ).allMatches(next).toList(growable: false);
    final nextMatch = nextMatches.firstWhere(
      (item) => item.start >= caret,
      orElse: () => nextMatches.isEmpty ? match : nextMatches.first,
    );
    _selectionAnchor = nextMatches.isEmpty ? caret : nextMatch.start;
    _selectionHead = nextMatches.isEmpty ? caret : nextMatch.end;
    emitSelectionChange(_selectionAnchor, _selectionHead, hasFocus: true);
    return true;
  }

  @override
  Future<int> replaceAllInDocument({
    required String query,
    required String replacement,
    required int expectedRevision,
  }) async {
    _readyCheck();
    if (_isComposing) throw StateError('editor_composition_active');
    if (_readOnly) throw StateError('editor_read_only');
    if (expectedRevision != _revision)
      throw StateError('stale_editor_revision');
    if (query.isEmpty) return 0;
    final pattern = RegExp(RegExp.escape(query), caseSensitive: false);
    final matches = pattern.allMatches(_markdown).toList(growable: false);
    if (matches.isEmpty) return 0;
    if (_revision >= NoteEditorHostSecurity.maxSafeJavaScriptInteger) {
      throw StateError('editor_revision_exhausted');
    }
    final buffer = StringBuffer();
    var cursor = 0;
    var caret = 0;
    for (final match in matches) {
      buffer
        ..write(_markdown.substring(cursor, match.start))
        ..write(replacement);
      caret = buffer.length;
      cursor = match.end;
    }
    buffer.write(_markdown.substring(cursor));
    final next = buffer.toString();
    _validateFakeMarkdown(next);
    _applyDocumentChange(next);
    _selectionAnchor = caret;
    _selectionHead = caret;
    emitSelectionChange(caret, caret, hasFocus: true);
    return matches.length;
  }

  @override
  Future<void> goToSourceRange({
    required int from,
    required int to,
    required int expectedRevision,
  }) async {
    _readyCheck();
    if (_isComposing) throw StateError('editor_composition_active');
    if (expectedRevision != _revision)
      throw StateError('stale_editor_revision');
    if (from < 0 ||
        to <= from ||
        to > _markdown.length ||
        !_isSafeFakeSelectionBoundary(_markdown, from) ||
        !_isSafeFakeSelectionBoundary(_markdown, to)) {
      throw RangeError('invalid_source_range');
    }
    _selectionAnchor = from;
    _selectionHead = to;
    emitSelectionChange(from, to, hasFocus: true);
  }

  @override
  Future<NoteEditorCommandResult> executeCommand(
    NoteEditorCommand command,
  ) async {
    _readyCheck();
    if (_isComposing &&
        (command == NoteEditorCommand.selectAll ||
            command == NoteEditorCommand.undo ||
            command == NoteEditorCommand.redo)) {
      throw StateError('editor_composition_active');
    }
    commands.add(command);
    final isHistoryCommand =
        command == NoteEditorCommand.undo || command == NoteEditorCommand.redo;
    var applied = true;
    switch (command) {
      case NoteEditorCommand.selectAll:
        _selectionAnchor = 0;
        _selectionHead = _markdown.length;
        emitSelectionChange(0, _markdown.length, hasFocus: true);
      case NoteEditorCommand.undo:
        if (_undoHistory.isNotEmpty) {
          _redoHistory.add(_markdown);
          final previous = _undoHistory.removeLast();
          _applyDocumentChange(previous, recordHistory: false);
        } else {
          applied = false;
        }
      case NoteEditorCommand.redo:
        if (_redoHistory.isNotEmpty) {
          _undoHistory.add(_markdown);
          final next = _redoHistory.removeLast();
          _applyDocumentChange(next, recordHistory: false);
        } else {
          applied = false;
        }
      case NoteEditorCommand.focus:
        emitSelectionChange(_selectionAnchor, _selectionHead, hasFocus: true);
      case NoteEditorCommand.blur:
        // A native blur finalizes the active IME pre-edit session in the
        // production WebView host. Mirror that lifecycle in the deterministic
        // test host so close/flush tests exercise the same ordering.
        _isComposing = false;
        emitSelectionChange(_selectionAnchor, _selectionHead, hasFocus: false);
    }
    return NoteEditorCommandResult(
      applied: applied,
      synchronization: isHistoryCommand && applied
          ? NoteEditorCommandSynchronization.complete
          : NoteEditorCommandSynchronization.notRequired,
      documentId: _documentId!,
      sessionId: _sessionId!,
      commandRevision: _revision,
      mirroredRevision: _revision,
    );
  }

  @override
  Future<void> setReadOnly({required bool readOnly}) async {
    _readyCheck();
    if (_isComposing) throw StateError('editor_composition_active');
    _readOnly = readOnly;
  }

  @override
  Future<NoteEditorSnapshot> requestSnapshot({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    _readyCheck();
    if (_isComposing) throw StateError('editor_composition_active');
    snapshotRequests++;
    return NoteEditorSnapshot(
      documentId: _documentId!,
      sessionId: _sessionId!,
      revision: _revision,
      document: _markdown,
    );
  }

  @override
  Future<void> handleAppResume() async {
    _check();
    resumeChecks++;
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
    _readOnly = false;
    _isComposing = false;
    // Closing a broadcast controller can wait for listeners to drain. The
    // Fake Host must not hold WidgetTest/FakeAsync teardown open; _disposed
    // already prevents any further event emission.
    unawaited(_events.close());
  }

  void _emit(
    NoteEditorHostEventType t, {
    int? revision,
    String? errorCode,
    Map<String, Object?>? payload,
    List<NoteEditorDocumentChange>? changes,
  }) => _events.add(
    NoteEditorHostEvent(
      type: t,
      documentId: _documentId,
      sessionId: _sessionId,
      revision: revision,
      errorCode: errorCode,
      payload: payload,
      changes: changes,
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
