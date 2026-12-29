import assert from 'node:assert/strict';
import test from 'node:test';

import { EditorState } from '@codemirror/state';
import { history, redo, undo } from '@codemirror/commands';

import { observantMarkdownSupport } from './markdown_language.js';
import {
  tableInsertRowCommand,
  tableNextCellCommand,
  tablePreviousCellCommand,
} from './table_editing.js';

function createView(source, cursor, { readOnly = false, historyEnabled = false } = {}) {
  const extensions = [observantMarkdownSupport];
  if (historyEnabled) extensions.push(history());
  if (readOnly) extensions.push(EditorState.readOnly.of(true));
  const view = {
    state: EditorState.create({
      doc: source,
      selection: { anchor: cursor },
      extensions,
    }),
    focused: false,
    dispatch(spec) {
      this.state = this.state.update(spec).state;
    },
    focus() {
      this.focused = true;
    },
  };
  // CodeMirror history commands may pass dispatch as a detached callback.
  view.dispatch = view.dispatch.bind(view);
  return view;
}

test('Tab moves between source cells without rewriting Markdown', () => {
  const source = '| الاسم | الحالة | ملاحظة |\n| --- | --- | --- |\n| عربي 🙂 | جاهز | نص |';
  const cursor = source.indexOf('الاسم') + 2;
  const view = createView(source, cursor);

  assert.equal(tableNextCellCommand(view), true);
  assert.equal(view.state.selection.main.head, source.indexOf('الحالة'));
  assert.equal(view.state.doc.toString(), source);
  assert.equal(view.focused, false);
});

test('Tab visits empty cells and moves from the last column to the next row', () => {
  const source = '| A | B | C |\n| --- | --- | --- |\n| one | | three |\n| four | five | six |';
  const emptyCell = source.indexOf('| |') + 1;
  const view = createView(source, emptyCell);

  assert.equal(tableNextCellCommand(view), true);
  assert.equal(view.state.selection.main.head, source.indexOf('three'));

  const lastCell = createView(source, source.indexOf('three') + 2);
  assert.equal(tableNextCellCommand(lastCell), true);
  assert.equal(lastCell.state.selection.main.head, source.indexOf('four'));
  assert.equal(lastCell.state.doc.toString(), source);
});

test('Shift-Tab moves to the previous cell, including the previous row', () => {
  const source = '| A | B |\n| --- | --- |\n| one | two |\n| three | four |';
  const view = createView(source, source.indexOf('four') + 2);

  assert.equal(tablePreviousCellCommand(view), true);
  assert.equal(view.state.selection.main.head, source.indexOf('three'));
  assert.equal(tablePreviousCellCommand(view), true);
  assert.equal(view.state.selection.main.head, source.indexOf('two'));
});

test('Tab at table edges is consumed without accidental indentation or text edits', () => {
  const source = '| A | B |\n| --- | --- |\n| one | two |';
  const view = createView(source, source.indexOf('two') + 2);

  assert.equal(tableNextCellCommand(view), true);
  assert.equal(view.state.selection.main.head, source.indexOf('two') + 2);
  assert.equal(view.state.doc.toString(), source);
});

test('Enter inserts a same-width empty row below the active body row in one transaction', () => {
  const source = '| A | B | C |\n| :--- | :---: | ---: |\n| one | two | three |';
  const view = createView(source, source.indexOf('two') + 1, { historyEnabled: true });

  assert.equal(tableInsertRowCommand(view), true);
  assert.equal(
    view.state.doc.toString(),
    '| A | B | C |\n| :--- | :---: | ---: |\n| one | two | three |\n| | | |',
  );
  assert.equal(view.state.selection.main.head, view.state.doc.toString().lastIndexOf('| | | |') + 4);
  assert.equal(view.focused, true);
  assert.equal(undo(view), true);
  assert.equal(view.state.doc.toString(), source);
  assert.equal(redo(view), true);
  assert.equal(view.state.doc.toString(), '| A | B | C |\n| :--- | :---: | ---: |\n| one | two | three |\n| | | |');
});

test('Enter from a header inserts the new body row after the delimiter, not between header and delimiter', () => {
  const source = '| A | B |\n| --- | --- |\n| one | two |';
  const view = createView(source, source.indexOf('A'));

  assert.equal(tableInsertRowCommand(view), true);
  assert.equal(
    view.state.doc.toString(),
    '| A | B |\n| --- | --- |\n| | |\n| one | two |',
  );
});

test('preserves escaped pipes, RTL/Unicode text and alignment source during navigation', () => {
  const source = '| A\\|B | عربي 🙂 |\n| --- | ---: |\n| x\\|y | نص |';
  const view = createView(source, source.indexOf('A\\|B') + 2);

  assert.equal(tableNextCellCommand(view), true);
  assert.equal(view.state.selection.main.head, source.indexOf('عربي'));
  assert.equal(view.state.doc.toString(), source);
});

test('does not edit outside tables, inside fenced code, or during a selected range', () => {
  const outside = createView('ordinary text', 3);
  assert.equal(tableNextCellCommand(outside), false);
  assert.equal(tableInsertRowCommand(outside), false);

  const fenced = createView('~~~markdown\n| A | B |\n| --- | --- |\n~~~', 20);
  assert.equal(tableNextCellCommand(fenced), false);
  assert.equal(tableInsertRowCommand(fenced), false);

  const selectedSource = '| A | B |\n| --- | --- |\n| one | two |';
  const selected = createView(selectedSource, selectedSource.indexOf('one'));
  selected.state = selected.state.update({
    selection: { anchor: selectedSource.indexOf('one'), head: selectedSource.indexOf('two') + 3 },
  }).state;
  assert.equal(tableNextCellCommand(selected), false);
  assert.equal(tableInsertRowCommand(selected), false);
  assert.equal(selected.state.doc.toString(), selectedSource);
});

test('read-only and active IME composition block table commands', () => {
  const source = '| A | B |\n| --- | --- |\n| one | two |';
  const locked = createView(source, source.indexOf('one'), { readOnly: true });
  assert.equal(tableNextCellCommand(locked), false);
  assert.equal(tableInsertRowCommand(locked), false);

  const composing = createView(source, source.indexOf('one'));
  composing.composing = true;
  assert.equal(tableNextCellCommand(composing), false);
  assert.equal(tableInsertRowCommand(composing), false);
  assert.equal(composing.state.doc.toString(), source);
});
