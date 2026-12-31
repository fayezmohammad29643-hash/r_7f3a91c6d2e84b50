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
import {
  clearRenderDiagnostics,
  readRenderDiagnostics,
} from './render_diagnostics.js';
import { MermaidPreviewWidget } from './mermaid_preview.js';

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


class FakeElement {
  constructor(ownerDocument) {
    this.ownerDocument = ownerDocument;
    this.attributes = {};
    this.listeners = new Map();
    this.className = '';
    this.textContent = '';
    this.innerHTML = '';
    this.isConnected = true;
  }
  setAttribute(name, value) { this.attributes[name] = String(value); }
  addEventListener(name, callback) { this.listeners.set(name, callback); }
  dispatch(name, event = {}) { this.listeners.get(name)?.(event); }
}

function withFakeDocument(run) {
  const previous = globalThis.document;
  const documentRef = {
    createElement() { return new FakeElement(documentRef); },
    createElementNS() { return new FakeElement(documentRef); },
    createTextNode(value) { return { nodeType: 3, nodeValue: value }; },
  };
  globalThis.document = documentRef;
  try { return run(); } finally {
    if (previous === undefined) delete globalThis.document;
    else globalThis.document = previous;
  }
}

function createMermaidWidget({ source, rawSource, cache, getCurrentIdentity, renderContext }) {
  const fenceSource = rawSource ?? '```mermaid\n' + source + '\n```';
  const bodyFrom = fenceSource.indexOf(source);
  const identity = renderContext ?? {
    documentId: 'document-1',
    sessionId: 'session-1',
    revision: 1,
    blockIdentity: 'block-1',
    theme: 'light',
  };
  const doc = {};
  const view = {
    state: {
      doc,
      sliceDoc(from, to) { return fenceSource.slice(from, to); },
    },
    dom: { isConnected: true },
    dispatches: [],
    dispatch(transaction) { this.dispatches.push(transaction); },
    focusCalls: 0,
    focus() { this.focusCalls += 1; },
  };
  const widget = new MermaidPreviewWidget({
    source,
    rawSource: fenceSource,
    bodyFrom,
    fenceFrom: 0,
    fenceTo: fenceSource.length,
    blockIdentity: identity.blockIdentity,
    renderContext: identity,
    getCurrentIdentity: getCurrentIdentity ?? (() => identity),
    renderCache: cache ?? { request() { throw new Error('unexpected_cache_request'); } },
    loadRuntime: async () => ({ render: async () => ({ svg: '<svg/>' }) }),
  });
  return { widget, view, source: fenceSource, bodyFrom };
}

test('invalid Mermaid syntax keeps exact fenced source visible and can still enter source editing', () => {
  clearRenderDiagnostics();
  const invalid = 'flowchart LR\n A --> B';
  const { widget, view, source, bodyFrom } = createMermaidWidget({ source: invalid });
  withFakeDocument(() => {
    const dom = widget.toDOM(view);
    assert.equal(dom.textContent, source);
    assert.equal(dom.attributes['data-observant-mermaid-state'], 'fallback');
    assert.equal(dom.attributes['data-observant-mermaid-error'], 'unsupported_diagram_type');
    assert.equal(dom.attributes['aria-busy'], 'false');

    dom.dispatch('click');
    assert.deepEqual(view.dispatches[0], {
      selection: { anchor: bodyFrom },
      scrollIntoView: true,
    });
    assert.equal(view.focusCalls, 1);
    assert.equal(source.slice(bodyFrom, bodyFrom + invalid.length), invalid);
    assert.deepEqual(readRenderDiagnostics({ feature: 'mermaid' }).at(-1), {
      feature: 'mermaid',
      stage: 'preflight',
      code: 'unsupported_diagram_type',
      mode: 'fenced_block',
      sourceLength: invalid.length,
    });
  });
});

test('renderer failures use canonical diagnostics and never expose exception text', () => {
  clearRenderDiagnostics();
  const source = 'flowchart TD\n A --> B';
  const rawSource = '```mermaid\n' + source + '\n```';
  const identity = {
    documentId: 'document-1',
    sessionId: 'session-1',
    revision: 1,
    blockIdentity: 'block-1',
    theme: 'light',
  };
  const cache = {
    request({ onComplete, identity: requestIdentity }) {
      onComplete({ svg: null, error: 'private error with source payload', identity: requestIdentity });
      return () => {};
    },
  };
  const { widget, view } = createMermaidWidget({
    source, rawSource, cache, renderContext: identity,
  });
  withFakeDocument(() => {
    const dom = widget.toDOM(view);
    const diagnostic = readRenderDiagnostics({ feature: 'mermaid' }).at(-1);
    assert.equal(dom.textContent, rawSource);
    assert.equal(dom.attributes['data-observant-mermaid-state'], 'fallback');
    assert.equal(dom.attributes['data-observant-mermaid-error'], 'render_failed');
    assert.equal(dom.attributes['data-observant-mermaid-diagnostic-stage'], 'render');
    assert.equal(dom.attributes['aria-busy'], 'false');
    assert.equal(dom.attributes.title.includes('private error'), false);
    assert.equal(JSON.stringify(diagnostic).includes('private error'), false);
    assert.deepEqual(diagnostic, {
      feature: 'mermaid',
      stage: 'render',
      code: 'render_failed',
      mode: 'fenced_block',
      sourceLength: source.length,
    });
  });
});

test('identity provider failure after asynchronous rendering exits loading with raw-source fallback', () => {
  clearRenderDiagnostics();
  const source = 'flowchart TD\n A --> B';
  const identity = {
    documentId: 'document-1', sessionId: 'session-1', revision: 1,
    blockIdentity: 'block-1', theme: 'light',
  };
  let completion;
  const cache = {
    request({ onComplete }) { completion = onComplete; return () => {}; },
  };
  const { widget, view, source: rawSource } = createMermaidWidget({
    source, cache, renderContext: identity,
    getCurrentIdentity: () => { throw new Error('private identity provider detail'); },
  });
  withFakeDocument(() => {
    const dom = widget.toDOM(view);
    assert.equal(dom.attributes['aria-busy'], 'true');
    completion({ svg: '<svg/>', identity });
    assert.equal(dom.textContent, rawSource);
    assert.equal(dom.attributes['data-observant-mermaid-state'], 'fallback');
    assert.equal(dom.attributes['data-observant-mermaid-error'], 'identity_unavailable');
    assert.equal(dom.attributes['aria-busy'], 'false');
  });
});

test('Mermaid fallback diagnostics remain bounded and retain no diagram source', () => {
  clearRenderDiagnostics();
  const invalid = 'flowchart LR\n A --> B';
  for (let index = 0; index < 45; index += 1) {
    const source = invalid + ' %% private-' + index;
    const { widget, view } = createMermaidWidget({ source });
    withFakeDocument(() => widget.toDOM(view));
  }
  const diagnostics = readRenderDiagnostics({ feature: 'mermaid' });
  assert.equal(diagnostics.length, 40);
  assert.ok(diagnostics.every(item =>
    item.code === 'unsupported_diagram_type' &&
    item.mode === 'fenced_block' &&
    Number.isSafeInteger(item.sourceLength)));
  assert.equal(JSON.stringify(diagnostics).includes('private-'), false);
});
