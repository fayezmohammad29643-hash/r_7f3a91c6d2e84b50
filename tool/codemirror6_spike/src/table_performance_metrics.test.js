import test from 'node:test';
import assert from 'node:assert/strict';

import { summarizeDeviceProbes, summarizeSamples } from './table_performance_metrics.js';

test('summarizes repeated samples with nearest-rank p50 and p95', () => {
  assert.deepEqual(summarizeSamples([9, 1, 5, 3, 7, 2, 4, 6, 8]), {
    sampleCount: 9,
    p50: 5,
    p95: 9,
    max: 9,
  });
});

test('does not fabricate percentiles for empty or non-finite samples', () => {
  assert.deepEqual(summarizeSamples([NaN, Infinity]), {
    sampleCount: 0,
    p50: null,
    p95: null,
    max: null,
  });
});

test('summarizes preview and source reveal independently for one fixture', () => {
  const samples = Array.from({ length: 9 }, (_, index) => ({
    preview: {
      frameMs: index + 1,
      layoutReadMs: (index + 1) / 10,
      mutationRecords: index + 2,
      mutatedNodes: index + 3,
    },
    sourceReveal: {
      frameMs: index + 11,
      layoutReadMs: (index + 1) / 20,
      mutationRecords: index + 4,
      mutatedNodes: index + 5,
    },
    domNodeCount: 20 + index,
    jsHeapUsedBytes: 1000 + index * 100,
    jsHeapTotalBytes: 2000 + index * 100,
    jsHeapMeasurementSupported: true,
  }));
  const summary = summarizeDeviceProbes(samples);
  assert.equal(summary.sampleCount, 9);
  assert.equal(summary.preview.frameMsP50, 5);
  assert.equal(summary.preview.frameMsP95, 9);
  assert.equal(summary.sourceReveal.frameMsP50, 15);
  assert.equal(summary.sourceReveal.frameMsP95, 19);
  assert.equal(summary.domNodeCountP50, 24);
  assert.equal(summary.jsHeapUsedBytesP50, 1400);
  assert.equal(summary.jsHeapMeasurementSupported, true);
});
