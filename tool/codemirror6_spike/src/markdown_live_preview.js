import { foldEffect, syntaxTree, unfoldEffect } from '@codemirror/language';
import { Decoration, ViewPlugin } from '@codemirror/view';

import { MarkdownDecorationModel } from './markdown_decoration_model.js';
import { appendCalloutDecorations } from './callout_decorations.js';

const MARKED_NODES = new Set(['Emphasis', 'StrongEmphasis', 'InlineCode']);
const LINK_NODE = 'Link';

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

function collectInlineDecorations(node, selection, ranges, visibleRange) {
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
    if (!intersectsSelection(node, selection)) {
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
    if (!intersectsSelection(node, selection)) {
      for (const marker of marks) {
        addHidden(ranges, marker, visibleRange);
      }
    }
  }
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
      if (node.name !== LINK_NODE && !MARKED_NODES.has(node.name)) return;
      const identity = `${node.name}:${node.from}:${node.to}`;
      if (visited.has(identity)) return;
      visited.add(identity);
      collectInlineDecorations(node, selection, decorations, range);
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
      },
    });
  }

  return decorations.length > 0
    ? Decoration.set(decorations, true)
    : Decoration.none;
}

class LivePreviewView {
  constructor(view, calloutsEnabled = true) {
    this.model = new MarkdownDecorationModel({
      state: view.state,
      visibleRanges: view.visibleRanges,
      buildDecorations: (state, ranges, tree) =>
        buildLivePreviewDecorations(state, ranges, tree, { calloutsEnabled }),
    });
  }

  update(update) {
    const foldingChanged = update.transactions.some(transaction =>
      transaction.effects.some(effect => foldEffect.is(effect) || unfoldEffect.is(effect)),
    );
    if (update.docChanged || update.selectionSet || update.viewportChanged || foldingChanged) {
      this.model.update(update, update.view.visibleRanges);
    }
  }
}

/** A transaction-driven, visible-range Markdown decoration model. */
export function createLivePreviewExtension({ calloutsEnabled = true } = {}) {
  if (typeof calloutsEnabled !== 'boolean') {
    throw new TypeError('editor_callouts_enabled_must_be_boolean');
  }
  return ViewPlugin.fromClass(class extends LivePreviewView {
    constructor(view) {
      super(view, calloutsEnabled);
    }
  }, {
    decorations: plugin => plugin.model.decorations,
  });
}

export const livePreviewExtension = createLivePreviewExtension();
