import { redo, undo } from '@codemirror/commands';
import { Compartment, EditorState } from '@codemirror/state';
import { EditorView } from '@codemirror/view';
import { automaticLineDirection } from './bidi.js';
import './style.css';
import packageMetadata from '../package.json';
import { ensureSingletonRuntime } from './runtime_singleton.js';
import {
  createCoreEditorExtensions,
  createReadOnlyExtensions,
  readOnlyCompartment,
} from './core_editor.js';
import {
  attachSingleEditorView,
  createEditorStateFromDocument,
} from './single_editor_view.js';
import { sha256Utf8 } from './snapshot_checksum.js';
import {
  applyExternalDocumentReplacement,
  createDocumentChangeBatch,
  createDocumentChangeFilter,
  measureDocumentUtf8Bytes,
} from './transaction_flow.js';
import { RevisionChangeOutbox } from './change_outbox.js';
import {
  createPresentationExtensions,
  DEFAULT_PRESENTATION,
  normalizePresentation,
} from './presentation.js';

const protocolVersion = packageMetadata.observantProtocolVersion;
window.ObservantCodeMirrorProtocolVersion = protocolVersion;
let editorId = null;
let documentId = null;
let sessionId = null;
let revision = 0;
let documentUtf8ByteLength = 0;
let trackedDocument = null;
let suppressOutboundChanges = false;
let view = null;
let editorFontSize = 16;
let activePresentation = DEFAULT_PRESENTATION;
let editorReadOnly = false;
const presentationCompartment = new Compartment();
let editorResizeObserver = null;
let resizeFrame = null;

function isValidIdentity(value) {
  return typeof value === 'string' &&
    value.length > 0 &&
    value.length <= 256 &&
    !/[\x00-\x1f\x7f]/.test(value);
}

function serializeBridgeMessage(message) {
  return JSON.stringify({
    protocolVersion,
    editorId,
    ...message,
  });
}

function postSerialized(serialized) {
  const channel = window.ObservantBridge;
  if (!channel || typeof channel.postMessage !== 'function') return false;
  channel.postMessage(serialized);
  return true;
}

function post(message) {
  try {
    return postSerialized(serializeBridgeMessage(message));
  } catch {
    return false;
  }
}

function createChangeOutbox() {
  return new RevisionChangeOutbox({
    measureBytes: message =>
      new TextEncoder().encode(serializeBridgeMessage(message)).length,
    send: message => post(message),
    onOverflow: detail => post({
      type: 'outboxOverflow',
      sequence: detail.sequence,
      acknowledgedRevision: detail.acknowledgedRevision,
      queueDepth: detail.queueDepth,
      queuedBytes: detail.queuedBytes,
      queueAgeMs: detail.queueAgeMs,
      inFlightAgeMs: detail.inFlightAgeMs,
      lastSentRevision: detail.lastSentRevision,
      reason: detail.reason,
      documentId,
      sessionId,
    }),
  });
}

let changeOutbox = createChangeOutbox();

function readRuntimeDiagnostics() {
  const memory = performance.memory;
  return {
    jsHeapUsedBytes: memory && Number.isFinite(memory.usedJSHeapSize)
      ? Math.round(memory.usedJSHeapSize)
      : null,
    jsHeapTotalBytes: memory && Number.isFinite(memory.totalJSHeapSize)
      ? Math.round(memory.totalJSHeapSize)
      : null,
  };
}

function requestEditorMeasure() {
  if (!view || resizeFrame !== null) return;
  resizeFrame = window.requestAnimationFrame(() => {
    resizeFrame = null;
    if (view) view.requestMeasure();
  });
}

function startEditorSizeObservation(mount) {
  stopEditorSizeObservation();
  if (typeof ResizeObserver === 'function') {
    editorResizeObserver = new ResizeObserver(requestEditorMeasure);
    editorResizeObserver.observe(mount);
    editorResizeObserver.observe(view.dom);
  }
  window.addEventListener('resize', requestEditorMeasure, { passive: true });
  if (window.visualViewport) {
    window.visualViewport.addEventListener('resize', requestEditorMeasure, {
      passive: true,
    });
    window.visualViewport.addEventListener('scroll', requestEditorMeasure, {
      passive: true,
    });
  }
}

function stopEditorSizeObservation() {
  if (editorResizeObserver) {
    editorResizeObserver.disconnect();
    editorResizeObserver = null;
  }
  window.removeEventListener('resize', requestEditorMeasure);
  if (window.visualViewport) {
    window.visualViewport.removeEventListener('resize', requestEditorMeasure);
    window.visualViewport.removeEventListener('scroll', requestEditorMeasure);
  }
  if (resizeFrame !== null) {
    window.cancelAnimationFrame(resizeFrame);
    resizeFrame = null;
  }
}

function applyPresentation(value) {
  const next = normalizePresentation(value);
  if (!next) return false;

  activePresentation = next;
  editorFontSize = next.fontSize;
  const root = document.documentElement;
  const fontFamily = next.fontFamily === 'system'
    ? 'system-ui, sans-serif'
    : 'ui-monospace, SFMono-Regular, Menlo, monospace';

  root.lang = next.languageTag;
  root.dir = next.fallbackDirection;
  root.dataset.theme = next.brightness;
  root.dataset.keyboardVisible = next.keyboardVisible ? 'true' : 'false';
  root.style.colorScheme = next.brightness;
  root.style.setProperty('--cm-font-size', `${next.fontSize}px`);
  root.style.setProperty('--cm-line-height', String(next.lineHeight));
  root.style.setProperty('--cm-font-family', fontFamily);
  root.style.setProperty('--cm-surface', next.surface);
  root.style.setProperty('--cm-foreground', next.foreground);
  root.style.setProperty('--cm-muted', next.muted);
  root.style.setProperty('--cm-accent', next.accent);
  root.style.setProperty('--cm-border', next.border);
  root.style.setProperty('--cm-selection', next.selectionBackground);
  root.style.setProperty('--cm-active-line', next.activeLineBackground);
  root.style.setProperty('--cm-gutter-background', next.gutterBackground);
  root.style.setProperty('--cm-gutter-foreground', next.gutterForeground);
  root.style.setProperty('--cm-cursor', next.cursor);
  root.style.setProperty(
    '--cm-flutter-viewport-width',
    `${next.viewportWidth}px`,
  );
  root.style.setProperty(
    '--cm-flutter-viewport-height',
    `${next.viewportHeight}px`,
  );
  root.style.setProperty('--cm-flutter-device-pixel-ratio', String(next.devicePixelRatio));
  root.style.setProperty('--cm-safe-area-top', `${next.safeAreaTop}px`);
  root.style.setProperty('--cm-safe-area-bottom', `${next.safeAreaBottom}px`);
  root.style.setProperty(
    '--cm-keyboard-inset-bottom',
    `${next.keyboardInsetBottom}px`,
  );

  if (view) {
    view.contentDOM.lang = next.languageTag;
    view.contentDOM.dir = next.fallbackDirection;
    // Reconfigure only the presentation compartment. The document,
    // selection, history, focus and active IME composition remain in the
    // existing EditorView.
    view.dispatch({
      effects: presentationCompartment.reconfigure(
        createPresentationExtensions(next),
      ),
    });
    requestEditorMeasure();
  }
  return true;
}

function postSelection() {
  if (!view || !editorId || suppressOutboundChanges) return;
  const selection = view.state.selection.main;
  post({
    type: 'selection',
    anchor: selection.anchor,
    head: selection.head,
    hasFocus: view.hasFocus,
  });
}

function createEditorState(documentText) {
  const state = createEditorStateFromDocument({
    EditorState,
    document: documentText,
    extensions: [
      ...createCoreEditorExtensions({
        presentationCompartment,
        presentation: activePresentation,
        automaticLineDirection,
        readOnly: editorReadOnly,
      }),
      createDocumentChangeFilter({
        getRevision: () => revision,
        getDocumentUtf8ByteLength: (baseDocument) =>
          baseDocument === trackedDocument
            ? documentUtf8ByteLength
            : measureDocumentUtf8Bytes(baseDocument.toString()),
        onReject: (reason) => {
          document.documentElement.dataset.editorEditRejected = reason;
        },
      }),
      EditorView.updateListener.of((update) => {
        if (update.docChanged && !suppressOutboundChanges) {
          let batch;
          try {
            batch = createDocumentChangeBatch({
              changeSet: update.changes,
              baseDocument: update.startState.doc,
              nextDocument: update.state.doc,
              baseRevision: revision,
              baseDocumentUtf8ByteLength: documentUtf8ByteLength,
            });
          } catch {
            // The state filter normally rejects invalid/oversized transactions.
            // If an invariant still fails after dispatch, block deltas and
            // recover from one authoritative snapshot rather than dropping it.
            if (revision < Number.MAX_SAFE_INTEGER) {
              revision += 1;
              try {
                documentUtf8ByteLength = measureDocumentUtf8Bytes(
                  update.state.doc.toString(),
                );
              } catch {
                documentUtf8ByteLength = Number.MAX_SAFE_INTEGER;
              }
              trackedDocument = update.state.doc;
              changeOutbox.invalidate('invalid_batch', revision);
            } else {
              post({ type: 'error', code: 'protocol_mismatch' });
            }
          }

          if (batch) {
            revision = batch.message.sequence;
            documentUtf8ByteLength = batch.documentUtf8ByteLength;
            trackedDocument = update.state.doc;
            delete document.documentElement.dataset.editorEditRejected;

            try {
              changeOutbox.enqueue(batch.message);
            } catch {
              // Serialization/transport failure occurs after this transaction
              // has already consumed its revision. Invalidate at that exact
              // revision; never increment it a second time.
              changeOutbox.invalidate('invalid_batch', revision);
            }
          }
        }

        if (update.selectionSet || update.focusChanged) {
          postSelection();
        }
      }),
    ],
  });
  trackedDocument = state.doc;
  return state;
}

function initializeEditor(documentText) {
  const mount = view ? null : document.querySelector('#editor');
  const result = attachSingleEditorView({
    currentView: view,
    state: createEditorState(documentText),
    parent: mount,
    createView: options => new EditorView(options),
  });

  view = result.view;
  if (result.created) startEditorSizeObservation(mount);
}

function setFontSize(nextSize) {
  if (!Number.isFinite(nextSize)) return;
  const bounded = Math.max(14, Math.min(32, Math.round(nextSize)));
  applyPresentation({ ...activePresentation, fontSize: bounded });
}

function setReadOnly(readOnly) {
  if (typeof readOnly !== 'boolean' || !view || !editorId) return false;
  if (editorReadOnly === readOnly) return true;

  try {
    view.dispatch({
      effects: readOnlyCompartment.reconfigure(
        createReadOnlyExtensions(readOnly),
      ),
    });
    editorReadOnly = readOnly;
    return true;
  } catch {
    return false;
  }
}

function undoEditorChange() {
  return Boolean(view && !editorReadOnly && undo(view));
}

function redoEditorChange() {
  return Boolean(view && !editorReadOnly && redo(view));
}

const runtime = ensureSingletonRuntime(window, protocolVersion, () => {
  return {
  initialize(payload) {
    if (!payload ||
        !isValidIdentity(payload.editorId) ||
        !isValidIdentity(payload.documentId) ||
        !isValidIdentity(payload.sessionId) ||
        typeof payload.document !== 'string' ||
        (payload.readOnly !== undefined && typeof payload.readOnly !== 'boolean') ||
        !Number.isSafeInteger(payload.revision) ||
        payload.revision < 0) {
      post({ type: 'error', code: 'invalid_initialize_payload' });
      return;
    }

    const requestedReadOnly = payload.readOnly ?? false;
    let initialDocumentUtf8ByteLength;
    try {
      initialDocumentUtf8ByteLength = measureDocumentUtf8Bytes(
        payload.document,
      );
    } catch {
      post({ type: 'error', code: 'invalid_initialize_payload' });
      return;
    }

    // Repeated initialization for the same identity must never replace a
    // document that may already contain accepted or in-flight user edits.
    if (editorId === payload.editorId) {
      const sameSession =
        documentId === payload.documentId &&
        sessionId === payload.sessionId &&
        view !== null &&
        revision === payload.revision &&
        editorReadOnly === requestedReadOnly &&
        view.state.doc.toString() === payload.document;
      if (!sameSession) {
        post({ type: 'error', code: 'protocol_mismatch' });
        return;
      }

      const previousSuppress = suppressOutboundChanges;
      suppressOutboundChanges = true;
      const presentationAccepted = applyPresentation(
        payload.presentation ?? DEFAULT_PRESENTATION,
      );
      suppressOutboundChanges = previousSuppress;
      if (!presentationAccepted) {
        post({ type: 'error', code: 'protocol_mismatch' });
        return;
      }

      post({
        type: 'initialized',
        sequence: revision,
        ...readRuntimeDiagnostics(),
      });
      postSelection();
      return;
    }

    // A session starts with a fresh immutable EditorState built directly from
    // the accepted Markdown source. The EditorView itself is created lazily
    // once per page and reused for later document sessions via setState().
    editorReadOnly = requestedReadOnly;
    documentUtf8ByteLength = initialDocumentUtf8ByteLength;
    editorId = payload.editorId;
    documentId = payload.documentId;
    sessionId = payload.sessionId;
    revision = payload.revision;
    changeOutbox.reset(revision);

    const previousSuppress = suppressOutboundChanges;
    suppressOutboundChanges = true;
    try {
      if (!applyPresentation(payload.presentation ?? DEFAULT_PRESENTATION)) {
        post({ type: 'error', code: 'protocol_mismatch' });
        return;
      }
      initializeEditor(payload.document);
    } catch {
      post({ type: 'error', code: 'protocol_mismatch' });
      return;
    } finally {
      suppressOutboundChanges = previousSuppress;
    }

    post({
      type: 'initialized',
      sequence: revision,
      ...readRuntimeDiagnostics(),
    });
    postSelection();
  },

  replaceDocument(payload) {
    if (!view || !editorId) return false;
    try {
      return applyExternalDocumentReplacement({
        view,
        payload,
        currentRevision: revision,
        currentEditorId: editorId,
        currentDocumentId: documentId,
        currentSessionId: sessionId,
      });
    } catch {
      post({ type: 'error', code: 'invalid_replace_document_payload' });
      return false;
    }
  },

  async requestSnapshot(
    requestId,
    requestedDocumentId,
    requestedSessionId,
    isResync = false,
  ) {
    if (typeof requestId !== 'string' ||
        requestId.length > 64 ||
        !/^host-snapshot-[1-9][0-9]*$/.test(requestId) ||
        !view ||
        !editorId ||
        requestedDocumentId !== documentId ||
        requestedSessionId !== sessionId) {
      return;
    }

    // Capture one immutable tuple before hashing; its revision and text refer
    // to the same CodeMirror state, regardless of async digest duration.
    const snapshotEditorId = editorId;
    const snapshotDocumentId = documentId;
    const snapshotSessionId = sessionId;
    const snapshotRevision = revision;
    if (isResync &&
        !changeOutbox.beginSnapshotFence(requestId, snapshotRevision)) {
      post({
        type: 'error',
        requestId,
        documentId: snapshotDocumentId,
        sessionId: snapshotSessionId,
        code: 'snapshot_fence_failed',
      });
      return;
    }
    const snapshotDocument = view.state.doc.toString();
    const selection = {
      anchor: view.state.selection.main.anchor,
      head: view.state.selection.main.head,
    };

    try {
      const checksum = await sha256Utf8(snapshotDocument);
      if (editorId !== snapshotEditorId ||
          documentId !== snapshotDocumentId ||
          sessionId !== snapshotSessionId) {
        return;
      }
      const posted = post({
        type: 'snapshot',
        requestId,
        documentId: snapshotDocumentId,
        sessionId: snapshotSessionId,
        sequence: snapshotRevision,
        document: snapshotDocument,
        checksum,
        selection,
      });
      if (isResync && posted) {
        changeOutbox.markSnapshotSent(requestId, snapshotRevision);
      }
    } catch {
      if (editorId === snapshotEditorId &&
          documentId === snapshotDocumentId &&
          sessionId === snapshotSessionId) {
        post({
          type: 'error',
          requestId,
          documentId: snapshotDocumentId,
          sessionId: snapshotSessionId,
          code: 'snapshot_checksum_failed',
        });
      }
    }
  },

  acknowledgeChangeBatch(acceptedRevision) {
    if (!Number.isSafeInteger(acceptedRevision) || acceptedRevision < 0) {
      return false;
    }
    return changeOutbox.acknowledge(acceptedRevision);
  },

  resumeOutboxFromSnapshot(requestId, acceptedRevision, acceptedDocumentId, acceptedSessionId) {
    if (acceptedDocumentId !== documentId ||
        acceptedSessionId !== sessionId ||
        !Number.isSafeInteger(acceptedRevision) ||
        acceptedRevision < 0) {
      return false;
    }
    return changeOutbox.resumeFromSnapshot(requestId, acceptedRevision);
  },

  selectAll() {
    if (!view) return;
    view.dispatch({
      selection: {
        anchor: 0,
        head: view.state.doc.length,
      },
    });
    view.focus();
    postSelection();
  },

  focusEditor() {
    if (!view) return;
    view.focus();
    postSelection();
  },

  blurEditor() {
    if (!view) return;
    view.contentDOM.blur();
    postSelection();
  },

  undo: undoEditorChange,
  redo: redoEditorChange,
  setReadOnly,
  setFontSize,

  setPresentation(presentation) {
    if (!applyPresentation(presentation)) {
      post({ type: 'error', code: 'invalid_presentation' });
    }
  },

  closeDocument() {
    if (!view) return;
    editorId = null;
    documentId = null;
    sessionId = null;
    revision = 0;
    documentUtf8ByteLength = 0;
    trackedDocument = null;
    changeOutbox.reset(0);
    const previousSuppress = suppressOutboundChanges;
    suppressOutboundChanges = true;
    try {
      editorReadOnly = false;
      view.dispatch({
        changes: {
          from: 0,
          to: view.state.doc.length,
          insert: '',
        },
        selection: { anchor: 0, head: 0 },
        effects: readOnlyCompartment.reconfigure(
          createReadOnlyExtensions(false),
        ),
      });
    } finally {
      trackedDocument = view.state.doc;
      suppressOutboundChanges = previousSuppress;
    }
  },

  healthCheck() {
    return Boolean(view && view.dom.isConnected);
  },

  disposeEditor() {
    editorId = null;
    documentId = null;
    sessionId = null;
    revision = 0;
    documentUtf8ByteLength = 0;
    trackedDocument = null;
    editorReadOnly = false;
    changeOutbox.reset(0);
    stopEditorSizeObservation();
    if (heartbeatTimer !== null) {
      window.clearInterval(heartbeatTimer);
      heartbeatTimer = null;
    }
    if (view) {
      view.destroy();
      view = null;
    }
    if (window.__observantCodeMirrorRuntime?.api === api) {
      delete window.__observantCodeMirrorRuntime;
    }
    if (window.ObservantCodeMirror === api) {
      window.ObservantCodeMirror = null;
    }
  },
  };
});

const api = runtime.api;
window.ObservantCodeMirror = api;
let heartbeatTimer = null;
if (runtime.created) {
  heartbeatTimer = window.setInterval(() => {
    if (editorId) {
      post({ type: 'heartbeat', timestamp: Date.now() });
    }
  }, 1000);

  window.addEventListener('pagehide', () => {
    if (heartbeatTimer !== null) {
      window.clearInterval(heartbeatTimer);
      heartbeatTimer = null;
    }
    api.disposeEditor();
  });
}

post({ type: 'ready' });
