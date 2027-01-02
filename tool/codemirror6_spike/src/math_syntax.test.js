import assert from 'node:assert/strict';
import test from 'node:test';

import { observantMarkdownSupport } from './markdown_language.js';
import { isObservantMathFenceInfo } from './math_syntax.js';

const parser = observantMarkdownSupport.language.parser;

function collect(tree, name) {
  const found = [];
  tree.iterate({
    enter(node) {
      if (node.name === name) {
        // Lezer reuses the traversal reference object. Snapshot offsets now
        // instead of retaining a mutable reference for later assertions.
        found.push({ name: node.name, from: node.from, to: node.to });
      }
    },
  });
  return found;
}

test('recognizes escaped, empty, multiline and double-dollar inline source', () => {
  const source = [
    'Cost \\$5; $x^2$; $α + β$; $price = \\$5$; $ $;',
    '$unfinished',
    'continued$; $$not-inline$$',
  ].join('\n');
  const tree = parser.parse(source);
  const inlineMath = collect(tree, 'InlineMath');
  assert.deepEqual(inlineMath.map(node => source.slice(node.from, node.to)),
    ['$x^2$', '$α + β$', '$price = \\$5$']);
  assert.equal(tree.length, source.length);
});

test('recognizes standalone display Math with blank lines and exact source boundaries', () => {
  const source = ['Before', '', '$$', '\\frac{a+b}{c}', '', '+\\alpha', '$$', '', 'After'].join('\n');
  const tree = parser.parse(source);
  const blocks = collect(tree, 'DisplayMath');
  assert.equal(blocks.length, 1);
  assert.equal(source.slice(blocks[0].from, blocks[0].to),
    ['$$', '\\frac{a+b}{c}', '', '+\\alpha', '$$'].join('\n'));
  assert.equal(collect(tree, 'DisplayMathMark').length, 2);
  assert.equal(collect(tree, 'DisplayMathSource').length, 1);
  assert.equal(tree.length, source.length);
});

test('keeps unclosed display delimiters as source instead of Math nodes', () => {
  const source = ['$$', '\\frac{a}{b}', 'still source'].join('\n');
  const tree = parser.parse(source);
  assert.equal(collect(tree, 'DisplayMath').length, 0);
  assert.equal(tree.length, source.length);
});

test('does not parse Math syntax inside fenced code and recognizes legacy Math fence aliases', () => {
  const fence = String.fromCharCode(96).repeat(3);
  const source = [fence + 'LaTeX', '$$', '$x$', '$$', fence].join('\n');
  const tree = parser.parse(source);
  assert.equal(collect(tree, 'FencedCode').length, 1);
  assert.equal(collect(tree, 'DisplayMath').length, 0);
  assert.equal(collect(tree, 'InlineMath').length, 0);
  for (const alias of ['math', 'latex', 'tex', 'katex']) {
    assert.equal(isObservantMathFenceInfo(alias), true);
    assert.equal(isObservantMathFenceInfo(alias.toUpperCase()), true);
    assert.equal(isObservantMathFenceInfo(alias + ' title'), true);
  }
  for (const language of ['', 'dart', 'mermaid', 'math-extra']) {
    assert.equal(isObservantMathFenceInfo(language), false);
  }
  assert.equal(isObservantMathFenceInfo(null), false);
});

test('keeps TeX punctuation and escaped dollar signs lossless', () => {
  const source = '$x_1 + \\frac{α}{β} = \\$5$ and \\$10.';
  const tree = parser.parse(source);
  assert.equal(collect(tree, 'InlineMath').length, 1);
  assert.equal(tree.length, source.length);
  assert.equal(source.slice(0, tree.length), source);
});
