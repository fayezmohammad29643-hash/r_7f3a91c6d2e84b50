import { Compartment, EditorState } from '@codemirror/state';
import { undo, redo } from '@codemirror/commands';
import { EditorView } from '@codemirror/view';

import { automaticLineDirection } from './bidi.js';
import { createCoreEditorExtensions } from './core_editor.js';
import { createDocumentChangeFilter, measureDocumentUtf8Bytes } from './transaction_flow.js';
import { createDocumentChangeUpdateListener } from './runtime_change_pipeline.js';
import { RevisionChangeOutbox } from './change_outbox.js';
import { DEFAULT_PRESENTATION } from './presentation.js';

let runtime = null;

function applyChangeMessage(document, message) {
  let nextDocument = document;
  for (let index = message.changes.length - 1; index >= 0; index -= 1) {
    const change = message.changes[index];
    nextDocument = nextDocument.slice(0, change.from) +
      change.insert +
      nextDocument.slice(change.to);
  }
  return nextDocument;
}

function safeJsonClone(value) {
  return JSON.parse(JSON.stringify(value));
}

function createRuntimeHistoryFixture({ document = '' } = {}) {
  if (typeof document !== 'string') {
    throw new TypeError('runtime_history_document_must_be_string');
  }
  runtime?.dispose();

  let revision = 0;
  let documentUtf8ByteLength = measureDocumentUtf8Bytes(document);
  let trackedDocument = null;
  let mirrorDocument = document;
  let mirrorRevision = 0;
  let sentCursor = 0;
  const sentMessages = [];
  const appliedRevisions = [];
  const overflows = [];
  const filterRejections = [];
  const batchCreated = [];
  const batchEnqueued = [];
  const batchRejected = [];
  const documentUpdates = [];
  const snapshotRecoveries = [];
  const protocolMismatches = [];

  const outbox = new RevisionChangeOutbox({
    measureBytes: message => new TextEncoder().encode(JSON.stringify({
      protocolVersion: 1,
      editorId: 'runtime-history-editor',
      ...message,
    })).length,
    send: message => {
      sentMessages.push(safeJsonClone(message));
      return true;
    },
    onOverflow: detail => overflows.push(safeJsonClone(detail)),
    ackTimeoutMs: 30000,
  });

  const presentationCompartment = new Compartment();
  const state = EditorState.create({
    doc: document,
    selection: { anchor: document.length },
    extensions: [
      ...createCoreEditorExtensions({
        presentationCompartment,
        presentation: DEFAULT_PRESENTATION,
        automaticLineDirection,
        readOnly: false,
        calloutsEnabled: false,
        mathEnabled: false,
        mermaidEnabled: false,
      }),
      createDocumentChangeFilter({
        getRevision: () => revision,
        getDocumentUtf8ByteLength: baseDocument =>
          baseDocument === trackedDocument
            ? documentUtf8ByteLength
            : measureDocumentUtf8Bytes(baseDocument.toString()),
        onReject: code => filterRejections.push(code),
      }),
      createDocumentChangeUpdateListener({
        getRevision: () => revision,
        setRevision: nextRevision => { revision = nextRevision; },
        getDocumentUtf8ByteLength: () => documentUtf8ByteLength,
        setDocumentUtf8ByteLength: nextByteLength => {
          documentUtf8ByteLength = nextByteLength;
        },
        setTrackedDocument: nextDocument => { trackedDocument = nextDocument; },
        isOutboundChangesSuppressed: () => false,
        changeOutbox: outbox,
        onDocumentChanged: update => {
          documentUpdates.push({
            transactionCount: update.transactions.length,
            revisionBeforeUpdate: revision,
            documentChanged: update.docChanged,
          });
        },
        onBatchCreated: details => batchCreated.push(safeJsonClone(details)),
        onBatchEnqueued: details => batchEnqueued.push(safeJsonClone(details)),
        onBatchRejected: details => batchRejected.push(safeJsonClone(details)),
        onProtocolMismatch: code => protocolMismatches.push(code),
      }),
    ],
  });
  trackedDocument = state.doc;
  const view = new EditorView({
    state,
    parent: documentRoot(),
  });

  function documentRoot() {
    const root = window.document.querySelector('#editor');
    if (!root) throw new Error('runtime_history_editor_mount_missing');
    return root;
  }

  function acceptNextBatch() {
    const message = sentMessages[sentCursor];
    if (!message) return { accepted: false, reason: 'no_sent_batch' };
    if (message.baseRevision !== mirrorRevision ||
        message.sequence !== mirrorRevision + 1) {
      throw new Error('runtime_history_mirror_revision_discontinuity');
    }
    const nextDocument = applyChangeMessage(mirrorDocument, message);
    mirrorDocument = nextDocument;
    mirrorRevision = message.sequence;
    appliedRevisions.push(message.sequence);
    const acknowledged = outbox.acknowledge(message.sequence);
    if (!acknowledged) {
      throw new Error('runtime_history_outbox_ack_rejected');
    }
    sentCursor += 1;
    return {
      accepted: true,
      revision: mirrorRevision,
      document: mirrorDocument,
    };
  }

  function beginSnapshotResync(requestId) {
    const snapshot = {
      requestId,
      revision,
      document: view.state.doc.toString(),
    };
    if (!outbox.beginSnapshotFence(requestId, snapshot.revision) ||
        !outbox.markSnapshotSent(requestId, snapshot.revision)) {
      throw new Error('runtime_history_snapshot_fence_rejected');
    }
    // Model the Host's authoritative snapshot reconciliation before it accepts
    // post-fence recovery deltas.
    mirrorDocument = snapshot.document;
    mirrorRevision = snapshot.revision;
    snapshotRecoveries.push({
      requestId,
      revision: snapshot.revision,
      documentBytes: measureDocumentUtf8Bytes(snapshot.document),
    });
    return snapshot;
  }

  runtime = {
    view,
    outbox,
    isEditorView: view instanceof EditorView,
    dispatch(...specs) {
      view.dispatch(...specs);
      return view.state.doc.toString();
    },
    undo() {
      return undo(view);
    },
    redo() {
      return redo(view);
    },
    acceptNextBatch,
    beginSnapshotResync,
    resumeSnapshotResync(requestId, snapshotRevision) {
      return outbox.resumeFromSnapshot(requestId, snapshotRevision);
    },
    snapshot() {
      return {
        document: view.state.doc.toString(),
        revision,
        documentUtf8ByteLength,
        mirrorDocument,
        mirrorRevision,
        outbox: { ...outbox.stats },
        sentMessages: safeJsonClone(sentMessages),
        appliedRevisions: [...appliedRevisions],
        overflows: safeJsonClone(overflows),
        filterRejections: [...filterRejections],
        batchCreated: safeJsonClone(batchCreated),
        batchEnqueued: safeJsonClone(batchEnqueued),
        batchRejected: safeJsonClone(batchRejected),
        documentUpdates: safeJsonClone(documentUpdates),
        snapshotRecoveries: safeJsonClone(snapshotRecoveries),
        protocolMismatches: [...protocolMismatches],
      };
    },
    dispose() {
      view.destroy();
      outbox.reset(revision);
      if (window.__runtimeHistory === runtime) {
        delete window.__runtimeHistory;
      }
      const root = window.document.querySelector('#editor');
      if (root) root.replaceChildren();
    },
  };

  window.__runtimeHistory = runtime;
  return {
    isEditorView: runtime.isEditorView,
    document: view.state.doc.toString(),
    revision,
  };
}

window.createRuntimeHistoryFixture = createRuntimeHistoryFixture;
window.__runtimeHistoryFixtureReady = true;
