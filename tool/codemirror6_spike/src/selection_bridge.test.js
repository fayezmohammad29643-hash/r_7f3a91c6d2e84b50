import assert from 'node:assert/strict';
import test from 'node:test';

import { createSelectionMessage } from './selection_bridge.js';

test('creates a revision-bound selection message without losing anchor/head direction', () => {
  assert.deepEqual(createSelectionMessage({
    anchor: 12,
    head: 3,
    hasFocus: true,
    revision: 9,
    selectionSequence: 4,
  }), {
    type: 'selection',
    revision: 9,
    selectionSequence: 4,
    anchor: 12,
    head: 3,
    hasFocus: true,
  });
});

test('preserves the UTF-16 offsets supplied by CodeMirror', () => {
  const message = createSelectionMessage({
    anchor: 7,
    head: 3,
    hasFocus: false,
    revision: 0,
    selectionSequence: 1,
  });
  assert.equal(message.anchor, 7);
  assert.equal(message.head, 3);
});

test('rejects invalid offsets, revisions, sequence numbers and focus state', () => {
  const valid = {
    anchor: 0,
    head: 0,
    hasFocus: true,
    revision: 0,
    selectionSequence: 1,
  };
  for (const patch of [
    { anchor: -1 },
    { head: 1.5 },
    { revision: -1 },
    { revision: Number.MAX_SAFE_INTEGER + 1 },
    { selectionSequence: 0 },
    { selectionSequence: Number.MAX_SAFE_INTEGER + 1 },
    { hasFocus: 'true' },
  ]) {
    assert.throws(
      () => createSelectionMessage({ ...valid, ...patch }),
      /selection_message_invalid/,
    );
  }
});
