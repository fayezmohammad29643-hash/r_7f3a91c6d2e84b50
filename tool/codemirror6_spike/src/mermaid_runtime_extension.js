import { syntaxTree } from '@codemirror/language';
import { StateEffect, StateField } from '@codemirror/state';
import { Decoration, EditorView, ViewPlugin } from '@codemirror/view';

import { ensureMermaidRuntime } from './mermaid_runtime_loader.js';
import { buildMermaidPreviewDecorations } from './mermaid_preview.js';

// Block replacement decorations must be provided by a StateField. CodeMirror
// rejects block decorations returned from ViewPlugin.decorations.
export const mermaidPreviewDecorationsEffect = StateEffect.define();

export const mermaidPreviewDecorationsField = StateField.define({
  create() {
    return Decoration.none;
  },
  update(decorations, transaction) {
    decorations = decorations.map(transaction.changes);
    for (const effect of transaction.effects) {
      if (effect.is(mermaidPreviewDecorationsEffect)) {
        decorations = effect.value;
      }
    }
    return decorations;
  },
  provide: field => EditorView.decorations.from(field),
});

function isMermaidFenceInfo(info) {
  if (typeof info !== 'string') return false;
  const language = info.trim().split(/\s+/, 1)[0].toLowerCase();
  return language === 'mermaid';
}

function childNamed(node, name) {
  for (let child = node.firstChild; child; child = child.nextSibling) {
    if (child.name === name) return child;
  }
  return null;
}

/**
 * Lezer remains the only Markdown syntax tree. This bounded detector scans
 * only visible ranges and recognizes the canonical Mermaid fence.
 */
export function hasVisibleMermaidFence(state, visibleRanges) {
  if (!state?.doc || !Array.isArray(visibleRanges)) return false;
  const tree = syntaxTree(state);
  for (const range of visibleRanges) {
    if (!Number.isSafeInteger(range?.from) ||
        !Number.isSafeInteger(range?.to) ||
        range.from < 0 || range.to <= range.from ||
        range.to > state.doc.length) continue;
    let found = false;
    tree.iterate({
      from: range.from,
      to: range.to,
      enter(nodeRef) {
        if (nodeRef.name !== 'FencedCode') return;
        const node = nodeRef.node;
        if (node.to <= range.from || node.from >= range.to) return false;
        const info = childNamed(node, 'CodeInfo');
        if (info && isMermaidFenceInfo(state.doc.sliceString(info.from, info.to))) {
          found = true;
        }
        return false;
      },
    });
    if (found) return true;
  }
  return false;
}

class MermaidRuntimeView {
  constructor(view, loadRuntime) {
    this.view = view;
    this.loadRuntime = loadRuntime;
    this.getRenderContext = () => globalThis.ObservantMermaidRenderContext?.() ?? null;
    this.lastRenderTheme = this.readRenderTheme();
    this.destroyed = false;
    this.requested = false;
    this.decorationUpdatePending = false;
    this.scheduleDecorationUpdate();
    this.loadIfVisible(view);
  }

  readRenderTheme() {
    try { return this.getRenderContext()?.theme ?? null; } catch { return null; }
  }

  update(update) {
    this.view = update.view;
    const nextTheme = this.readRenderTheme();
    const themeChanged = nextTheme !== this.lastRenderTheme;
    this.lastRenderTheme = nextTheme;
    if (update.docChanged || update.viewportChanged || update.selectionSet || themeChanged) {
      this.scheduleDecorationUpdate();
      this.loadIfVisible(update.view);
    }
  }

  scheduleDecorationUpdate() {
    if (this.decorationUpdatePending || this.destroyed) return;
    this.decorationUpdatePending = true;
    // Defer dispatch until CodeMirror has completed the current view update.
    // Re-read state and visible ranges inside the microtask so rapid edits or
    // scrolling cannot publish decorations calculated for a stale viewport.
    Promise.resolve().then(() => {
      this.decorationUpdatePending = false;
      if (this.destroyed) return;
      const view = this.view;
      const decorations = buildMermaidPreviewDecorations(
        view.state,
        view.visibleRanges,
        { loadRuntime: this.loadRuntime },
      );
      view.dispatch({
        effects: mermaidPreviewDecorationsEffect.of(decorations),
      });
    });
  }

  loadIfVisible(view) {
    if (this.requested || !hasVisibleMermaidFence(view.state, view.visibleRanges)) return;
    this.requested = true;
    view.dom.dataset.observantMermaidRuntime = 'loading';
    Promise.resolve()
      .then(() => this.loadRuntime())
      .then(() => {
        if (!this.destroyed) view.dom.dataset.observantMermaidRuntime = 'ready';
      })
      .catch(() => {
        if (!this.destroyed) view.dom.dataset.observantMermaidRuntime = 'unavailable';
      });
  }

  destroy() {
    this.destroyed = true;
    delete this.view.dom.dataset.observantMermaidRuntime;
  }
}

export function createMermaidRuntimeExtension({
  loadRuntime = ensureMermaidRuntime,
} = {}) {
  if (typeof loadRuntime !== 'function') {
    throw new TypeError('mermaid_runtime_loader_must_be_function');
  }
  return [
    mermaidPreviewDecorationsField,
    ViewPlugin.fromClass(class extends MermaidRuntimeView {
      constructor(view) {
        super(view, loadRuntime);
      }
    }),
  ];
}

export const mermaidRuntimeExtension = createMermaidRuntimeExtension();
