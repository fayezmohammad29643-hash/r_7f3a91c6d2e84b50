import assert from 'node:assert/strict';
import test from 'node:test';

import { EditorState } from '@codemirror/state';
import { syntaxTree } from '@codemirror/language';

import { observantMarkdownSupport } from './markdown_language.js';
import {
  buildLivePreviewDecorations,
  livePreviewExtension,
} from './markdown_live_preview.js';

function createState(source, cursor = 0) {
  return EditorState.create({
    doc: source,
    selection: { anchor: cursor },
    extensions: [observantMarkdownSupport],
  });
}

function collectDecorations(state) {
  const found = [];
  buildLivePreviewDecorations(state, [
    { from: 0, to: state.doc.length },
  ]).between(0, state.doc.length, (from, to, value) => {
    found.push({
      from,
      to,
      text: state.sliceDoc(from, to),
      widget: value.spec.widget,
      className: value.spec.class,
    });
  });
  return found;
}

function hiddenSource(state) {
  return collectDecorations(state)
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
  ].join('\\n');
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
