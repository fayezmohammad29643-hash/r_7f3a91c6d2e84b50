import assert from 'node:assert/strict';
import test from 'node:test';
import { history, redo, undo } from '@codemirror/commands';
import { codeFolding, foldedRanges } from '@codemirror/language';
import { EditorState } from '@codemirror/state';
import { observantMarkdownSupport } from './markdown_language.js';
import {
  CALLOUT_TYPE_OPTIONS,
  calloutBackspaceCommand,
  calloutEnterCommand,
  deleteSelectedCallout,
  getCalloutDeletionRange,
  shouldAcceptCalloutLongPress,
  focusCalloutTitle,
  initialCalloutFoldEffect,
  setCalloutType,
  toggleCalloutFold,
} from './callout_interactions.js';
import { findCalloutAtPosition } from './callout_decorations.js';

function createState(source, cursor = 0) {
  return EditorState.create({
    doc: source,
    selection: { anchor: cursor },
    extensions: [history({ newGroupDelay: 0 }), observantMarkdownSupport, codeFolding()],
  });
}

class StateCommandView {
  constructor(state) {
    this.state = state;
    this.dispatch = this.dispatch.bind(this);
  }
  dispatch(spec) {
    this.state = spec?.state && spec?.startState ? spec.state : this.state.update(spec).state;
  }
  focus() {}
}

function isFolded(state, callout) {
  let found = false;
  foldedRanges(state).between(callout.bodyFrom, callout.to, (from, to) => {
    if (from <= callout.bodyFrom && to >= callout.to) found = true;
  });
  return found;
}

test('parses type, title, body and fold token offsets against the Markdown source', () => {
  const source = '> [!WARNING]- مراجعة 🙂\n> Body';
  const state = createState(source, source.indexOf('Body'));
  const callout = findCalloutAtPosition(state, state.selection.main.head);
  assert.ok(callout);
  assert.equal(callout.type, 'warning');
  assert.equal(source.slice(callout.typeFrom, callout.typeTo), 'WARNING');
  assert.equal(source.slice(callout.titleFrom, callout.titleTo), 'مراجعة 🙂');
  assert.equal(callout.fold, '-');
  assert.equal(source.slice(callout.bodyFrom, callout.to), '> Body');
});

test('the type picker command changes only the type token in one transaction', () => {
  const source = '> [!WARNING]- Title\n> Body **bold**';
  const state = createState(source, source.indexOf('Body'));
  const callout = findCalloutAtPosition(state, state.selection.main.head);
  const view = new StateCommandView(state);
  assert.equal(setCalloutType(view, callout, 'tip'), true);
  assert.equal(view.state.doc.toString(), '> [!tip]- Title\n> Body **bold**');
  assert.equal(CALLOUT_TYPE_OPTIONS.some(option => option.type === 'tip'), true);
  assert.equal(setCalloutType(view, callout, 'tip'), false);
});

test('empty title placeholder is visual only and creates a real title insertion point', () => {
  const source = '> [!NOTE]\n> Body';
  const state = createState(source, source.indexOf('[!NOTE]'));
  const callout = findCalloutAtPosition(state, state.selection.main.head);
  const view = new StateCommandView(state);
  assert.equal(callout.titleFrom, callout.titleTo);
  assert.equal(callout.titleHasSeparator, false);
  assert.equal(focusCalloutTitle(view, callout), true);
  assert.equal(view.state.doc.toString(), '> [!NOTE] \n> Body');
  assert.equal(view.state.doc.toString().includes('Add title'), false);
  view.dispatch({ changes: { from: view.state.selection.main.head, insert: 'عنوان عربي 🙂' } });
  assert.equal(view.state.doc.toString(), '> [!NOTE] عنوان عربي 🙂\n> Body');
});

test('Enter inserts a quoted continuation inside a Callout', () => {
  const source = '> [!NOTE] Title\n> Body';
  const view = new StateCommandView(createState(source, source.length));
  assert.equal(calloutEnterCommand(view), true);
  assert.equal(view.state.doc.toString(), source + '\n> ');
  assert.equal(view.state.selection.main.head, view.state.doc.length);
});

test('minus starts collapsed, plus starts expanded, and fold control toggles view state only', () => {
  const collapsedSource = '> [!NOTE]- Closed\n> first line\n> second line';
  const collapsedState = createState(collapsedSource, collapsedSource.indexOf('first'));
  const collapsedCallout = findCalloutAtPosition(collapsedState, collapsedState.selection.main.head);
  const effect = initialCalloutFoldEffect(collapsedCallout);
  assert.ok(effect);
  const foldedState = collapsedState.update({ effects: effect }).state;
  assert.equal(isFolded(foldedState, collapsedCallout), true);

  const expandedSource = '> [!NOTE]+ Open\n> body';
  const expandedState = createState(expandedSource, expandedSource.indexOf('body'));
  const expandedCallout = findCalloutAtPosition(expandedState, expandedState.selection.main.head);
  assert.equal(initialCalloutFoldEffect(expandedCallout), null);
  assert.equal(isFolded(expandedState, expandedCallout), false);

  const view = new StateCommandView(foldedState);
  assert.equal(toggleCalloutFold(view, collapsedCallout), true);
  assert.equal(isFolded(view.state, collapsedCallout), false);
  assert.equal(toggleCalloutFold(view, collapsedCallout), true);
  assert.equal(isFolded(view.state, collapsedCallout), true);
});

test('type, title and body edits undo/redo exactly and reopen from saved source', () => {
  const original = '> [!NOTE]+ Original 🙂\n> Body text';
  const view = new StateCommandView(createState(original, original.indexOf('Body')));
  let callout = findCalloutAtPosition(view.state, view.state.selection.main.head);
  assert.ok(callout);
  assert.equal(setCalloutType(view, callout, 'warning'), true);

  callout = findCalloutAtPosition(view.state, view.state.selection.main.head);
  view.dispatch({ changes: { from: callout.titleTo, insert: ' — reviewed' } });
  view.dispatch({ changes: { from: view.state.doc.length, insert: '\n> Added line 🙂' } });
  const savedSource = view.state.doc.toString();
  assert.equal(savedSource, '> [!warning]+ Original 🙂 — reviewed\n> Body text\n> Added line 🙂');

  assert.equal(undo(view), true);
  assert.equal(view.state.doc.toString(), '> [!warning]+ Original 🙂 — reviewed\n> Body text');
  assert.equal(undo(view), true);
  assert.equal(view.state.doc.toString(), '> [!warning]+ Original 🙂\n> Body text');
  assert.equal(undo(view), true);
  assert.equal(view.state.doc.toString(), original);
  assert.equal(redo(view), true);
  assert.equal(redo(view), true);
  assert.equal(redo(view), true);
  assert.equal(view.state.doc.toString(), savedSource);

  const reopened = createState(savedSource, savedSource.indexOf('Added line'));
  assert.equal(reopened.doc.toString(), savedSource);
  const reopenedCallout = findCalloutAtPosition(reopened, reopened.selection.main.head);
  assert.ok(reopenedCallout);
  assert.equal(reopenedCallout.type, 'warning');
  assert.equal(reopenedCallout.fold, '+');
});


test('Backspace selects a Callout first and deletes it on the second press only', () => {
  const source = 'Before\n> [!NOTE] Title\n> Body\n\nAfter';
  const initial = createState(source, source.indexOf('> [!NOTE]'));
  const callout = findCalloutAtPosition(initial, initial.selection.main.head);
  assert.ok(callout);
  const view = new StateCommandView(initial);

  assert.equal(calloutBackspaceCommand(view), true);
  assert.equal(view.state.selection.main.from, callout.from);
  assert.equal(view.state.selection.main.to, callout.to);
  assert.equal(view.state.doc.toString(), source);

  assert.equal(calloutBackspaceCommand(view), true);
  assert.equal(view.state.doc.toString(), 'Before\n\nAfter');
  assert.equal(view.state.selection.main.empty, true);
});

test('Backspace leaves ordinary text and non-boundary Callout positions untouched', () => {
  const plain = new StateCommandView(createState('ordinary paragraph', 0));
  assert.equal(calloutBackspaceCommand(plain), false);
  assert.equal(plain.state.doc.toString(), 'ordinary paragraph');

  const source = '> [!NOTE] Title\n> Body';
  const middle = new StateCommandView(createState(source, source.indexOf('Body')));
  assert.equal(calloutBackspaceCommand(middle), false);
  assert.equal(middle.state.doc.toString(), source);
});

test('Callout deletion consumes one line break but keeps the next block separator', () => {
  const source = 'Before\n> [!NOTE]\n> Body\n\nAfter';
  const state = createState(source, source.indexOf('Body'));
  const callout = findCalloutAtPosition(state, state.selection.main.head);
  const range = getCalloutDeletionRange(state, callout);
  assert.deepEqual(range, { from: callout.from, to: callout.to + 1 });
  assert.equal(state.sliceDoc(range.from, range.to), '> [!NOTE]\n> Body\n');
});

test('long-press requires stable touch coordinates and an unchanged caret', () => {
  const candidate = {
    x: 120,
    y: 240,
    startedAt: 1000,
    selectionAnchor: 12,
    selectionHead: 12,
  };
  const selection = { anchor: 12, head: 12 };
  assert.equal(shouldAcceptCalloutLongPress(candidate, {
    clientX: 123, clientY: 242, now: 1600, selection,
  }), true);
  assert.equal(shouldAcceptCalloutLongPress(candidate, {
    clientX: 132, clientY: 242, now: 1600, selection,
  }), false);
  assert.equal(shouldAcceptCalloutLongPress(candidate, {
    clientX: 120, clientY: 240, now: 7001, selection,
  }), false);
  assert.equal(shouldAcceptCalloutLongPress(candidate, {
    clientX: 120, clientY: 240, now: 1600,
    selection: { anchor: 13, head: 13 },
  }), false);
  assert.equal(shouldAcceptCalloutLongPress(candidate, {
    clientX: 120, clientY: 240, now: 1200, selection,
  }), false);
});

test('explicit Callout delete is one history transaction and Undo restores exact source', () => {
  const source = '> [!WARNING]+ مراجعة 🙂\n> First line\n> Second line\n\nAfter';
  const initial = createState(source, source.indexOf('First'));
  const callout = findCalloutAtPosition(initial, initial.selection.main.head);
  assert.ok(callout);
  const view = new StateCommandView(initial);
  view.dispatch({ selection: { anchor: callout.from, head: callout.to } });
  assert.equal(deleteSelectedCallout(view, { from: callout.from, to: callout.to }), true);
  assert.equal(view.state.doc.toString(), '\nAfter');

  assert.equal(undo(view), true);
  assert.equal(view.state.doc.toString(), source);
  assert.equal(redo(view), true);
  assert.equal(view.state.doc.toString(), '\nAfter');
});

test('Backspace is not intercepted in read-only mode or during IME composition', () => {
  const source = '> [!NOTE]\n> Body';
  const readOnlyState = EditorState.create({
    doc: source,
    selection: { anchor: 0 },
    extensions: [observantMarkdownSupport, EditorState.readOnly.of(true)],
  });
  const readOnlyView = new StateCommandView(readOnlyState);
  assert.equal(calloutBackspaceCommand(readOnlyView), false);
  assert.equal(readOnlyView.state.doc.toString(), source);

  const composingView = new StateCommandView(createState(source, 0));
  composingView.composing = true;
  assert.equal(calloutBackspaceCommand(composingView), false);
  assert.equal(composingView.state.doc.toString(), source);
});
