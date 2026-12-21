import 'package:flutter/widgets.dart';

enum NoteEditorHostEventType {
  ready,
  documentChanged,
  selectionChanged,
  snapshot,
  error,
  terminated,
}

enum NoteEditorCommand { selectAll, focus, blur }

class NoteEditorSnapshot {
  const NoteEditorSnapshot({
    required this.documentId,
    required this.sessionId,
    required this.revision,
    required this.document,
  });
  final String documentId, sessionId, document;
  final int revision;
}

class NoteEditorHostEvent {
  const NoteEditorHostEvent({
    required this.type,
    this.documentId,
    this.sessionId,
    this.revision,
    this.payload,
    this.errorCode,
  });
  final NoteEditorHostEventType type;
  final String? documentId, sessionId, errorCode;
  final int? revision;
  final Map<String, Object?>? payload;
}

/// Narrow boundary; platform controllers and generic native execution stay private.
abstract interface class NoteEditorHost {
  bool get isReady;
  String? get activeDocumentId;
  String? get activeSessionId;
  Stream<NoteEditorHostEvent> get events;
  Future<void> initialize();
  Future<void> openDocument({
    required String documentId,
    required String sessionId,
    required String markdown,
  });
  Future<void> closeDocument();
  Future<void> executeCommand(NoteEditorCommand command, {int? fontSize});
  Future<NoteEditorSnapshot> requestSnapshot({
    Duration timeout = const Duration(seconds: 5),
  });
  Future<void> dispose();
  Widget buildSurface();
}
