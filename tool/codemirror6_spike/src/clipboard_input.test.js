import assert from 'node:assert/strict';
import test from 'node:test';

import { normalizeClipboardInput } from './clipboard_input.js';

test('normalizes CRLF and CR while preserving all other source characters', () => {
  const input = 'عنوان مُشكّل 🙂\r\n\r- بند\r\n\r\n  نهاية  ';
  assert.equal(
    normalizeClipboardInput(input),
    'عنوان مُشكّل 🙂\n\n- بند\n\n  نهاية  ',
  );
});

test('preserves Markdown, blank lines, whitespace, links and image references', () => {
  const input = [
    '  leading spaces',
    '',
    '| name | value |',
    '| --- | --- |',
    '| Observant | 42 |',
    '',
    '[link](https://example.invalid)',
    '![image](obsidian://open?file=photo.png)',
    '\ttrailing tab\t',
  ].join('\n');
  assert.equal(normalizeClipboardInput(input), input);
});

test('does not interpret pasted HTML as markup or rewrite its source', () => {
  const htmlText = '<b>bold</b><script>alert(1)</script>';
  assert.equal(normalizeClipboardInput(htmlText), htmlText);
});

test('rejects non-string input', () => {
  assert.throws(
    () => normalizeClipboardInput(null),
    /clipboard_text_must_be_string/,
  );
});
