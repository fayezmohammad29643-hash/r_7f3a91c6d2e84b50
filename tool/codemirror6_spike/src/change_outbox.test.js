import assert from 'node:assert/strict';
import { test } from 'node:test';

import {
  RevisionChangeOutbox,
  RevisionChangeOutboxLimits,
} from './change_outbox.js';

function setup(options = {}) {
  const sent = [];
  const overflows = [];
  const outbox = new RevisionChangeOutbox({
    measureBytes: message =>
      new TextEncoder().encode(JSON.stringify(message)).length,
    send: message => {
      sent.push(message);
      return true;
    },
    onOverflow: detail => overflows.push(detail),
    ...options,
  });
  return { outbox, sent, overflows };
}

function batch(baseRevision, sequence, insert = 'x') {
  return {
    type: 'change',
    baseRevision,
    sequence,
    changes: [{ from: baseRevision, to: baseRevision, insert }],
  };
}

test('sends one in-flight batch and preserves strict FIFO after each acknowledgement', () => {
  const { outbox, sent } = setup();
  assert.equal(outbox.enqueue(batch(0, 1)), true);
  assert.equal(outbox.enqueue(batch(1, 2)), true);
  assert.equal(outbox.enqueue(batch(2, 3)), true);

  assert.deepEqual(sent.map(message => message.sequence), [1]);
  assert.equal(outbox.stats.pendingBatches, 3);
  assert.equal(outbox.stats.inFlight, true);
  assert.equal(outbox.acknowledge(1), true);
  assert.deepEqual(sent.map(message => message.sequence), [1, 2]);
  assert.equal(outbox.acknowledge(2), true);
  assert.deepEqual(sent.map(message => message.sequence), [1, 2, 3]);
  assert.equal(outbox.acknowledge(3), true);
  assert.equal(outbox.stats.lastSentRevision, 3);
  assert.equal(outbox.stats.lastAcknowledgedRevision, 3);
  assert.equal(outbox.stats.observedRevision, 3);
  assert.equal(outbox.stats.pendingBatches, 0);
  assert.equal(outbox.stats.pendingBytes, 0);
  assert.equal(outbox.stats.inFlight, false);
  assert.equal(outbox.stats.blocked, false);
  assert.equal(outbox.stats.awaitingSnapshotAck, false);
});

test('rejects out-of-order or duplicate acknowledgements without releasing the queue', () => {
  const { outbox, sent } = setup();
  outbox.enqueue(batch(0, 1));
  outbox.enqueue(batch(1, 2));
  assert.equal(outbox.acknowledge(2), false);
  assert.equal(outbox.acknowledge(0), false);
  assert.equal(outbox.stats.pendingBatches, 2);
  assert.equal(outbox.acknowledge(1), true);
  assert.equal(outbox.acknowledge(1), false);
  assert.equal(outbox.acknowledge(2), true);
  assert.deepEqual(sent.map(message => message.sequence), [1, 2]);
});

test('bounds pending batch count and emits one overflow with a high-water mark', () => {
  const { outbox, overflows } = setup({ maxPendingBatches: 2 });
  outbox.enqueue(batch(0, 1));
  outbox.enqueue(batch(1, 2));
  assert.equal(outbox.enqueue(batch(2, 3)), false);
  assert.equal(outbox.enqueue(batch(3, 4)), false);

  assert.equal(outbox.stats.blocked, true);
  assert.equal(outbox.stats.pendingBatches, 0);
  assert.equal(overflows.length, 1);
  assert.equal(overflows[0].reason, 'max_pending_batches');
  assert.equal(overflows[0].sequence, 3);
  assert.equal(overflows[0].acknowledgedRevision, 0);
});

test('bounds bytes and rejects a single oversized event', () => {
  const { outbox, overflows } = setup({
    maxPendingBytes: 20,
    maxBatchBytes: 12,
  });
  assert.equal(outbox.enqueue(batch(0, 1, 'this is far too large')), false);
  assert.equal(overflows[0].reason, 'batch_too_large');
  assert.equal(outbox.stats.blocked, true);
});

test('detects revision discontinuity rather than queueing across a missing base', () => {
  const { outbox, overflows } = setup();
  assert.equal(outbox.enqueue(batch(0, 1)), true);
  assert.equal(outbox.enqueue(batch(7, 8)), false);
  assert.equal(overflows[0].reason, 'revision_discontinuity');
  assert.equal(overflows[0].sequence, 8);
});

test('snapshot fence drops covered deltas and replays bounded post-snapshot edits', () => {
  const { outbox, sent } = setup();
  outbox.enqueue(batch(0, 1));
  outbox.enqueue(batch(1, 2));
  assert.equal(outbox.beginSnapshotFence('host-snapshot-1', 2), true);
  assert.equal(outbox.stats.pendingBatches, 0);
  assert.equal(outbox.enqueue(batch(2, 3)), true);
  assert.equal(outbox.enqueue(batch(3, 4)), true);
  assert.deepEqual(sent.map(message => message.sequence), [1]);
  assert.equal(outbox.resumeFromSnapshot('host-snapshot-1', 2), true);
  assert.deepEqual(sent.map(message => message.sequence), [1, 3]);
  assert.equal(outbox.acknowledge(3), true);
  assert.deepEqual(sent.map(message => message.sequence), [1, 3, 4]);
  assert.equal(outbox.acknowledge(4), true);
});

test('a delayed ACK for a Snapshot-covered delta cannot release a newer in-flight batch', () => {
  const { outbox, sent } = setup();
  outbox.enqueue(batch(0, 1));
  assert.equal(outbox.beginSnapshotFence('host-snapshot-stale-ack', 1), true);
  assert.equal(outbox.enqueue(batch(1, 2)), true);
  assert.equal(outbox.markSnapshotSent('host-snapshot-stale-ack', 1), true);
  assert.equal(outbox.resumeFromSnapshot('host-snapshot-stale-ack', 1), true);

  assert.deepEqual(sent.map(message => message.sequence), [1, 2]);
  assert.equal(outbox.stats.lastAcknowledgedRevision, 1);
  assert.equal(outbox.stats.inFlight, true);
  assert.equal(outbox.acknowledge(1), false);
  assert.equal(outbox.stats.lastAcknowledgedRevision, 1);
  assert.equal(outbox.stats.inFlight, true);
  assert.equal(outbox.stats.pendingBatches, 1);
  assert.equal(outbox.stats.blocked, false);
  assert.equal(outbox.stats.awaitingSnapshotAck, false);

  assert.equal(outbox.acknowledge(2), true);
  assert.equal(outbox.stats.lastAcknowledgedRevision, 2);
  assert.equal(outbox.stats.pendingBatches, 0);
  assert.equal(outbox.stats.inFlight, false);
});

test('post-snapshot recovery queue has the same hard bounds and forces another snapshot', () => {
  const { outbox, overflows, sent } = setup({ maxPendingBatches: 1 });
  outbox.enqueue(batch(0, 1));
  outbox.beginSnapshotFence('host-snapshot-2', 4);
  assert.equal(outbox.enqueue(batch(4, 5)), true);
  assert.equal(outbox.enqueue(batch(5, 6)), false);
  assert.equal(overflows.length, 1);
  assert.equal(overflows[0].reason, 'max_pending_batches');
  assert.equal(overflows[0].sequence, 6);
  assert.equal(outbox.resumeFromSnapshot('host-snapshot-2', 4), false);
  assert.equal(outbox.stats.blocked, true);
  assert.equal(outbox.stats.pendingBatches, 0);
  assert.equal(overflows.length, 1);
  assert.equal(overflows[0].reason, 'max_pending_batches');
  assert.equal(sent.map(message => message.sequence).includes(5), false);
});

test('a later snapshot fence subsumes changes made while blocked', () => {
  const { outbox, overflows, sent } = setup({ maxPendingBatches: 1 });
  outbox.enqueue(batch(0, 1));
  outbox.enqueue(batch(1, 2));
  assert.equal(outbox.stats.blocked, true);
  assert.equal(outbox.enqueue(batch(2, 3)), false);
  assert.equal(outbox.beginSnapshotFence('host-snapshot-3', 3), true);
  assert.equal(outbox.enqueue(batch(3, 4)), true);
  assert.equal(outbox.resumeFromSnapshot('host-snapshot-3', 3), true);
  assert.deepEqual(sent.map(message => message.sequence), [1, 4]);
  assert.equal(outbox.acknowledge(4), true);
  assert.equal(overflows.length, 1);
});

test('a failed sender cannot leave the queue falsely in flight', () => {
  const { outbox, overflows } = setup({
    send: () => { throw new Error('bridge unavailable'); },
  });
  assert.equal(outbox.enqueue(batch(0, 1)), true);
  assert.equal(outbox.stats.blocked, true);
  assert.equal(outbox.stats.inFlight, false);
  assert.equal(overflows[0].reason, 'transport_unavailable');
});

test('reset establishes a fresh session revision and clears all pressure state', () => {
  const { outbox, overflows, sent } = setup({ maxPendingBatches: 1 });
  outbox.enqueue(batch(0, 1));
  outbox.enqueue(batch(1, 2));
  assert.equal(outbox.stats.blocked, true);
  outbox.reset(7);
  assert.equal(outbox.enqueue(batch(7, 8)), true);
  assert.equal(outbox.stats.lastAcknowledgedRevision, 7);
  assert.equal(outbox.stats.blocked, false);
  assert.equal(sent.at(-1).sequence, 8);
  assert.equal(outbox.acknowledge(8), true);
  assert.equal(overflows.length, 1);
});

test('default queue limits remain explicit and conservative', () => {
  assert.deepEqual(RevisionChangeOutboxLimits, {
    maxPendingBatches: 32,
    maxPendingBytes: 256 * 1024,
    maxBatchBytes: 128 * 1024,
    ackTimeoutMs: 3000,
  });
});

test('tracks queue age, in-flight age and acknowledgement latency', () => {
  let clock = 100;
  const { outbox } = setup({
    now: () => clock,
  });
  outbox.enqueue(batch(0, 1));
  assert.equal(outbox.stats.lastSentRevision, 1);
  assert.equal(outbox.stats.oldestPendingAgeMs, 0);
  clock += 17;
  assert.equal(outbox.stats.inFlightAgeMs, 17);
  assert.equal(outbox.acknowledge(1), true);
  assert.equal(outbox.stats.lastAckLatencyMs, 17);
});

test('rejects a stale or mismatched snapshot fence token without unblocking', () => {
  const { outbox, sent } = setup();
  outbox.enqueue(batch(0, 1));
  outbox.beginSnapshotFence('host-snapshot-5', 1);
  outbox.enqueue(batch(1, 2));
  assert.equal(outbox.resumeFromSnapshot('host-snapshot-old', 1), false);
  assert.equal(outbox.resumeFromSnapshot('host-snapshot-5', 2), false);
  assert.equal(outbox.stats.blocked, true);
  assert.equal(outbox.stats.awaitingSnapshotAck, true);
  assert.deepEqual(sent.map(message => message.sequence), [1]);
});

test('a missing acknowledgement times out into a bounded snapshot recovery', async () => {
  const { outbox, overflows } = setup({ ackTimeoutMs: 5 });
  outbox.enqueue(batch(0, 1));
  outbox.enqueue(batch(1, 2));

  await new Promise(resolve => setTimeout(resolve, 20));

  assert.equal(outbox.stats.blocked, true);
  assert.equal(outbox.stats.pendingBatches, 0);
  assert.equal(overflows.length, 1);
  assert.equal(overflows[0].reason, 'ack_timeout');
  assert.equal(overflows[0].sequence, 2);
  assert.equal(overflows[0].lastSentRevision, 1);
  assert.equal(overflows[0].acknowledgedRevision, 0);
});


test('explicit invalidation blocks deltas and requests one authoritative snapshot', () => {
  const { outbox, sent, overflows } = setup();
  outbox.enqueue(batch(0, 1));
  assert.equal(sent.length, 1);

  assert.equal(outbox.invalidate('invalid_batch', 1), true);
  assert.equal(outbox.stats.blocked, true);
  assert.equal(outbox.stats.pendingBatches, 0);
  assert.equal(overflows.length, 1);
  assert.equal(overflows[0].reason, 'invalid_batch');
  assert.equal(overflows[0].sequence, 1);
  assert.equal(overflows[0].lastSentRevision, 1);
  assert.equal(overflows[0].acknowledgedRevision, 0);

  assert.equal(outbox.invalidate('invalid_batch', 2), false);
  assert.equal(outbox.enqueue(batch(1, 2)), false);
  assert.equal(overflows.length, 1);
});
