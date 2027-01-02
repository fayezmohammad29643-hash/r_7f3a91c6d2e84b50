const MAX_SAFE_REVISION = Number.MAX_SAFE_INTEGER;
const MAX_BATCH_ID_LENGTH = 64;

function isSafeRevision(value) {
  return Number.isSafeInteger(value) && value >= 0;
}

function isSafeBatchId(value) {
  return typeof value === 'string' &&
    value.length > 0 &&
    value.length <= MAX_BATCH_ID_LENGTH &&
    ![...value].some((character) => {
      const codePoint = character.codePointAt(0);
      return codePoint <= 0x1f || codePoint === 0x7f;
    });
}

function decision(disposition, reasonCode, batchId, baseRevision, revision, currentRevision) {
  return Object.freeze({
    disposition,
    reasonCode,
    batchId,
    currentRevision,
    baseRevision,
    revision,
    canCommit: disposition === 'readyToCommit',
    wasAccepted: disposition === 'accepted',
  });
}

/**
 * Session-local revision gate for atomic ChangeBatch transitions.
 *
 * A new editing session starts at revision 0. Restore the accepted revision
 * only when recreating the page for that same session. This counter is
 * intentionally independent from SQLite content_version and durable
 * note_revisions.revision_number.
 *
 * commitChangeBatch must be called only after the caller applies the entire
 * change set successfully. Rejected batches never advance this tracker.
 */
export class NoteEditorRevisionTracker {
  #currentRevision;
  #batchHistoryLimit;
  #acceptedBatchIds = new Map();

  constructor(initialRevision = 0, { batchHistoryLimit = 256 } = {}) {
    if (!isSafeRevision(initialRevision)) {
      throw new RangeError('invalid_initial_revision');
    }
    if (!Number.isSafeInteger(batchHistoryLimit) ||
        batchHistoryLimit < 1 || batchHistoryLimit > 4096) {
      throw new RangeError('invalid_batch_history_limit');
    }
    this.#currentRevision = initialRevision;
    this.#batchHistoryLimit = batchHistoryLimit;
  }

  get currentRevision() {
    return this.#currentRevision;
  }

  inspectChangeBatch({ batchId, baseRevision, revision } = {}) {
    if (!isSafeBatchId(batchId)) {
      return decision(
        'invalid', 'invalid_batch_id', batchId, baseRevision, revision,
        this.#currentRevision,
      );
    }
    if (!isSafeRevision(baseRevision) ||
        !isSafeRevision(revision) ||
        baseRevision >= MAX_SAFE_REVISION ||
        revision !== baseRevision + 1) {
      return decision(
        'invalid', 'invalid_revision_transition', batchId,
        baseRevision, revision, this.#currentRevision,
      );
    }

    const accepted = this.#acceptedBatchIds.get(batchId);
    if (accepted !== undefined) {
      if (accepted.baseRevision === baseRevision &&
          accepted.revision === revision) {
        return decision(
          'duplicate', 'duplicate_batch', batchId,
          baseRevision, revision, this.#currentRevision,
        );
      }
      return decision(
        'batchIdReused', 'batch_id_reused', batchId,
        baseRevision, revision, this.#currentRevision,
      );
    }

    if (baseRevision < this.#currentRevision) {
      return decision(
        'stale', 'stale_revision', batchId,
        baseRevision, revision, this.#currentRevision,
      );
    }
    if (baseRevision > this.#currentRevision) {
      return decision(
        'gap', 'revision_gap', batchId,
        baseRevision, revision, this.#currentRevision,
      );
    }

    return decision(
      'readyToCommit', 'ready_to_commit', batchId,
      baseRevision, revision, this.#currentRevision,
    );
  }

  commitChangeBatch(batch) {
    const checked = this.inspectChangeBatch(batch);
    if (!checked.canCommit) return checked;

    const { batchId, baseRevision, revision } = batch;
    this.#currentRevision = revision;
    this.#acceptedBatchIds.set(batchId, { baseRevision, revision });
    while (this.#acceptedBatchIds.size > this.#batchHistoryLimit) {
      const oldestBatchId = this.#acceptedBatchIds.keys().next().value;
      this.#acceptedBatchIds.delete(oldestBatchId);
    }

    return decision(
      'accepted', 'accepted', batchId,
      baseRevision, revision, this.#currentRevision,
    );
  }
}
