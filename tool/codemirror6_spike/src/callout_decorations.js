import { foldedRanges, syntaxTree } from '@codemirror/language';
import { Decoration, WidgetType } from '@codemirror/view';

const TYPE_PRESENTATIONS = Object.freeze({
  note: { style: 'note', glyph: 'ℹ', label: 'NOTE', accessible: 'Note callout' },
  warning: { style: 'warning', glyph: '⚠', label: 'WARNING', accessible: 'Warning callout' },
  caution: { style: 'warning', glyph: '⚠', label: 'CAUTION', accessible: 'Caution callout' },
  danger: { style: 'danger', glyph: '⛔', label: 'DANGER', accessible: 'Danger callout' },
  error: { style: 'danger', glyph: '⛔', label: 'ERROR', accessible: 'Error callout' },
  tip: { style: 'tip', glyph: '💡', label: 'TIP', accessible: 'Tip callout' },
  success: { style: 'success', glyph: '✓', label: 'SUCCESS', accessible: 'Success callout' },
  question: { style: 'question', glyph: '?', label: 'QUESTION', accessible: 'Question callout' },
  important: { style: 'important', glyph: '!', label: 'IMPORTANT', accessible: 'Important callout' },
  abstract: { style: 'summary', glyph: '≡', label: 'ABSTRACT', accessible: 'Abstract callout' },
  summary: { style: 'summary', glyph: '≡', label: 'SUMMARY', accessible: 'Summary callout' },
  example: { style: 'example', glyph: '<>', label: 'EXAMPLE', accessible: 'Example callout' },
});

const CALLOUT_TYPE_PATTERN = /^[A-Za-z][A-Za-z0-9_-]*$/;
const MAX_UNKNOWN_LABEL_LENGTH = 24;

export function resolveCalloutPresentation(type) {
  const normalized = typeof type === 'string' ? type.toLowerCase() : '';
  if (!CALLOUT_TYPE_PATTERN.test(normalized)) {
    return {
      styleClass: 'cm-observant-callout-type-neutral',
      glyph: 'ℹ',
      label: 'CALLOUT',
      accessibleLabel: 'Callout',
    };
  }

  const known = TYPE_PRESENTATIONS[normalized];
  if (known) {
    return {
      styleClass: 'cm-observant-callout-type-' + known.style,
      glyph: known.glyph,
      label: known.label,
      accessibleLabel: known.accessible,
    };
  }

  const upper = normalized.toUpperCase();
  const label = upper.length > MAX_UNKNOWN_LABEL_LENGTH
    ? upper.slice(0, MAX_UNKNOWN_LABEL_LENGTH - 1) + '…'
    : upper;
  return {
    styleClass: 'cm-observant-callout-type-neutral',
    glyph: 'ℹ',
    label,
    accessibleLabel: label + ' callout',
  };
}

class CalloutIconWidget extends WidgetType {
  constructor(callout, collapsed) {
    super();
    Object.assign(this, {
      calloutType: callout.type,
      from: callout.from,
      to: callout.to,
      typeFrom: callout.typeFrom,
      typeTo: callout.typeTo,
      bodyFrom: callout.bodyFrom,
      fold: callout.fold,
      collapsed,
      presentation: resolveCalloutPresentation(callout.type),
    });
    Object.freeze(this);
  }

  eq(other) {
    return other instanceof CalloutIconWidget &&
      other.calloutType === this.calloutType &&
      other.from === this.from &&
      other.to === this.to &&
      other.typeFrom === this.typeFrom &&
      other.typeTo === this.typeTo &&
      other.bodyFrom === this.bodyFrom &&
      other.fold === this.fold &&
      other.collapsed === this.collapsed;
  }

  toDOM() {
    const root = document.createElement('span');
    root.className = 'cm-observant-callout-icon ' + this.presentation.styleClass;
    root.setAttribute('role', 'group');
    root.setAttribute('aria-label', this.presentation.accessibleLabel);
    root.setAttribute('contenteditable', 'false');
    root.setAttribute('dir', 'ltr');
    const typeButton = document.createElement('button');
    typeButton.type = 'button';
    typeButton.className = 'cm-observant-callout-type-trigger';
    typeButton.dataset.calloutAction = 'type';
    typeButton.dataset.calloutTypeFrom = String(this.typeFrom);
    typeButton.dataset.calloutTypeTo = String(this.typeTo);
    typeButton.setAttribute('aria-haspopup', 'menu');
    typeButton.setAttribute('aria-label', 'Change callout type: ' + this.presentation.label);
    const glyph = document.createElement('span');
    glyph.className = 'cm-observant-callout-icon-glyph';
    glyph.setAttribute('aria-hidden', 'true');
    glyph.textContent = this.presentation.glyph;
    const label = document.createElement('span');
    label.className = 'cm-observant-callout-icon-label';
    label.textContent = this.presentation.label;
    typeButton.append(glyph, label);
    root.append(typeButton);

    if ((this.fold === '+' || this.fold === '-') && this.bodyFrom < this.to) {
      const foldButton = document.createElement('button');
      foldButton.type = 'button';
      foldButton.className = 'cm-observant-callout-fold-trigger';
      foldButton.dataset.calloutAction = 'fold';
      foldButton.dataset.calloutFrom = String(this.from);
      foldButton.dataset.calloutBodyFrom = String(this.bodyFrom);
      foldButton.setAttribute('aria-expanded', String(!this.collapsed));
      foldButton.setAttribute('aria-label', this.collapsed ? 'Expand callout' : 'Collapse callout');
      foldButton.textContent = this.collapsed ? '▸' : '▾';
      root.append(foldButton);
    }
    return root;
  }
}

class CalloutTitlePlaceholderWidget extends WidgetType {
  constructor(position, needsSeparator) {
    super();
    this.position = position;
    this.needsSeparator = needsSeparator;
    Object.freeze(this);
  }

  eq(other) {
    return other instanceof CalloutTitlePlaceholderWidget &&
      other.position === this.position &&
      other.needsSeparator === this.needsSeparator;
  }

  toDOM() {
    const placeholder = document.createElement('span');
    placeholder.className = 'cm-observant-callout-title-placeholder';
    placeholder.textContent = 'Add title…';
    placeholder.setAttribute('role', 'button');
    placeholder.setAttribute('tabindex', '0');
    placeholder.setAttribute('aria-label', 'Add callout title');
    placeholder.setAttribute('contenteditable', 'false');
    placeholder.dataset.calloutAction = 'title';
    placeholder.dataset.calloutTitlePosition = String(this.position);
    placeholder.dataset.calloutNeedsSeparator = String(this.needsSeparator);
    return placeholder;
  }
}
function firstDirectQuoteMark(blockquote) {
  for (let child = blockquote.firstChild; child; child = child.nextSibling) {
    if (child.name === 'QuoteMark') return child;
  }
  return null;
}

export function parseCalloutHeader(state, blockquote) {
  if (!blockquote || blockquote.name !== 'Blockquote' ||
      !Number.isSafeInteger(blockquote.from) ||
      !Number.isSafeInteger(blockquote.to) ||
      blockquote.to <= blockquote.from) {
    return null;
  }
  const quoteMark = firstDirectQuoteMark(blockquote);
  if (!quoteMark) return null;
  const line = state.doc.lineAt(quoteMark.from);
  if (quoteMark.to > line.to) return null;
  const headerText = state.doc.sliceString(quoteMark.to, line.to);
  const match = /^([ \t]*)\[!([A-Za-z][A-Za-z0-9_-]*)\]([+-])?(?:([ \t]+)(.*))?$/.exec(headerText);
  if (!match) return null;
  const title = match[5] || '';
  const titleFrom = line.to - title.length;
  const typeFrom = quoteMark.to + match[1].length + 2;
  const firstLine = state.doc.lineAt(blockquote.from);
  return {
    from: blockquote.from,
    to: blockquote.to,
    type: match[2].toLowerCase(),
    typeFrom,
    typeTo: typeFrom + match[2].length,
    fold: match[3] || '',
    title,
    titleFrom,
    titleTo: line.to,
    titleHasSeparator: Boolean(match[4]),
    quoteMark,
    firstLine,
    lastLine: state.doc.lineAt(Math.max(blockquote.from, blockquote.to - 1)),
    markerFrom: quoteMark.to,
    markerTo: titleFrom,
    bodyFrom: firstLine.to + 1,
  };
}
function addReplace(decorations, from, to, visibleRange) {
  const clippedFrom = Math.max(from, visibleRange.from);
  const clippedTo = Math.min(to, visibleRange.to);
  if (clippedTo > clippedFrom) {
    decorations.push(Decoration.replace({}).range(clippedFrom, clippedTo));
  }
}

function addMark(decorations, from, to, className, visibleRange) {
  const clippedFrom = Math.max(from, visibleRange.from);
  const clippedTo = Math.min(to, visibleRange.to);
  if (clippedTo > clippedFrom) {
    decorations.push(
      Decoration.mark({ class: className }).range(clippedFrom, clippedTo),
    );
  }
}

function intersects(from, to, range) {
  return from < range.to && to > range.from;
}

/**
 * Appends Callout presentation decorations to the shared Markdown decoration
 * set. Detection is based exclusively on Lezer Blockquote/QuoteMark nodes;
 * source text is read only to validate the existing Dart header contract.
 *
 * The scan, source concealment, line decorations and icon widget are clipped
 * to EditorView.visibleRanges. No document text, selection, history or
 * persistent representation is changed.
 */
function calloutBodyIsFolded(state, callout) {
  if (callout.bodyFrom >= callout.to) return false;
  try {
    let folded = false;
    foldedRanges(state).between(callout.bodyFrom, callout.to, (from, to) => {
      if (from <= callout.bodyFrom && to >= callout.to) folded = true;
    });
    return folded;
  } catch {
    return callout.fold === '-';
  }
}

export function collectCalloutsInRanges(state, visibleRanges, tree = syntaxTree(state)) {
  if (!state?.doc || !Array.isArray(visibleRanges)) {
    throw new TypeError('invalid_callout_collection_input');
  }
  if (!tree || typeof tree.iterate !== 'function' || typeof tree.resolveInner !== 'function') {
    throw new TypeError('invalid_callout_syntax_tree');
  }
  const candidates = new Map();
  const visibleQuoteMarks = new Map();
  const addCandidate = node => {
    if (node?.name === 'Blockquote' && Number.isSafeInteger(node.from) &&
        Number.isSafeInteger(node.to) && node.to > node.from) {
      candidates.set(node.from + ':' + node.to, node);
    }
  };
  for (const range of visibleRanges) {
    if (!range || !Number.isSafeInteger(range.from) || !Number.isSafeInteger(range.to) ||
        range.from < 0 || range.to < range.from || range.to > state.doc.length) {
      throw new RangeError('invalid_callout_visible_range');
    }
    if (range.to <= range.from) continue;
    for (let ancestor = tree.resolveInner(range.from, 1); ancestor; ancestor = ancestor.parent) {
      if (ancestor.name === 'Blockquote' && intersects(ancestor.from, ancestor.to, range)) {
        addCandidate(ancestor);
      }
    }
    tree.iterate({
      from: range.from,
      to: range.to,
      enter(nodeRef) {
        if (nodeRef.to <= range.from || nodeRef.from >= range.to) return false;
        const node = nodeRef.node;
        if (node.name === 'Blockquote') addCandidate(node);
        if (node.name === 'QuoteMark') visibleQuoteMarks.set(node.from + ':' + node.to, node);
      },
    });
  }
  const parsed = [...candidates.values()].map(node => parseCalloutHeader(state, node))
    .filter(Boolean).sort((a, b) => a.from - b.from || b.to - a.to);
  const callouts = parsed.filter((candidate, index) => !parsed.some((parent, parentIndex) =>
    parentIndex !== index && parent.from <= candidate.from && parent.to >= candidate.to &&
    (parent.from < candidate.from || parent.to > candidate.to),
  ));
  return { callouts, visibleQuoteMarks };
}

export function findCalloutAtPosition(state, position, tree = syntaxTree(state)) {
  if (!state?.doc || !Number.isSafeInteger(position) || position < 0 ||
      position > state.doc.length || !tree || typeof tree.resolveInner !== 'function') {
    return null;
  }
  for (const probe of (position > 0 ? [position, position - 1] : [position])) {
    let found = null;
    for (let node = tree.resolveInner(probe, 1); node; node = node.parent) {
      if (node.name !== 'Blockquote') continue;
      const parsed = parseCalloutHeader(state, node);
      if (parsed && (!found || parsed.to - parsed.from > found.to - found.from)) found = parsed;
    }
    if (found) return found;
  }
  return null;
}

export function appendCalloutDecorations(
  state,
  visibleRanges,
  decorations,
  tree = syntaxTree(state),
) {
  if (!state || !state.doc || !Array.isArray(visibleRanges) ||
      !Array.isArray(decorations)) {
    throw new TypeError('invalid_callout_decoration_input');
  }

  if (!tree || typeof tree.iterate !== 'function' ||
      typeof tree.resolveInner !== 'function') {
    throw new TypeError('invalid_callout_syntax_tree');
  }

  const { callouts, visibleQuoteMarks } = collectCalloutsInRanges(state, visibleRanges, tree);

  if (callouts.length === 0) return;

  const hiddenQuoteMarks = new Set();
  const lineDecorations = new Set();
  const widgets = new Set();

  for (const callout of callouts) {
    const presentation = resolveCalloutPresentation(callout.type);

    for (const range of visibleRanges) {
      if (!intersects(callout.from, callout.to, range)) continue;

      // Line decorations supply the card surface and edge treatment while
      // leaving every character as real CodeMirror document content.
      const firstVisibleLine = state.doc.lineAt(Math.max(callout.from, range.from));
      const lastVisibleLine = state.doc.lineAt(
        Math.max(
          Math.max(callout.from, range.from),
          Math.min(callout.to, range.to) - 1,
        ),
      );
      for (let number = firstVisibleLine.number;
           number <= lastVisibleLine.number;
           number++) {
        const line = state.doc.line(number);
        if (line.from < range.from || line.from >= range.to) continue;
        const isFirst = line.number === callout.firstLine.number;
        const isLast = line.number === callout.lastLine.number;
        const edge = isFirst && isLast
          ? 'start end'
          : isFirst
            ? 'start'
            : isLast
              ? 'end'
              : 'middle';
        const key = String(line.from) + ':' + presentation.styleClass + ':' + edge;
        if (!lineDecorations.has(key)) {
          lineDecorations.add(key);
          const edgeClasses = edge.split(' ')
            .map(value => 'cm-observant-callout-line-' + value)
            .join(' ');
          decorations.push(Decoration.line({
            class: 'cm-observant-callout-line ' + edgeClasses + ' ' +
              presentation.styleClass,
          }).range(line.from));
        }
      }

      // The icon/type chip is a small, inert WidgetType. Its insertion point
      // is after the hidden header marker and before the editable title.
      if (callout.titleFrom >= range.from && callout.titleFrom <= range.to) {
        const key = String(callout.titleFrom) + ':' + callout.type;
        if (!widgets.has(key)) {
          widgets.add(key);
          decorations.push(Decoration.widget({
            widget: new CalloutIconWidget(callout, calloutBodyIsFolded(state, callout)),
            side: -1,
          }).range(callout.titleFrom));
        }
      }

      addReplace(decorations, callout.markerFrom, callout.markerTo, range);
      addMark(
        decorations,
        callout.titleFrom,
        callout.titleTo,
        'cm-observant-callout-title',
        range,
      );
      if (callout.titleFrom === callout.titleTo &&
          callout.titleFrom >= range.from && callout.titleFrom <= range.to) {
        const key = callout.titleFrom + ':title-placeholder';
        if (!widgets.has(key)) {
          widgets.add(key);
          decorations.push(Decoration.widget({
            widget: new CalloutTitlePlaceholderWidget(
              callout.titleFrom,
              !callout.titleHasSeparator,
            ),
            side: 1,
          }).range(callout.titleFrom));
        }
      }
    }
  }

  // Hide only the Lezer-recognized quote markers belonging to a valid
  // Callout. Invalid/incomplete Blockquotes keep their ordinary Markdown
  // source visible. A marker is added once even when visible ranges touch.
  for (const quoteMark of visibleQuoteMarks.values()) {
    if (!callouts.some(callout =>
      quoteMark.from >= callout.from && quoteMark.to <= callout.to,
    )) {
      continue;
    }
    const key = String(quoteMark.from) + ':' + String(quoteMark.to);
    if (hiddenQuoteMarks.has(key)) continue;
    hiddenQuoteMarks.add(key);
    const following = state.doc.sliceString(quoteMark.to, quoteMark.to + 1);
    const sourceEnd = following === ' ' || following === '\t'
      ? quoteMark.to + 1
      : quoteMark.to;
    for (const range of visibleRanges) {
      addReplace(decorations, quoteMark.from, sourceEnd, range);
    }
  }
}
