import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

import { EditorState } from '@codemirror/state';
import { codeFolding, ensureSyntaxTree, foldEffect, syntaxTree, unfoldEffect } from '@codemirror/language';

import { observantMarkdownSupport } from './markdown_language.js';
import {
  buildLivePreviewDecorations,
  hasFoldingEffect,
  livePreviewExtension,
  readFoldingEffectDiagnostics,
} from './markdown_live_preview.js';

function createState(source, cursor = 0) {
  return EditorState.create({
    doc: source,
    selection: { anchor: cursor },
    extensions: [observantMarkdownSupport, codeFolding()],
  });
}

function collectDecorations(
  state,
  visibleRanges = [{ from: 0, to: state.doc.length }],
  tree,
  options,
) {
  const found = [];
  buildLivePreviewDecorations(state, visibleRanges, tree, options)
    .between(0, state.doc.length, (from, to, value) => {
    found.push({
      from,
      to,
      text: state.sliceDoc(from, to),
      widget: value.spec.widget,
      widgetType: value.spec.widget?.calloutType,
      widgetLabel: value.spec.widget?.presentation?.label,
      className: value.spec.class,
      attributes: value.spec.attributes,
    });
  });
  return found;
}

function hiddenSource(state, visibleRanges) {
  return collectDecorations(state, visibleRanges)
    .filter(item => item.widget === undefined && item.className === undefined)
    .map(item => item.text);
}

test('hides emphasis and inline-code delimiters outside the active syntax range', () => {
  const source = '**bold** and *italic* and `code`';
  const state = createState(source, source.indexOf(' and') + 2);
  const decorations = collectDecorations(state);

  assert.deepEqual(hiddenSource(state), ['**', '**', '*', '*', '`', '`']);
  assert.ok(decorations.some(item => item.className === 'cm-observant-markdown-strong'));
  assert.ok(decorations.some(item => item.className === 'cm-observant-markdown-emphasis'));
  assert.ok(decorations.some(item => item.className === 'cm-observant-markdown-inline-code'));
  assert.equal(state.doc.toString(), source);
});

test('does not apply Markdown live-preview decorations inside inline Math', () => {
  const source = 'Formula $*not emphasis* and [not a link](https://example.test)$';
  const state = createState(source, source.indexOf('not emphasis') + 2);
  const decorations = collectDecorations(state);
  assert.equal(decorations.some(item =>
    item.className === 'cm-observant-markdown-emphasis' ||
    item.className === 'cm-observant-markdown-link' ||
    item.className === 'cm-observant-markdown-inline-code'
  ), false);
  assert.equal(state.doc.toString(), source);
});

test('reveals source delimiters when the caret is inside the formatted segment', () => {
  const source = '**bold**';
  const state = createState(source, 3);
  assert.deepEqual(hiddenSource(state), []);
  assert.ok(collectDecorations(state).some(
    item => item.className === 'cm-observant-markdown-strong',
  ));
  assert.equal(state.doc.toString(), source);
});

test('reveals all link syntax while editing the link and previews its label otherwise', () => {
  const source = 'before [label](https://example.test/path) after';
  const inactive = createState(source, 0);
  const inactiveDecorations = collectDecorations(inactive);

  assert.deepEqual(
    hiddenSource(inactive),
    ['[', ']', '(', 'https://example.test/path', ')'],
  );
  assert.ok(inactiveDecorations.some(
    item => item.className === 'cm-observant-markdown-link' && item.text === 'label',
  ));

  const active = createState(source, source.indexOf('label') + 2);
  assert.deepEqual(hiddenSource(active), []);
  assert.equal(active.doc.toString(), source);
});

test('reveals link source when the caret is exactly at the closing boundary', () => {
  const source = '[label](https://example.test)';
  const state = createState(source, source.length);

  // The closing boundary belongs to the active source-editing range. This
  // distinguishes caret semantics from a viewport that clips an inactive link.
  assert.deepEqual(hiddenSource(state), []);
  assert.equal(state.doc.toString(), source);
});

test('handles multiple inline emphasis ranges without duplicating hidden source ranges', () => {
  const source = '**bold** plus *italic*';
  const state = createState(source, source.indexOf(' plus') + 2);
  const hidden = hiddenSource(state);
  const hiddenRanges = collectDecorations(state)
    .filter(item => item.widget === undefined && item.className === undefined);
  assert.equal(hidden.join(''), '******');
  assert.equal(new Set(hiddenRanges.map(item => `${item.from}:${item.to}`)).size, hidden.length);
  assert.equal(state.doc.toString(), source);
});

test('limits syntax work to requested visible ranges and preserves offscreen source', () => {
  const source = '**visible**\n\n`offscreen`';
  const state = createState(source, 12);
  const decorations = [];
  buildLivePreviewDecorations(state, [{ from: 0, to: 11 }])
    .between(0, state.doc.length, (from, to, value) => {
      decorations.push({ from, to, value });
    });
  assert.equal(decorations.some(item =>
    state.sliceDoc(item.from, item.to) === '`'), false);
  assert.equal(state.doc.toString(), source);
});

test('leaves incomplete Markdown source untouched and does not invent preview decorations', () => {
  const source = '**unfinished';
  const state = createState(source);
  const tree = syntaxTree(state);
  assert.equal(tree.length, source.length);
  assert.equal(state.doc.toString(), source);
  assert.equal(collectDecorations(state).length, 0);
});

test('keeps fenced code as literal selectable source with no inline Markdown decorations', () => {
  const source = [
    '~~~dart',
    'const html = "<script>not executable</script>";',
    'final markdown = "**not bold** and [not a link](https://example.invalid)";',
    '~~~',
  ].join('\n');
  const state = createState(source);
  const names = new Set();
  syntaxTree(state).iterate({
    enter(node) {
      names.add(node.name);
    },
  });

  assert.ok(names.has('FencedCode'));
  assert.equal(state.doc.toString(), source);
  assert.deepEqual(collectDecorations(state), []);
});


test('clips source-hiding decorations to a partially visible syntax marker', () => {
  const source = '**bold** and [label](https://example.test/path) after';
  const state = createState(source, source.length);
  const openingDelimiter = { from: 1, to: 2 };
  const urlStart = source.indexOf('https://example.test/path');
  const partialUrl = { from: urlStart + 4, to: urlStart + 9 };

  for (const [label, range] of [
    ['strong opener crossing the left edge', openingDelimiter],
    ['link destination crossing both edges', partialUrl],
  ]) {
    const decorations = collectDecorations(state, [range]);
    assert.ok(
      decorations.length > 0,
      `expected a clipped decoration for ${label} at [${range.from}, ${range.to})`,
    );
    assert.ok(
      decorations.every(item =>
        item.from >= range.from && item.to <= range.to,
      ),
      `decoration escaped the visible range for ${label}`,
    );
    assert.equal(state.doc.toString(), source);
  }

  assert.deepEqual(
    collectDecorations(state, [openingDelimiter]).map(({ from, to }) => ({ from, to })),
    [{ from: 1, to: 2 }],
  );
  assert.deepEqual(
    collectDecorations(state, [partialUrl]).map(({ from, to }) => ({ from, to })),
    [{ from: partialUrl.from, to: partialUrl.to }],
    'a URL destination crossing the left and right viewport edges must be clipped',
  );
  assert.equal(state.doc.toString(), source);
});

test('keeps decoration work bounded on a long dense Markdown document', () => {
  const denseLine = '**bold** *italic* `code` [link](https://example.test/path)';
  const visibleLineGroups = [[3, 8], [15, 20], [27, 32]];
  const compactSource = Array.from({ length: 40 }, () => denseLine).join('\n');
  const longSource = Array.from({ length: 6000 }, () => denseLine).join('\n');
  const compactState = createState(compactSource, compactSource.length);
  const longState = createState(longSource, longSource.length);

  const rangesForGroups = state => visibleLineGroups.map(([first, last]) => ({
    from: state.doc.line(first).from,
    to: state.doc.line(last).to,
  }));
  const compactRanges = rangesForGroups(compactState);
  const longRanges = rangesForGroups(longState);
  const compactDecorations = collectDecorations(compactState, compactRanges);
  const longDecorations = collectDecorations(longState, longRanges);

  assert.ok(longState.doc.length > 300_000);
  assert.ok(compactDecorations.length > 0);
  // The same visible lines must produce the same decoration count, regardless
  // of whether the source has 40 lines or 6,000 dense lines.
  assert.equal(longDecorations.length, compactDecorations.length);
  assert.ok(longDecorations.every(item =>
    longRanges.some(range =>
      item.from >= range.from && item.to <= range.to,
    ),
  ));
  assert.equal(longDecorations.filter(item => item.widget !== undefined).length, 0);
  assert.equal(longState.doc.toString(), longSource);
});

test('never creates DOM widgets for inline Markdown preview', () => {
  const state = createState('**bold** `code` [link](https://example.test)');
  for (const item of collectDecorations(state)) {
    assert.equal(item.widget, undefined);
  }
});

test('exports a CodeMirror ViewPlugin for viewport and selection-driven updates', () => {
  assert.equal(typeof livePreviewExtension, 'object');
  assert.ok(livePreviewExtension);
});


test('detects fold and unfold effects through the StateEffect instance API', () => {
  const state = createState('fold this range');
  const foldTransaction = state.update({
    effects: foldEffect.of({ from: 0, to: 4 }),
  });
  const unfoldTransaction = state.update({
    effects: unfoldEffect.of({ from: 0, to: 4 }),
  });
  const ordinaryTransaction = state.update({
    selection: { anchor: 2 },
  });

  assert.equal(hasFoldingEffect({ transactions: [foldTransaction] }), true);
  assert.equal(hasFoldingEffect({ transactions: [unfoldTransaction] }), true);
  assert.equal(hasFoldingEffect({ transactions: [ordinaryTransaction] }), false);
  assert.equal(hasFoldingEffect({ transactions: [ordinaryTransaction, foldTransaction] }), true);

  const diagnostics = readFoldingEffectDiagnostics();
  assert.ok(diagnostics.some(item => item.effectTypeMatchesFold));
  assert.ok(diagnostics.some(item => item.effectTypeMatchesUnfold));
  assert.ok(diagnostics.every(item =>
    typeof item.effectIsMethodType === 'string' &&
    Array.isArray(item.effectKeys) &&
    Array.isArray(item.typeKeys),
  ));
});

test('renders a source-backed Callout card and keeps its syntax hidden while the caret is inside', () => {
  const source = '> [!WARNING]- مراجعة 🙂\n> Body **bold**\n> Second line';
  const cursor = source.indexOf('Body') + 2;
  const state = createState(source, cursor);
  const decorations = collectDecorations(state);
  const hidden = hiddenSource(state);

  assert.equal(state.doc.toString(), source);
  assert.equal(hidden.filter(text => text.startsWith('>')).length, 3);
  assert.ok(hidden.some(text => text.includes('[!WARNING]-')));
  assert.ok(decorations.some(item =>
    item.className?.includes('cm-observant-callout-type-warning'),
  ));
  assert.ok(decorations.some(item =>
    item.className === 'cm-observant-callout-title' &&
    item.text === 'مراجعة 🙂',
  ));
  assert.deepEqual(
    decorations.filter(item => item.widgetType === 'warning')
      .map(item => item.widgetLabel),
    ['WARNING'],
  );
  assert.equal(
    decorations.filter(item =>
      item.className?.includes('cm-observant-callout-line'),
    ).length,
    3,
  );
});

test('keeps known and unknown Callout types safe and visibly distinguishable', () => {
  const known = createState('> [!TIP]+ Hint\n> Body');
  const unknown = createState('> [!FUTURE] Future type\n> Body');
  const knownDecorations = collectDecorations(known);
  const unknownDecorations = collectDecorations(unknown);

  assert.ok(knownDecorations.some(item =>
    item.widgetType === 'tip' && item.widgetLabel === 'TIP',
  ));
  assert.ok(unknownDecorations.some(item =>
    item.widgetType === 'future' && item.widgetLabel === 'FUTURE',
  ));
  assert.ok(unknownDecorations.some(item =>
    item.className?.includes('cm-observant-callout-type-neutral'),
  ));
  assert.equal(known.doc.toString(), '> [!TIP]+ Hint\n> Body');
  assert.equal(unknown.doc.toString(), '> [!FUTURE] Future type\n> Body');
});

test('does not promote incomplete or malformed Blockquotes into Callout cards', () => {
  for (const source of [
    '> [!NOTE\n> Body',
    '> [!1BAD] Title\n> Body',
    '> [!NOTE_?] Title\n> Body',
    '> [!NOTE]NoSeparator\n> Body',
    '> ordinary quote\n> [!NOTE] not a first-line header',
  ]) {
    const state = createState(source);
    const decorations = collectDecorations(state);
    assert.equal(
      decorations.some(item => item.widgetType !== undefined),
      false,
      'unexpected Callout widget for ' + source,
    );
    assert.equal(
      decorations.some(item =>
        item.className?.includes('cm-observant-callout-line'),
      ),
      false,
    );
    assert.equal(state.doc.toString(), source);
  }
});

test('keeps Callout decorations within visible ranges in a long document', () => {
  const prefix = Array.from(
    { length: 300 },
    (_, index) => 'paragraph ' + index,
  ).join('\n');
  const callout = '> [!NOTE] Visible\n> Callout body';
  const suffix = Array.from({ length: 300 }, () => 'tail').join('\n');
  const source = prefix + '\n\n' + callout + '\n\n' + suffix;
  const state = createState(source, 0);
  const from = source.indexOf('> [!NOTE]');
  const to = from + callout.length;
  assert.ok(ensureSyntaxTree(state, to, 1000), 'visible Callout syntax must be parsed');
  const visibleRanges = [{ from, to }];
  const tree = ensureSyntaxTree(state, to, 1000);
  assert.ok(tree, 'Lezer must parse through the visible Callout range');
  const decorations = collectDecorations(state, visibleRanges, tree);

  assert.ok(decorations.length > 0);
  assert.ok(decorations.every(item =>
    item.from >= from && item.to <= to,
  ));
  assert.ok(decorations.some(item => item.widgetType === 'note'));
  assert.equal(state.doc.toString(), source);
});

test('preserves nested Blockquote body content inside one outer Callout card', () => {
  const source = '> [!NOTE] Parent\n> Body\n> > nested quote';
  const state = createState(source);
  const decorations = collectDecorations(state);
  const widgets = decorations.filter(item => item.widgetType !== undefined);

  assert.equal(widgets.length, 1);
  assert.equal(widgets[0].widgetType, 'note');
  assert.equal(hiddenSource(state).filter(text => text.startsWith('>')).length, 4);
  assert.equal(state.doc.toString(), source);
});


test('Callout opt-out leaves source visible while preserving normal inline Markdown preview', () => {
  const source = '> [!WARNING] Title\n> **Body**';
  const state = createState(source, source.indexOf('Body'));
  const decorations = collectDecorations(
    state,
    [{ from: 0, to: state.doc.length }],
    undefined,
    { calloutsEnabled: false },
  );

  assert.equal(state.doc.toString(), source);
  const hidden = hiddenSource(state, [{ from: 0, to: state.doc.length }]);
  assert.ok(hidden.some(value => value.includes('[!WARNING]')));
  assert.equal(decorations.some(item =>
    item.className?.includes('cm-observant-callout'),
  ), false);
  assert.ok(decorations.some(item =>
    item.className === 'cm-observant-markdown-strong' && item.text === 'Body',
  ));
});


test('renders GFM table rows and cells as a source-backed responsive grid', () => {
  const source = [
    '| Name | State | Notes |',
    '| :--- | :---: | ---: |',
    '| عربي 🙂 | **Ready** | 42 |',
    '| Empty | | mixed English وعربي |',
    '',
    'outside the table',
  ].join('\n');
  const state = createState(source, source.length);
  const decorations = collectDecorations(state);
  const rows = decorations.filter(item => item.className?.includes('cm-observant-table-row'));
  const cells = decorations.filter(item => item.className === 'cm-observant-table-cell');
  assert.equal(rows.length, 3);
  assert.equal(cells.length, 8, 'empty GFM cells occupy a blank grid track without fabricated source nodes');
  assert.ok(rows.some(item => item.className.includes('cm-observant-table-header')));
  assert.ok(cells.every(item => item.attributes?.dir === 'auto'));
  assert.ok(cells.some(item => item.attributes?.style?.includes('grid-column:2;text-align:center')));
  assert.ok(cells.some(item => item.attributes?.style?.includes('grid-column:3;text-align:right')));
  assert.equal(state.doc.toString(), source);
});

test('keeps the visual table rendered while the caret or selection is inside it', () => {
  const source = ['| A | B |', '| --- | --- |', '| value | other |', '', 'outside'].join('\n');
  for (const selection of [
    { anchor: source.indexOf('value') + 2 },
    { anchor: source.indexOf('value'), head: source.indexOf('other') + 2 },
  ]) {
    const state = EditorState.create({ doc: source, selection, extensions: [observantMarkdownSupport] });
    const decorations = collectDecorations(state);
    assert.equal(decorations.filter(item => item.className?.includes('cm-observant-table-row')).length, 2);
    assert.equal(decorations.filter(item => item.className === 'cm-observant-table-cell').length, 4);
    assert.ok(hiddenSource(state).some(text => text.includes('|')),
      'table pipe delimiters must remain concealed during cell editing');
    assert.ok(hiddenSource(state).some(text => text.includes('---')),
      'the alignment row must remain concealed during cell editing');
    assert.equal(state.doc.toString(), source);
  }
});

test('keeps inline Markdown syntax concealed while editing a table cell', () => {
  const source = [
    '| A | B |',
    '| --- | --- |',
    '| **bold** | [label](https://example.test) |',
  ].join('\n');
  const state = createState(source, source.indexOf('bold') + 2);
  const decorations = collectDecorations(state);
  const hidden = hiddenSource(state);
  assert.ok(decorations.some(item => item.className === 'cm-observant-markdown-strong'));
  assert.ok(decorations.some(item => item.className === 'cm-observant-markdown-link'));
  assert.ok(hidden.some(text => text === '**'));
  assert.ok(hidden.some(text => text === '['));
  assert.ok(hidden.some(text => text === 'https://example.test'));
  assert.equal(decorations.filter(item => item.className?.includes('cm-observant-table-row')).length, 2);
  assert.equal(state.doc.toString(), source);
});

test('keeps table decorations clipped to visible ranges and source offsets stable', () => {
  const source = ['| A | B |', '| --- | --- |', '| value | other |', '', 'outside'].join('\n');
  const state = createState(source, source.length);
  const tableEnd = source.indexOf('\n\noutside');
  const visible = [{ from: 0, to: tableEnd }];
  const decorations = collectDecorations(state, visible);
  assert.ok(decorations.some(item => item.className === 'cm-observant-table-cell'));
  assert.ok(decorations.every(item => item.from >= visible[0].from && item.to <= visible[0].to));
  assert.equal(state.doc.toString(), source);
});

test('table CSS provides bounded grid layout, wrapping, bidi direction and theme tokens', async () => {
  const stylesheet = await readFile(new URL('./style.css', import.meta.url), 'utf8');
  for (const selector of [
    '.cm-editor .cm-line.cm-observant-table-row',
    '.cm-observant-table-cell',
    '.cm-observant-table-header .cm-observant-table-cell',
    '.cm-line.cm-observant-table-delimiter',
  ]) assert.ok(stylesheet.includes(selector), 'missing table CSS selector: ' + selector);
  assert.match(stylesheet, /grid-template-columns:\s*repeat\(var\(--cm-observant-table-columns\)/);
  assert.match(stylesheet, /overflow-wrap:\s*anywhere/);
  assert.match(stylesheet, /unicode-bidi:\s*plaintext/);
  assert.match(stylesheet, /var\(--cm-border\)/);
});


test('bounds GFM table row decorations to the visible source rows in a large table', () => {
  const rows = Array.from({ length: 800 }, (_, index) => `| row ${index} | value ${index} |`);
  const source = ['| Name | Value |', '| --- | --- |', ...rows, '', 'outside'].join('\n');
  const state = createState(source, source.length);
  const targetLine = state.doc.line(402);
  const visible = [{ from: targetLine.from, to: targetLine.to }];
  const decorations = collectDecorations(state, visible);
  const rowDecorations = decorations.filter(item =>
    item.className?.includes('cm-observant-table-row'),
  );

  assert.equal(rowDecorations.length, 1, 'offscreen table rows must not receive DOM decorations');
  assert.ok(decorations.every(item =>
    item.from >= visible[0].from && item.to <= visible[0].to,
  ));
  assert.equal(state.doc.toString(), source);
});


test('maps wide table cells in one source-order pass and clips dense rows to the viewport', () => {
  const columns = 48;
  const header = '|' + Array.from({ length: columns }, (_, index) => ` H${index} `).join('|') + '|';
  const delimiter = '|' + Array.from({ length: columns }, (_, index) =>
    index % 3 === 0 ? ' :---: ' : index % 3 === 1 ? ' ---: ' : ' --- ',
  ).join('|') + '|';
  const body = Array.from({ length: 240 }, (_, row) =>
    '|' + Array.from({ length: columns }, (_, column) =>
      row === 120 && column === 23 ? ' escaped \\| pipe ' :
        row === 120 && column === 47 ? ' عربي 🙂 ' : ` r${row}c${column} `,
    ).join('|') + '|',
  );
  const source = [header, delimiter, ...body, '', 'outside'].join('\n');
  const state = createState(source, source.length);
  const target = state.doc.line(123);
  const visible = [{ from: target.from, to: target.to }];
  const decorations = collectDecorations(state, visible);
  const cells = decorations.filter(item => item.className === 'cm-observant-table-cell');

  assert.equal(cells.length, 48, 'escaped pipes must not shift later grid columns');
  assert.ok(cells.some(item =>
    item.text.includes('عربي 🙂') &&
    item.attributes?.style?.includes('grid-column:48;'),
  ));
  assert.ok(decorations.every(item =>
    item.from >= visible[0].from && item.to <= visible[0].to,
  ));
  assert.equal(state.doc.toString(), source);
});
