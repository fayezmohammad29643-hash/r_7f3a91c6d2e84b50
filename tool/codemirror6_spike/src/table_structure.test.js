import assert from 'node:assert/strict';
import test from 'node:test';

import { EditorState } from '@codemirror/state';
import { history, redo, undo } from '@codemirror/commands';
import { observantMarkdownSupport } from './markdown_language.js';
import {
  tableDeleteColumnCommand,
  tableDeleteRowCommand,
  tableInsertColumnCommand,
} from './table_structure.js';

function createView(source, cursor, { readOnly = false } = {}) {
  const extensions = [observantMarkdownSupport, history()];
  if (readOnly) extensions.push(EditorState.readOnly.of(true));
  const view = {
    state: EditorState.create({
      doc: source,
      selection: { anchor: cursor },
      extensions,
    }),
    dispatch(spec) {
      this.state = this.state.update(spec).state;
    },
  };
  view.dispatch = view.dispatch.bind(view);
  return view;
}

test('inserts a column across header, delimiter and every body row in one transaction', () => {
  const source = '| A | B |\n| --- | ---: |\n| one | two |\n| three | four |';
  const view = createView(source, source.indexOf('A'));

  assert.equal(tableInsertColumnCommand(view), true);
  assert.equal(view.state.doc.toString(), [
    '| A | | B |',
    '| --- | --- | ---: |',
    '| one | | two |',
    '| three | | four |',
  ].join('\n'));
  assert.equal(undo(view), true);
  assert.equal(view.state.doc.toString(), source);
  assert.equal(redo(view), true);
  assert.equal(view.state.doc.toString().includes('| --- | --- | ---: |'), true);
});

test('deletes a populated column by merging all cell values without losing text', () => {
  const source = '| Name | Detail | Status |\n| --- | :---: | ---: |\n| Alpha | important note | ready |\n| Beta | second note | done |';
  const view = createView(source, source.indexOf('Detail') + 1);

  assert.equal(tableDeleteColumnCommand(view), true);
  const result = view.state.doc.toString();
  assert.match(result, /Name <br> Detail/);
  assert.match(result, /Alpha <br> important note/);
  assert.match(result, /Beta <br> second note/);
  assert.match(result, /\| --- \| ---: \|/);
  assert.equal(result.includes('Status'), true);
  assert.equal(result.includes('ready'), true);
  assert.equal(result.includes('second note'), true);
  assert.equal(undo(view), true);
  assert.equal(view.state.doc.toString(), source);
  assert.equal(redo(view), true);
  assert.equal(view.state.doc.toString(), result);
});

test('deleting the first or last column merges into the nearest surviving column', () => {
  const source = '| First | Middle | Last |\n| --- | :---: | ---: |\n| left | center | right |';
  const first = createView(source, source.indexOf('First') + 1);
  assert.equal(tableDeleteColumnCommand(first), true);
  assert.match(first.state.doc.toString(), /First <br> Middle/);
  assert.match(first.state.doc.toString(), /left <br> center/);
  assert.match(first.state.doc.toString(), /Last/);

  const last = createView(source, source.indexOf('Last') + 1);
  assert.equal(tableDeleteColumnCommand(last), true);
  assert.match(last.state.doc.toString(), /Middle <br> Last/);
  assert.match(last.state.doc.toString(), /center <br> right/);
  assert.match(last.state.doc.toString(), /:---:/);
});

test('deletes a middle body row by merging its values into the following row', () => {
  const source = '| A | B |\n| --- | --- |\n| one | two |\n| three | four |\n| five | six |';
  const view = createView(source, source.indexOf('three') + 1);

  assert.equal(tableDeleteRowCommand(view), true);
  const result = view.state.doc.toString();
  assert.equal(result, [
    '| A | B |',
    '| --- | --- |',
    '| one | two |',
    '| three <br> five | four <br> six |',
  ].join('\n'));
});

test('deletes the final body row by merging it into the previous row in source order', () => {
  const source = '| A | B |\n| --- | --- |\n| first | value one |\n| last | value two |';
  const view = createView(source, source.indexOf('last') + 1);

  assert.equal(tableDeleteRowCommand(view), true);
  assert.equal(view.state.doc.toString(), [
    '| A | B |',
    '| --- | --- |',
    '| first <br> last | value one <br> value two |',
  ].join('\n'));
});

test('row and column structural edits each form one Undo/Redo history event', () => {
  const source = '| A | B |\n| --- | --- |\n| one | two |\n| three | four |';
  const column = createView(source, source.indexOf('A'));
  assert.equal(tableInsertColumnCommand(column), true);
  const withColumn = column.state.doc.toString();
  assert.equal(undo(column), true);
  assert.equal(column.state.doc.toString(), source);
  assert.equal(redo(column), true);
  assert.equal(column.state.doc.toString(), withColumn);

  const row = createView(source, source.indexOf('one') + 1);
  assert.equal(tableDeleteRowCommand(row), true);
  const withMergedRow = row.state.doc.toString();
  assert.equal(undo(row), true);
  assert.equal(row.state.doc.toString(), source);
  assert.equal(redo(row), true);
  assert.equal(row.state.doc.toString(), withMergedRow);
});

test('refuses deletion that would orphan the only body row or the only column', () => {
  const oneRow = '| A | B |\n| --- | --- |\n| one | two |';
  const rowView = createView(oneRow, oneRow.indexOf('one'));
  assert.equal(tableDeleteRowCommand(rowView), false);
  assert.equal(rowView.state.doc.toString(), oneRow);

  const oneColumn = '| A |\n| --- |\n| value |';
  const columnView = createView(oneColumn, oneColumn.indexOf('A'));
  assert.equal(tableDeleteColumnCommand(columnView), false);
  assert.equal(columnView.state.doc.toString(), oneColumn);
});

test('malformed, incomplete and non-table source fail closed without modifying raw Markdown', () => {
  const malformed = '| A | B |\n| --- |\n| one | two |';
  const view = createView(malformed, malformed.indexOf('one'));
  assert.equal(tableInsertColumnCommand(view), false);
  assert.equal(tableDeleteColumnCommand(view), false);
  assert.equal(tableDeleteRowCommand(view), false);
  assert.equal(view.state.doc.toString(), malformed);

  const incomplete = '| A | B |\n| --- | --- |\n| one |';
  const incompleteView = createView(incomplete, incomplete.indexOf('one'));
  assert.equal(tableInsertColumnCommand(incompleteView), false);
  assert.equal(tableDeleteRowCommand(incompleteView), false);
  assert.equal(incompleteView.state.doc.toString(), incomplete);

  const plain = createView('plain Markdown', 3);
  assert.equal(tableInsertColumnCommand(plain), false);
  assert.equal(tableDeleteColumnCommand(plain), false);
  assert.equal(tableDeleteRowCommand(plain), false);
  assert.equal(plain.state.doc.toString(), 'plain Markdown');
});

test('read-only state and non-empty selections block structural changes', () => {
  const source = '| A | B |\n| --- | --- |\n| one | two |';
  const locked = createView(source, source.indexOf('one'), { readOnly: true });
  assert.equal(tableInsertColumnCommand(locked), false);
  assert.equal(tableDeleteColumnCommand(locked), false);
  assert.equal(tableDeleteRowCommand(locked), false);
  assert.equal(locked.state.doc.toString(), source);

  const selected = createView(source, source.indexOf('one'));
  selected.state = selected.state.update({
    selection: { anchor: source.indexOf('one'), head: source.indexOf('two') + 2 },
  }).state;
  assert.equal(tableInsertColumnCommand(selected), false);
  assert.equal(tableDeleteColumnCommand(selected), false);
  assert.equal(tableDeleteRowCommand(selected), false);
  assert.equal(selected.state.doc.toString(), source);

  const composing = createView(source, source.indexOf('one'));
  composing.composing = true;
  assert.equal(tableInsertColumnCommand(composing), false);
  assert.equal(tableDeleteColumnCommand(composing), false);
  assert.equal(tableDeleteRowCommand(composing), false);
  assert.equal(composing.state.doc.toString(), source);
});

test('escaped pipes and Unicode content survive column and row operations', () => {
  const source = '| A | B |\n| --- | --- |\n| عربي 🙂 | x\\|y |\n| نص | قيمة |';
  const view = createView(source, source.indexOf('B') + 1);
  assert.equal(tableDeleteColumnCommand(view), true);
  const result = view.state.doc.toString();
  assert.ok(result.includes('عربي 🙂'));
  assert.ok(result.includes('x\\|y'));
  assert.ok(result.includes('نص'));
  assert.ok(result.includes('قيمة'));
});
