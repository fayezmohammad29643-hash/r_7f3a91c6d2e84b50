import assert from 'node:assert/strict';
import test from 'node:test';

import { EditorState } from '@codemirror/state';

import {
  attachSingleEditorView,
  createEditorStateFromDocument,
} from './single_editor_view.js';

class FakeEditorView {
  constructor({ state, parent }) {
    this.state = state;
    this.parent = parent;
    this.setStateCalls = 0;
    this.dispatchCalls = 0;
    this.destroyCalls = 0;
  }

  setState(state) {
    this.state = state;
    this.setStateCalls += 1;
  }

  dispatch() {
    this.dispatchCalls += 1;
    throw new Error('session_initialization_must_not_dispatch_document_edits');
  }

  destroy() {
    this.destroyCalls += 1;
  }
}

function createState(document) {
  return createEditorStateFromDocument({
    EditorState,
    document,
    extensions: [],
  });
}

test('creates the first EditorState from the exact Markdown source', () => {
  const source = '# مرحباً 🙂\n\nSource remains unchanged.';
  const state = createState(source);
  const parent = {};

  let createCalls = 0;
  let receivedOptions;
  const result = attachSingleEditorView({
    state,
    parent,
    createView: options => {
      createCalls += 1;
      receivedOptions = options;
      return new FakeEditorView(options);
    },
  });

  assert.equal(result.created, true);
  assert.equal(createCalls, 1);
  assert.equal(receivedOptions.state, state);
  assert.equal(receivedOptions.parent, parent);
  assert.equal(result.view.state.doc.toString(), source);
  assert.equal(result.view.state.selection.main.anchor, source.length);
  assert.equal(result.view.state.selection.main.head, source.length);
  assert.equal(result.view.dispatchCalls, 0);
});

test('reuses one EditorView while each new note gets a fresh source-backed EditorState', () => {
  const firstSource = 'First note 🙂';
  const secondSource = '# الملاحظة الثانية\n\nEnglish';
  const parent = {};
  let createCalls = 0;

  const firstState = createState(firstSource);
  const first = attachSingleEditorView({
    state: firstState,
    parent,
    createView: options => {
      createCalls += 1;
      return new FakeEditorView(options);
    },
  });

  const secondState = createState(secondSource);
  const second = attachSingleEditorView({
    currentView: first.view,
    state: secondState,
    createView: () => {
      createCalls += 1;
      throw new Error('a_second_EditorView_must_not_be_created');
    },
  });

  assert.equal(first.created, true);
  assert.equal(second.created, false);
  assert.strictEqual(second.view, first.view);
  assert.equal(createCalls, 1);
  assert.equal(second.view.setStateCalls, 1);
  assert.equal(second.view.dispatchCalls, 0);
  assert.equal(second.view.state.doc.toString(), secondSource);
  assert.equal(second.view.state.selection.main.anchor, secondSource.length);
  assert.equal(second.view.state.selection.main.head, secondSource.length);
});

test('accepts an empty Markdown document without creating a placeholder editor state', () => {
  const state = createState('');

  assert.equal(state.doc.length, 0);
  assert.equal(state.selection.main.anchor, 0);
  assert.equal(state.selection.main.head, 0);
});

test('requires a mounted parent before creating the first EditorView', () => {
  let createCalls = 0;

  assert.throws(
    () => attachSingleEditorView({
      state: createState('source'),
      createView: () => {
        createCalls += 1;
        return new FakeEditorView({ state: createState('source'), parent: {} });
      },
    }),
    /editor_mount_missing/,
  );
  assert.equal(createCalls, 0);
});

test('fails closed when an existing view cannot accept a new EditorState', () => {
  assert.throws(
    () => attachSingleEditorView({
      currentView: {},
      state: createState('source'),
      parent: {},
      createView: () => new FakeEditorView({
        state: createState('unexpected'),
        parent: {},
      }),
    }),
    /editor_view_set_state_required/,
  );
});
