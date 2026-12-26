/**
 * Literal Find/Replace primitives for the single live CodeMirror document.
 * Positions are JavaScript/CodeMirror UTF-16 offsets; regex matches are
 * non-overlapping and never interpret user input as a regular expression.
 */
function literalPattern(query, caseSensitive) {
  const escaped = query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  return new RegExp(escaped, caseSensitive ? 'gu' : 'giu');
}

export function findNextMatch({
  document,
  query,
  from = 0,
  direction = 'forward',
  caseSensitive = false,
}) {
  if (typeof document !== 'string' || typeof query !== 'string' ||
      query.length === 0 || !Number.isSafeInteger(from) ||
      from < 0 || from > document.length ||
      !['forward', 'backward'].includes(direction)) return null;

  const matches = [...document.matchAll(literalPattern(query, caseSensitive))];
  if (matches.length === 0) return null;
  if (direction === 'forward') {
    return matches.find(match => match.index >= from) ??
      matches[0];
  }
  for (let index = matches.length - 1; index >= 0; index -= 1) {
    if (matches[index].index + matches[index][0].length <= from) {
      return matches[index];
    }
  }
  return matches[matches.length - 1];
}

export function buildReplaceNextChange({
  document,
  query,
  replacement,
  from = 0,
  direction = 'forward',
  caseSensitive = false,
}) {
  if (typeof replacement !== 'string') return null;
  const match = findNextMatch({
    document, query, from, direction, caseSensitive,
  });
  if (!match) return null;
  const caret = match.index + replacement.length;
  return {
    change: {
      from: match.index,
      to: match.index + match[0].length,
      insert: replacement,
    },
    document:
      document.slice(0, match.index) +
      replacement +
      document.slice(match.index + match[0].length),
    selection: { anchor: caret, head: caret },
  };
}

export function buildReplaceAllChanges({
  document,
  query,
  replacement,
  caseSensitive = false,
}) {
  if (typeof document !== 'string' || typeof query !== 'string' ||
      typeof replacement !== 'string' || query.length === 0) return null;

  const matches = [...document.matchAll(literalPattern(query, caseSensitive))];
  if (matches.length === 0) return { changes: [], replacementCount: 0, selection: null };

  const changes = matches.map(match => ({
    from: match.index,
    to: match.index + match[0].length,
    insert: replacement,
  }));
  let delta = 0;
  let caret = 0;
  for (const change of changes) {
    caret = change.from + delta + replacement.length;
    delta += replacement.length - (change.to - change.from);
  }
  return {
    changes,
    document: document.replace(
      literalPattern(query, caseSensitive),
      () => replacement,
    ),
    replacementCount: changes.length,
    selection: { anchor: caret, head: caret },
  };
}
