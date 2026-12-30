import assert from 'node:assert/strict';
import test from 'node:test';
import { MathRenderCache, hashMathSource } from './math_render_cache.js';

function createHarness(options = {}) {
  const tasks = [];
  const cancelled = new Set();
  const calls = [];
  const cache = new MathRenderCache({
    rendererVersion: 'katex-test-1',
    schedule: callback => {
      const task = { callback, cancelled: false };
      tasks.push(task);
      return () => { task.cancelled = true; cancelled.add(task); };
    },
    render: (source, displayMode) => {
      calls.push({ source, displayMode });
      if (source === 'INVALID') throw new Error('private renderer detail');
      return '<math>' + source + (displayMode ? ':display' : ':inline') + '</math>';
    },
    ...options,
  });
  const flushOne = () => {
    const task = tasks.shift();
    if (!task) return false;
    if (!task.cancelled) task.callback({ didTimeout: true, timeRemaining: () => 0 });
    return true;
  };
  const flushAll = () => { while (flushOne()) {} };
  return { cache, tasks, calls, cancelled, flushOne, flushAll };
}

test('hash is deterministic and distinguishes Unicode source', () => {
  assert.equal(hashMathSource('x + α'), hashMathSource('x + α'));
  assert.notEqual(hashMathSource('x + α'), hashMathSource('x + β'));
});

test('schedules rendering asynchronously and reuses the LRU result', async () => {
  const h = createHarness();
  const received = [];
  h.cache.request({ source: '\\frac{a}{b}', displayMode: false, theme: 'light', onComplete: value => received.push(value) });
  assert.equal(h.calls.length, 0);
  assert.equal(received.length, 0);
  h.flushOne();
  assert.equal(h.calls.length, 1);
  assert.equal(received.length, 1);
  h.cache.request({ source: '\\frac{a}{b}', displayMode: false, theme: 'light', onComplete: value => received.push(value) });
  await Promise.resolve();
  assert.equal(h.calls.length, 1);
  assert.equal(received.length, 2);
  assert.equal(h.cache.getStats().entries, 1);
});

test('coalesces duplicate in-flight requests into one renderer call', () => {
  const h = createHarness();
  const received = [];
  h.cache.request({ source: 'x^2', displayMode: false, onComplete: value => received.push(value) });
  h.cache.request({ source: 'x^2', displayMode: false, onComplete: value => received.push(value) });
  assert.equal(h.cache.getStats().pending, 1);
  assert.equal(h.tasks.length, 1);
  h.flushOne();
  assert.equal(h.calls.length, 1);
  assert.equal(received.length, 2);
});

test('cancellation removes the subscriber and skips work when no consumer remains', () => {
  const h = createHarness();
  let called = false;
  const cancel = h.cache.request({ source: 'x', displayMode: false, onComplete: () => { called = true; } });
  cancel();
  h.flushAll();
  assert.equal(h.calls.length, 0);
  assert.equal(called, false);
  assert.equal(h.cache.getStats().pending, 0);
});

test('cancelling one subscriber does not cancel other consumers', () => {
  const h = createHarness();
  let first = false;
  let second = false;
  const cancel = h.cache.request({ source: 'x', displayMode: false, onComplete: () => { first = true; } });
  h.cache.request({ source: 'x', displayMode: false, onComplete: () => { second = true; } });
  cancel();
  h.flushOne();
  assert.equal(first, false);
  assert.equal(second, true);
  assert.equal(h.calls.length, 1);
});

test('cache key invalidates for source, renderer version, theme and display mode', async () => {
  const h = createHarness();
  const request = (source, theme, displayMode = false) => h.cache.request({
    source, theme, displayMode, onComplete() {},
  });
  request('x', 'light'); h.flushOne();
  request('x', 'dark'); h.flushOne();
  request('x', 'dark', true); h.flushOne();
  request('y', 'dark'); h.flushOne();
  assert.equal(h.calls.length, 4);
  const nextVersion = new MathRenderCache({
    rendererVersion: 'katex-test-2',
    schedule: callback => { callback(); return () => {}; },
    render: (source) => '<math>' + source + '</math>',
  });
  let rendered = 0;
  nextVersion.request({ source: 'x', displayMode: false, theme: 'light', onComplete: () => { rendered += 1; } });
  assert.equal(rendered, 1);
});

test('keeps failures as bounded inert fallback results without leaking errors', () => {
  const h = createHarness();
  let result;
  h.cache.request({ source: 'INVALID', displayMode: false, onComplete: value => { result = value; } });
  h.flushOne();
  assert.deepEqual(result, { html: null, error: 'math_render_failed' });
  assert.equal(JSON.stringify(result).includes('private renderer detail'), false);
  assert.equal(h.cache.getStats().entries, 1);
});

test('enforces LRU entry and byte bounds', () => {
  const h = createHarness({ maxEntries: 2, maxBytes: 512 });
  for (const source of ['a', 'b', 'c']) {
    h.cache.request({ source, displayMode: false, onComplete() {} });
    h.flushOne();
  }
  assert.equal(h.cache.getStats().entries, 2);
  assert.ok(h.cache.getStats().bytes <= 512);
});

test('clear and dispose cancel pending work and release cached TeX and HTML', () => {
  const h = createHarness();
  h.cache.request({ source: 'x', displayMode: false, onComplete() {} });
  h.flushOne();
  h.cache.request({ source: 'y', displayMode: false, onComplete() {} });
  h.cache.clear();
  assert.deepEqual(h.cache.getStats(), {
    entries: 0, bytes: 0, pending: 0, queued: 0, disposed: false,
  });
  h.flushAll();
  assert.equal(h.calls.length, 1);
  h.cache.dispose();
  assert.equal(h.cache.getStats().disposed, true);
  assert.throws(() => h.cache.request({
    source: 'z', displayMode: false, onComplete() {},
  }), /math_render_cache_disposed/);
});

test('rejects invalid requests and cache limits', () => {
  const h = createHarness();
  assert.throws(() => h.cache.request({
    source: 2, displayMode: false, onComplete() {},
  }), /invalid_math_render_request/);
  assert.throws(() => new MathRenderCache({ maxEntries: 0 }), /invalid_math_render_cache_configuration/);
});
