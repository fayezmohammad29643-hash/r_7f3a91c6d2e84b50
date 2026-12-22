import assert from 'node:assert/strict';
import test from 'node:test';

import { ensureSingletonRuntime } from './runtime_singleton.js';

test('creates only one JavaScript runtime API per page and protocol', () => {
  const page = {};
  let apiCreations = 0;
  const createApi = () => {
    apiCreations += 1;
    return { runtimeId: {} };
  };

  const first = ensureSingletonRuntime(page, 1, createApi);
  const second = ensureSingletonRuntime(page, 1, createApi);

  assert.equal(first.created, true);
  assert.equal(second.created, false);
  assert.equal(second.api, first.api);
  assert.equal(apiCreations, 1);
});

test('disposes an incompatible runtime before replacing it', () => {
  const page = {};
  let disposed = 0;
  const oldRuntime = ensureSingletonRuntime(page, 1, () => ({
    disposeEditor() {
      disposed += 1;
    },
  }));
  const newRuntime = ensureSingletonRuntime(page, 2, () => ({ version: 2 }));

  assert.equal(disposed, 1);
  assert.equal(newRuntime.created, true);
  assert.notEqual(newRuntime.api, oldRuntime.api);
  assert.equal(page.__observantCodeMirrorRuntime.protocolVersion, 2);
});
