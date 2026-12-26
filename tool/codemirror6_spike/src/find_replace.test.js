import test from 'node:test';
import assert from 'node:assert/strict';

import {
  buildReplaceAllChanges,
  buildReplaceNextChange,
  findNextMatch,
} from './find_replace.js';

test('finds literal text forward and wraps to the first match', () => {
  const document = 'Alpha [x]. alpha';
  assert.equal(findNextMatch({ document, query: '[x]', from: 0 }).index, 6);
  assert.equal(findNextMatch({ document, query: 'ALPHA', from: 12 }).index, 0);
});

test('finds backward without splitting UTF-16 surrogate pairs', () => {
  const document = '😀 cat 🐈 cat';
  const match = findNextMatch({
    document, query: 'cat', from: document.length, direction: 'backward',
  });
  assert.equal(match.index, 10);
});

test('empty queries and invalid ranges do not match', () => {
  assert.equal(findNextMatch({ document: 'abc', query: '' }), null);
  assert.equal(findNextMatch({ document: 'abc', query: 'a', from: 4 }), null);
});

test('replaces the selected current match before searching forward', () => {
  const result = buildReplaceNextChange({
    document: 'cat cat', query: 'cat', replacement: 'fox', from: 0,
  });
  assert.equal(result.change.from, 0);
  assert.equal(result.change.to, 3);
});

test('replaces only the next literal match and moves the caret after inserted text', () => {
  const result = buildReplaceNextChange({
    document: 'cat cat', query: 'cat', replacement: 'kitten', from: 4,
  });
  assert.deepEqual(result, {
    change: { from: 4, to: 7, insert: 'kitten' },
    document: 'cat kitten',
    selection: { anchor: 10, head: 10 },
  });
});

test('builds ordered non-overlapping replace-all changes and final caret', () => {
  const result = buildReplaceAllChanges({
    document: 'cat cat 🐈 cat', query: 'cat', replacement: 'kitten',
  });
  assert.equal(result.replacementCount, 3);
  assert.equal(result.document, 'kitten kitten 🐈 kitten');
  assert.deepEqual(result.changes, [
    { from: 0, to: 3, insert: 'kitten' },
    { from: 4, to: 7, insert: 'kitten' },
    { from: 11, to: 14, insert: 'kitten' },
  ]);
  assert.deepEqual(result.selection, { anchor: 23, head: 23 });
});

test('replace-all treats regex metacharacters literally and supports case sensitivity', () => {
  const result = buildReplaceAllChanges({
    document: 'a.b A.B ab', query: 'a.b', replacement: 'x',
  });
  assert.equal(result.replacementCount, 2);
  assert.equal(buildReplaceAllChanges({
    document: 'Cat cat', query: 'cat', replacement: 'x', caseSensitive: true,
  }).replacementCount, 1);
});
