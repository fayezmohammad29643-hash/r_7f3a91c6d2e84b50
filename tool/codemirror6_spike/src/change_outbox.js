const DEFAULT_MAX_PENDING_BATCHES = 32;
const DEFAULT_MAX_PENDING_BYTES = 256 * 1024;
const DEFAULT_MAX_BATCH_BYTES = 128 * 1024;
const DEFAULT_ACK_TIMEOUT_MS = 3000;

const DEFAULT_OVERFLOW_DIAGNOSTICS = Object.freeze({
  invalid_batch: Object.freeze({
    failureStage: 'outbox_validation',
    failureCode: 'invalid_message_shape',
  }),
  revision_discontinuity: Object.freeze({
    failureStage: 'outbox_revision',
    failureCode: 'revision_discontinuity',
  }),
  message_encoding_failed: Object.freeze({
    failureStage: 'outbox_encoding',
    failureCode: 'message_encoding_failed',
  }),
  batch_too_large: Object.freeze({
    failureStage: 'outbox_capacity',
    failureCode: 'batch_too_large',
  }),
  max_pending_batches: Object.freeze({
    failureStage: 'outbox_capacity',
    failureCode: 'max_pending_batches',
  }),
  max_pending_bytes: Object.freeze({
    failureStage: 'outbox_capacity',
    failureCode: 'max_pending_bytes',
  }),
  transport_unavailable: Object.freeze({
    failureStage: 'bridge_transport',
    failureCode: 'transport_unavailable',
  }),
  ack_timeout: Object.freeze({
    failureStage: 'outbox_acknowledgement',
    failureCode: 'ack_timeout',
  }),
  recovery_queue_overflow: Object.freeze({
    failureStage: 'outbox_capacity',
    failureCode: 'recovery_queue_overflow',
  }),
});

const ALLOWED_DIAGNOSTIC_STAGES = new Set([
  'change_batch_creation',
  'outbox_enqueue',
  'outbox_validation',
  'outbox_revision',
  'outbox_encoding',
  'outbox_capacity',
  'bridge_transport',
  'outbox_acknowledgement',
  'outbox_queue',
]);

const ALLOWED_DIAGNOSTIC_CODES = new Set([
  'invalid_max_document_bytes',
  'invalid_document',
  'malformed_utf16',
  'document_too_large',
  'invalid_change_transaction',
  'revision_exhausted',
  'invalid_base_document_size',
  'empty_changes',
  'invalid_change_range',
  'invalid_change_order',
  'split_surrogate_pair',
  'transaction_length_mismatch',
  'invalid_result_document_size',
  'invalid_document_change_filter',
  'change_serialization_failed',
  'unexpected_exception',
  'invalid_message_shape',
  'invalid_revision',
  'invalid_revision_transition',
  'invalid_changes',
  'message_encoding_failed',
  'batch_too_large',
  'max_pending_batches',
  'max_pending_bytes',
  'transport_unavailable',
  'ack_timeout',
  'recovery_queue_overflow',
  'revision_discontinuity',
  'enqueue_exception',
  'enqueue_rejected_without_overflow',
]);

function isSafeDiagnostic(diagnostic) {
  if (!diagnostic || typeof diagnostic !== 'object' || Array.isArray(diagnostic)) {
    return false;
  }
  const keys = Object.keys(diagnostic);
  return keys.length === 2 &&
    Object.hasOwn(diagnostic, 'failureStage') &&
    Object.hasOwn(diagnostic, 'failureCode') &&
    ALLOWED_DIAGNOSTIC_STAGES.has(diagnostic.failureStage) &&
    ALLOWED_DIAGNOSTIC_CODES.has(diagnostic.failureCode);
}

function isSafeRevision(value) {
  return Number.isSafeInteger(value) && value >= 0;
}

/**
 * Bounded, ordered, acknowledgement-driven queue for CodeMirror document
 * transitions. It never waits on the keyboard/update listener. One batch is
 * in flight at a time; all other batches remain in a strict FIFO.
 *
 * When pressure exceeds a configured bound, queued deltas are discarded only
 * after entering a blocked state and an overflow callback is emitted. A
 * snapshot fence then establishes a new authoritative base; edits made after
 * that fence are retained in a separately bounded recovery queue until Dart
 * accepts that exact snapshot.
 */
export class RevisionChangeOutbox {
  constructor({
    maxPendingBatches = DEFAULT_MAX_PENDING_BATCHES,
    maxPendingBytes = DEFAULT_MAX_PENDING_BYTES,
    maxBatchBytes = DEFAULT_MAX_BATCH_BYTES,
    measureBytes,
    send,
    onOverflow,
    now = () => performance.now(),
    ackTimeoutMs = DEFAULT_ACK_TIMEOUT_MS,
  }) {
    if (!Number.isSafeInteger(maxPendingBatches) || maxPendingBatches < 1 ||
        !Number.isSafeInteger(maxPendingBytes) || maxPendingBytes < 1 ||
        !Number.isSafeInteger(maxBatchBytes) || maxBatchBytes < 1 ||
        typeof measureBytes !== 'function' ||
        typeof send !== 'function' ||
        typeof onOverflow !== 'function' ||
        typeof now !== 'function' ||
        !Number.isSafeInteger(ackTimeoutMs) ||
        ackTimeoutMs < 1 ||
        ackTimeoutMs > 60000) {
      throw new TypeError('invalid_outbox_configuration');
    }
    this.maxPendingBatches = maxPendingBatches;
    this.maxPendingBytes = maxPendingBytes;
    this.maxBatchBytes = maxBatchBytes;
    this.measureBytes = measureBytes;
    this.send = send;
    this.onOverflow = onOverflow;
    this.now = now;
    this.ackTimeoutMs = ackTimeoutMs;
    this._ackTimer = null;
    this.reset(0);
  }

  reset(initialRevision) {
    this._clearAckTimer();
    if (!isSafeRevision(initialRevision)) {
      throw new TypeError('invalid_initial_revision');
    }
    this._queue = [];
    this._queuedBytes = 0;
    this._inFlight = false;
    this._lastAcknowledgedRevision = initialRevision;
    this._lastSentRevision = initialRevision;
    this._lastAckLatencyMs = 0;
    this._blocked = false;
    this._awaitingSnapshotAck = false;
    this._snapshotFence = null;
    this._recoveryOverflow = false;
    this._observedRevision = initialRevision;
  }

  get stats() {
    const currentTime = this.now();
    const oldest = this._queue[0];
    const inFlightAgeMs = this._inFlight && oldest?.sentAt !== null
      ? Math.max(0, Math.round(currentTime - oldest.sentAt))
      : 0;
    const oldestPendingAgeMs = oldest
      ? Math.max(0, Math.round(currentTime - oldest.enqueuedAt))
      : 0;
    return Object.freeze({
      pendingBatches: this._queue.length,
      pendingBytes: this._queuedBytes,
      inFlight: this._inFlight,
      blocked: this._blocked,
      awaitingSnapshotAck: this._awaitingSnapshotAck,
      lastSentRevision: this._lastSentRevision,
      lastAcknowledgedRevision: this._lastAcknowledgedRevision,
      observedRevision: this._observedRevision,
      oldestPendingAgeMs,
      inFlightAgeMs,
      lastAckLatencyMs: this._lastAckLatencyMs,
    });
  }

  enqueue(message) {
    let invalidCode = null;
    if (!message || typeof message !== 'object' || Array.isArray(message)) {
      invalidCode = 'invalid_message_shape';
    } else if (!isSafeRevision(message.baseRevision) ||
        !isSafeRevision(message.sequence) ||
        message.baseRevision >= Number.MAX_SAFE_INTEGER) {
      invalidCode = 'invalid_revision';
    } else if (message.sequence !== message.baseRevision + 1) {
      invalidCode = 'invalid_revision_transition';
    } else if (!Array.isArray(message.changes) ||
        message.changes.length < 1 ||
        message.changes.length > 256) {
      invalidCode = 'invalid_changes';
    }
    if (invalidCode !== null) {
      const observedRevision = isSafeRevision(message?.sequence)
        ? message.sequence
        : (isSafeRevision(message?.baseRevision) &&
            message.baseRevision < Number.MAX_SAFE_INTEGER
          ? message.baseRevision + 1
          : this._observedRevision);
      this._overflow(
        'invalid_batch',
        observedRevision,
        undefined,
        undefined,
        { failureStage: 'outbox_validation', failureCode: invalidCode },
      );
      return false;
    }

    const revision = message.sequence;
    this._observedRevision = Math.max(this._observedRevision, revision);

    if (this._blocked && !this._awaitingSnapshotAck) {
      return false;
    }
    if (this._awaitingSnapshotAck && this._recoveryOverflow) {
      return false;
    }

    const expectedBase = this._queue.length > 0
      ? this._queue[this._queue.length - 1].sequence
      : (this._awaitingSnapshotAck
        ? this._snapshotFence.revision
        : this._lastAcknowledgedRevision);
    if (message.baseRevision !== expectedBase) {
      this._overflow('revision_discontinuity', revision);
      return false;
    }

    let encodedBytes;
    try {
      encodedBytes = this.measureBytes(message);
    } catch {
      this._overflow('message_encoding_failed', revision);
      return false;
    }
    if (!Number.isSafeInteger(encodedBytes) || encodedBytes < 1) {
      this._overflow('message_encoding_failed', revision);
      return false;
    }
    if (encodedBytes > this.maxBatchBytes) {
      this._overflow('batch_too_large', revision, this._queue.length + 1,
        this._queuedBytes + encodedBytes);
      return false;
    }
    if (this._queue.length >= this.maxPendingBatches) {
      this._overflow('max_pending_batches', revision, this._queue.length + 1,
        this._queuedBytes + encodedBytes);
      return false;
    }
    if (this._queuedBytes + encodedBytes > this.maxPendingBytes) {
      this._overflow('max_pending_bytes', revision, this._queue.length + 1,
        this._queuedBytes + encodedBytes);
      return false;
    }

    this._queue.push({
      message,
      sequence: revision,
      encodedBytes,
      enqueuedAt: this.now(),
      sentAt: null,
    });
    this._queuedBytes += encodedBytes;
    if (!this._blocked && !this._awaitingSnapshotAck) this._flush();
    return true;
  }

  /**
   * Fail closed when a local transaction cannot be represented as a valid
   * bounded delta. The Host will establish a snapshot fence from this revision.
   */
  invalidate(reason, observedRevision, diagnostic = null) {
    if (typeof reason !== 'string' ||
        !/^[a-z_]{1,64}$/.test(reason) ||
        !isSafeRevision(observedRevision) ||
        (diagnostic !== null && !isSafeDiagnostic(diagnostic))) {
      return false;
    }
    const wasBlocked = this._blocked;
    const wasRecoveryOverflow = this._recoveryOverflow;
    this._overflow(reason, observedRevision, undefined, undefined, diagnostic);
    return !wasBlocked && !wasRecoveryOverflow &&
      (this._blocked || this._recoveryOverflow);
  }

  acknowledge(revision) {
    if (!isSafeRevision(revision) ||
        this._blocked ||
        this._awaitingSnapshotAck ||
        !this._inFlight ||
        this._queue.length === 0 ||
        this._queue[0].sequence !== revision) {
      return false;
    }

    const accepted = this._queue.shift();
    this._queuedBytes -= accepted.encodedBytes;
    this._clearAckTimer();
    this._lastAckLatencyMs = accepted.sentAt === null
      ? 0
      : Math.max(0, Math.round(this.now() - accepted.sentAt));
    this._lastAcknowledgedRevision = revision;
    this._inFlight = false;
    this._flush();
    return true;
  }

  beginSnapshotFence(requestId, revision) {
    if (typeof requestId !== 'string' ||
        requestId.length < 1 ||
        requestId.length > 64 ||
        !isSafeRevision(revision)) {
      return false;
    }

    // The snapshot includes all local changes through revision. Earlier
    // unacknowledged deltas are now redundant; subsequent changes are queued
    // against this exact revision until Dart accepts this request.
    this._queue = [];
    this._queuedBytes = 0;
    this._inFlight = false;
    this._blocked = true;
    this._awaitingSnapshotAck = true;
    this._snapshotFence = { requestId, revision };
    this._recoveryOverflow = false;
    this._observedRevision = revision;
    return true;
  }

  markSnapshotSent(requestId, revision) {
    if (!this._awaitingSnapshotAck ||
        this._snapshotFence === null ||
        this._snapshotFence.requestId !== requestId ||
        this._snapshotFence.revision !== revision) {
      return false;
    }
    this._lastSentRevision = revision;
    return true;
  }

  resumeFromSnapshot(requestId, revision) {
    const fence = this._snapshotFence;
    if (!this._awaitingSnapshotAck ||
        fence === null ||
        fence.requestId !== requestId ||
        fence.revision !== revision) {
      return false;
    }

    if (this._recoveryOverflow) {
      this._awaitingSnapshotAck = false;
      this._blocked = true;
      this._snapshotFence = null;
      this._queue = [];
      this._queuedBytes = 0;
      return false;
    }

    this._awaitingSnapshotAck = false;
    this._blocked = false;
    this._snapshotFence = null;
    this._lastAcknowledgedRevision = revision;
    this._lastSentRevision = revision;
    this._flush();
    return true;
  }

  _flush() {
    if (this._blocked || this._awaitingSnapshotAck ||
        this._inFlight || this._queue.length === 0) {
      return;
    }
    const next = this._queue[0];
    this._inFlight = true;
    next.sentAt = this.now();
    this._clearAckTimer();
    this._ackTimer = setTimeout(() => {
      this._ackTimer = null;
      if (this._inFlight &&
          this._queue.length > 0 &&
          this._queue[0].sequence === next.sequence) {
        this._overflow('ack_timeout', next.sequence);
      }
    }, this.ackTimeoutMs);
    try {
      if (this.send(next.message) !== true) {
        this._overflow('transport_unavailable', next.sequence);
      } else {
        this._lastSentRevision = next.sequence;
      }
    } catch {
      this._overflow('transport_unavailable', next.sequence);
    }
  }

  _overflow(reason, observedRevision, queueDepth, queuedBytes, diagnostic = null) {
    if (!isSafeRevision(observedRevision)) return;
    this._observedRevision = Math.max(this._observedRevision, observedRevision);
    const failure = isSafeDiagnostic(diagnostic)
      ? diagnostic
      : (DEFAULT_OVERFLOW_DIAGNOSTICS[reason] ??
        Object.freeze({
          failureStage: 'outbox_validation',
          failureCode: 'unexpected_exception',
        }));

    if (this._awaitingSnapshotAck) {
      if (this._recoveryOverflow) return;
      this._recoveryOverflow = true;
      const depth = queueDepth ?? this._queue.length;
      const bytes = queuedBytes ?? this._queuedBytes;
      this._clearAckTimer();
      this._notifyOverflow(reason, this._observedRevision, depth, bytes, failure);
      this._queue = [];
      this._queuedBytes = 0;
      this._inFlight = false;
      return;
    }

    if (this._blocked) return;
    this._blocked = true;
    const depth = queueDepth ?? this._queue.length;
    const bytes = queuedBytes ?? this._queuedBytes;
    this._clearAckTimer();
    this._notifyOverflow(reason, this._observedRevision, depth, bytes, failure);
    this._queue = [];
    this._queuedBytes = 0;
    this._inFlight = false;
  }

  _clearAckTimer() {
    if (this._ackTimer !== null) {
      clearTimeout(this._ackTimer);
      this._ackTimer = null;
    }
  }

  _notifyOverflow(reason, observedRevision, queueDepth, queuedBytes, diagnostic) {
    try {
      const now = this.now();
      const oldest = this._queue[0];
      const queueAgeMs = oldest
        ? Math.max(0, Math.round(now - oldest.enqueuedAt))
        : 0;
      const inFlightAgeMs = this._inFlight && oldest?.sentAt !== null
        ? Math.max(0, Math.round(now - oldest.sentAt))
        : 0;
      this.onOverflow({
        reason,
        failureStage: diagnostic.failureStage,
        failureCode: diagnostic.failureCode,
        sequence: observedRevision,
        observedRevision: this._observedRevision,
        lastSentRevision: this._lastSentRevision,
        acknowledgedRevision: this._lastAcknowledgedRevision,
        queueDepth,
        queuedBytes,
        pendingBatches: this._queue.length,
        pendingBytes: this._queuedBytes,
        inFlight: this._inFlight,
        lastAckLatencyMs: this._lastAckLatencyMs,
        queueAgeMs,
        inFlightAgeMs,
      });
    } catch {
      // The outbox remains blocked even if diagnostics delivery fails.
    }
  }
}

export const RevisionChangeOutboxLimits = Object.freeze({
  maxPendingBatches: DEFAULT_MAX_PENDING_BATCHES,
  maxPendingBytes: DEFAULT_MAX_PENDING_BYTES,
  maxBatchBytes: DEFAULT_MAX_BATCH_BYTES,
  ackTimeoutMs: DEFAULT_ACK_TIMEOUT_MS,
});
