import { basicSetup } from 'codemirror';
import { markdown } from '@codemirror/lang-markdown';
import { EditorState } from '@codemirror/state';
import { EditorView } from '@codemirror/view';
import { automaticLineDirection } from './bidi.js';
import './style.css';
import packageMetadata from '../package.json';
import { ensureSingletonRuntime } from './runtime_singleton.js';

const protocolVersion = packageMetadata.observantProtocolVersion;
window.ObservantCodeMirrorProtocolVersion = protocolVersion;
let editorId = null;
let revision = 0;
let suppressOutboundChanges = false;
let view = null;
let editorFontSize = 16;

function post(message) {
  const channel = window.ObservantBridge;
  if (!channel || typeof channel.postMessage !== 'function') return;
  channel.postMessage(JSON.stringify({
    protocolVersion,
    editorId,
    ...message,
  }));
}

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

function postSelection() {
  if (!view || !editorId) return;
  const selection = view.state.selection.main;
  post({
    type: 'selection',
    anchor: selection.anchor,
    head: selection.head,
    hasFocus: view.hasFocus,
  });
}

function createEditor() {
  const mount = document.querySelector('#editor');
  if (!mount) throw new Error('editor_mount_missing');

  view = new EditorView({
    state: EditorState.create({
      doc: '',
      extensions: [
        basicSetup,
        markdown(),
        EditorView.lineWrapping,
        // Add native dir=auto to rendered lines, then let CodeMirror use each
        // line's computed direction for bidi-aware cursor and selection logic.
        automaticLineDirection,
        EditorView.perLineTextDirection.of(true),
        EditorView.contentAttributes.of({
          // A semantic LTR fallback for lines with no strong directional text.
          dir: 'ltr',
          'aria-label': 'محرر Markdown التجريبي',
          'aria-multiline': 'true',
        }),
        EditorView.updateListener.of((update) => {
          if (update.docChanged && !suppressOutboundChanges) {
            const changes = [];
            update.changes.iterChanges((fromA, toA, _fromB, _toB, inserted) => {
              changes.push({
                from: fromA,
                to: toA,
                insert: inserted.toString(),
              });
            });

            const baseRevision = revision;
            revision += 1;
            post({
              type: 'change',
              sequence: revision,
              baseRevision,
              changes,
            });
          }

          if (update.selectionSet || update.focusChanged) {
            postSelection();
          }
        }),
      ],
    }),
    parent: mount,
  });
}

function setFontSize(nextSize) {
  if (!Number.isFinite(nextSize)) return;
  editorFontSize = Math.max(14, Math.min(32, Math.round(nextSize)));
  document.documentElement.style.setProperty(
    '--cm-font-size',
    `${editorFontSize}px`,
  );
}

const runtime = ensureSingletonRuntime(window, protocolVersion, () => {
  createEditor();
  return {
  initialize(payload) {
    if (!payload || typeof payload.editorId !== 'string' ||
        typeof payload.document !== 'string' ||
        !Number.isInteger(payload.revision)) {
      post({ type: 'error', code: 'invalid_initialize_payload' });
      return;
    }

    editorId = payload.editorId;
    revision = payload.revision;
    suppressOutboundChanges = true;
    view.dispatch({
      changes: {
        from: 0,
        to: view.state.doc.length,
        insert: payload.document,
      },
      selection: { anchor: payload.document.length },
    });
    suppressOutboundChanges = false;
    post({
      type: 'initialized',
      sequence: revision,
      ...readRuntimeDiagnostics(),
    });
    postSelection();
  },

  replaceDocument(payload) {
    if (!view || !editorId || !payload ||
        typeof payload.document !== 'string' ||
        !payload.selection ||
        !Number.isInteger(payload.selection.anchor) ||
        !Number.isInteger(payload.selection.head) ||
        payload.selection.anchor < 0 ||
        payload.selection.head < 0 ||
        payload.selection.anchor > payload.document.length ||
        payload.selection.head > payload.document.length) {
      post({ type: 'error', code: 'invalid_replace_document_payload' });
      return;
    }

    view.dispatch({
      changes: {
        from: 0,
        to: view.state.doc.length,
        insert: payload.document,
      },
      selection: {
        anchor: payload.selection.anchor,
        head: payload.selection.head,
      },
    });
  },

  requestSnapshot(requestId) {
    if (typeof requestId !== 'string' || !view || !editorId) return;
    post({
      type: 'snapshot',
      requestId,
      sequence: revision,
      document: view.state.doc.toString(),
      selection: {
        anchor: view.state.selection.main.anchor,
        head: view.state.selection.main.head,
      },
    });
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

  setFontSize,

  closeDocument() {
    if (!view) return;
    editorId = null;
    revision = 0;
    suppressOutboundChanges = true;
    view.dispatch({
      changes: {
        from: 0,
        to: view.state.doc.length,
        insert: '',
      },
      selection: { anchor: 0, head: 0 },
    });
    suppressOutboundChanges = false;
  },

  healthCheck() {
    return Boolean(view && view.dom.isConnected);
  },

  disposeEditor() {
    editorId = null;
    revision = 0;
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
