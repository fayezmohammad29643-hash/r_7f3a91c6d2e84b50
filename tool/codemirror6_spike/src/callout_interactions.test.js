import assert from 'node:assert/strict';
import test from 'node:test';
import { closeHistory, history, redo, undo } from '@codemirror/commands';
import { codeFolding, foldedRanges } from '@codemirror/language';
import { EditorState } from '@codemirror/state';
import { observantMarkdownSupport } from './markdown_language.js';
import {
  CALLOUT_TYPE_OPTIONS,
  calloutEnterCommand,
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
    extensions: [history(), observantMarkdownSupport, codeFolding()],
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
  closeHistory(view);

  callout = findCalloutAtPosition(view.state, view.state.selection.main.head);
  view.dispatch({ changes: { from: callout.titleTo, insert: ' — reviewed' } });
  closeHistory(view);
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
