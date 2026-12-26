import assert from 'node:assert/strict';
import test from 'node:test';

import { EditorState } from '@codemirror/state';

import { observantMarkdownSupport } from './markdown_language.js';

const parser = observantMarkdownSupport.language.parser;

function parseNames(source) {
  const tree = parser.parse(source);
  const names = new Set();
  tree.iterate({
    enter(node) {
      names.add(node.name);
    },
  });
  return { tree, names };
}

test('parses the CommonMark structures used by Observant notes', () => {
  const source = [
    '# عنوان رئيسي',
    '',
    '> **نص غامق** و *نص مائل* و `شفرة`',
    '',
    '- بند أول',
    '  - بند متداخل',
    '',
    '[رابط](https://example.com)',
    '',
    '```dart',
    "print('مرحبا 🙂');",
    '```',
  ].join('\n');

  const { tree, names } = parseNames(source);

  for (const name of [
    'Document',
    'ATXHeading1',
    'Blockquote',
    'StrongEmphasis',
    'Emphasis',
    'InlineCode',
    'BulletList',
    'ListItem',
    'Link',
    'FencedCode',
  ]) {
    assert.ok(names.has(name), `missing Lezer syntax node: ${name}`);
  }
  assert.equal(tree.length, source.length);
});

test('enables the GFM syntax contract without adding table presentation', () => {
  const source = [
    '| Feature | State |',
    '| --- | --- |',
    '| Markdown | ~~legacy~~ |',
    '',
    '- [x] مكتمل',
    '- [ ] قيد التنفيذ',
    '',
    'https://example.com',
  ].join('\n');

  const { tree, names } = parseNames(source);

  for (const name of [
    'Table',
    'TableHeader',
    'TableRow',
    'TableCell',
    'Strikethrough',
    'Task',
    'TaskMarker',
    'URL',
  ]) {
    assert.ok(names.has(name), `missing GFM syntax node: ${name}`);
  }
  assert.equal(tree.length, source.length);
});

test('preserves the exact Markdown source while Lezer parses Observant-only syntax as source', () => {
  const source = [
    '[[ملاحظة مرتبطة]]',
    '',
    '^stable-block-id',
    '',
    '%%تعليق داخلي%%',
    '',
    '$$',
    '\\frac{a}{b}',
    '$$',
    '',
    '> [!note] تنبيه',
  ].join('\n');
  const state = EditorState.create({
    doc: source,
    extensions: [observantMarkdownSupport],
  });
  const tree = parser.parse(state.doc.toString());

  assert.equal(state.doc.toString(), source);
  assert.equal(tree.length, source.length);
  assert.equal(tree.topNode.name, 'Document');
});

test('recovers a syntax tree for incomplete Markdown without rewriting source', () => {
  const source = [
    '## عنوان غير مكتمل',
    '',
    '**تنسيق غامق غير مكتمل',
    '',
    '[رابط](https://example.com',
    '',
    '```dart',
    'print("مرحبا 🙂")',
  ].join('\n');
  const state = EditorState.create({
    doc: source,
    extensions: [observantMarkdownSupport],
  });
  const tree = parser.parse(state.doc.toString());

  assert.equal(state.doc.toString(), source);
  assert.equal(tree.length, source.length);
  assert.equal(tree.topNode.name, 'Document');
});
