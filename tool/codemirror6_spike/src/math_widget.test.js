import assert from 'node:assert/strict';
import test from 'node:test';
import { EditorState } from '@codemirror/state';
import { observantMarkdownSupport } from './markdown_language.js';
import {
  buildLivePreviewDecorations,
  MathPreviewWidget,
  mathDocumentRevisionField,
  readMathRenderDiagnostics,
} from './markdown_live_preview.js';
import { MathRenderCache } from './math_render_cache.js';

function createHarness(cacheOptions = {}) {
  const tasks = [];
  const cache = new MathRenderCache({
    rendererVersion: 'katex-widget-test',
    ...cacheOptions,
    schedule: callback => {
      const task = { callback, cancelled: false };
      tasks.push(task);
      return () => { task.cancelled = true; };
    },
  });
  const flushAll = () => {
    while (tasks.length) {
      const task = tasks.shift();
      if (!task.cancelled) task.callback({ didTimeout: true, timeRemaining: () => 0 });
    }
  };
  return { cache, tasks, flushAll };
}

function createState(source, cursor = 0) {
  return EditorState.create({
    doc: source,
    selection: { anchor: cursor },
    extensions: [observantMarkdownSupport, mathDocumentRevisionField],
  });
}

function widgets(state, harness = createHarness(), identity = () => ({
  documentId: 'document-1',
  sessionId: 'session-1',
  theme: 'light',
}), options = {}) {
  const found = [];
  const decorations = buildLivePreviewDecorations(
    state,
    [{ from: 0, to: state.doc.length }],
    undefined,
    { mathRenderCache: harness.cache, getMathRenderContext: identity, ...options },
  );
  decorations.between(0, state.doc.length, (from, to, decoration) => {
    if (decoration.spec.widget instanceof MathPreviewWidget) {
      found.push({ from, to, widget: decoration.spec.widget, block: decoration.spec.block });
    }
  });
  return { found, harness };
}

class FakeElement {
  constructor(tagName) {
    this.tagName = tagName;
    this.attributes = {};
    this.listeners = new Map();
    this.className = '';
    this.tabIndex = -1;
    this.innerHTML = '';
    this.textContent = '';
    this.isConnected = true;
  }
  setAttribute(name, value) { this.attributes[name] = String(value); }
  removeAttribute(name) { delete this.attributes[name]; }
  addEventListener(name, callback) { this.listeners.set(name, callback); }
  dispatch(name, event = {}) { this.listeners.get(name)?.(event); }
}

function withFakeDocument(run) {
  const previous = globalThis.document;
  globalThis.document = { createElement: tagName => new FakeElement(tagName) };
  try { return run(); } finally {
    if (previous === undefined) delete globalThis.document;
    else globalThis.document = previous;
  }
}

function createView(state, onDispatch = () => {}) {
  return {
    state,
    dom: { isConnected: true },
    dispatch: onDispatch,
    focus() {},
  };
}

test('builds inline math widget while preserving exact Markdown source', () => {
  const source = 'before $\\frac{a}{b}$ after';
  const state = createState(source);
  const { found } = widgets(state);
  assert.equal(found.length, 1);
  assert.equal(found[0].block, false);
  assert.equal(source.slice(found[0].from, found[0].to), '$\\frac{a}{b}$');
  assert.equal(found[0].widget.source, '\\frac{a}{b}');
  assert.equal(state.doc.toString(), source);
});

test('reveals original inline source in the same EditorView when the caret enters it', () => {
  const source = 'before $x^2 + \\alpha$ after';
  assert.equal(widgets(createState(source)).found.length, 1);
  const active = createState(source, source.indexOf('x^2') + 1);
  assert.equal(widgets(active).found.length, 0);
  assert.equal(active.doc.toString(), source);
  assert.equal(active.selection.main.head, source.indexOf('x^2') + 1);
});

test('builds display math as a block widget with the exact body source range', () => {
  const source = ['before', '$$', '\\frac{a+b}{c}', '', '+\\alpha', '$$', 'after'].join('\n');
  const { found } = widgets(createState(source));
  assert.equal(found.length, 1);
  assert.equal(found[0].block, true);
  assert.equal(found[0].widget.displayMode, true);
  assert.equal(found[0].widget.source, ['\\frac{a+b}{c}', '', '+\\alpha'].join('\n') + '\n');
  assert.equal(source.slice(found[0].from, found[0].to),
    ['$$', '\\frac{a+b}{c}', '', '+\\alpha', '$$'].join('\n'));
});

test('does not render a partially visible math range or alter offscreen source', () => {
  const source = 'before $x^2$ after';
  const state = createState(source);
  const partial = buildLivePreviewDecorations(
    state,
    [{ from: 0, to: source.indexOf('x') + 1 }],
  );
  const found = [];
  partial.between(0, state.doc.length, (_from, _to, decoration) => {
    if (decoration.spec.widget instanceof MathPreviewWidget) found.push(decoration);
  });
  assert.equal(found.length, 0);
  assert.equal(state.doc.toString(), source);
});

test('renders asynchronously and reveals source through click and keyboard activation', () => {
  const source = 'before $\\sqrt{x}$ after';
  const { found, harness } = widgets(createState(source));
  const widget = found[0].widget;
  let dispatched = null;
  withFakeDocument(() => {
    const view = createView(createState(source), transaction => { dispatched = transaction; });
    const dom = widget.toDOM(view);
    assert.equal(dom.textContent, '$\\sqrt{x}$');
    assert.equal(dom.attributes['aria-busy'], 'true');
    assert.equal(dom.innerHTML, '');
    harness.flushAll();
    assert.match(dom.innerHTML, /katex-mathml/);
    assert.equal(dom.attributes['data-observant-math-rendered'], 'true');
    assert.equal(dom.attributes['aria-busy'], 'false');
    dom.dispatch('click');
    assert.equal(dispatched.selection.anchor, widget.bodyFrom);
    let prevented = false;
    let stopped = false;
    dom.dispatch('keydown', {
      key: 'Enter',
      preventDefault: () => { prevented = true; },
      stopPropagation: () => { stopped = true; },
    });
    assert.equal(prevented, true);
    assert.equal(stopped, true);
    assert.equal(dispatched.selection.head, widget.bodyFrom);
  });
});

test('copying a focused widget writes original TeX source, not rendered markup', () => {
  const source = 'before $\\alpha + \\beta$ after';
  const { found, harness } = widgets(createState(source));
  withFakeDocument(() => {
    const dom = found[0].widget.toDOM(createView(createState(source)));
    const copied = {};
    let prevented = false;
    dom.dispatch('copy', {
      clipboardData: { setData: (type, value) => { copied[type] = value; } },
      preventDefault: () => { prevented = true; },
    });
    assert.equal(copied['text/plain'], '\\alpha + \\beta');
    assert.equal(prevented, true);
    harness.flushAll();
  });
});

test('invalid TeX falls back to the complete inert Markdown source asynchronously', () => {
  const source = 'before $\\frac{$ after';
  const { found, harness } = widgets(createState(source));
  withFakeDocument(() => {
    const dom = found[0].widget.toDOM(createView(createState(source)));
    assert.equal(dom.textContent, '$\\frac{$');
    harness.flushAll();
    assert.equal(dom.textContent, '$\\frac{$');
    assert.equal(dom.innerHTML, '');
    assert.equal(dom.attributes['data-observant-math-invalid'], 'true');
    assert.equal(dom.attributes['data-observant-math-fallback'], 'true');
    assert.equal(dom.attributes['data-observant-math-error'], 'render_failed');
    assert.equal(dom.attributes['aria-busy'], 'false');
  });
});

test('untrusted TeX cannot create executable links through KaTeX', () => {
  const source = 'before $\\href{javascript:alert(1)}{open}$ after';
  const { found, harness } = widgets(createState(source));
  withFakeDocument(() => {
    const dom = found[0].widget.toDOM(createView(createState(source)));
    harness.flushAll();
    assert.equal(/href=["']?javascript:/i.test(dom.innerHTML), false);
    assert.equal(dom.attributes['data-observant-math-invalid'] === 'true', false);
  });
});

test('late render result is ignored after document revision changes', () => {
  const source = 'before $x^2$ after';
  const { found, harness } = widgets(createState(source));
  withFakeDocument(() => {
    const view = createView(createState(source));
    const dom = found[0].widget.toDOM(view);
    view.state = createState(source + ' changed');
    harness.flushAll();
    assert.equal(dom.attributes['data-observant-math-rendered'], undefined);
    assert.equal(dom.textContent, '$x^2$');
  });
});

test('late render result is ignored after the document session changes', () => {
  const source = 'before $x^2$ after';
  let identity = { documentId: 'document-1', sessionId: 'session-1', theme: 'light' };
  const { found, harness } = widgets(createState(source), createHarness(), () => identity);
  withFakeDocument(() => {
    const dom = found[0].widget.toDOM(createView(createState(source)));
    identity = { ...identity, sessionId: 'session-2' };
    harness.flushAll();
    assert.equal(dom.attributes['data-observant-math-rendered'], undefined);
  });
});

test('destroying a widget cancels its pending render subscription', () => {
  const source = 'before $x^2$ after';
  const { found, harness } = widgets(createState(source));
  withFakeDocument(() => {
    const widget = found[0].widget;
    const dom = widget.toDOM(createView(createState(source)));
    widget.destroy(dom);
    harness.flushAll();
    assert.equal(dom.attributes['data-observant-math-rendered'], undefined);
    assert.equal(harness.cache.getStats().pending, 0);
  });
});

test('Math widget identity changes when source, position, revision or theme changes', () => {
  const cache = new MathRenderCache({ schedule: () => () => {} });
  const base = {
    source: 'x^2',
    rawSource: '$x^2$',
    bodyFrom: 1,
    displayMode: false,
    renderCache: cache,
    renderContext: { documentId: 'doc', sessionId: 'session', revision: 1, theme: 'light' },
  };
  const first = new MathPreviewWidget(base);
  const same = new MathPreviewWidget({ ...base });
  const moved = new MathPreviewWidget({ ...base, bodyFrom: 2 });
  const changed = new MathPreviewWidget({ ...base, source: 'x^3' });
  const nextRevision = new MathPreviewWidget({
    ...base, renderContext: { ...base.renderContext, revision: 2 },
  });
  const dark = new MathPreviewWidget({
    ...base, renderContext: { ...base.renderContext, theme: 'dark' },
  });
  assert.equal(first.eq(same), true);
  assert.equal(first.eq(moved), false);
  assert.equal(first.eq(changed), false);
  assert.equal(first.eq(nextRevision), false);
  assert.equal(first.eq(dark), false);
  cache.dispose();
});


test('Math-disabled preview keeps exact inline and display source without creating widgets', () => {
  const source = 'before $x^2$ after\n\n$\n\\frac{a}{b}\n$';
  const state = createState(source);
  const harness = createHarness();
  const { found } = widgets(state, harness, undefined, { mathEnabled: false });
  assert.equal(found.length, 0);
  assert.equal(state.doc.toString(), source);
  assert.equal(harness.cache.getStats().pending, 0);
  assert.equal(harness.cache.getStats().entries, 0);
  harness.cache.dispose();
});

test('renderer exceptions retain the raw source and expose only a bounded diagnostic code', () => {
  const source = 'before $\\\\unsupportedcommand{x}$ after';
  const harness = createHarness({ render: () => { throw new Error('sensitive renderer detail'); } });
  const { found } = widgets(createState(source), harness);
  withFakeDocument(() => {
    const dom = found[0].widget.toDOM(createView(createState(source)));
    harness.flushAll();
    assert.equal(dom.textContent, '$\\\\unsupportedcommand{x}$');
    assert.equal(dom.innerHTML, '');
    assert.equal(dom.attributes['data-observant-math-fallback'], 'true');
    assert.equal(dom.attributes['data-observant-math-error'], 'render_failed');
    assert.equal(dom.attributes['aria-busy'], 'false');
    const diagnostic = readMathRenderDiagnostics().at(-1);
    assert.deepEqual(Object.keys(diagnostic).sort(), ['code', 'mode', 'sourceLength']);
    assert.equal(JSON.stringify(diagnostic).includes('sensitive renderer detail'), false);
  });
  harness.cache.dispose();
});

test('oversized renderer output falls back to raw TeX without injecting partial HTML', () => {
  const source = 'before $x^2$ after';
  const harness = createHarness({ render: () => '<span>too large</span>', maxOutputLength: 8 });
  const { found } = widgets(createState(source), harness);
  withFakeDocument(() => {
    const dom = found[0].widget.toDOM(createView(createState(source)));
    harness.flushAll();
    assert.equal(dom.textContent, '$x^2$');
    assert.equal(dom.innerHTML, '');
    assert.equal(dom.attributes['data-observant-math-error'], 'output_too_large');
  });
  harness.cache.dispose();
});

test('synchronous cache request failure is contained by the widget', () => {
  const source = 'before $x^2$ after';
  const { found } = widgets(createState(source));
  const original = found[0].widget;
  const widget = new MathPreviewWidget({
    source: original.source,
    rawSource: original.rawSource,
    bodyFrom: original.bodyFrom,
    displayMode: original.displayMode,
    renderCache: { request() { throw new Error('private cache failure'); } },
    renderContext: { documentId: 'document-1', sessionId: 'session-1' },
    getCurrentIdentity: () => ({ documentId: 'document-1', sessionId: 'session-1' }),
  });
  withFakeDocument(() => {
    const dom = widget.toDOM(createView(createState(source)));
    assert.equal(dom.textContent, '$x^2$');
    assert.equal(dom.innerHTML, '');
    assert.equal(dom.attributes['data-observant-math-error'], 'cache_unavailable');
    assert.equal(dom.attributes['aria-busy'], 'false');
  });
});

test('Math failure diagnostics remain bounded and never retain formula source', () => {
  for (let index = 0; index < 45; index += 1) {
    const source = 'before $x_' + index + '$ after';
    const harness = createHarness({ render: () => { throw new Error('renderer detail'); } });
    const { found } = widgets(createState(source), harness);
    withFakeDocument(() => {
      found[0].widget.toDOM(createView(createState(source)));
      harness.flushAll();
    });
    harness.cache.dispose();
  }
  const diagnostics = readMathRenderDiagnostics();
  assert.equal(diagnostics.length, 40);
  assert.ok(diagnostics.every(item =>
    item.code === 'render_failed' &&
    (item.mode === 'inline' || item.mode === 'display') &&
    Number.isSafeInteger(item.sourceLength)));
  assert.equal(JSON.stringify(diagnostics).includes('before $x_'), false);
});



test('missing or invalid render identity fails closed before requesting the cache', () => {
  const source = 'before $x^2$ after';
  let requested = false;
  const widget = new MathPreviewWidget({
    source: 'x^2',
    rawSource: '$x^2
  const source = 'x'.repeat(16_385);
  let requested = false;
  const widget = new MathPreviewWidget({
    source,
    rawSource: '$' + source + '$',
    bodyFrom: 1,
    displayMode: false,
    renderCache: { request() { requested = true; throw new Error('must not render'); } },
  });
  withFakeDocument(() => {
    const dom = widget.toDOM(createView(createState('')));
    assert.equal(dom.textContent, '$' + source + '$');
    assert.equal(dom.innerHTML, '');
    assert.equal(dom.attributes['data-observant-math-error'], 'source_too_large');
    assert.equal(dom.attributes['aria-busy'], 'false');
    assert.equal(requested, false);
  });
});
,
    bodyFrom: 1,
    displayMode: false,
    renderCache: { request() { requested = true; return () => {}; } },
  });
  withFakeDocument(() => {
    const dom = widget.toDOM(createView(createState(source)));
    assert.equal(dom.textContent, '$x^2
  const source = 'x'.repeat(16_385);
  let requested = false;
  const widget = new MathPreviewWidget({
    source,
    rawSource: '$' + source + '$',
    bodyFrom: 1,
    displayMode: false,
    renderCache: { request() { requested = true; throw new Error('must not render'); } },
  });
  withFakeDocument(() => {
    const dom = widget.toDOM(createView(createState('')));
    assert.equal(dom.textContent, '$' + source + '$');
    assert.equal(dom.innerHTML, '');
    assert.equal(dom.attributes['data-observant-math-error'], 'source_too_large');
    assert.equal(dom.attributes['aria-busy'], 'false');
    assert.equal(requested, false);
  });
});
);
    assert.equal(dom.innerHTML, '');
    assert.equal(dom.attributes['data-observant-math-error'], 'identity_unavailable');
    assert.equal(dom.attributes['aria-busy'], 'false');
    assert.equal(requested, false);
  });
});

test('identity becoming unavailable before completion retains raw source', () => {
  const source = 'before $x^2$ after';
  let identity = { documentId: 'document-1', sessionId: 'session-1' };
  const { found, harness } = widgets(createState(source), createHarness(), () => identity);
  withFakeDocument(() => {
    const dom = found[0].widget.toDOM(createView(createState(source)));
    identity = null;
    harness.flushAll();
    assert.equal(dom.textContent, '$x^2
  const source = 'x'.repeat(16_385);
  let requested = false;
  const widget = new MathPreviewWidget({
    source,
    rawSource: '$' + source + '$',
    bodyFrom: 1,
    displayMode: false,
    renderCache: { request() { requested = true; throw new Error('must not render'); } },
  });
  withFakeDocument(() => {
    const dom = widget.toDOM(createView(createState('')));
    assert.equal(dom.textContent, '$' + source + '$');
    assert.equal(dom.innerHTML, '');
    assert.equal(dom.attributes['data-observant-math-error'], 'source_too_large');
    assert.equal(dom.attributes['aria-busy'], 'false');
    assert.equal(requested, false);
  });
});
);
    assert.equal(dom.innerHTML, '');
    assert.equal(dom.attributes['data-observant-math-error'], 'identity_unavailable');
  });
  harness.cache.dispose();
});

test('oversized TeX source remains visible and bypasses the renderer', () => {
  const source = 'x'.repeat(16_385);
  let requested = false;
  const widget = new MathPreviewWidget({
    source,
    rawSource: '$' + source + '$',
    bodyFrom: 1,
    displayMode: false,
    renderCache: { request() { requested = true; throw new Error('must not render'); } },
  });
  withFakeDocument(() => {
    const dom = widget.toDOM(createView(createState('')));
    assert.equal(dom.textContent, '$' + source + '$');
    assert.equal(dom.innerHTML, '');
    assert.equal(dom.attributes['data-observant-math-error'], 'source_too_large');
    assert.equal(dom.attributes['aria-busy'], 'false');
    assert.equal(requested, false);
  });
});
