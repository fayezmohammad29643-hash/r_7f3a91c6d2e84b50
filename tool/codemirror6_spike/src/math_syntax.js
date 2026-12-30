import { tags as t } from '@lezer/highlight';

const INLINE_MATH_DELIMITER = Object.freeze({
  resolve: 'InlineMath',
  mark: 'InlineMathMark',
});

const MATH_FENCE_LANGUAGES = new Set(['math', 'latex', 'tex', 'katex']);

function isEscaped(cx, position) {
  let slashes = 0;
  for (let cursor = position - 1;
    cursor >= cx.offset && cx.char(cursor) === 92;
    cursor--) slashes++;
  return slashes % 2 === 1;
}

function hasOpenInlineMath(cx) {
  let count = 0;
  for (const part of cx.parts) {
    if (part && part.type === INLINE_MATH_DELIMITER) count++;
  }
  return count % 2 === 1;
}

function findInlineMathClose(cx, from) {
  for (let cursor = from + 1; cursor < cx.end; cursor++) {
    const next = cx.char(cursor);
    if (next === 10 || next === 13) return -1;
    if (next === 36 && !isEscaped(cx, cursor)) return cursor;
  }
  return -1;
}

function parseInlineMath(cx, next, position) {
  if (next !== 36 ||
      isEscaped(cx, position) ||
      cx.char(position - 1) === 36 ||
      cx.char(position + 1) === 36) return -1;

  if (hasOpenInlineMath(cx)) {
    return cx.addDelimiter(INLINE_MATH_DELIMITER, position, position + 1, false, true);
  }

  const close = findInlineMathClose(cx, position);
  if (close < 0 || close <= position + 1) return -1;
  if (cx.slice(position + 1, close).trim().length === 0) return -1;

  return cx.addDelimiter(INLINE_MATH_DELIMITER, position, position + 1, true, false);
}

function readInputLine(input, start, limit) {
  const chunk = input.chunk(start);
  if (typeof chunk !== 'string' || chunk.length === 0) {
    return { start, text: '', end: start, next: start };
  }
  if (input.lineChunks) {
    const text = chunk === '\n' ? '' : chunk;
    const end = Math.min(start + text.length, limit);
    return { start, text: text.slice(0, end - start), end, next: Math.min(end + 1, limit) };
  }
  const available = chunk.slice(0, Math.max(0, limit - start));
  const newline = available.indexOf('\n');
  if (newline >= 0) {
    return {
      start,
      text: available.slice(0, newline),
      end: start + newline,
      next: start + newline + 1,
    };
  }
  const end = start + available.length;
  return { start, text: available, end, next: end };
}

function findClosingDisplayMathLine(cx, from) {
  const range = cx.ranges[cx.rangeI];
  const limit = range ? range.to : cx.input.length;
  let cursor = from;
  while (cursor < limit) {
    const line = readInputLine(cx.input, cursor, limit);
    if (line.text.trim() === '$$') return line;
    if (line.next <= cursor || line.next >= limit) return null;
    cursor = line.next;
  }
  return null;
}

const displayMathBlockParser = {
  name: 'ObservantDisplayMath',
  parse(cx, line) {
    if (line.text.trim() !== '$$') return false;
    const openingStart = cx.absoluteLineStart;
    const bodyStart = openingStart + line.text.length + 1;
    const closing = findClosingDisplayMathLine(cx, bodyStart);
    if (!closing) return false;

    const offsetDelta = cx.lineStart - cx.absoluteLineStart;
    const nodeFrom = cx.lineStart;
    const openingMarker = nodeFrom + line.text.indexOf('$$');
    const bodyFrom = bodyStart + offsetDelta;
    const closingLineFrom = closing.start + offsetDelta;
    const closingMarker = closingLineFrom + closing.text.indexOf('$$');
    const nodeTo = closing.end + offsetDelta;

    const children = [
      cx.elt('DisplayMathMark', openingMarker, openingMarker + 2),
    ];
    if (bodyFrom < closingLineFrom) {
      children.push(cx.elt('DisplayMathSource', bodyFrom, closingLineFrom));
    }
    children.push(cx.elt('DisplayMathMark', closingMarker, closingMarker + 2));

    while (cx.absoluteLineStart < closing.start) {
      if (!cx.nextLine()) return false;
    }
    if (cx.absoluteLineStart !== closing.start) return false;
    cx.nextLine();
    cx.addElement(cx.elt('DisplayMath', nodeFrom, nodeTo, children));
    return true;
  },
  endLeaf(_cx, line) {
    return line.text.trim() === '$$';
  },
  before: 'IndentedCode',
};

export function isObservantMathFenceInfo(info) {
  if (typeof info !== 'string') return false;
  const language = info.trim().split(/\s+/, 1)[0].toLowerCase();
  return MATH_FENCE_LANGUAGES.has(language);
}

export const observantMathSyntax = Object.freeze({
  defineNodes: [
    { name: 'DisplayMath', block: true },
    { name: 'DisplayMathMark', style: t.processingInstruction },
    'DisplayMathSource',
    'InlineMath',
    { name: 'InlineMathMark', style: t.processingInstruction },
  ],
  parseBlock: [displayMathBlockParser],
  parseInline: [{
    name: 'ObservantInlineMath',
    parse: parseInlineMath,
    after: 'Escape',
  }],
});
