import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import {
  decodeProtocolMessage,
  NoteEditorProtocolError,
  NoteEditorProtocolV2,
} from './protocol_v2.js';
import { resolveBridgeError } from './error_contract.js';

const fixtureUrl = new URL('../protocol/v2/fixtures.json', import.meta.url);
const corpus = JSON.parse(readFileSync(fixtureUrl, 'utf8'));

test('shared conformance corpus targets Protocol v2', () => {
  assert.equal(corpus.protocolVersion, NoteEditorProtocolV2.protocolVersion);
  assert.ok(Array.isArray(corpus.fixtures));
  assert.ok(corpus.fixtures.length >= 20);
});

for (const fixture of corpus.fixtures) {
  test('Protocol v2 fixture: ' + fixture.id, () => {
    const raw = JSON.stringify(fixture.message);
    const decode = () => decodeProtocolMessage(raw, {
      direction: fixture.direction,
    });

    if (fixture.valid) {
      assert.doesNotThrow(decode);
    } else {
      assert.throws(decode);
    }
  });
}

test('published direction allowlists do not overlap', () => {
  const editorToHost = new Set(NoteEditorProtocolV2.editorToHostMessages);
  const hostToEditor = new Set(NoteEditorProtocolV2.hostToEditorMessages);
  for (const type of editorToHost) {
    assert.equal(hostToEditor.has(type), false);
  }
});

test('Protocol v2 failures carry a shared fail-closed recovery decision', () => {
  assert.throws(() => decodeProtocolMessage('{"protocolVersion":1}', { direction: 'editorToHost' }), error => {
    assert.ok(error instanceof NoteEditorProtocolError);
    assert.equal(error.code, 'invalid_envelope_shape');
    assert.deepEqual(error.decision, resolveBridgeError(error.code));
    assert.equal(error.decision.category, 'protocolMismatch');
    assert.equal(error.decision.action, 'recreatePage');
    return true;
  });
});
