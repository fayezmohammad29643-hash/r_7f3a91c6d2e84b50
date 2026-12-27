import assert from 'node:assert/strict';
import test from 'node:test';

import { EditorState } from '@codemirror/state';
import { ensureSyntaxTree } from '@codemirror/language';

import { observantMarkdownSupport } from './markdown_language.js';
import { buildLivePreviewDecorations } from './markdown_live_preview.js';
import { MarkdownDecorationModel } from './markdown_decoration_model.js';

function createState(source, cursor = source.length) {
  return EditorState.create({
    doc: source,
    selection: { anchor: cursor },
    extensions: [observantMarkdownSupport],
  });
}

function collectDecorations(state, decorationSet) {
  const found = [];
  decorationSet.between(0, state.doc.length, (from, to, value) => {
    found.push({
      from,
      to,
      text: state.sliceDoc(from, to),
      widget: value.spec.widget,
      widgetType: value.spec.widget?.calloutType,
      className: value.spec.class,
    });
  });
  return found.sort((left, right) => left.from - right.from || left.to - right.to);
}

function hiddenSource(state, decorationSet) {
  return collectDecorations(state, decorationSet)
    .filter(item => item.widget === undefined && item.className === undefined)
    .map(item => item.text);
}

function createModel(
  state,
  visibleRanges,
  buildDecorations = buildLivePreviewDecorations,
) {
  return new MarkdownDecorationModel({
    state,
    visibleRanges,
    buildDecorations,
  });
}

test('maps existing decoration coordinates through a document transaction', () => {
  const source = '**bold**\n\n*italic*';
  const state = createState(source);
  const start = source.indexOf('**bold**');
  const end = start + '**bold**'.length;
  const model = createModel(state, [{ from: start, to: end }]);

  const insertion = 'prefix\n\n';
  const transaction = state.update({
    changes: { from: 0, insert: insertion },
  });
  const shiftedStart = start + insertion.length;
  const shiftedEnd = end + insertion.length;

  model.update(transaction, [{
    from: shiftedStart,
    to: shiftedEnd,
  }]);

  assert.deepEqual(hiddenSource(transaction.state, model.decorations), ['**', '**']);
  assert.ok(collectDecorations(transaction.state, model.decorations).every(
    item => item.from >= shiftedStart && item.to <= shiftedEnd,
  ));
  assert.equal(transaction.state.doc.toString(), insertion + source);
});

test('rebuilds Mark and Replace semantics when a transaction changes Markdown syntax', () => {
  const source = '**bold** tail';
  const state = createState(source);
  const model = createModel(state, [{ from: 0, to: state.doc.length }]);

  const transaction = state.update({
    changes: [
      { from: 1, to: 2, insert: '' },
      { from: 7, to: 8, insert: '' },
    ],
  });
  model.update(transaction, [{ from: 0, to: transaction.state.doc.length }]);

  const decorations = collectDecorations(transaction.state, model.decorations);
  assert.equal(transaction.state.doc.toString(), '*bold* tail');
  assert.deepEqual(hiddenSource(transaction.state, model.decorations), ['*', '*']);
  assert.ok(decorations.some(
    item => item.className === 'cm-observant-markdown-emphasis',
  ));
  assert.equal(decorations.some(
    item => item.className === 'cm-observant-markdown-strong',
  ), false);
});

test('selection-only transactions reveal the active source without changing the document', () => {
  const source = '**bold** tail';
  const state = createState(source);
  const visibleRanges = [{ from: 0, to: state.doc.length }];
  const model = createModel(state, visibleRanges);
  assert.deepEqual(hiddenSource(state, model.decorations), ['**', '**']);

  const transaction = state.update({
    selection: { anchor: 3 },
  });
  model.update(transaction, visibleRanges);

  assert.deepEqual(hiddenSource(transaction.state, model.decorations), []);
  assert.ok(collectDecorations(transaction.state, model.decorations).some(
    item => item.className === 'cm-observant-markdown-strong',
  ));
  assert.equal(transaction.state.doc.toString(), source);
});

test('viewport transactions remove prior viewport decorations and add only the new viewport model', () => {
  const source = '**first**\n\n*second*';
  const state = createState(source);
  const firstRange = { from: 0, to: '**first**'.length };
  const secondStart = source.indexOf('*second*');
  const secondRange = {
    from: secondStart,
    to: secondStart + '*second*'.length,
  };
  const model = createModel(state, [firstRange]);
  assert.deepEqual(hiddenSource(state, model.decorations), ['**', '**']);

  const transaction = state.update({
    selection: { anchor: 0 },
  });
  model.update(transaction, [secondRange]);

  const decorations = collectDecorations(transaction.state, model.decorations);
  assert.deepEqual(hiddenSource(transaction.state, model.decorations), ['*', '*']);
  assert.equal(decorations.some(item => item.text === '**'), false);
  assert.ok(decorations.every(
    item => item.from >= secondRange.from && item.to <= secondRange.to,
  ));
  assert.equal(transaction.state.doc.toString(), source);
});


test('keeps decoration storage bounded while scrolling through a long dense document', () => {
  const line = '**row** *cell* `code` [link](https://example.test)';
  const source = Array.from({ length: 1200 }, () => line).join('\n');
  let state = createState(source, source.length);
  const groups = [[2, 12], [22, 32], [42, 52], [62, 72], [82, 92]];
  const rangeFor = ([first, last]) => ({
    from: state.doc.line(first).from,
    to: state.doc.line(last).to,
  });
  const firstRange = rangeFor(groups[0]);
  const model = createModel(state, [firstRange]);
  const initialCount = collectDecorations(state, model.decorations).length;

  assert.ok(initialCount > 0);
  for (const group of groups.slice(1)) {
    const range = rangeFor(group);
    // Keep the caret outside every visible Markdown syntax node so the
    // assertion measures viewport storage rather than active-source reveal.
    const transaction = state.update({
      selection: { anchor: 0 },
    });
    state = transaction.state;
    model.update(transaction, [range]);

    const current = collectDecorations(state, model.decorations);
    assert.equal(current.length, initialCount);
    assert.ok(current.every(item =>
      item.from >= range.from && item.to <= range.to,
    ));
    assert.equal(state.doc.toString(), source);
  }
});


test('keeps a local edit in a long document bounded to the current viewport', () => {
  const line = '**row** *cell* `code` [link](https://example.test)';
  const source = Array.from({ length: 1200 }, () => line).join('\n');
  assert.equal(source.split('\n').length, 1200);
  const state = createState(source, 0);
  const viewportFor = document => ({
    from: document.line(601).from,
    to: document.line(610).to,
  });
  const buildCalls = [];
  const buildDecorations = (nextState, visibleRanges) => {
    buildCalls.push(visibleRanges.map(range => ({ ...range })));
    return buildLivePreviewDecorations(nextState, visibleRanges);
  };
  const initialRange = viewportFor(state.doc);
  const model = new MarkdownDecorationModel({
    state,
    visibleRanges: [initialRange],
    buildDecorations,
  });
  const initialCount = collectDecorations(state, model.decorations).length;
  const editLine = state.doc.line(605);
  const insertion = ' local edit';
  const transaction = state.update({
    changes: { from: editLine.to, insert: insertion },
  });
  const nextRange = viewportFor(transaction.state.doc);
  model.update(transaction, [nextRange]);

  const current = collectDecorations(transaction.state, model.decorations);
  const expectedSource = source.slice(0, editLine.to) +
    insertion +
    source.slice(editLine.to);

  assert.equal(transaction.state.doc.toString(), expectedSource);
  assert.equal(current.length, initialCount);
  assert.ok(current.every(item =>
    item.from >= nextRange.from && item.to <= nextRange.to,
  ));
  assert.deepEqual(buildCalls.at(-1), [nextRange]);
  assert.ok(nextRange.to - nextRange.from < transaction.state.doc.length / 100);
  assert.equal(buildCalls.length, 2);
});

test('does not create one DOM widget per syntax token', () => {
  const source = '**bold** *italic* `code` [link](https://example.test)';
  const state = createState(source);
  const decorations = collectDecorations(
    state,
    buildLivePreviewDecorations(state, [{ from: 0, to: state.doc.length }]),
  );

  assert.ok(decorations.length >= 8);
  assert.equal(decorations.filter(item => item.widget !== undefined).length, 0);
  assert.ok(decorations.some(item => item.className === 'cm-observant-markdown-strong'));
  assert.ok(decorations.some(item => item.className === 'cm-observant-markdown-emphasis'));
  assert.ok(decorations.some(item => item.className === 'cm-observant-markdown-inline-code'));
  assert.ok(decorations.some(item => item.className === 'cm-observant-markdown-link'));
  assert.equal(state.doc.toString(), source);
});

test('rejects invalid visible ranges and updates without a CodeMirror transaction', () => {
  const state = createState('**bold**');
  assert.throws(
    () => createModel(state, [{ from: -1, to: 2 }]),
    /invalid_markdown_visible_ranges/,
  );

  const model = createModel(state, [{ from: 0, to: state.doc.length }]);
  assert.throws(
    () => model.update({ state }, [{ from: 0, to: state.doc.length }]),
    /markdown_decoration_update_requires_transaction/,
  );
});


test('rebuilds Callout card decorations when a header type changes', () => {
  const source = '> [!NOTE] Title\n> Body';
  const state = createState(source);
  const model = createModel(state, [{ from: 0, to: state.doc.length }]);

  assert.ok(collectDecorations(state, model.decorations).some(item =>
    item.widgetType === 'note',
  ));

  const transaction = state.update({
    changes: {
      from: source.indexOf('NOTE'),
      to: source.indexOf('NOTE') + 'NOTE'.length,
      insert: 'WARNING',
    },
  });
  model.update(transaction, [{
    from: 0,
    to: transaction.state.doc.length,
  }]);

  const updated = collectDecorations(transaction.state, model.decorations);
  assert.ok(updated.some(item => item.widgetType === 'warning'));
  assert.equal(updated.some(item => item.widgetType === 'note'), false);
  assert.equal(
    transaction.state.doc.toString(),
    '> [!WARNING] Title\n> Body',
  );
});

test('removes Callout card decorations when the source header becomes malformed', () => {
  const source = '> [!NOTE] Title\n> Body';
  const state = createState(source);
  const model = createModel(state, [{ from: 0, to: state.doc.length }]);
  const marker = source.indexOf('!NOTE');
  const transaction = state.update({
    changes: { from: marker, to: marker + 5, insert: '!1BAD' },
  });
  model.update(transaction, [{
    from: 0,
    to: transaction.state.doc.length,
  }]);

  const updated = collectDecorations(transaction.state, model.decorations);
  assert.equal(updated.some(item => item.widgetType !== undefined), false);
  assert.equal(updated.some(item =>
    item.className?.includes('cm-observant-callout-line'),
  ), false);
  assert.equal(
    transaction.state.doc.toString(),
    '> [!1BAD] Title\n> Body',
  );
});

test('keeps Callout decorations viewport-bounded when scrolling a long note', () => {
  const callout = '> [!SUCCESS] Saved\n> Persistent content';
  const source = 'before\n'.repeat(600) + callout + '\nafter\n'.repeat(600);
  let state = createState(source);
  const rangeFor = document => {
    const from = document.toString().indexOf('> [!SUCCESS]');
    return { from, to: from + callout.length };
  };
  const initialRange = rangeFor(state.doc);
  const tree = ensureSyntaxTree(state, initialRange.to, 1000);
  assert.ok(tree);
  const model = createModel(
    state,
    [initialRange],
    (nextState, ranges) => buildLivePreviewDecorations(nextState, ranges, tree),
  );
  const initial = collectDecorations(state, model.decorations);

  assert.ok(initial.some(item => item.widgetType === 'success'));
  assert.ok(initial.every(item =>
    item.from >= initialRange.from && item.to <= initialRange.to,
  ));

  const transaction = state.update({ selection: { anchor: 0 } });
  state = transaction.state;
  const nextRange = {
    from: 0,
    to: state.doc.line(8).to,
  };
  model.update(transaction, [nextRange]);

  const visible = collectDecorations(state, model.decorations);
  assert.equal(visible.some(item => item.widgetType !== undefined), false);
  assert.ok(visible.every(item =>
    item.from >= nextRange.from && item.to <= nextRange.to,
  ));
  assert.equal(state.doc.toString(), source);
});
