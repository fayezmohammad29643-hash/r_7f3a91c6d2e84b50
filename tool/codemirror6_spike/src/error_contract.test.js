import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { isKnownBridgeError, resolveBridgeError } from './error_contract.js';

const fixtureUrl = new URL('../protocol/v2/errors.json', import.meta.url);
const fixture = JSON.parse(readFileSync(fixtureUrl, 'utf8'));

test('JavaScript policy matches the shared error catalog', () => {
  assert.equal(fixture.schemaVersion, 1);
  for (const entry of fixture.errors) {
    assert.equal(isKnownBridgeError(entry.code), true, entry.code);
    assert.deepEqual(resolveBridgeError(entry.code), {
      canonicalCode: entry.canonicalCode,
      category: entry.category,
      action: entry.action,
    });
  }
});

test('unknown errors fail closed without reflecting untrusted input', () => {
  assert.equal(isKnownBridgeError('user-controlled-code'), false);
  assert.deepEqual(resolveBridgeError('user-controlled-code'), {
    canonicalCode: 'protocol_mismatch',
    category: 'protocolMismatch',
    action: 'recreatePage',
  });
});
