import assert from 'node:assert/strict';
import test from 'node:test';

import { EditorState } from '@codemirror/state';
import { highlightTree } from '@lezer/highlight';
import {
  defaultHighlightStyle,
  LanguageDescription,
} from '@codemirror/language';

import {
  DART_CODE_LANGUAGE,
  OBSERVANT_CODE_LANGUAGES,
  observantMarkdownSupport,
} from './markdown_language.js';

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

test('registers Dart through a lazy, local CodeMirror language description', async () => {
  // Importing the Markdown profile must not load a programming-language mode.
  assert.equal(DART_CODE_LANGUAGE.support, undefined);
  assert.strictEqual(
    LanguageDescription.matchLanguageName(OBSERVANT_CODE_LANGUAGES, 'DART'),
    DART_CODE_LANGUAGE,
  );
  assert.equal(
    LanguageDescription.matchLanguageName(OBSERVANT_CODE_LANGUAGES, 'unknown-language'),
    null,
  );
  assert.equal(
    LanguageDescription.matchLanguageName(OBSERVANT_CODE_LANGUAGES, 'mermaid'),
    null,
  );
  assert.equal(
    LanguageDescription.matchLanguageName(OBSERVANT_CODE_LANGUAGES, 'latex'),
    null,
  );

  const support = await DART_CODE_LANGUAGE.load();
  assert.strictEqual(DART_CODE_LANGUAGE.support, support);

  const source = [
    'class Greeter {',
    '  String greet() => "مرحبا";',
    '  // A Dart comment',
    '}',
  ].join('\n');
  const styledTokens = [];
  highlightTree(
    support.language.parser.parse(source),
    defaultHighlightStyle,
    (from, to, classes) => styledTokens.push({
      text: source.slice(from, to),
      classes,
    }),
  );

  const keyword = styledTokens.find(token => token.text === 'class');
  const string = styledTokens.find(token => token.text.includes('مرحبا'));
  const comment = styledTokens.find(token => token.text.includes('// A Dart comment'));
  assert.ok(keyword?.classes, 'Dart keyword must receive a syntax style');
  assert.ok(string?.classes, 'Dart string must receive a syntax style');
  assert.ok(comment?.classes, 'Dart comment must receive a syntax style');
  assert.notEqual(keyword.classes, string.classes);
  assert.notEqual(comment.classes, string.classes);
});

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

test('keeps Observant callout headers inside the existing Blockquote syntax', () => {
  const sources = [
    '> [!NOTE] Detail\n> Body text.',
    '> [!WARNING]- Review\n> First line\n> Second line',
    '> [!TIP]+ Hint\n>\n> A paragraph with **bold** text.',
  ];

  for (const source of sources) {
    const { tree, names } = parseNames(source);
    const blockquotes = [];
    tree.iterate({
      enter(node) {
        if (node.name === 'Blockquote') {
          blockquotes.push({ from: node.from, to: node.to });
        }
      },
    });

    assert.equal(tree.length, source.length);
    assert.ok(names.has('Blockquote'), 'Callout must use the existing Blockquote node');
    assert.ok(names.has('Paragraph'), 'Callout header/body must remain Markdown paragraphs');
    assert.ok(
      blockquotes.some(({ from, to }) => from === 0 && to === source.length),
      'the outer Blockquote must cover the complete Callout source range',
    );
  }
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


test('covers the source-level Callout contract, Lezer markers and UTF-16 ranges', () => {
  const fixtures = [
    '> [!NOTE] Detail\n> Body line.',
    '> [!WARNING]- Review\n> First line\n> Second line',
    '> [!TIP]+ Hint\n>\n> A paragraph with **bold** text.',
    '> [!FUTURE] Future type\n> Generic content',
    '> [!NOTE] عربي 🙂\n> نص مختلط English',
    '> [!NOTE] Parent\n> Body\n> > nested quote',
  ];

  for (const source of fixtures) {
    const { tree, names } = parseNames(source);
    const blockquotes = [];
    const quoteMarks = [];
    tree.iterate({
      enter(node) {
        if (node.name === 'Blockquote') blockquotes.push(node.node);
        if (node.name === 'QuoteMark') quoteMarks.push(node);
      },
    });

    assert.equal(tree.length, source.length);
    assert.ok(names.has('Blockquote'));
    assert.ok(names.has('QuoteMark'));
    assert.ok(quoteMarks.length >= 2);

    const recognizedHeaders = blockquotes.filter(blockquote => {
      let firstQuoteMark = null;
      for (let child = blockquote.firstChild; child; child = child.nextSibling) {
        if (child.name === 'QuoteMark') {
          firstQuoteMark = child;
          break;
        }
      }
      if (!firstQuoteMark) return false;
      const lineEnd = source.indexOf('\n', firstQuoteMark.to);
      const headerText = source.slice(
        firstQuoteMark.to,
        lineEnd < 0 ? source.length : lineEnd,
      );
      return /^[ \t]*\[![A-Za-z][A-Za-z0-9_-]*\][+-]?(?:[ \t]+.*)?$/.test(
        headerText,
      );
    });

    assert.ok(
      recognizedHeaders.length > 0,
      'Lezer Blockquote must expose a direct QuoteMark for: ' + source,
    );
  }
});

test('keeps malformed and incomplete Callout headers as ordinary Blockquote source', () => {
  for (const source of [
    '> [!NOTE',
    '> [!1BAD] Invalid type',
    '> [!NOTE_?] Invalid type',
    '> [!NOTE]NoSeparator',
  ]) {
    const { tree, names } = parseNames(source);
    assert.ok(names.has('Blockquote'));
    assert.ok(names.has('QuoteMark'));
    assert.equal(tree.length, source.length);
  }
});


test('covers GFM table headers, rows, cells, alignment and inline Markdown', () => {
  const fixtures = [
    {
      source: [
        '| الاسم | الحالة | المحاذاة |',
        '| :--- | :---: | ---: |',
        '| **ملاحظة** | `Done` | [رابط](https://example.com) |',
        '| 🙂 | | نص عربي English |',
      ].join('\n'),
      expectedRows: 2,
      // GFM's Lezer grammar omits a TableCell node for an empty cell.
      expectedCells: 8,
      expectedCellText: ['ملاحظة', 'Done', 'رابط', '🙂', 'نص عربي English'],
    },
    {
      source: [
        '| التعبير | القيمة |',
        '| --- | --- |',
        '| a \\| b | 1 |',
      ].join('\n'),
      expectedRows: 1,
      expectedCells: 4,
      expectedCellText: ['a \\| b', '1'],
    },
  ];

  for (const fixture of fixtures) {
    const { tree, names } = parseNames(fixture.source);
    const tables = [];
    const headers = [];
    const rows = [];
    const cells = [];

    tree.iterate({
      enter(node) {
        if (node.name === 'Table') tables.push({ from: node.from, to: node.to });
        if (node.name === 'TableHeader') headers.push(node);
        if (node.name === 'TableRow') rows.push(node);
        if (node.name === 'TableCell') {
          cells.push(fixture.source.slice(node.from, node.to).trim());
        }
      },
    });

    assert.equal(tree.length, fixture.source.length);
    assert.ok(names.has('Table'), 'GFM table must be recognized by Lezer');
    assert.equal(tables.length, 1, 'fixture must contain exactly one table');
    assert.equal(headers.length, 1, 'fixture must contain one header');
    assert.equal(rows.length, fixture.expectedRows);
    assert.equal(cells.length, fixture.expectedCells);
    assert.ok(
      tables.some(({ from, to }) => from === 0 && to === fixture.source.length),
      'table source range must cover the complete fixture',
    );
    for (const text of fixture.expectedCellText) {
      assert.ok(
        cells.some(cell => cell.includes(text)),
        'table cell source must retain: ' + text,
      );
    }
  }
});

test('keeps headerless table-like rows as ordinary Markdown source', () => {
  // GFM tables require a header row followed by a delimiter row. Two pipe-
  // separated body-like rows alone must not be promoted to a Table node.
  const source = [
    '| القيمة | الوصف |',
    '| 42 | نص عربي English 🙂 |',
  ].join('\\n');
  const state = EditorState.create({
    doc: source,
    extensions: [observantMarkdownSupport],
  });
  const tree = parser.parse(state.doc.toString());
  const names = new Set();
  tree.iterate({ enter: node => names.add(node.name) });

  assert.equal(state.doc.toString(), source);
  assert.equal(tree.length, source.length);
  assert.equal(names.has('Table'), false);
  assert.equal(tree.topNode.name, 'Document');
});

test('keeps incomplete and malformed GFM table input lossless while typing', () => {
  const incompleteHeader = '| Header A | Header B |';
  const incompleteBody = [
    '| Header A | Header B |',
    '| --- | --- |',
    '| قيمة جزئية |',
  ].join('\n');
  const malformedSeparator = [
    '| Header A | Header B |',
    '| --- | not-a-delimiter |',
    '| value | other |',
  ].join('\n');

  const headerState = EditorState.create({
    doc: incompleteHeader,
    extensions: [observantMarkdownSupport],
  });
  const headerTree = parser.parse(headerState.doc.toString());
  const headerNames = new Set();
  headerTree.iterate({ enter: node => headerNames.add(node.name) });

  assert.equal(headerState.doc.toString(), incompleteHeader);
  assert.equal(headerTree.length, incompleteHeader.length);
  assert.equal(headerNames.has('Table'), false);
  assert.equal(headerTree.topNode.name, 'Document');

  const bodyState = EditorState.create({
    doc: incompleteBody,
    extensions: [observantMarkdownSupport],
  });
  const bodyTree = parser.parse(bodyState.doc.toString());
  const bodyNames = new Set();
  bodyTree.iterate({ enter: node => bodyNames.add(node.name) });

  assert.equal(bodyState.doc.toString(), incompleteBody);
  assert.equal(bodyTree.length, incompleteBody.length);
  assert.ok(bodyNames.has('Table'), 'a partially typed body must retain its table context');

  const malformedState = EditorState.create({
    doc: malformedSeparator,
    extensions: [observantMarkdownSupport],
  });
  const malformedTree = parser.parse(malformedState.doc.toString());
  const malformedNames = new Set();
  malformedTree.iterate({ enter: node => malformedNames.add(node.name) });

  assert.equal(malformedState.doc.toString(), malformedSeparator);
  assert.equal(malformedTree.length, malformedSeparator.length);
  assert.equal(malformedNames.has('Table'), false);
  assert.equal(malformedTree.topNode.name, 'Document');
});
