import assert from 'node:assert/strict';
import test from 'node:test';
import { EditorState } from '@codemirror/state';
import { observantMarkdownSupport } from './markdown_language.js';
import { buildLivePreviewDecorations, MathPreviewWidget } from './markdown_live_preview.js';

function createState(source, cursor = 0) {
  return EditorState.create({
    doc: source,
    selection: { anchor: cursor },
    extensions: [observantMarkdownSupport],
  });
}

function widgets(state) {
  const found = [];
  buildLivePreviewDecorations(state, [{ from: 0, to: state.doc.length }])
    .between(0, state.doc.length, (from, to, decoration) => {
      if (decoration.spec.widget instanceof MathPreviewWidget) {
        found.push({ from, to, widget: decoration.spec.widget, block: decoration.spec.block });
      }
    });
  return found;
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
  }
  setAttribute(name, value) { this.attributes[name] = String(value); }
  addEventListener(name, callback) { this.listeners.set(name, callback); }
  dispatch(name, event = {}) { this.listeners.get(name)?.(event); }
}

function withFakeDocument(run) {
  const previous = globalThis.document;
  globalThis.document = { createElement: tagName => new FakeElement(tagName) };
  try { run(); } finally {
    if (previous === undefined) delete globalThis.document;
    else globalThis.document = previous;
  }
}

test('renders inline math as a KaTeX widget while preserving exact Markdown source', () => {
  const source = 'before $\\frac{a}{b}$ after';
  const state = createState(source);
  const found = widgets(state);
  assert.equal(found.length, 1);
  assert.equal(found[0].block, false);
  assert.equal(source.slice(found[0].from, found[0].to), '$\\frac{a}{b}$');
  assert.equal(found[0].widget.source, '\\frac{a}{b}');
  assert.equal(state.doc.toString(), source);
});

test('reveals original inline source in the same EditorView when the caret enters it', () => {
  const source = 'before $x^2 + \\alpha$ after';
  assert.equal(widgets(createState(source)).length, 1);
  const active = createState(source, source.indexOf('x^2') + 1);
  assert.equal(widgets(active).length, 0);
  assert.equal(active.doc.toString(), source);
  assert.equal(active.selection.main.head, source.indexOf('x^2') + 1);
});

test('renders display math as a block widget with the exact body source range', () => {
  const source = ['before', '$$', '\\frac{a+b}{c}', '', '+\\alpha', '$$', 'after'].join('\n');
  const found = widgets(createState(source));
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
  const partial = buildLivePreviewDecorations(state, [{ from: 0, to: source.indexOf('x') + 1 }]);
  const found = [];
  partial.between(0, state.doc.length, (_from, _to, decoration) => {
    if (decoration.spec.widget instanceof MathPreviewWidget) found.push(decoration);
  });
  assert.equal(found.length, 0);
  assert.equal(state.doc.toString(), source);
});

test('click and keyboard activation reveal source in the existing EditorView', () => {
  const source = 'before $\\sqrt{x}$ after';
  const widget = widgets(createState(source))[0].widget;
  let dispatched = null;
  let focused = false;
  withFakeDocument(() => {
    const dom = widget.toDOM({
      dispatch: transaction => { dispatched = transaction; },
      focus: () => { focused = true; },
    });
    assert.match(dom.innerHTML, /katex-mathml/);
    assert.equal(dom.tabIndex, 0);
    dom.dispatch('click');
    assert.equal(dispatched.selection.anchor, widget.bodyFrom);
    assert.equal(focused, true);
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
  const widget = widgets(createState(source))[0].widget;
  withFakeDocument(() => {
    const dom = widget.toDOM({ dispatch() {}, focus() {} });
    const copied = {};
    let prevented = false;
    dom.dispatch('copy', {
      clipboardData: { setData: (type, value) => { copied[type] = value; } },
      preventDefault: () => { prevented = true; },
    });
    assert.equal(copied['text/plain'], '\\alpha + \\beta');
    assert.equal(prevented, true);
  });
});

test('invalid TeX falls back to the complete inert Markdown source', () => {
  const source = 'before $\\frac{$ after';
  const widget = widgets(createState(source))[0].widget;
  withFakeDocument(() => {
    const dom = widget.toDOM({ dispatch() {}, focus() {} });
    assert.equal(dom.textContent, '$\\frac{$');
    assert.equal(dom.innerHTML, '');
    assert.equal(dom.attributes['data-observant-math-invalid'], 'true');
  });
});

test('untrusted TeX cannot create executable links through KaTeX', () => {
  const source = 'before $\\href{javascript:alert(1)}{open}$ after';
  const widget = widgets(createState(source))[0].widget;
  withFakeDocument(() => {
    const dom = widget.toDOM({ dispatch() {}, focus() {} });
    assert.equal(/href=["']?javascript:/i.test(dom.innerHTML), false);
    assert.equal(dom.attributes['data-observant-math-invalid'] === 'true', false);
  });
});

test('Math widget identity changes when source or mapped edit position changes', () => {
  const first = new MathPreviewWidget({ source: 'x^2', rawSource: '$x^2$', bodyFrom: 1, displayMode: false });
  const same = new MathPreviewWidget({ source: 'x^2', rawSource: '$x^2$', bodyFrom: 1, displayMode: false });
  const moved = new MathPreviewWidget({ source: 'x^2', rawSource: '$x^2$', bodyFrom: 2, displayMode: false });
  const changed = new MathPreviewWidget({ source: 'x^3', rawSource: '$x^3$', bodyFrom: 1, displayMode: false });
  assert.equal(first.eq(same), true);
  assert.equal(first.eq(moved), false);
  assert.equal(first.eq(changed), false);
});
