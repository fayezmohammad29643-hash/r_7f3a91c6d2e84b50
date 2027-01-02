import 'dart:collection';

/// Disposition of a ChangeBatch relative to the currently accepted session
/// revision. Only [readyToCommit] is eligible to advance the ledger.
enum NoteEditorRevisionDisposition {
  readyToCommit,
  accepted,
  duplicate,
  stale,
  gap,
  invalid,
  batchIdReused,
}

/// A document revision is scoped to one editing session.
///
/// New sessions start at zero. Renderer/page recreation may restore the last
/// accepted value for the same session. It is not SQLite content_version and
/// is not note_revisions.revision_number.
class NoteEditorRevisionLedger {
  NoteEditorRevisionLedger({
    int initialRevision = 0,
    int batchHistoryLimit = defaultBatchHistoryLimit,
  }) : _currentRevision = initialRevision,
       _batchHistoryLimit = batchHistoryLimit {
    if (!_isSafeRevision(initialRevision)) {
      throw ArgumentError.value(initialRevision, 'initialRevision');
    }
    if (batchHistoryLimit < 1 || batchHistoryLimit > 4096) {
      throw ArgumentError.value(batchHistoryLimit, 'batchHistoryLimit');
    }
  }

  static const maxSafeJavaScriptInteger = 9007199254740991;
  static const maxBatchIdLength = 64;
  static const defaultBatchHistoryLimit = 256;

  int _currentRevision;
  final int _batchHistoryLimit;
  final LinkedHashMap<String, _AcceptedBatch> _acceptedBatchIds =
      LinkedHashMap<String, _AcceptedBatch>();

  /// The revision of the last fully accepted document transition.
  int get currentRevision => _currentRevision;

  /// Classifies a candidate without mutating state.
  ///
  /// A valid ChangeBatch describes exactly one transition:
  /// baseRevision == currentRevision and revision == baseRevision + 1.
  /// All changes inside that batch are one editor transaction.
  NoteEditorRevisionDecision inspectChangeBatch({
    required String batchId,
    required int baseRevision,
    required int revision,
  }) {
    if (!_isSafeBatchId(batchId)) {
      return _decision(
        NoteEditorRevisionDisposition.invalid,
        'invalid_batch_id',
        batchId,
        baseRevision,
        revision,
      );
    }
    if (!_isSafeRevision(baseRevision) ||
        !_isSafeRevision(revision) ||
        baseRevision >= maxSafeJavaScriptInteger ||
        revision != baseRevision + 1) {
      return _decision(
        NoteEditorRevisionDisposition.invalid,
        'invalid_revision_transition',
        batchId,
        baseRevision,
        revision,
      );
    }

    final accepted = _acceptedBatchIds[batchId];
    if (accepted != null) {
      if (accepted.baseRevision == baseRevision &&
          accepted.revision == revision) {
        return _decision(
          NoteEditorRevisionDisposition.duplicate,
          'duplicate_batch',
          batchId,
          baseRevision,
          revision,
        );
      }
      return _decision(
        NoteEditorRevisionDisposition.batchIdReused,
        'batch_id_reused',
        batchId,
        baseRevision,
        revision,
      );
    }

    if (baseRevision < _currentRevision) {
      return _decision(
        NoteEditorRevisionDisposition.stale,
        'stale_revision',
        batchId,
        baseRevision,
        revision,
      );
    }
    if (baseRevision > _currentRevision) {
      return _decision(
        NoteEditorRevisionDisposition.gap,
        'revision_gap',
        batchId,
        baseRevision,
        revision,
      );
    }

    return _decision(
      NoteEditorRevisionDisposition.readyToCommit,
      'ready_to_commit',
      batchId,
      baseRevision,
      revision,
    );
  }

  /// Advances the ledger to a verified snapshot revision during resync.
  ///
  /// It never moves backwards and deliberately retains accepted batch IDs:
  /// old transitions remain detectable as stale/replayed after reconciliation.
  void restoreRevision(int revision) {
    if (!_isSafeRevision(revision)) {
      throw ArgumentError.value(revision, 'revision');
    }
    if (revision < _currentRevision) {
      throw ArgumentError.value(
        revision,
        'revision',
        'cannot_restore_older_revision',
      );
    }
    _currentRevision = revision;
  }

  /// Commits revision metadata after the caller has applied the entire
  /// document transaction successfully.
  ///
  /// This method never partially accepts a batch. Callers must validate and
  /// apply all Change ranges against the same base document before committing
  /// this ledger. A rejected/duplicate/stale/gapped batch leaves the revision
  /// unchanged.
  NoteEditorRevisionDecision commitChangeBatch({
    required String batchId,
    required int baseRevision,
    required int revision,
  }) {
    final decision = inspectChangeBatch(
      batchId: batchId,
      baseRevision: baseRevision,
      revision: revision,
    );
    if (!decision.canCommit) return decision;

    _currentRevision = revision;
    _acceptedBatchIds[batchId] = _AcceptedBatch(
      baseRevision: baseRevision,
      revision: revision,
    );
    while (_acceptedBatchIds.length > _batchHistoryLimit) {
      _acceptedBatchIds.remove(_acceptedBatchIds.keys.first);
    }

    return _decision(
      NoteEditorRevisionDisposition.accepted,
      'accepted',
      batchId,
      baseRevision,
      revision,
    );
  }

  NoteEditorRevisionDecision _decision(
    NoteEditorRevisionDisposition disposition,
    String reasonCode,
    String batchId,
    int baseRevision,
    int revision,
  ) => NoteEditorRevisionDecision(
    disposition: disposition,
    reasonCode: reasonCode,
    batchId: batchId,
    currentRevision: _currentRevision,
    baseRevision: baseRevision,
    revision: revision,
  );

  static bool _isSafeRevision(int value) =>
      value >= 0 && value <= maxSafeJavaScriptInteger;

  static bool _isSafeBatchId(String value) =>
      value.isNotEmpty &&
      value.length <= maxBatchIdLength &&
      !value.codeUnits.any((unit) => unit <= 0x1f || unit == 0x7f);
}

class NoteEditorRevisionDecision {
  const NoteEditorRevisionDecision({
    required this.disposition,
    required this.reasonCode,
    required this.batchId,
    required this.currentRevision,
    required this.baseRevision,
    required this.revision,
  });

  final NoteEditorRevisionDisposition disposition;
  final String reasonCode;
  final String batchId;
  final int currentRevision;
  final int baseRevision;
  final int revision;

  bool get canCommit =>
      disposition == NoteEditorRevisionDisposition.readyToCommit;

  bool get wasAccepted => disposition == NoteEditorRevisionDisposition.accepted;
}

class _AcceptedBatch {
  const _AcceptedBatch({required this.baseRevision, required this.revision});

  final int baseRevision;
  final int revision;
}
