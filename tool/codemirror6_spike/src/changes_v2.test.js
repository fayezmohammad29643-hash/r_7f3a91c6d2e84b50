import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { webcrypto } from 'node:crypto';
import { test } from 'node:test';

import { ChangeSet } from '@codemirror/state';
import {
  applyNoteEditorChanges,
  applyNoteEditorChangesWithChecksum,
  NoteEditorChangeError,
  serializeCodeMirrorChanges,
  sha256Utf8,
} from './changes_v2.js';

const corpusUrl = new URL('../protocol/v2/fixtures.json', import.meta.url);
const corpus = JSON.parse(readFileSync(corpusUrl, 'utf8'));

test('shared change scenarios are present and target UTF-16 base coordinates', () => {
  assert.ok(Array.isArray(corpus.changeScenarios));
  assert.ok(corpus.changeScenarios.length >= 20);
});

for (const scenario of corpus.changeScenarios) {
  test('UTF-16 ChangeSet scenario: ' + scenario.id, async () => {
    const options = {
      maxDocumentBytes: scenario.maxDocumentBytes ?? 2 * 1024 * 1024,
    };
    if (scenario.expectedError) {
      assert.throws(
        () => applyNoteEditorChanges(
          scenario.baseDocument,
          scenario.changes,
          options,
        ),
        (error) => error instanceof NoteEditorChangeError &&
          error.code === scenario.expectedError,
      );
      return;
    }

    const result = await applyNoteEditorChangesWithChecksum(
      scenario.baseDocument,
      scenario.changes,
      { ...options, cryptoProvider: webcrypto },
    );
    assert.equal(result.document, scenario.expectedDocument);
    assert.equal(result.utf16Length, scenario.expectedUtf16Length);
    assert.equal(result.utf8ByteLength, scenario.expectedUtf8ByteLength);
    assert.equal(result.sha256, scenario.expectedSha256);
  });
}

test('CodeMirror iterChanges serializes offsets from the same base document', () => {
  const base = 'A😀B\nC🚀D';
  const expectedChanges = [
    { from: 1, to: 3, insert: '🙂' },
    { from: 6, to: 8, insert: '🛸' },
  ];
  const changeSet = ChangeSet.of(expectedChanges, base.length);

  const serialized = serializeCodeMirrorChanges(changeSet);
  assert.deepEqual(serialized, expectedChanges);
  assert.equal(
    applyNoteEditorChanges(base, serialized).document,
    'A🙂B\nC🛸D',
  );
});

test('serializing a CodeMirror ChangeSet preserves adjacent base ranges', () => {
  const base = 'abcdef';
  const specs = [
    { from: 1, to: 3, insert: 'X' },
    { from: 3, to: 3, insert: '!' },
    { from: 4, to: 6, insert: 'Z' },
  ];
  const serialized = serializeCodeMirrorChanges(ChangeSet.of(specs, base.length));
  assert.deepEqual(serialized, specs);
  assert.equal(applyNoteEditorChanges(base, serialized).document, 'aX!dZ');
});

test('SHA-256 is calculated over exact UTF-8 bytes without normalization', async () => {
  const composed = 'é';
  const decomposed = 'e\u0301';
  const composedHash = await sha256Utf8(composed, webcrypto);
  const decomposedHash = await sha256Utf8(decomposed, webcrypto);
  assert.match(composedHash, /^[a-f0-9]{64}$/);
  assert.match(decomposedHash, /^[a-f0-9]{64}$/);
  assert.notEqual(composedHash, decomposedHash);
});

test('change application is deterministic over randomized Unicode multi-ranges', () => {
  let state = 0x51a7;
  function next() {
    state = (state * 1664525 + 1013904223) >>> 0;
    return state;
  }

  const tokens = [
    'a',
    'ع',
    'َ',
    '😀',
    '🚀',
    '\n',
    '\n\n',
    'e\u0301',
    '👨‍👩‍👧‍👦',
  ];
  const inserts = ['x', '🧩', 'َ\n', 'e\u0301', 'ع'];

  for (let sample = 0; sample < 160; sample += 1) {
    const tokenCount = 1 + (next() % 20);
    const sourceTokens = Array.from(
      { length: tokenCount },
      () => tokens[next() % tokens.length],
    );
    const base = sourceTokens.join('');
    const changes = [];
    let offset = 0;

    for (const token of sourceTokens) {
      if (next() % 4 === 0) {
        const replace = next() % 2 === 0;
        changes.push({
          from: offset,
          to: offset + (replace ? token.length : 0),
          insert: inserts[next() % inserts.length],
        });
      }
      offset += token.length;
    }
    if (changes.length === 0) {
      changes.push({ from: base.length, to: base.length, insert: '!' });
    }

    let expected = base;
    for (const change of [...changes].reverse()) {
      expected = expected.slice(0, change.from) +
        change.insert + expected.slice(change.to);
    }

    const actual = applyNoteEditorChanges(base, changes);
    assert.equal(actual.document, expected, 'sample ' + sample);
    assert.equal(actual.utf16Length, expected.length, 'sample ' + sample);
  }
});
