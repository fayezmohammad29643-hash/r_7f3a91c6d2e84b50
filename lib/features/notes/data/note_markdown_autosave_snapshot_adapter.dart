import '../editor/host/note_editor_host.dart';

/// A fail-closed error raised when the accepted Host mirror cannot be used
/// as the source for a Markdown autosave snapshot.
class NoteMarkdownAutosaveSnapshotException implements Exception {
  const NoteMarkdownAutosaveSnapshotException(this.code);

  final String code;

  @override
  String toString() => 'NoteMarkdownAutosaveSnapshotException($code)';
}

/// Adapts one editor session's accepted Host mirror to the Markdown autosave
/// capture contract. It never requests a live WebView Snapshot and never reads
/// from a Widget, TextEditingController, DOM, or parser state.
class NoteMarkdownAutosaveSnapshotAdapter {
  NoteMarkdownAutosaveSnapshotAdapter({
    required NoteEditorHost host,
    required String documentId,
    required String sessionId,
  }) : _host = host,
       _documentId = documentId,
       _sessionId = sessionId {
    if (documentId.isEmpty || sessionId.isEmpty) {
      throw ArgumentError('invalid_autosave_mirror_identity');
    }
  }

  final NoteEditorHost _host;
  final String _documentId;
  final String _sessionId;
  int? _lastCapturedRevision;

  /// Returns the last accepted Markdown source for this exact editor session.
  ///
  /// The revision check prevents a host/session reset from moving this adapter
  /// backwards and allowing an older source to be persisted.
  NoteEditorSnapshot capture() {
    final snapshot = _host.acceptedSnapshot;
    if (snapshot == null) {
      throw const NoteMarkdownAutosaveSnapshotException('mirror_unavailable');
    }

    if (_host.activeDocumentId != _documentId ||
        _host.activeSessionId != _sessionId ||
        snapshot.documentId != _documentId ||
        snapshot.sessionId != _sessionId) {
      throw const NoteMarkdownAutosaveSnapshotException(
        'mirror_identity_mismatch',
      );
    }

    if (snapshot.revision < 0) {
      throw const NoteMarkdownAutosaveSnapshotException(
        'mirror_revision_invalid',
      );
    }
    final lastCapturedRevision = _lastCapturedRevision;
    if (lastCapturedRevision != null &&
        snapshot.revision < lastCapturedRevision) {
      throw const NoteMarkdownAutosaveSnapshotException(
        'mirror_revision_regressed',
      );
    }

    _lastCapturedRevision = snapshot.revision;
    return snapshot;
  }
}
