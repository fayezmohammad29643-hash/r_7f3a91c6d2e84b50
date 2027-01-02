import { foldEffect, syntaxTree, unfoldEffect } from '@codemirror/language';
import { StateField } from '@codemirror/state';
import { Decoration, ViewPlugin, WidgetType } from '@codemirror/view';
import { MathRenderCache } from './math_render_cache.js';
import { readRenderDiagnostics, recordRenderDiagnostic } from './render_diagnostics.js';

import { MarkdownDecorationModel } from './markdown_decoration_model.js';
import { appendCalloutDecorations } from './callout_decorations.js';

const MARKED_NODES = new Set(['Emphasis', 'StrongEmphasis', 'InlineCode']);
const LINK_NODE = 'Link';

const MAX_MATH_SOURCE_LENGTH = 16_384;
const MATH_FALLBACK_CODES = new Set([
  'source_too_large',
  'render_failed',
  'output_too_large',
  'cache_unavailable',
  'identity_unavailable',
]);

function isValidMathIdentity(identity) {
  return identity !== null && typeof identity === 'object' &&
    ['documentId', 'sessionId'].every(key =>
      typeof identity[key] === 'string' &&
      identity[key].length > 0 && identity[key].length <= 256 &&
      !/[\x00-\x1f\x7f]/.test(identity[key]));
}

function recordMathRenderDiagnostic(code, displayMode, sourceLength) {
  const safeCode = MATH_FALLBACK_CODES.has(code) ? code : 'render_failed';
  const stage = safeCode === 'source_too_large' ? 'preflight'
    : safeCode === 'identity_unavailable' ? 'identity'
      : safeCode === 'cache_unavailable' ? 'cache'
        : safeCode === 'output_too_large' ? 'output' : 'render';
  recordRenderDiagnostic({
    feature: 'math',
    stage,
    code: safeCode,
    mode: displayMode ? 'display' : 'inline',
    sourceLength,
  });
}

/** Backward-compatible Math view over the shared safe renderer diagnostics. */
export function readMathRenderDiagnostics() {
  return readRenderDiagnostics({ feature: 'math' }).map(
    ({ code, mode, sourceLength }) => ({ code, mode, sourceLength }),
  );
}

function markMathFallback(dom, rawSource, displayMode, sourceLength, code) {
  const safeCode = MATH_FALLBACK_CODES.has(code) ? code : 'render_failed';
  dom.textContent = rawSource;
  if (!dom.className.includes('cm-observant-math-invalid')) {
    dom.className += ' cm-observant-math-invalid';
  }
  dom.setAttribute('data-observant-math-pending', 'false');
  dom.setAttribute('data-observant-math-invalid', 'true');
  dom.setAttribute('data-observant-math-fallback', 'true');
  dom.setAttribute('data-observant-math-error', safeCode);
  dom.setAttribute('aria-busy', 'false');
  dom.setAttribute('aria-label',
    'Math preview unavailable. The original formula source follows.');
  dom.setAttribute('title',
    'Math preview unavailable; activate to edit the original TeX source.');
  recordMathRenderDiagnostic(safeCode, displayMode, sourceLength);
}

export const mathDocumentRevisionField = StateField.define({
  create: () => 0,
  update(revision, transaction) {
    return transaction.docChanged ? revision + 1 : revision;
  },
});

const defaultMathRenderCache = new MathRenderCache();

function readMathDocumentRevision(state) {
  try {
    return state.field(mathDocumentRevisionField);
  } catch {
    return 0;
  }
}

export class MathPreviewWidget extends WidgetType {
  constructor({
    source, rawSource, bodyFrom, displayMode,
    renderCache = defaultMathRenderCache, renderContext = {}, getCurrentIdentity = null,
  }) {
    super();
    this.source = source;
    this.rawSource = rawSource;
    this.bodyFrom = bodyFrom;
    this.displayMode = displayMode;
    this.renderCache = renderCache;
    this.renderContext = {
      documentId: renderContext.documentId ?? null,
      sessionId: renderContext.sessionId ?? null,
      revision: Number.isSafeInteger(renderContext.revision) ? renderContext.revision : 0,
      theme: renderContext.theme === 'dark' ? 'dark' : 'light',
    };
    this.getCurrentIdentity = getCurrentIdentity;
    this.pendingByDom = new WeakMap();
  }

  eq(other) {
    return other instanceof MathPreviewWidget &&
      other.source === this.source &&
      other.rawSource === this.rawSource &&
      other.bodyFrom === this.bodyFrom &&
      other.displayMode === this.displayMode &&
      other.renderCache === this.renderCache &&
      other.renderContext.documentId === this.renderContext.documentId &&
      other.renderContext.sessionId === this.renderContext.sessionId &&
      other.renderContext.revision === this.renderContext.revision &&
      other.renderContext.theme === this.renderContext.theme;
  }

  toDOM(view) {
    const dom = document.createElement(this.displayMode ? 'div' : 'span');
    dom.className = this.displayMode
      ? 'cm-observant-math-widget cm-observant-display-math-widget'
      : 'cm-observant-math-widget cm-observant-inline-math-widget';
    dom.tabIndex = 0;
    dom.textContent = this.rawSource;
    dom.setAttribute('data-observant-math-mode', this.displayMode ? 'display' : 'inline');
    dom.setAttribute('data-observant-math-pending', 'true');
    dom.setAttribute('aria-busy', 'true');
    dom.setAttribute('title', 'Activate to edit the TeX source');

    const revealSource = () => {
      view.dispatch({
        selection: { anchor: this.bodyFrom, head: this.bodyFrom },
        scrollIntoView: true,
      });
      view.focus();
    };
    dom.addEventListener('click', revealSource);
    dom.addEventListener('keydown', event => {
      if (event.key !== 'Enter' && event.key !== ' ') return;
      event.preventDefault();
      event.stopPropagation();
      revealSource();
    });
    dom.addEventListener('copy', event => {
      const clipboard = event.clipboardData;
      if (!clipboard || typeof clipboard.setData !== 'function') return;
      clipboard.setData('text/plain', this.source);
      event.preventDefault();
    });

    const documentSnapshot = view.state.doc;
    const documentRevision = readMathDocumentRevision(view.state);
    const isCurrent = () => {
      if (view.state.doc !== documentSnapshot ||
          readMathDocumentRevision(view.state) !== documentRevision ||
          dom.isConnected === false ||
          view.dom?.isConnected === false) return false;
      if (typeof this.getCurrentIdentity !== 'function') return 'identity_unavailable';
      try {
        const identity = this.getCurrentIdentity();
        if (!isValidMathIdentity(identity)) return 'identity_unavailable';
        return identity.documentId === this.renderContext.documentId &&
          identity.sessionId === this.renderContext.sessionId;
      } catch {
        return 'identity_unavailable';
      }
    };

    if (this.source.length > MAX_MATH_SOURCE_LENGTH) {
      markMathFallback(dom, this.rawSource, this.displayMode,
        this.source.length, 'source_too_large');
      return dom;
    }

    if (!isValidMathIdentity(this.renderContext) ||
        typeof this.getCurrentIdentity !== 'function') {
      markMathFallback(dom, this.rawSource, this.displayMode,
        this.source.length, 'identity_unavailable');
      return dom;
    }

    try {
      const cancel = this.renderCache.request({
        source: this.source,
        displayMode: this.displayMode,
        theme: this.renderContext.theme,
        onComplete: result => {
          const current = isCurrent();
          if (current === false) return;
          if (current === 'identity_unavailable') {
            markMathFallback(dom, this.rawSource, this.displayMode,
              this.source.length, 'identity_unavailable');
            return;
          }
          if (!result || (result.html !== null && typeof result.html !== 'string')) {
            markMathFallback(dom, this.rawSource, this.displayMode,
              this.source.length, 'render_failed');
            return;
          }
          if (result.html === null) {
            const code = result.error === 'render_output_too_large'
              ? 'output_too_large'
              : 'render_failed';
            markMathFallback(dom, this.rawSource, this.displayMode,
              this.source.length, code);
            return;
          }
          try {
            dom.textContent = '';
            dom.innerHTML = result.html;
            dom.setAttribute('data-observant-math-pending', 'false');
            dom.setAttribute('aria-busy', 'false');
            dom.setAttribute('data-observant-math-rendered', 'true');
          } catch {
            markMathFallback(dom, this.rawSource, this.displayMode,
              this.source.length, 'render_failed');
          }
        },
      });
      if (typeof cancel === 'function') this.pendingByDom.set(dom, cancel);
    } catch {
      markMathFallback(dom, this.rawSource, this.displayMode,
        this.source.length, 'cache_unavailable');
    }
    return dom;
  }

  destroy(dom) {
    try {
      this.pendingByDom.get(dom)?.();
    } catch {
      // Teardown must not escape into CodeMirror's view lifecycle.
    }
    this.pendingByDom.delete(dom);
  }
}

function createMathPreviewWidget(state, node, options = {}) {
  const children = childNodes(node);
  let bodyFrom;
  let bodyTo;
  const displayMode = node.name === 'DisplayMath';

  if (node.name === 'InlineMath') {
    const markers = children.filter(child => child.name === 'InlineMathMark');
    if (markers.length !== 2) return null;
    bodyFrom = markers[0].to;
    bodyTo = markers[1].from;
  } else if (displayMode) {
    const sourceNode = children.find(child => child.name === 'DisplayMathSource');
    if (!sourceNode) return null;
    bodyFrom = sourceNode.from;
    bodyTo = sourceNode.to;
  } else {
    return null;
  }

  if (bodyTo <= bodyFrom) return null;
  const source = state.sliceDoc(bodyFrom, bodyTo);
  if (source.trim().length === 0) return null;
  let identity = null;
  if (typeof options.getMathRenderContext === 'function') {
    try {
      identity = options.getMathRenderContext();
    } catch {
      // Identity-provider failures degrade to the raw-source fallback widget.
    }
  }
  return new MathPreviewWidget({
    source,
    rawSource: state.sliceDoc(node.from, node.to),
    bodyFrom,
    displayMode,
    renderCache: options.mathRenderCache ?? defaultMathRenderCache,
    renderContext: {
      documentId: identity?.documentId,
      sessionId: identity?.sessionId,
      revision: readMathDocumentRevision(state),
      theme: identity?.theme,
    },
    getCurrentIdentity: options.getMathRenderContext,
  });
}

function appendMathDecoration(state, node, selection, visibleRange, decorations, options) {
  if (node.from < visibleRange.from || node.to > visibleRange.to ||
      intersectsSelection(node, selection)) return;
  const widget = createMathPreviewWidget(state, node, options);
  if (!widget) return;
  decorations.push(Decoration.replace({
    widget,
    block: widget.displayMode,
  }).range(node.from, node.to));
}


function childNodes(node) {
  const result = [];
  for (let child = node.firstChild; child; child = child.nextSibling) {
    result.push(child);
  }
  return result;
}

function intersectsSelection(node, selection) {
  if (selection.empty) {
    return selection.head >= node.from && selection.head <= node.to;
  }
  return selection.from < node.to && selection.to > node.from;
}

function addMark(ranges, from, to, className, visibleRange) {
  // Mark only the visible part of a syntax span. This keeps the DecorationSet
  // bounded to the ranges it owns and makes transaction invalidation exact.
  const visibleFrom = Math.max(from, visibleRange.from);
  const visibleTo = Math.min(to, visibleRange.to);
  if (visibleTo > visibleFrom) {
    ranges.push(Decoration.mark({ class: className }).range(
      visibleFrom,
      visibleTo,
    ));
  }
}

function addHidden(ranges, node, visibleRange) {
  // Syntax nodes can cross viewport boundaries (especially on very long
  // lines). Decorations must still stay inside the half-open visible range.
  const visibleFrom = Math.max(node.from, visibleRange.from);
  const visibleTo = Math.min(node.to, visibleRange.to);
  if (visibleTo > visibleFrom) {
    // No widget is attached: source delimiters are concealed, not replaced by
    // an independent visual component.
    ranges.push(Decoration.replace({}).range(visibleFrom, visibleTo));
  }
}

function isInsideInlineMath(node) {
  for (let ancestor = node.parent; ancestor; ancestor = ancestor.parent) {
    if (ancestor.name === 'InlineMath') return true;
  }
  return false;
}

function collectInlineDecorations(node, selection, ranges, visibleRange, concealWhileEditing = false) {
  // TeX payload is opaque to Markdown live-preview decorations.
  if (isInsideInlineMath(node)) return;
  const children = childNodes(node);
  const isLink = node.name === LINK_NODE;
  if (!isLink && !MARKED_NODES.has(node.name)) return;

  const marks = children.filter(child =>
    isLink
      ? child.name === 'LinkMark'
      : node.name === 'InlineCode'
        ? child.name === 'CodeMark'
        : child.name === 'EmphasisMark',
  );

  if (isLink) {
    const destinations = children.filter(child =>
      child.name === 'URL' ||
      child.name === 'LinkTitle' ||
      child.name === 'LinkLabel',
    );
    // Inline links encode their visible label between the first two
    // LinkMark nodes; reference links may additionally contain LinkLabel.
    if (marks.length >= 2) {
      addMark(
        ranges,
        marks[0].to,
        marks[1].from,
        'cm-observant-markdown-link',
        visibleRange,
      );
    }
    if (concealWhileEditing || !intersectsSelection(node, selection)) {
      for (const marker of [...marks, ...destinations]) {
        addHidden(ranges, marker, visibleRange);
      }
    }
    return;
  }

  const className = node.name === 'StrongEmphasis'
    ? 'cm-observant-markdown-strong'
    : node.name === 'Emphasis'
      ? 'cm-observant-markdown-emphasis'
      : 'cm-observant-markdown-inline-code';

  if (marks.length >= 2) {
    const opening = marks[0];
    const closing = marks[marks.length - 1];
    addMark(ranges, opening.to, closing.from, className, visibleRange);
    if (concealWhileEditing || !intersectsSelection(node, selection)) {
      for (const marker of marks) {
        addHidden(ranges, marker, visibleRange);
      }
    }
  }
}

function isInsideTable(node) {
  for (let current = node; current; current = current.parent) {
    if (current.name === 'Table') return true;
  }
  return false;
}

function mergeRanges(ranges, documentLength) {
  if (!Array.isArray(ranges)) {
    throw new TypeError('invalid_live_preview_input');
  }

  const sorted = ranges.map(range => {
    if (!range ||
        !Number.isSafeInteger(range.from) ||
        !Number.isSafeInteger(range.to) ||
        range.from < 0 ||
        range.to < range.from ||
        range.to > documentLength) {
      throw new RangeError('invalid_live_preview_range');
    }
    return { from: range.from, to: range.to };
  }).filter(range => range.to > range.from)
    .sort((a, b) => a.from - b.from || a.to - b.to);

  const merged = [];
  for (const range of sorted) {
    const previous = merged[merged.length - 1];
    if (previous && range.from <= previous.to) {
      previous.to = Math.max(previous.to, range.to);
    } else {
      merged.push(range);
    }
  }
  return merged;
}

/**
 * Build Mark and source-concealment Replace decorations for visible syntax.
 * The caller supplies EditorView.visibleRanges (not the whole viewport
 * bounding interval), so folded/hidden gaps are excluded as well.
 * The Lezer iterator is range-bounded; it exposes SyntaxNodeRef, whose
 * node accessor provides the child-linked SyntaxNode used by this mapper.
 */

function unescapedPipeOffsets(source) {
  const offsets = [];
  let escaped = false;
  for (let index = 0; index < source.length; index += 1) {
    const character = source[index];
    if (character === '|' && !escaped) offsets.push(index);
    if (character === '\\') escaped = !escaped;
    else escaped = false;
  }
  return offsets;
}

function tableAlignments(state, table) {
  const header = table.firstChild;
  const delimiter = header?.name === 'TableHeader' ? header.nextSibling : null;
  if (!delimiter || delimiter.name !== 'TableDelimiter') return [];
  const text = state.doc.lineAt(delimiter.from).text.trim();
  const cells = text.split('|');
  if (text.startsWith('|')) cells.shift();
  if (text.endsWith('|')) cells.pop();
  return cells.map(cell => {
    const value = cell.trim(), starts = value.startsWith(':'), ends = value.endsWith(':');
    return starts && ends ? 'center' : starts ? 'left' : ends ? 'right' : 'start';
  });
}

function addTableRowDecorations(state, row, alignments, visibleRange, decorations) {
  const line = state.doc.lineAt(row.from);
  if (line.from >= visibleRange.to || line.to < visibleRange.from) return;
  const cells = childNodes(row).filter(child => child.name === 'TableCell');
  const header = row.name === 'TableHeader';
  const columnCount = Math.max(1, alignments.length);
  decorations.push(Decoration.line({
    class: header ? 'cm-observant-table-row cm-observant-table-header' : 'cm-observant-table-row',
    attributes: {
      'data-observant-table-line-from': String(line.from),
      'data-observant-table-columns': String(columnCount),
      style: `--cm-observant-table-columns:${columnCount};`,
    },
  }).range(line.from));

  // Lezer intentionally omits nodes for empty cells. Scan source pipes once
  // so wide tables stay linear in line length plus the number of real cells.
  const leadingPipe = /^\s*\|/.test(line.text);
  const pipeOffsets = unescapedPipeOffsets(line.text);
  let pipeIndex = 0;
  for (const cell of cells) {
    while (pipeIndex < pipeOffsets.length &&
        pipeOffsets[pipeIndex] < cell.from - line.from) {
      pipeIndex += 1;
    }
    const column = Math.max(0, pipeIndex - (leadingPipe ? 1 : 0));
    const from = Math.max(cell.from, visibleRange.from);
    const to = Math.min(cell.to, visibleRange.to);
    if (to > from) decorations.push(Decoration.mark({
      class: 'cm-observant-table-cell',
      attributes: {
        dir: 'auto',
        style: `grid-column:${column + 1};text-align:${alignments[column] ?? 'start'};`,
      },
    }).range(from, to));
  }

  // Conceal only separators/padding. Empty cell positions remain empty grid
  // tracks, and actual cell content keeps exact source offsets.
  const gaps = [];
  let cursor = line.from;
  for (const cell of cells) { gaps.push({ from: cursor, to: cell.from }); cursor = cell.to; }
  gaps.push({ from: cursor, to: line.to });
  for (const gap of gaps) {
    const from = Math.max(gap.from, visibleRange.from), to = Math.min(gap.to, visibleRange.to);
    if (to > from) decorations.push(Decoration.replace({}).range(from, to));
  }
}

function appendTableDecorations(state, table, visibleRange, decorations, alignments) {
  const header = table.firstChild;
  const delimiter = header?.name === 'TableHeader' ? header.nextSibling : null;
  if (!delimiter || delimiter.name !== 'TableDelimiter') return null;

  // TableHeader and the delimiter row are the first two direct children in
  // Lezer's GFM grammar. Do not enumerate every body row here: the main
  // syntax-tree traversal below visits only rows intersecting visibleRanges.
  const line = state.doc.lineAt(delimiter.from);
  if (line.from >= visibleRange.from && line.from < visibleRange.to) {
    decorations.push(Decoration.line({ class: 'cm-observant-table-delimiter' }).range(line.from));
    const from = Math.max(delimiter.from, visibleRange.from), to = Math.min(delimiter.to, visibleRange.to);
    if (to > from) decorations.push(Decoration.replace({}).range(from, to));
  }
  return alignments;
}

export function buildLivePreviewDecorations(
  state,
  visibleRanges,
  tree = syntaxTree(state),
  options = {},
) {
  if (!state || !state.doc) {
    throw new TypeError('invalid_live_preview_input');
  }

  const scanRanges = mergeRanges(visibleRanges, state.doc.length);
  if (scanRanges.length === 0) return Decoration.none;

  if (!tree || typeof tree.iterate !== 'function' ||
      typeof tree.resolveInner !== 'function') {
    throw new TypeError('invalid_live_preview_syntax_tree');
  }

  const selection = state.selection.main;
  const decorations = [];
  // A table can contain many visible rows. Its delimiter/alignment metadata
  // is invariant during one build, so derive it once rather than once per row.
  const tableAlignmentCache = new Map();
  const alignmentsFor = table => {
    if (!tableAlignmentCache.has(table)) {
      tableAlignmentCache.set(table, tableAlignments(state, table));
    }
    return tableAlignmentCache.get(table);
  };
  if (options.calloutsEnabled !== false) {
    const calloutDecorations = [];
    try {
      appendCalloutDecorations(state, scanRanges, calloutDecorations, tree);
      decorations.push(...calloutDecorations);
    } catch {
      // Fail open to raw Callout source without disabling regular Markdown preview.
    }
  }

  for (const range of scanRanges) {
    // When a visible range starts in the middle of an inline construct,
    // resolving the boundary gives us the syntax-node ancestors that contain
    // the visible slice. Only that one boundary path is visited; the remainder
    // of the syntax traversal stays restricted to the visible range below.
    const visited = new Set();
    const visit = node => {
      if (node.name === 'InlineMath' || node.name === 'DisplayMath') {
        if (options.mathEnabled !== false) {
          appendMathDecoration(state, node, selection, range, decorations, options);
        }
        return;
      }
      if (node.name === 'Table') {
        appendTableDecorations(
          state, node, range, decorations, alignmentsFor(node),
        );
        return;
      }
      if (node.name === 'TableHeader' || node.name === 'TableRow') {
        const table = node.parent;
        if (table?.name === 'Table') {
          addTableRowDecorations(state, node, alignmentsFor(table), range, decorations);
        }
        return;
      }
      if (node.name !== LINK_NODE && !MARKED_NODES.has(node.name)) return;
      const identity = `${node.name}:${node.from}:${node.to}`;
      if (visited.has(identity)) return;
      visited.add(identity);
      collectInlineDecorations(
        node, selection, decorations, range, isInsideTable(node),
      );
    };

    for (
      let ancestor = tree.resolveInner(range.from, 1);
      ancestor;
      ancestor = ancestor.parent
    ) {
      if (ancestor.from < range.from && ancestor.to > range.from) {
        visit(ancestor);
      }
    }

    tree.iterate({
      from: range.from,
      to: range.to,
      enter(nodeRef) {
        // Tree.iterate includes nodes touching either edge. Visible ranges
        // are half-open, so skip edge-only nodes and their descendants.
        if (nodeRef.to <= range.from || nodeRef.from >= range.to) {
          return false;
        }
        visit(nodeRef.node);
        if (nodeRef.name === 'InlineMath' || nodeRef.name === 'DisplayMath') {
          return false;
        }
      },
    });
  }

  return decorations.length > 0
    ? Decoration.set(decorations, true)
    : Decoration.none;
}

const MAX_FOLDING_EFFECT_DIAGNOSTICS = 40;
const foldingEffectDiagnostics = [];

/**
 * Keep a bounded, JSON-safe trace of the actual StateEffect objects received
 * by the live-preview plugin. Comparing the public type identity avoids
 * invoking a possibly mismatched/minified .is() method on device runtimes.
 */
export function readFoldingEffectDiagnostics() {
  return foldingEffectDiagnostics.map(item => ({ ...item }));
}

function describeFoldingEffect(effect, transactionIndex, effectIndex) {
  const type = effect && typeof effect === 'object' ? effect.type : null;
  return {
    transactionIndex,
    effectIndex,
    effectConstructor: effect?.constructor?.name ?? null,
    effectTypeName: type?.name ?? null,
    effectTypeConstructor: type?.constructor?.name ?? null,
    effectTypeMatchesFold: type === foldEffect,
    effectTypeMatchesUnfold: type === unfoldEffect,
    effectIsMethodType: typeof effect?.is,
    effectKeys: effect && typeof effect === 'object'
      ? Object.keys(effect).slice(0, 12)
      : [],
    typeKeys: type && typeof type === 'object'
      ? Object.keys(type).slice(0, 12)
      : [],
  };
}

export function hasFoldingEffect(update) {
  let foldingChanged = false;
  update.transactions.forEach((transaction, transactionIndex) => {
    transaction.effects.forEach((effect, effectIndex) => {
      const detail = describeFoldingEffect(effect, transactionIndex, effectIndex);
      foldingEffectDiagnostics.push(detail);
      if (foldingEffectDiagnostics.length > MAX_FOLDING_EFFECT_DIAGNOSTICS) {
        foldingEffectDiagnostics.shift();
      }
      if (detail.effectTypeMatchesFold || detail.effectTypeMatchesUnfold) {
        foldingChanged = true;
      }
    });
  });
  return foldingChanged;
}

class LivePreviewView {
  constructor(view, calloutsEnabled = true, mathEnabled = true, getMathRenderContext = null) {
    this.mathEnabled = mathEnabled;
    this.mathRenderCache = mathEnabled ? new MathRenderCache() : null;
    this.getMathRenderContext = getMathRenderContext;
    this.lastMathTheme = this.readMathTheme();
    this.model = new MarkdownDecorationModel({
      state: view.state,
      visibleRanges: view.visibleRanges,
      buildDecorations: (state, ranges, tree) =>
        buildLivePreviewDecorations(state, ranges, tree, {
          calloutsEnabled,
          mathEnabled: this.mathEnabled,
          mathRenderCache: this.mathRenderCache,
          getMathRenderContext: this.getMathRenderContext,
        }),
    });
  }

  readMathTheme() {
    try {
      const context = typeof this.getMathRenderContext === 'function'
        ? this.getMathRenderContext() ?? {}
        : {};
      return context.theme === 'dark' ? 'dark' : 'light';
    } catch {
      return 'light';
    }
  }

  update(update) {
    const foldingChanged = hasFoldingEffect(update);
    const theme = this.readMathTheme();
    const themeChanged = theme !== this.lastMathTheme;
    this.lastMathTheme = theme;
    if (update.docChanged || update.selectionSet || update.viewportChanged ||
        foldingChanged || themeChanged) {
      this.model.update(update, update.view.visibleRanges);
    }
  }

  destroy() {
    this.mathRenderCache?.dispose();
  }
}

/** A transaction-driven, visible-range Markdown decoration model. */
export function createLivePreviewExtension({
  calloutsEnabled = true,
  mathEnabled = true,
  getMathRenderContext = null,
} = {}) {
  if (typeof calloutsEnabled !== 'boolean' ||
      typeof mathEnabled !== 'boolean' ||
      (getMathRenderContext !== null && typeof getMathRenderContext !== 'function')) {
    throw new TypeError('invalid_live_preview_extension_options');
  }
  return [
    mathDocumentRevisionField,
    ViewPlugin.fromClass(class extends LivePreviewView {
      constructor(view) {
        super(view, calloutsEnabled, mathEnabled, getMathRenderContext);
      }
    }, {
      decorations: plugin => plugin.model.decorations,
    }),
  ];
}

export const livePreviewExtension = createLivePreviewExtension();
