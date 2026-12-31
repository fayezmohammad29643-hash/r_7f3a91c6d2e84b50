import assert from 'node:assert/strict';
import test from 'node:test';

import { EditorState } from '@codemirror/state';

import { observantMarkdownSupport } from './markdown_language.js';
import {
  createMermaidRuntimeExtension,
  hasVisibleMermaidFence,
  mermaidPreviewDecorationsEffect,
  mermaidPreviewDecorationsField,
} from './mermaid_runtime_extension.js';

function stateFor(source) {
  return EditorState.create({
    doc: source,
    extensions: [observantMarkdownSupport],
  });
}

test('provides block Mermaid preview decorations from a StateField, not a ViewPlugin', async () => {
  const source = [
    'before',
    '',
    '```mermaid',
    'flowchart TD',
    '  A --> B',
    '```',
    '',
    'after',
  ].join('\n');
  const extension = createMermaidRuntimeExtension({
    loadRuntime: async () => ({ render: async () => ({ svg: '<svg/>' }) }),
  });

  assert.ok(Array.isArray(extension));
  assert.ok(extension.includes(mermaidPreviewDecorationsField));

  const state = EditorState.create({
    doc: source,
    extensions: [observantMarkdownSupport, mermaidPreviewDecorationsField],
  });
  const { buildMermaidPreviewDecorations } = await import('./mermaid_preview.js');
  const previewDecorations = buildMermaidPreviewDecorations(
    state,
    [{ from: 0, to: state.doc.length }],
  );
  const decoratedState = state.update({
    effects: mermaidPreviewDecorationsEffect.of(previewDecorations),
  }).state;
  const ranges = [];
  decoratedState.field(mermaidPreviewDecorationsField).between(
    0,
    decoratedState.doc.length,
    (from, to, decoration) => ranges.push({ from, to, block: decoration.spec.block }),
  );

  const fenceFrom = source.indexOf('```mermaid');
  assert.deepEqual(ranges, [{ from: fenceFrom, to: source.indexOf('\n\nafter'), block: true }]);
  assert.equal(decoratedState.doc.toString(), source);

  const prefix = 'new heading\n\n';
  const mappedState = decoratedState.update({
    changes: { from: 0, insert: prefix },
  }).state;
  const mappedRanges = [];
  mappedState.field(mermaidPreviewDecorationsField).between(
    0,
    mappedState.doc.length,
    (from, to) => mappedRanges.push({ from, to }),
  );
  assert.deepEqual(mappedRanges, [{
    from: prefix.length + fenceFrom,
    to: prefix.length + source.indexOf('\n\nafter'),
  }]);
  assert.equal(mappedState.doc.toString(), prefix + source);
});

test('recognizes the canonical Mermaid fence through Lezer FencedCode and CodeInfo nodes', () => {
  const source = [
    '# Diagram',
    '',
    '```mermaid',
    'flowchart TD',
    '  A[Source] --> B[Export]',
    '```',
  ].join('\n');
  const state = stateFor(source);

  assert.equal(
    hasVisibleMermaidFence(state, [{ from: 0, to: state.doc.length }]),
    true,
  );
  assert.equal(state.doc.toString(), source);
});

test('recognizes Mermaid fence metadata without accepting legacy aliases', () => {
  const canonical = stateFor('```MERMAID title=Main\nflowchart TD\n```');
  const legacy = stateFor('```mmd\nflowchart TD\n```');
  const code = stateFor('```javascript\nconst x = 1;\n```');

  assert.equal(
    hasVisibleMermaidFence(canonical, [{ from: 0, to: canonical.doc.length }]),
    true,
  );
  assert.equal(
    hasVisibleMermaidFence(legacy, [{ from: 0, to: legacy.doc.length }]),
    false,
  );
  assert.equal(
    hasVisibleMermaidFence(code, [{ from: 0, to: code.doc.length }]),
    false,
  );
});

test('does not request the runtime for Mermaid fences outside the visible Lezer range', () => {
  const source = [
    '# Ordinary text',
    '',
    'A note without a visible diagram.',
    '',
    '```mermaid',
    'flowchart TD',
    '  A --> B',
    '```',
  ].join('\n');
  const state = stateFor(source);
  const visibleEnd = source.indexOf('```mermaid');

  assert.equal(
    hasVisibleMermaidFence(state, [{ from: 0, to: visibleEnd - 1 }]),
    false,
  );
  assert.equal(
    hasVisibleMermaidFence(state, [{ from: visibleEnd, to: state.doc.length }]),
    true,
  );
});

test('does not confuse inline code or a non-Mermaid fence with a Mermaid diagram', () => {
  const source = [
    'Inline `mermaid` text.',
    '',
    '```text',
    'mermaid',
    '```',
  ].join('\n');
  const state = stateFor(source);

  assert.equal(
    hasVisibleMermaidFence(state, [{ from: 0, to: state.doc.length }]),
    false,
  );
});

test('builds a source-backed preview when a complete Mermaid fence intersects a partial visible range', async () => {
  const { buildMermaidPreviewDecorations, MermaidPreviewWidget } =
    await import('./mermaid_preview.js');
  const source = [
    'before',
    '',
    '```mermaid',
    'flowchart TD',
    '  A --> B',
    '```',
    '',
    'after',
  ].join('\n');
  const state = stateFor(source);
  const from = source.indexOf('```mermaid');
  const to = source.indexOf('```', from + 3) + 3;
  const decorations = [];
  const visibleFrom = from + 12;
  const visibleTo = visibleFrom + 10;
  buildMermaidPreviewDecorations(state, [{ from: visibleFrom, to: visibleTo }])
    .between(from, to, (start, end, decoration) => {
      decorations.push({ start, end, decoration });
    });
  assert.equal(decorations.length, 1);
  assert.equal(decorations[0].start, from);
  assert.equal(decorations[0].end, to);
  assert.ok(decorations[0].decoration.spec.widget instanceof MermaidPreviewWidget);
  assert.equal(state.doc.toString(), source);
});

test('keeps the original source visible when the selection enters a Mermaid fence', async () => {
  const { buildMermaidPreviewDecorations } = await import('./mermaid_preview.js');
  const source = '```mermaid\nflowchart TD\n A --> B\n```';
  const state = EditorState.create({
    doc: source,
    selection: { anchor: source.indexOf('A -->') + 1 },
    extensions: [observantMarkdownSupport],
  });
  const decorations = [];
  buildMermaidPreviewDecorations(state, [{ from: 0, to: state.doc.length }])
    .between(0, state.doc.length, (from, to, decoration) => decorations.push(decoration));
  assert.equal(decorations.length, 0);
  assert.equal(state.doc.toString(), source);
});
