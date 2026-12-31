import { syntaxTree } from '@codemirror/language';
import { ViewPlugin } from '@codemirror/view';

import { ensureMermaidRuntime } from './mermaid_runtime_loader.js';
import { buildMermaidPreviewDecorations } from './mermaid_preview.js';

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
    this.destroyed = false;
    this.requested = false;
    this.decorations = buildMermaidPreviewDecorations(view.state, view.visibleRanges, { loadRuntime });
    this.loadIfVisible(view);
  }

  update(update) {
    this.view = update.view;
    if (update.docChanged || update.viewportChanged || update.selectionSet) {
      this.decorations = buildMermaidPreviewDecorations(
        update.view.state,
        update.view.visibleRanges,
        { loadRuntime: this.loadRuntime },
      );
      this.loadIfVisible(update.view);
    }
  }

  get decorationsForView() {
    return this.decorations;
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
  return ViewPlugin.fromClass(class extends MermaidRuntimeView {
    constructor(view) {
      super(view, loadRuntime);
    }
  }, {
    decorations: plugin => plugin.decorationsForView,
  });
}

export const mermaidRuntimeExtension = createMermaidRuntimeExtension();
