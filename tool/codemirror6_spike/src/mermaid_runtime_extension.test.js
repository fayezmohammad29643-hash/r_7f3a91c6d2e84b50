import assert from 'node:assert/strict';
import test from 'node:test';

import { EditorState } from '@codemirror/state';

import { observantMarkdownSupport } from './markdown_language.js';
import { hasVisibleMermaidFence } from './mermaid_runtime_extension.js';

function stateFor(source) {
  return EditorState.create({
    doc: source,
    extensions: [observantMarkdownSupport],
  });
}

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
