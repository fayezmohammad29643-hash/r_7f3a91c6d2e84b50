import 'package:flutter/widgets.dart';

import 'note_editor_presentation.dart';
import 'note_editor_attachment_descriptor.dart';

enum NoteEditorHostEventType {
  ready,
  attachmentRequested,
  documentChanged,
  selectionChanged,
  snapshot,
  error,
  terminated,
  recovering,
  surfaceChanged,
}

enum NoteEditorCommand { selectAll, focus, blur, undo, redo }

/// Whether a document-changing command has been reflected in the Host mirror.
///
/// [notRequired] is used for no-op history commands and commands that only
/// affect selection/focus. [complete] means the accepted in-memory Host mirror
/// includes the command's revision; it does not mean Repository persistence
/// has completed. [incomplete] means the command was applied in the editor,
/// but the Host could not confirm the corresponding mirror revision.
enum NoteEditorCommandSynchronization {
  notRequired,
  complete,
  incomplete,
}

/// Result of a Host command, deliberately separating execution from sync.
class NoteEditorCommandResult {
  const NoteEditorCommandResult({
    required this.applied,
    required this.synchronization,
    required this.documentId,
    required this.sessionId,
    required this.commandRevision,
    required this.mirroredRevision,
  });

  final bool applied;
  final NoteEditorCommandSynchronization synchronization;
  final String documentId;
  final String sessionId;

  /// Revision produced by the command (or the base revision for a no-op).
  final int commandRevision;

  /// Last Host-accepted mirror revision for the original document/session.
  final int mirroredRevision;

  bool get isSynchronized =>
      synchronization != NoteEditorCommandSynchronization.incomplete;
}

enum NoteEditorToolbarCommand {
  bold,
  italic,
  heading,
  bulletList,
  numberedList,
  checklist,
  quote,
  code,
  link,
}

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

class NoteEditorDocumentChange {
  const NoteEditorDocumentChange({
    required this.from,
    required this.to,
    required this.insert,
  });

  final int from;
  final int to;
  final String insert;
}

class NoteEditorHostEvent {
  const NoteEditorHostEvent({
    required this.type,
    this.documentId,
    this.sessionId,
    this.revision,
    this.payload,
    this.errorCode,
    this.changes,
  });

  final NoteEditorHostEventType type;
  final String? documentId, sessionId, errorCode;
  final int? revision;
  final Map<String, Object?>? payload;
  final List<NoteEditorDocumentChange>? changes;
}

/// Narrow boundary; platform controllers and generic native execution stay private.
///
/// `ready` means that the requested document is initialized in the editor,
/// not merely that the host surface or WebView has been created.
abstract interface class NoteEditorHost {
  bool get isReady;
  bool get isReadOnly;

  /// True while the platform/CodeMirror IME pre-edit range is unsettled.
  bool get isComposing;
  String? get activeDocumentId;
  String? get activeSessionId;

  /// Synchronous, last fully accepted in-memory Markdown mirror for this
  /// active session. This is not a Repository save or a live WebView request.
  /// Returns null when no document mirror is currently available.
  NoteEditorSnapshot? get acceptedSnapshot;

  Stream<NoteEditorHostEvent> get events;

  /// Prepares the host surface. This does not imply that a document is ready.
  Future<void> initialize();

  /// Opens one document. Implementations emit [NoteEditorHostEventType.ready]
  /// only after the editor confirms that the document has been initialized.
  Future<void> openDocument({
    required String documentId,
    required String sessionId,
    required String markdown,
  });

  /// Completes one renderer attachment lookup with display-only metadata.
  /// Implementations reject responses from retired sessions or revisions.
  Future<bool> respondToAttachmentRequest({
    required String requestId,
    required NoteEditorAttachmentDescriptor result,
  });

  Future<void> closeDocument();

  /// Applies theme, locale, text-scale and viewport metrics without replacing
  /// the active document, selection, focus or editor session.
  Future<void> updatePresentation(NoteEditorPresentation presentation);

  /// Applies an explicit Markdown replacement only when the expected
  /// document, session, and [expectedRevision] still identify the live editor
  /// state from which the command was created.
  ///
  /// These compare-and-swap preconditions prevent delayed import
  /// or explicit restore commands from overwriting newer input or a
  /// different document session. A changed document is accepted only after
  /// its transaction is reflected in the Host's acknowledged mirror.
  /// A selection-only update does not consume a document revision.
  Future<void> replaceDocument({
    required String expectedDocumentId,
    required String expectedSessionId,
    required int expectedRevision,
    required String markdown,
    required int selectionAnchor,
    required int selectionHead,
  });

  /// Selects the next/previous literal match in the live CodeMirror document.
  /// Search never changes Markdown or consumes a document revision.
  Future<bool> findInDocument({
    required String query,
    required int expectedRevision,
    bool backwards = false,
  });

  /// Replaces the next literal match as one CodeMirror transaction.
  Future<bool> replaceNextInDocument({
    required String query,
    required String replacement,
    required int expectedRevision,
  });

  /// Replaces all literal matches as one CodeMirror transaction.
  Future<int> replaceAllInDocument({
    required String query,
    required String replacement,
    required int expectedRevision,
  });

  /// Reveals and selects a UTF-16 source range from a revision-checked result.
  Future<void> goToSourceRange({
    required int from,
    required int to,
    required int expectedRevision,
  });

  /// Executes a built-in editor command.
  ///
  /// Undo/Redo report application independently from mirror synchronization.
  /// A completed synchronization confirms the in-memory Host mirror only,
  /// not durable Repository persistence.
  Future<NoteEditorCommandResult> executeCommand(NoteEditorCommand command);

  /// Applies a semantic toolbar operation to the current CodeMirror selection.
  /// The command contains no replacement document; [expectedRevision] is a
  /// compare-and-swap fence against stale Flutter UI state.
  Future<void> executeToolbarCommand({
    required NoteEditorToolbarCommand command,
    required int expectedRevision,
  });

  /// Toggles editing without replacing the live document or losing selection.
  /// Read-only mode still allows focusing, selecting and copying text.
  Future<void> setReadOnly({required bool readOnly});

  Future<NoteEditorSnapshot> requestSnapshot({
    Duration timeout = const Duration(seconds: 5),
  });

  /// Checks the live page after the app returns to the foreground and recovers
  /// the local editor page when it no longer responds.
  Future<void> handleAppResume();

  Future<void> dispose();
  Widget buildSurface();
}
