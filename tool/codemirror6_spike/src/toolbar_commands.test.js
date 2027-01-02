import assert from 'node:assert/strict';
import test from 'node:test';
import { EditorState } from '@codemirror/state';
import { applyToolbarCommand } from './toolbar_commands.js';

function fakeView(source, selection = { anchor: 0, head: source.length }) {
  const view = {
    state: EditorState.create({ doc: source, selection }),
    focused: false,
    dispatch(spec) { this.state = this.state.update(spec).state; },
    focus() { this.focused = true; },
  };
  return view;
}

test('bold wraps the live CodeMirror selection and preserves a useful caret', () => {
  const view = fakeView('hello world', { anchor: 6, head: 11 });
  assert.equal(applyToolbarCommand({
    view, payload: { command: 'bold', expectedRevision: 4 },
    currentRevision: 4, isComposing: false,
  }), true);
  assert.equal(view.state.doc.toString(), 'hello **world**');
  assert.deepEqual(
    [view.state.selection.main.anchor, view.state.selection.main.head],
    [8, 13],
  );
  assert.equal(view.focused, true);
});

test('empty selection inserts a placeholder and selects its editable content', () => {
  const view = fakeView('abc', { anchor: 1, head: 1 });
  assert.equal(applyToolbarCommand({
    view, payload: { command: 'link', expectedRevision: 0 },
    currentRevision: 0, isComposing: false,
  }), true);
  assert.equal(view.state.doc.toString(), 'a[Link text](https://example.com)bc');
  assert.deepEqual(
    [view.state.selection.main.from, view.state.selection.main.to],
    [2, 11],
  );
});

test('line commands prefix every selected line in one transaction', () => {
  const view = fakeView('first\nsecond\nthird', { anchor: 0, head: 18 });
  assert.equal(applyToolbarCommand({
    view, payload: { command: 'checklist', expectedRevision: 2 },
    currentRevision: 2, isComposing: false,
  }), true);
  assert.equal(view.state.doc.toString(), '- [ ] first\n- [ ] second\n- [ ] third');
});

test('rejects stale revision, active composition, unsupported command and read-only state', () => {
  const view = fakeView('source');
  assert.equal(applyToolbarCommand({
    view, payload: { command: 'bold', expectedRevision: 1 },
    currentRevision: 2, isComposing: false,
  }), 'stale_editor_revision');
  assert.equal(applyToolbarCommand({
    view, payload: { command: 'bold', expectedRevision: 2 },
    currentRevision: 2, isComposing: true,
  }), 'composition_active');
  assert.equal(applyToolbarCommand({
    view, payload: { command: 'deleteAll', expectedRevision: 2 },
    currentRevision: 2, isComposing: false,
  }), 'invalid_toolbar_command');
  const locked = fakeView('source');
  locked.state = EditorState.create({ doc: 'source', extensions: EditorState.readOnly.of(true) });
  assert.equal(applyToolbarCommand({
    view: locked, payload: { command: 'bold', expectedRevision: 0 },
    currentRevision: 0, isComposing: false,
  }), false);
  assert.equal(locked.state.doc.toString(), 'source');
  assert.equal(applyToolbarCommand({
    view, payload: { command: 'bold', expectedRevision: 2, markdown: 'replacement' },
    currentRevision: 2, isComposing: false,
  }), 'invalid_toolbar_command');
});

test('supports italic, heading, bullet, numbered, quote and fenced code commands', () => {
  const cases = [
    ['italic', 'text', '*text*'],
    ['heading', 'text', '## text'],
    ['bulletList', 'text', '- text'],
    ['numberedList', 'text', '1. text'],
    ['quote', 'text', '> text'],
    ['code', 'text', '~~~\ntext\n~~~'],
  ];
  for (const [command, source, expected] of cases) {
    const view = fakeView(source);
    assert.equal(applyToolbarCommand({
      view, payload: { command, expectedRevision: 0 },
      currentRevision: 0, isComposing: false,
    }), true, command);
    assert.equal(view.state.doc.toString(), expected, command);
  }
});

test('preserves reverse selection direction when wrapping inline Markdown', () => {
  const view = fakeView('hello world', { anchor: 11, head: 6 });
  assert.equal(applyToolbarCommand({
    view, payload: { command: 'italic', expectedRevision: 0 },
    currentRevision: 0, isComposing: false,
  }), true);
  assert.equal(view.state.doc.toString(), 'hello *world*');
  assert.deepEqual(
    [view.state.selection.main.anchor, view.state.selection.main.head],
    [12, 7],
  );
});
