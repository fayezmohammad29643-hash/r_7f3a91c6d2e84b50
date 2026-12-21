import 'package:observant/features/notes/editor/bridge/note_editor_changes.dart';
import 'package:observant/features/notes/editor/bridge/note_editor_revision.dart';

enum NoteEditorDocumentMirrorDisposition {
  applied,
  snapshotReconciled,
  duplicate,
  stale,
  gap,
  rejected,
}

/// Immutable, checksummed view of the accepted document for one editor session.
class NoteEditorDocumentMirrorSnapshot {
  const NoteEditorDocumentMirrorSnapshot({
    required this.documentId,
    required this.sessionId,
    required this.revision,
    required this.document,
    required this.utf16Length,
    required this.utf8ByteLength,
    required this.sha256,
  });

  final String documentId;
  final String sessionId;
  final int revision;
  final String document;
  final int utf16Length;
  final int utf8ByteLength;
  final String sha256;
}

class NoteEditorDocumentMirrorResult {
  const NoteEditorDocumentMirrorResult({
    required this.disposition,
    required this.reasonCode,
    required this.currentRevision,
    required this.snapshot,
  });

  final NoteEditorDocumentMirrorDisposition disposition;
  final String reasonCode;
  final int currentRevision;

  /// The unchanged last accepted state on rejection, or new state on success.
  final NoteEditorDocumentMirrorSnapshot snapshot;

  bool get accepted =>
      disposition == NoteEditorDocumentMirrorDisposition.applied ||
      disposition == NoteEditorDocumentMirrorDisposition.snapshotReconciled;

  bool get requiresResync =>
      disposition == NoteEditorDocumentMirrorDisposition.gap ||
      disposition == NoteEditorDocumentMirrorDisposition.rejected;
}

/// One accepted Markdown mirror for exactly one document/session pair.
///
/// This volatile synchronization state is not a Repository save,
/// SQLite content_version, or note_revisions entry. A new Session gets a new
/// mirror at revision zero. Renderer recreation retains this mirror and
/// initializes the replacement JavaScript realm from its accepted snapshot.
class NoteEditorDocumentMirror {
  NoteEditorDocumentMirror._({
    required this.documentId,
    required this.sessionId,
    required this.maxDocumentBytes,
    required NoteEditorRevisionLedger revisionLedger,
    required NoteEditorChangeApplication initialDocument,
  }) : _revisionLedger = revisionLedger,
       _document = initialDocument;

  factory NoteEditorDocumentMirror.open({
    required String documentId,
    required String sessionId,
    required String document,
    int initialRevision = 0,
    int maxDocumentBytes = NoteEditorChangeSet.defaultMaxDocumentBytes,
    int batchHistoryLimit = NoteEditorRevisionLedger.defaultBatchHistoryLimit,
  }) {
    if (!_isValidIdentity(documentId) || !_isValidIdentity(sessionId)) {
      throw ArgumentError('invalid_mirror_identity');
    }
    final initial = NoteEditorChangeSet.inspectDocument(
      document: document,
      maxDocumentBytes: maxDocumentBytes,
    );
    final ledger = NoteEditorRevisionLedger(
      initialRevision: initialRevision,
      batchHistoryLimit: batchHistoryLimit,
    );
    return NoteEditorDocumentMirror._(
      documentId: documentId,
      sessionId: sessionId,
      maxDocumentBytes: maxDocumentBytes,
      revisionLedger: ledger,
      initialDocument: initial,
    );
  }

  final String documentId;
  final String sessionId;
  final int maxDocumentBytes;
  final NoteEditorRevisionLedger _revisionLedger;
  NoteEditorChangeApplication _document;

  int get revision => _revisionLedger.currentRevision;
  String get document => _document.document;
  NoteEditorDocumentMirrorSnapshot get snapshot => _snapshot();

  /// Apply a full ChangeSet against the same immutable UTF-16 base text.
  /// Revision commits only after the resulting document has been built.
  NoteEditorDocumentMirrorResult applyChangeBatch({
    required String batchId,
    required int baseRevision,
    required int revision,
    required List<NoteEditorChange> changes,
  }) {
    final inspection = _revisionLedger.inspectChangeBatch(
      batchId: batchId,
      baseRevision: baseRevision,
      revision: revision,
    );
    if (!inspection.canCommit) return _fromRevisionDecision(inspection);

    late final NoteEditorChangeApplication application;
    try {
      application = NoteEditorChangeSet.apply(
        baseDocument: _document.document,
        changes: changes,
        maxDocumentBytes: maxDocumentBytes,
      );
    } on NoteEditorChangeException catch (error) {
      return _result(NoteEditorDocumentMirrorDisposition.rejected, error.code);
    }

    final committed = _revisionLedger.commitChangeBatch(
      batchId: batchId,
      baseRevision: baseRevision,
      revision: revision,
    );
    if (!committed.wasAccepted) return _fromRevisionDecision(committed);

    _document = application;
    return _result(NoteEditorDocumentMirrorDisposition.applied, 'accepted');
  }

  /// Install a verified active-editor snapshot without allowing cross-session
  /// or backwards replacement. Equal-revision content repair is permitted
  /// only through this explicit reconciliation path.
  NoteEditorDocumentMirrorResult reconcileSnapshot({
    required String documentId,
    required String sessionId,
    required int revision,
    required String document,
    required String checksum,
  }) {
    if (documentId != this.documentId || sessionId != this.sessionId) {
      return _result(
        NoteEditorDocumentMirrorDisposition.rejected,
        'snapshot_identity_mismatch',
      );
    }
    if (revision < 0 ||
        revision > NoteEditorRevisionLedger.maxSafeJavaScriptInteger) {
      return _result(
        NoteEditorDocumentMirrorDisposition.rejected,
        'invalid_snapshot_revision',
      );
    }
    if (revision < this.revision) {
      return _result(
        NoteEditorDocumentMirrorDisposition.rejected,
        'stale_snapshot',
      );
    }

    late final NoteEditorChangeApplication snapshotDocument;
    try {
      snapshotDocument = NoteEditorChangeSet.inspectDocument(
        document: document,
        maxDocumentBytes: maxDocumentBytes,
      );
    } on NoteEditorChangeException catch (error) {
      return _result(NoteEditorDocumentMirrorDisposition.rejected, error.code);
    }

    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(checksum) ||
        checksum != snapshotDocument.sha256) {
      return _result(
        NoteEditorDocumentMirrorDisposition.rejected,
        'snapshot_checksum_mismatch',
      );
    }

    _revisionLedger.restoreRevision(revision);
    _document = snapshotDocument;
    return _result(
      NoteEditorDocumentMirrorDisposition.snapshotReconciled,
      'snapshot_reconciled',
    );
  }

  NoteEditorDocumentMirrorResult _fromRevisionDecision(
    NoteEditorRevisionDecision decision,
  ) {
    final disposition = switch (decision.disposition) {
      NoteEditorRevisionDisposition.duplicate =>
        NoteEditorDocumentMirrorDisposition.duplicate,
      NoteEditorRevisionDisposition.stale =>
        NoteEditorDocumentMirrorDisposition.stale,
      NoteEditorRevisionDisposition.gap =>
        NoteEditorDocumentMirrorDisposition.gap,
      NoteEditorRevisionDisposition.readyToCommit ||
      NoteEditorRevisionDisposition.accepted ||
      NoteEditorRevisionDisposition.invalid ||
      NoteEditorRevisionDisposition.batchIdReused =>
        NoteEditorDocumentMirrorDisposition.rejected,
    };
    return _result(disposition, decision.reasonCode);
  }

  NoteEditorDocumentMirrorResult _result(
    NoteEditorDocumentMirrorDisposition disposition,
    String reasonCode,
  ) => NoteEditorDocumentMirrorResult(
    disposition: disposition,
    reasonCode: reasonCode,
    currentRevision: revision,
    snapshot: _snapshot(),
  );

  NoteEditorDocumentMirrorSnapshot _snapshot() =>
      NoteEditorDocumentMirrorSnapshot(
        documentId: documentId,
        sessionId: sessionId,
        revision: revision,
        document: _document.document,
        utf16Length: _document.utf16Length,
        utf8ByteLength: _document.utf8ByteLength,
        sha256: _document.sha256,
      );

  static bool _isValidIdentity(String value) =>
      value.isNotEmpty &&
      value.length <= 256 &&
      !value.codeUnits.any((unit) => unit <= 0x1f || unit == 0x7f);
}
).hasMatch(checksum) ||
        checksum != snapshotDocument.sha256) {
      return _result(
        NoteEditorDocumentMirrorDisposition.rejected,
        'snapshot_checksum_mismatch',
      );
    }

    _revisionLedger.restoreRevision(revision);
    _document = snapshotDocument;
    return _result(
      NoteEditorDocumentMirrorDisposition.snapshotReconciled,
      'snapshot_reconciled',
    );
  }

  NoteEditorDocumentMirrorResult _fromRevisionDecision(
    NoteEditorRevisionDecision decision,
  ) {
    final disposition = switch (decision.disposition) {
      NoteEditorRevisionDisposition.duplicate =>
        NoteEditorDocumentMirrorDisposition.duplicate,
      NoteEditorRevisionDisposition.stale =>
        NoteEditorDocumentMirrorDisposition.stale,
      NoteEditorRevisionDisposition.gap =>
        NoteEditorDocumentMirrorDisposition.gap,
      NoteEditorRevisionDisposition.readyToCommit ||
      NoteEditorRevisionDisposition.accepted ||
      NoteEditorRevisionDisposition.invalid ||
      NoteEditorRevisionDisposition.batchIdReused =>
        NoteEditorDocumentMirrorDisposition.rejected,
    };
    return _result(disposition, decision.reasonCode);
  }

  NoteEditorDocumentMirrorResult _result(
    NoteEditorDocumentMirrorDisposition disposition,
    String reasonCode,
  ) => NoteEditorDocumentMirrorResult(
    disposition: disposition,
    reasonCode: reasonCode,
    currentRevision: revision,
    snapshot: _snapshot(),
  );

  NoteEditorDocumentMirrorSnapshot _snapshot() =>
      NoteEditorDocumentMirrorSnapshot(
        documentId: documentId,
        sessionId: sessionId,
        revision: revision,
        document: _document.document,
        utf16Length: _document.utf16Length,
        utf8ByteLength: _document.utf8ByteLength,
        sha256: _document.sha256,
      );

  static bool _isValidIdentity(String value) =>
      value.isNotEmpty &&
      value.length <= 256 &&
      !value.codeUnits.any((unit) => unit <= 0x1f || unit == 0x7f);
}
