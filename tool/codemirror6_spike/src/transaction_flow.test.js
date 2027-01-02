import assert from 'node:assert/strict';
import test from 'node:test';
import { history, redo, undo } from '@codemirror/commands';
import { EditorState } from '@codemirror/state';

import { RevisionChangeOutbox } from './change_outbox.js';

import {
  applyExternalDocumentReplacement,
  createDocumentChangeBatch,
  createDocumentChangeFilter,
  getDocumentChangeFailureCode,
  measureDocumentUtf8Bytes,
} from './transaction_flow.js';

const encoder = new TextEncoder();
const editorIdentity = {
  currentEditorId: 'editor-1',
  currentDocumentId: 'note-1',
  currentSessionId: 'session-1',
};

function applyReplacement(options) {
  return applyExternalDocumentReplacement({
    ...editorIdentity,
    ...options,
  });
}

function createModel(document, { maxDocumentBytes = 2 * 1024 * 1024 } = {}) {
  let revision = 0;
  let byteLength = measureDocumentUtf8Bytes(document, { maxDocumentBytes });
  const model = {
    state: EditorState.create({
      doc: document,
      extensions: [
        createDocumentChangeFilter({
          getRevision: () => revision,
          getDocumentUtf8ByteLength: () => byteLength,
          maxDocumentBytes,
        }),
      ],
    }),
    get revision() { return revision; },
    get byteLength() { return byteLength; },
    accept(transaction) {
      if (transaction.docChanged) {
        const batch = createDocumentChangeBatch({
          changeSet: transaction.changes,
          baseDocument: transaction.startState.doc,
          nextDocument: transaction.newDoc,
          baseRevision: revision,
          baseDocumentUtf8ByteLength: byteLength,
          maxDocumentBytes,
        });
        revision = batch.message.sequence;
        byteLength = batch.documentUtf8ByteLength;
        this.state = transaction.state;
        return batch;
      }
      this.state = transaction.state;
      return null;
    },
  };
  return model;
}

class StateBackedView {
  constructor(state) {
    this.state = state;
    this.dispatchCount = 0;
  }

  dispatch(spec) {
    this.dispatchCount += 1;
    this.state = this.state.update(spec).state;
  }
}

test('serializes multiple disjoint ranges against the same immutable UTF-16 base', () => {
  const model = createModel('A🙂B');
  const transaction = model.state.update({
    changes: [
      { from: 0, to: 1, insert: 'مرحبا' },
      { from: 3, to: 4, insert: '文' },
    ],
  });

  const batch = createDocumentChangeBatch({
    changeSet: transaction.changes,
    baseDocument: model.state.doc,
    nextDocument: transaction.newDoc,
    baseRevision: 7,
    baseDocumentUtf8ByteLength: model.byteLength,
  });

  assert.deepEqual(batch.message, {
    type: 'change',
    sequence: 8,
    baseRevision: 7,
    changes: [
      { from: 0, to: 1, insert: 'مرحبا' },
      { from: 3, to: 4, insert: '文' },
    ],
  });
  assert.equal(transaction.newDoc.toString(), 'مرحبا🙂文');
  assert.equal(
    batch.documentUtf8ByteLength,
    encoder.encode('مرحبا🙂文').length,
  );
  assert.equal(Object.hasOwn(batch.message, 'document'), false);
  assert.ok(Object.isFrozen(batch.message));
  assert.ok(Object.isFrozen(batch.message.changes));
});

test('one CodeMirror transaction consumes one revision even when it contains multiple ranges', () => {
  const model = createModel('alpha beta gamma');
  const first = model.state.update({
    changes: [
      { from: 0, to: 5, insert: 'ألفا' },
      { from: 11, to: 16, insert: 'ثالث' },
    ],
  });
  const firstBatch = model.accept(first);
  assert.equal(firstBatch.message.baseRevision, 0);
  assert.equal(firstBatch.message.sequence, 1);

  const second = model.state.update({
    changes: { from: model.state.doc.length, insert: ' 🙂' },
  });
  const secondBatch = model.accept(second);
  assert.equal(secondBatch.message.baseRevision, 1);
  assert.equal(secondBatch.message.sequence, 2);
  assert.equal(model.revision, 2);
  assert.equal(
    model.byteLength,
    encoder.encode('ألفا beta ثالث 🙂').length,
  );
});

test('incremental UTF-8 accounting handles Arabic, combining marks, and supplementary characters', () => {
  const model = createModel('plain🙂');
  const transaction = model.state.update({
    changes: { from: 0, to: 5, insert: 'مُرَكَّب' },
  });
  const batch = createDocumentChangeBatch({
    changeSet: transaction.changes,
    baseDocument: model.state.doc,
    nextDocument: transaction.newDoc,
    baseRevision: 0,
    baseDocumentUtf8ByteLength: model.byteLength,
  });

  assert.equal(
    batch.documentUtf8ByteLength,
    encoder.encode(transaction.newDoc.toString()).length,
  );
});

test('rejects split surrogate boundaries and malformed inserted UTF-16', () => {
  const model = createModel('A🙂B');
  const splitRange = {
    length: model.state.doc.length,
    iterChanges(callback) {
      callback(2, 2, 2, 3, { toString: () => 'x' });
    },
  };
  assert.throws(
    () => createDocumentChangeBatch({
      changeSet: splitRange,
      baseDocument: model.state.doc,
      nextDocument: model.state.doc,
      baseRevision: 0,
      baseDocumentUtf8ByteLength: model.byteLength,
    }),
    error => error.code === 'split_surrogate_pair',
  );

  const malformedInsert = {
    length: model.state.doc.length,
    iterChanges(callback) {
      callback(0, 0, 0, 1, { toString: () => String.fromCharCode(0xd800) });
    },
  };
  assert.throws(
    () => createDocumentChangeBatch({
      changeSet: malformedInsert,
      baseDocument: model.state.doc,
      nextDocument: { length: model.state.doc.length + 1 },
      baseRevision: 0,
      baseDocumentUtf8ByteLength: model.byteLength,
    }),
    error => error.code === 'malformed_utf16',
  );
});

test('rejects inconsistent lengths, exhausted revisions, and oversized results', () => {
  const model = createModel('small');
  const transaction = model.state.update({
    changes: { from: 5, insert: 'x'.repeat(10) },
  });

  assert.throws(
    () => createDocumentChangeBatch({
      changeSet: transaction.changes,
      baseDocument: model.state.doc,
      nextDocument: transaction.newDoc,
      baseRevision: Number.MAX_SAFE_INTEGER,
      baseDocumentUtf8ByteLength: model.byteLength,
    }),
    error => error.code === 'revision_exhausted',
  );

  assert.throws(
    () => createDocumentChangeBatch({
      changeSet: transaction.changes,
      baseDocument: model.state.doc,
      nextDocument: model.state.doc,
      baseRevision: 0,
      baseDocumentUtf8ByteLength: model.byteLength,
    }),
    error => error.code === 'transaction_length_mismatch',
  );

  // Build an unfiltered transaction here so the batch serializer itself,
  // rather than the live-state ChangeFilter, is the layer under test.
  const boundedBase = EditorState.create({ doc: '12345' });
  const tooLarge = boundedBase.update({
    changes: { from: 5, insert: '6789' },
  });
  assert.throws(
    () => createDocumentChangeBatch({
      changeSet: tooLarge.changes,
      baseDocument: boundedBase.doc,
      nextDocument: tooLarge.newDoc,
      baseRevision: 0,
      baseDocumentUtf8ByteLength: 5,
      maxDocumentBytes: 8,
    }),
    error => error.code === 'document_too_large',
  );
});

test('change filter rejects edits that would exceed the shared UTF-8 document limit', () => {
  const model = createModel('12345', { maxDocumentBytes: 8 });
  const rejected = model.state.update({
    changes: { from: 5, insert: '6789' },
  });

  assert.equal(rejected.newDoc.toString(), '12345');
  assert.equal(rejected.docChanged, false);
  assert.equal(model.byteLength, 5);
});

test('compare-and-swap rejects a stale external replacement without dispatch', () => {
  const model = createModel('accepted');
  const view = new StateBackedView(model.state);
  const applied = applyReplacement({
    view,
    currentRevision: 4,
    payload: {
      editorId: 'editor-1',
      documentId: 'note-1',
      sessionId: 'session-1',
      expectedRevision: 3,
      document: 'stale overwrite',
      selection: { anchor: 0, head: 5 },
    },
  });

  assert.equal(applied, false);
  assert.equal(view.dispatchCount, 0);
  assert.equal(view.state.doc.toString(), 'accepted');
});

test('compare-and-swap rejects a replacement from a retired editor session', () => {
  const model = createModel('accepted');
  const view = new StateBackedView(model.state);
  const applied = applyReplacement({
    view,
    currentRevision: 0,
    currentEditorId: 'editor-2',
    currentDocumentId: 'note-2',
    currentSessionId: 'session-2',
    payload: {
      expectedRevision: 0,
      editorId: 'editor-1',
      documentId: 'note-1',
      sessionId: 'session-1',
      document: 'old session overwrite',
      selection: { anchor: 0, head: 5 },
    },
  });

  assert.equal(applied, false);
  assert.equal(view.dispatchCount, 0);
  assert.equal(view.state.doc.toString(), 'accepted');
});

test('external replacement is one explicit transaction and preserves Markdown source exactly', () => {
  const model = createModel('# Original\n\nمرحبا 🙂');
  const view = new StateBackedView(model.state);
  const markdown = '# **عنوان**\n\n```text\nsource <tag>\n```';

  const accepted = applyReplacement({
    view,
    currentRevision: 9,
    payload: {
      editorId: 'editor-1',
      documentId: 'note-1',
      sessionId: 'session-1',
      expectedRevision: 9,
      document: markdown,
      selection: { anchor: 0, head: 4 },
    },
  });

  assert.equal(accepted, true);
  assert.equal(view.dispatchCount, 1);
  assert.equal(view.state.doc.toString(), markdown);
  assert.equal(view.state.selection.main.anchor, 0);
  assert.equal(view.state.selection.main.head, 4);
});

test('same-document replacement updates only selection and does not create a text revision', () => {
  const model = createModel('same Markdown 🙂');
  const view = new StateBackedView(model.state);

  const accepted = applyReplacement({
    view,
    currentRevision: 2,
    payload: {
      editorId: 'editor-1',
      documentId: 'note-1',
      sessionId: 'session-1',
      expectedRevision: 2,
      document: 'same Markdown 🙂',
      selection: { anchor: 0, head: 4 },
    },
  });

  assert.equal(accepted, true);
  assert.equal(view.dispatchCount, 1);
  assert.equal(view.state.doc.toString(), 'same Markdown 🙂');
  assert.equal(view.state.selection.main.anchor, 0);
  assert.equal(view.state.selection.main.head, 4);

  const noOp = applyReplacement({
    view,
    currentRevision: 2,
    payload: {
      editorId: 'editor-1',
      documentId: 'note-1',
      sessionId: 'session-1',
      expectedRevision: 2,
      document: 'same Markdown 🙂',
      selection: { anchor: 0, head: 4 },
    },
  });
  assert.equal(noOp, true);
  assert.equal(view.dispatchCount, 1);
});

test('replacement payload and selection reject invalid shapes and surrogate offsets', () => {
  const model = createModel('A🙂B');
  const view = new StateBackedView(model.state);

  assert.throws(
    () => applyReplacement({
      view,
      currentRevision: 0,
      payload: {
        editorId: 'editor-1',
      documentId: 'note-1',
      sessionId: 'session-1',
      expectedRevision: 0,
        document: 'valid',
        selection: { anchor: 0, head: 5 },
        extra: true,
      },
    }),
    error => error.code === 'invalid_replace_document_payload',
  );

  assert.throws(
    () => applyReplacement({
      view,
      currentRevision: 0,
      payload: {
        editorId: 'editor-1',
      documentId: 'note-1',
      sessionId: 'session-1',
      expectedRevision: 0,
        document: 'A🙂B',
        selection: { anchor: 2, head: 2 },
      },
    }),
    error => error.code === 'invalid_selection',
  );
});

test('change filter resolves the exact transaction start document byte count', () => {
  const source = 'first';
  let observedDocument = null;
  const state = EditorState.create({
    doc: source,
    extensions: [
      createDocumentChangeFilter({
        getRevision: () => 0,
        getDocumentUtf8ByteLength: document => {
          observedDocument = document;
          return encoder.encode(document.toString()).length;
        },
      }),
    ],
  });
  state.update({changes: {from: 0, to: 5, insert: 'second'}});
  assert.equal(observedDocument, state.doc);
  assert.equal(observedDocument.toString(), source);
});


test('maps ChangeBatch failures to stable codes and hides arbitrary exception text', () => {
  assert.equal(
    getDocumentChangeFailureCode({ code: 'transaction_length_mismatch' }),
    'transaction_length_mismatch',
  );
  assert.equal(
    getDocumentChangeFailureCode(new Error('private Markdown must not be logged')),
    'unexpected_exception',
  );
  assert.equal(
    getDocumentChangeFailureCode({ code: 'untrusted_user_value' }),
    'unexpected_exception',
  );
  assert.equal(
    getDocumentChangeFailureCode({
      get code() { throw new Error('getter text is not diagnostic data'); },
    }),
    'unexpected_exception',
  );
});

test('labels unexpected CodeMirror ChangeSet serialization errors without exposing the exception', () => {
  const model = createModel('safe');
  const brokenChangeSet = {
    length: model.state.doc.length,
    iterChanges() {
      throw new Error('document contents must never reach diagnostics');
    },
  };
  assert.throws(
    () => createDocumentChangeBatch({
      changeSet: brokenChangeSet,
      baseDocument: model.state.doc,
      nextDocument: model.state.doc,
      baseRevision: 0,
      baseDocumentUtf8ByteLength: model.byteLength,
    }),
    error => error.code === 'change_serialization_failed',
  );
});

test('production Outbox reports a precise code for invalid message shape', () => {
  const overflows = [];
  const outbox = new RevisionChangeOutbox({
    measureBytes: message => new TextEncoder().encode(JSON.stringify(message)).length,
    send: () => true,
    onOverflow: detail => overflows.push(detail),
  });

  assert.equal(outbox.enqueue(null), false);
  assert.equal(overflows.length, 1);
  assert.equal(overflows[0].reason, 'invalid_batch');
  assert.equal(overflows[0].failureStage, 'outbox_validation');
  assert.equal(overflows[0].failureCode, 'invalid_message_shape');
  outbox.reset(0);
});

test('production Outbox preserves the ChangeBatch creation failure stage and code', () => {
  const overflows = [];
  const outbox = new RevisionChangeOutbox({
    measureBytes: message => new TextEncoder().encode(JSON.stringify(message)).length,
    send: () => true,
    onOverflow: detail => overflows.push(detail),
  });

  assert.equal(outbox.invalidate('invalid_batch', 4, {
    failureStage: 'change_batch_creation',
    failureCode: 'transaction_length_mismatch',
  }), true);
  assert.equal(overflows.length, 1);
  assert.equal(overflows[0].reason, 'invalid_batch');
  assert.equal(overflows[0].failureStage, 'change_batch_creation');
  assert.equal(overflows[0].failureCode, 'transaction_length_mismatch');
  outbox.reset(0);
});

test('production Outbox separates revision validation from encoding failures', () => {
  const revisionOverflows = [];
  const revisionOutbox = new RevisionChangeOutbox({
    measureBytes: message => new TextEncoder().encode(JSON.stringify(message)).length,
    send: () => true,
    onOverflow: detail => revisionOverflows.push(detail),
  });
  assert.equal(revisionOutbox.enqueue({
    type: 'change',
    baseRevision: 0,
    sequence: 2,
    changes: [{ from: 0, to: 0, insert: 'x' }],
  }), false);
  assert.equal(revisionOverflows[0].failureStage, 'outbox_validation');
  assert.equal(revisionOverflows[0].failureCode, 'invalid_revision_transition');
  revisionOutbox.reset(0);

  const encodingOverflows = [];
  const encodingOutbox = new RevisionChangeOutbox({
    measureBytes: () => { throw new Error('private encoder exception'); },
    send: () => true,
    onOverflow: detail => encodingOverflows.push(detail),
  });
  assert.equal(encodingOutbox.enqueue({
    type: 'change',
    baseRevision: 0,
    sequence: 1,
    changes: [{ from: 0, to: 0, insert: 'x' }],
  }), false);
  assert.equal(encodingOverflows[0].reason, 'message_encoding_failed');
  assert.equal(encodingOverflows[0].failureStage, 'outbox_encoding');
  assert.equal(encodingOverflows[0].failureCode, 'message_encoding_failed');
  encodingOutbox.reset(0);
});

test('production Outbox rejects unallowlisted diagnostic metadata without mutating its state', () => {
  const overflows = [];
  const outbox = new RevisionChangeOutbox({
    measureBytes: message => new TextEncoder().encode(JSON.stringify(message)).length,
    send: () => true,
    onOverflow: detail => overflows.push(detail),
  });
  assert.equal(outbox.invalidate('invalid_batch', 1, {
    failureStage: 'untrusted_value',
    failureCode: 'private_document',
  }), false);
  assert.equal(overflows.length, 0);
  assert.equal(outbox.stats.blocked, false);
  outbox.reset(0);
});

test('real CodeMirror History Undo/Redo serializes through the production Outbox', () => {
  const source = 'alpha x beta';
  let revision = 0;
  let byteLength = measureDocumentUtf8Bytes(source);
  const sent = [];
  const overflows = [];
  const outbox = new RevisionChangeOutbox({
    measureBytes: message => new TextEncoder().encode(JSON.stringify(message)).length,
    send: message => { sent.push(message); return true; },
    onOverflow: detail => { overflows.push(detail); },
    ackTimeoutMs: 10000,
  });

  const state = EditorState.create({
    doc: source,
    extensions: [
      history(),
      createDocumentChangeFilter({
        getRevision: () => revision,
        getDocumentUtf8ByteLength: () => byteLength,
      }),
    ],
  });
  let editorState = state;
  const view = {
    get state() {
      return editorState;
    },
    dispatch(spec) {
      const transaction = spec && typeof spec === 'object' &&
          spec.startState && spec.changes && spec.state
        ? spec
        : editorState.update(spec);
      editorState = transaction.state;
      if (!transaction.docChanged) return;

      const batch = createDocumentChangeBatch({
        changeSet: transaction.changes,
        baseDocument: transaction.startState.doc,
        nextDocument: transaction.newDoc,
        baseRevision: revision,
        baseDocumentUtf8ByteLength: byteLength,
      });
      revision = batch.message.sequence;
      byteLength = batch.documentUtf8ByteLength;
      assert.equal(outbox.enqueue(batch.message), true);
    },
  };

  view.dispatch({
    changes: [
      { from: 0, to: 5, insert: 'ألفا' },
      { from: 8, to: 12, insert: 'ثاني' },
    ],
    userEvent: 'input',
  });
  const edited = view.state.doc.toString();
  assert.equal(edited, 'ألفا x ثاني');
  assert.notEqual(edited, source);
  assert.equal(outbox.acknowledge(1), true);

  assert.equal(undo(view), true);
  assert.equal(view.state.doc.toString(), source);
  assert.equal(outbox.acknowledge(2), true);

  assert.equal(redo(view), true);
  assert.equal(view.state.doc.toString(), edited);
  assert.equal(outbox.acknowledge(3), true);

  assert.deepEqual(sent.map(message => message.sequence), [1, 2, 3]);
  assert.ok(sent.every(message =>
    message.sequence === message.baseRevision + 1 &&
    message.changes.length > 0
  ));
  assert.equal(revision, 3);
  assert.equal(byteLength, new TextEncoder().encode(edited).length);
  assert.deepEqual(overflows, []);
  outbox.reset(revision);
});
