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
