/**
 * Transaction-owned Markdown decoration model.
 *
 * Mark decorations are used for styling simple text. Replace decorations with
 * no widget are reserved for concealing Markdown source delimiters. A Widget
 * or a replacement widget is intentionally not created for syntax tokens:
 * it is only appropriate when a feature owns an independent visual component.
 *
 * The model stays inside CodeMirror. It maps its DecorationSet through each
 * CodeMirror ViewUpdate ChangeSet, invalidates the previously visible and
 * newly visible ranges, then rebuilds only the current visible ranges.
 */

function mergeRanges(ranges, documentLength, errorCode) {
  if (!Array.isArray(ranges)) {
    throw new TypeError(errorCode);
  }

  const sorted = ranges.map(range => {
    if (!range ||
        !Number.isSafeInteger(range.from) ||
        !Number.isSafeInteger(range.to) ||
        range.from < 0 ||
        range.to < range.from ||
        range.to > documentLength) {
      throw new RangeError(errorCode);
    }
    return { from: range.from, to: range.to };
  }).filter(range => range.to > range.from)
    .sort((left, right) =>
      left.from - right.from || left.to - right.to,
    );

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

function mapRangesThroughChanges(ranges, changes, documentLength) {
  return mergeRanges(ranges.map(range => ({
    // Keep the old range anchored to its old content at insertions on either
    // edge. Newly inserted content is covered by the current visible range.
    from: changes.mapPos(range.from, 1),
    to: changes.mapPos(range.to, -1),
  })), documentLength, 'invalid_markdown_decoration_ranges');
}

function touchesAnyRange(from, to, ranges) {
  return ranges.some(range => {
    if (from === to) {
      return from >= range.from && from <= range.to;
    }
    return from <= range.to && to >= range.from;
  });
}

function collectRanges(decorationSet, documentLength) {
  if (!decorationSet || typeof decorationSet.between !== 'function') {
    throw new TypeError('invalid_markdown_decoration_set');
  }

  const ranges = [];
  decorationSet.between(0, documentLength, (from, to, decoration) => {
    ranges.push(decoration.range(from, to));
  });
  return ranges;
}

/**
 * Owns decorations derived for the current EditorView visible ranges.
 * The update argument is CodeMirror's ViewUpdate (or a Transaction in tests):
 * it provides the new EditorState and the ChangeSet mapping old coordinates.
 */
export class MarkdownDecorationModel {
  constructor({ state, visibleRanges, buildDecorations }) {
    if (!state || !state.doc || typeof buildDecorations !== 'function') {
      throw new TypeError('invalid_markdown_decoration_model');
    }

    this.buildDecorations = buildDecorations;
    this.visibleRanges = mergeRanges(
      visibleRanges,
      state.doc.length,
      'invalid_markdown_visible_ranges',
    );
    this.decorations = buildDecorations(state, this.visibleRanges);
    if (!this.decorations ||
        typeof this.decorations.map !== 'function' ||
        typeof this.decorations.update !== 'function' ||
        typeof this.decorations.between !== 'function') {
      throw new TypeError('invalid_markdown_decoration_set');
    }
  }

  update(update, visibleRanges) {
    if (!update ||
        !update.state ||
        !update.state.doc ||
        !update.changes ||
        typeof update.changes.mapPos !== 'function') {
      throw new TypeError('markdown_decoration_update_requires_transaction');
    }

    const nextState = update.state;
    const documentLength = nextState.doc.length;
    const nextVisibleRanges = mergeRanges(
      visibleRanges,
      documentLength,
      'invalid_markdown_visible_ranges',
    );

    const mappedDecorations = this.decorations.map(update.changes);
    const mappedPreviousRanges = mapRangesThroughChanges(
      this.visibleRanges,
      update.changes,
      documentLength,
    );
    const invalidatedRanges = mergeRanges(
      [...mappedPreviousRanges, ...nextVisibleRanges],
      documentLength,
      'invalid_markdown_decoration_ranges',
    );

    let nextDecorations = mappedDecorations;
    if (invalidatedRanges.length > 0) {
      nextDecorations = mappedDecorations.update({
        filterFrom: invalidatedRanges[0].from,
        filterTo: invalidatedRanges[invalidatedRanges.length - 1].to,
        filter: (from, to) =>
          !touchesAnyRange(from, to, invalidatedRanges),
      });
    }

    const visibleDecorations = this.buildDecorations(
      nextState,
      nextVisibleRanges,
    );
    const additions = collectRanges(visibleDecorations, documentLength);
    if (additions.length > 0) {
      nextDecorations = nextDecorations.update({
        add: additions,
        sort: true,
      });
    }

    this.visibleRanges = nextVisibleRanges;
    this.decorations = nextDecorations;
    return this.decorations;
  }
}
