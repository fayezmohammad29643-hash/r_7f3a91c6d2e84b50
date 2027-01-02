import { EditorView } from '@codemirror/view';

import {
  createDocumentChangeBatch,
  getDocumentChangeFailureCode,
  measureDocumentUtf8Bytes,
} from './transaction_flow.js';

const MAX_SAFE_REVISION = Number.MAX_SAFE_INTEGER;
const noop = () => {};

/**
 * Production CodeMirror ViewUpdate -> ChangeBatch -> Outbox pipeline.
 *
 * A CodeMirror ViewUpdate can aggregate more than one Transaction. Its
 * ChangeSet is relative to update.startState and update.state, so one atomic
 * ChangeBatch and one revision are emitted for that ViewUpdate. This is the
 * same listener used by the browser runtime and the real-EditorView History
 * tests.
 */
export function createDocumentChangeUpdateListener({
  getRevision,
  setRevision,
  getDocumentUtf8ByteLength,
  setDocumentUtf8ByteLength,
  setTrackedDocument,
  isOutboundChangesSuppressed,
  changeOutbox,
  onDocumentChanged = noop,
  onBatchCreated = noop,
  onBatchEnqueued = noop,
  onBatchRejected = noop,
  onSelectionChanged = noop,
  onProtocolMismatch = noop,
}) {
  if (typeof getRevision !== 'function' ||
      typeof setRevision !== 'function' ||
      typeof getDocumentUtf8ByteLength !== 'function' ||
      typeof setDocumentUtf8ByteLength !== 'function' ||
      typeof setTrackedDocument !== 'function' ||
      typeof isOutboundChangesSuppressed !== 'function' ||
      !changeOutbox ||
      typeof changeOutbox.enqueue !== 'function' ||
      typeof changeOutbox.invalidate !== 'function' ||
      typeof onDocumentChanged !== 'function' ||
      typeof onBatchCreated !== 'function' ||
      typeof onBatchEnqueued !== 'function' ||
      typeof onBatchRejected !== 'function' ||
      typeof onSelectionChanged !== 'function' ||
      typeof onProtocolMismatch !== 'function') {
    throw new TypeError('invalid_document_change_update_listener');
  }

  return EditorView.updateListener.of(update => {
    if (update.docChanged) onDocumentChanged(update);

    if (update.docChanged && !isOutboundChangesSuppressed()) {
      let batch = null;
      try {
        batch = createDocumentChangeBatch({
          changeSet: update.changes,
          baseDocument: update.startState.doc,
          nextDocument: update.state.doc,
          baseRevision: getRevision(),
          baseDocumentUtf8ByteLength: getDocumentUtf8ByteLength(),
        });
      } catch (error) {
        const failureCode = getDocumentChangeFailureCode(error);
        const currentRevision = getRevision();
        if (currentRevision < MAX_SAFE_REVISION) {
          // The transaction has already changed the live EditorState. Reserve
          // exactly one revision for that state and recover from its snapshot.
          const failedRevision = currentRevision + 1;
          setRevision(failedRevision);
          let nextByteLength;
          try {
            nextByteLength = measureDocumentUtf8Bytes(
              update.state.doc.toString(),
            );
          } catch {
            nextByteLength = Number.MAX_SAFE_INTEGER;
          }
          setDocumentUtf8ByteLength(nextByteLength);
          setTrackedDocument(update.state.doc);
          changeOutbox.invalidate('invalid_batch', failedRevision, {
            failureStage: 'change_batch_creation',
            failureCode,
          });
          onBatchRejected({
            revision: failedRevision,
            failureStage: 'change_batch_creation',
            failureCode,
            transactionCount: update.transactions.length,
          });
        } else {
          onProtocolMismatch('revision_exhausted');
        }
      }

      if (batch) {
        const nextRevision = batch.message.sequence;
        setRevision(nextRevision);
        setDocumentUtf8ByteLength(batch.documentUtf8ByteLength);
        setTrackedDocument(update.state.doc);
        const batchDetails = Object.freeze({
          revision: nextRevision,
          transactionCount: update.transactions.length,
          changeCount: batch.message.changes.length,
        });
        onBatchCreated(batchDetails);

        try {
          const enqueued = changeOutbox.enqueue(batch.message);
          if (enqueued === true) {
            onBatchEnqueued(batchDetails);
          } else if (!changeOutbox.stats.blocked) {
            changeOutbox.invalidate('invalid_batch', nextRevision, {
              failureStage: 'outbox_enqueue',
              failureCode: 'enqueue_rejected_without_overflow',
            });
            onBatchRejected({
              ...batchDetails,
              failureStage: 'outbox_enqueue',
              failureCode: 'enqueue_rejected_without_overflow',
            });
          }
        } catch {
          // enqueue is downstream of ChangeBatch creation; preserve the
          // already-consumed revision and never increment it a second time.
          changeOutbox.invalidate('invalid_batch', nextRevision, {
            failureStage: 'outbox_enqueue',
            failureCode: 'enqueue_exception',
          });
          onBatchRejected({
            ...batchDetails,
            failureStage: 'outbox_enqueue',
            failureCode: 'enqueue_exception',
          });
        }
      }
    }

    if (update.selectionSet || update.focusChanged) {
      onSelectionChanged(update);
    }
  });
}
