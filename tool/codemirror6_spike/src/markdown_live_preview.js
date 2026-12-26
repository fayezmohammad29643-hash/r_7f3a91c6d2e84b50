import { syntaxTree } from '@codemirror/language';
import { Decoration, ViewPlugin } from '@codemirror/view';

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

function addMark(ranges, from, to, className) {
  if (to > from) {
    ranges.push(Decoration.mark({ class: className }).range(from, to));
  }
}

function addHidden(ranges, node) {
  if (node.to > node.from) {
    ranges.push(Decoration.replace({}).range(node.from, node.to));
  }
}

function collectInlineDecorations(node, selection, ranges) {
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
      );
    }
    if (!intersectsSelection(node, selection)) {
      for (const marker of [...marks, ...destinations]) {
        addHidden(ranges, marker);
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
    addMark(ranges, opening.to, closing.from, className);
    if (!intersectsSelection(node, selection)) {
      for (const marker of marks) addHidden(ranges, marker);
    }
  }
}

function mergeRanges(ranges) {
  const sorted = ranges
    .filter(range => Number.isSafeInteger(range.from) &&
      Number.isSafeInteger(range.to) && range.to > range.from)
    .sort((a, b) => a.from - b.from || a.to - b.to);
  const merged = [];
  for (const range of sorted) {
    const previous = merged[merged.length - 1];
    if (previous && range.from <= previous.to) {
      previous.to = Math.max(previous.to, range.to);
    } else {
      merged.push({ from: range.from, to: range.to });
    }
  }
  return merged;
}

/**
 * Build syntax-only preview decorations for the requested visible ranges.
 * The document is never rewritten: hidden delimiters remain in EditorState,
 * transactions, selections, history, bridge changes and persisted Markdown.
 */
export function buildLivePreviewDecorations(state, visibleRanges) {
  if (!state || !state.doc || !Array.isArray(visibleRanges)) {
    throw new TypeError('invalid_live_preview_input');
  }

  const scanRanges = mergeRanges(visibleRanges);
  if (scanRanges.length === 0) return Decoration.none;

  const selection = state.selection.main;
  const tree = syntaxTree(state);
  const decorations = [];
  const visited = new Set();

  for (const range of scanRanges) {
    // Tree.iterate callbacks are lightweight node references. Walk SyntaxNode
    // children from topNode so delimiter nodes can be inspected without
    // forcing a whole-document traversal for every selection update.
    const pending = [tree.topNode];
    while (pending.length > 0) {
      const node = pending.pop();
      if (node.to < range.from || node.from > range.to) continue;

      if (node.name === LINK_NODE || MARKED_NODES.has(node.name)) {
        const key = `${node.name}:${node.from}:${node.to}`;
        if (!visited.has(key)) {
          visited.add(key);
          collectInlineDecorations(node, selection, decorations);
        }
      }

      const children = childNodes(node);
      for (let index = children.length - 1; index >= 0; index -= 1) {
        pending.push(children[index]);
      }
    }
  }

  return decorations.length > 0
    ? Decoration.set(decorations, true)
    : Decoration.none;
}

class LivePreviewView {
  constructor(view) {
    this.decorations = buildLivePreviewDecorations(view.state, view.visibleRanges);
  }

  update(update) {
    if (update.docChanged || update.selectionSet || update.viewportChanged) {
      this.decorations = buildLivePreviewDecorations(
        update.state,
        update.view.visibleRanges,
      );
    }
  }
}

/** A viewport-bounded, transaction-driven inline Markdown preview. */
export const livePreviewExtension = ViewPlugin.fromClass(LivePreviewView, {
  decorations: plugin => plugin.decorations,
});
