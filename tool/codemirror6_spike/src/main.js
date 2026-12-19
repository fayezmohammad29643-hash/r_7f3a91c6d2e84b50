import { basicSetup } from 'codemirror';
import { markdown } from '@codemirror/lang-markdown';
import { EditorState } from '@codemirror/state';
import { EditorView } from '@codemirror/view';
import './style.css';

const protocolVersion = 1;
let editorId = null;
let revision = 0;
let suppressOutboundChanges = false;
let view = null;

function post(message) {
  const channel = window.ObservantBridge;
  if (!channel || typeof channel.postMessage !== 'function') return;
  channel.postMessage(JSON.stringify({
    protocolVersion,
    editorId,
    ...message,
  }));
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
        EditorView.updateListener.of((update) => {
          if (!update.docChanged || suppressOutboundChanges) return;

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
        }),
      ],
    }),
    parent: mount,
  });
}

window.ObservantCodeMirror = {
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
    post({ type: 'initialized', sequence: revision });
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
};

createEditor();
post({ type: 'ready' });
