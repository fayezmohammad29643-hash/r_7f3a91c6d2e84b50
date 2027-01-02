import test from 'node:test';
import assert from 'node:assert/strict';
import { RevisionChangeOutbox } from './change_outbox.js';

function harness(options = {}) {
  const overflows = [];
  let now = 100;
  const outbox = new RevisionChangeOutbox({
    measureBytes: options.measureBytes ?? (() => 1),
    send: options.send ?? (() => true),
    onOverflow: detail => overflows.push(detail),
    now: () => now,
    maxPendingBatches: options.maxPendingBatches ?? 32,
    maxPendingBytes: options.maxPendingBytes ?? 256,
    maxBatchBytes: options.maxBatchBytes ?? 128,
    ackTimeoutMs: options.ackTimeoutMs ?? 3000,
  });
  return { outbox, overflows, advance: ms => { now += ms; } };
}
const batch = revision => ({
  baseRevision: revision - 1, sequence: revision,
  changes: [{ from: 0, to: 0, insert: 'x' }],
});

test('accepted ACK records latency and clears the acknowledged batch', () => {
  const h = harness();
  assert.equal(h.outbox.enqueue(batch(1)), true);
  h.advance(23);
  assert.equal(h.outbox.acknowledge(1), true);
  assert.equal(h.outbox.stats.lastAckLatencyMs, 23);
  assert.equal(h.outbox.stats.lastAcknowledgedRevision, 1);
  assert.equal(h.outbox.stats.pendingBatches, 0);
});

test('out-of-order ACK is rejected without advancing the ACK fence', () => {
  const h = harness();
  h.outbox.enqueue(batch(1));
  assert.equal(h.outbox.acknowledge(2), false);
  assert.equal(h.outbox.stats.pendingBatches, 1);
  assert.equal(h.outbox.stats.lastAcknowledgedRevision, 0);
});

test('batch-count overflow records attempted and retained queue state', () => {
  const h = harness({ maxPendingBatches: 1 });
  h.outbox.enqueue(batch(1));
  assert.equal(h.outbox.enqueue(batch(2)), false);
  assert.deepEqual(h.overflows[0], {
    reason: 'max_pending_batches',
    failureStage: 'outbox_capacity',
    failureCode: 'max_pending_batches',
    sequence: 2, observedRevision: 2,
    lastSentRevision: 1, acknowledgedRevision: 0, queueDepth: 2,
    queuedBytes: 2, pendingBatches: 1, pendingBytes: 1, inFlight: true,
    lastAckLatencyMs: 0, queueAgeMs: 0, inFlightAgeMs: 0,
  });
});

test('byte-limit overflow distinguishes attempted bytes from retained bytes', () => {
  const h = harness({ maxPendingBytes: 1 });
  h.outbox.enqueue(batch(1));
  h.outbox.enqueue(batch(2));
  assert.equal(h.overflows[0].reason, 'max_pending_bytes');
  assert.equal(h.overflows[0].queuedBytes, 2);
  assert.equal(h.overflows[0].pendingBytes, 1);
});

test('single oversized batch is reported independently', () => {
  const h = harness({ maxBatchBytes: 1, measureBytes: () => 2 });
  h.outbox.enqueue(batch(1));
  assert.equal(h.overflows[0].reason, 'batch_too_large');
  assert.equal(h.overflows[0].pendingBatches, 0);
});

test('transport failure is distinguishable from ACK timeout', () => {
  const h = harness({ send: () => false });
  h.outbox.enqueue(batch(1));
  assert.equal(h.overflows[0].reason, 'transport_unavailable');
  assert.equal(h.overflows[0].inFlight, true);
});

test('ACK timeout identifies the in-flight revision', async () => {
  const h = harness({ ackTimeoutMs: 10 });
  h.outbox.enqueue(batch(1));
  await new Promise(resolve => setTimeout(resolve, 25));
  assert.equal(h.overflows[0].reason, 'ack_timeout');
  assert.equal(h.overflows[0].sequence, 1);
  assert.equal(h.overflows[0].inFlight, true);
});

test('revision discontinuity captures the observed revision', () => {
  const h = harness();
  h.outbox.enqueue(batch(1));
  h.outbox.enqueue(batch(3));
  assert.equal(h.overflows[0].reason, 'revision_discontinuity');
  assert.equal(h.overflows[0].observedRevision, 3);
});
