import assert from 'node:assert/strict';
import test from 'node:test';
import { createInitializedMessage } from '../src/initialized_message.js';

test('initialized handshake contains only protocol-allowlisted fields', () => {
  const message = createInitializedMessage(7, {
    jsHeapUsedBytes: 1024,
    jsHeapTotalBytes: 4096,
    jsHeapMeasurementSupported: true,
    jsHeapMeasurement: 'diagnostic detail',
    unexpected: 'must not cross the bridge',
  });

  assert.deepEqual(message, {
    type: 'initialized',
    sequence: 7,
    jsHeapUsedBytes: 1024,
    jsHeapTotalBytes: 4096,
  });
  assert.deepEqual(Object.keys(message).sort(), [
    'jsHeapTotalBytes',
    'jsHeapUsedBytes',
    'sequence',
    'type',
  ]);
});

test('initialized handshake omits unavailable and invalid optional metrics', () => {
  assert.deepEqual(
    createInitializedMessage(0, {
      jsHeapUsedBytes: null,
      jsHeapTotalBytes: -1,
      jsHeapMeasurementSupported: false,
    }),
    { type: 'initialized', sequence: 0, jsHeapUsedBytes: null },
  );
});

test('initialized handshake omits all optional metrics when unavailable', () => {
  assert.deepEqual(
    createInitializedMessage(3, {}),
    { type: 'initialized', sequence: 3 },
  );
});
