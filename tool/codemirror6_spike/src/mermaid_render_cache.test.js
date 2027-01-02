import assert from 'node:assert/strict';
import test from 'node:test';
import { MermaidRenderCache, hashMermaidSource } from './mermaid_render_cache.js';
const identity = (overrides = {}) => ({
  documentId: 'doc-a', sessionId: 'session-a', revision: 1,
  blockIdentity: 'block-a', theme: 'light', ...overrides,
});
function harness(options = {}) {
  const tasks = [], calls = [];
  const cache = new MermaidRenderCache({
    rendererVersion: 'test-1',
    scheduler: callback => { tasks.push(callback); return () => {}; },
    render: async (source, theme) => { calls.push({ source, theme }); return '<svg>' + theme + source + '</svg>'; },
    ...options,
  });
  const flush = async () => {
    const task = tasks.shift(); if (!task) return;
    task();
    while (cache.getStats().rendering) await new Promise(resolve => setImmediate(resolve));
  };
  return { cache, calls, flush };
}
test('hash is deterministic and Unicode-sensitive', () => {
  assert.equal(hashMermaidSource('عربي'), hashMermaidSource('عربي'));
  assert.notEqual(hashMermaidSource('عربي'), hashMermaidSource('English'));
});
test('cache key includes source, renderer version and theme, while identity is per subscriber', async () => {
  const h = harness(), results = [];
  h.cache.request({ source: 'flowchart TD\nA-->B', identity: identity(), onComplete: x => results.push(x) });
  await h.flush();
  h.cache.request({ source: 'flowchart TD\nA-->B', identity: identity({ documentId: 'doc-b', revision: 9 }), onComplete: x => results.push(x) });
  await Promise.resolve();
  assert.equal(h.calls.length, 1);
  assert.equal(results[1].identity.documentId, 'doc-b');
  h.cache.request({ source: 'flowchart TD\nA-->B', theme: 'dark', identity: identity({ theme: 'dark' }), onComplete: x => results.push(x) });
  await h.flush();
  assert.equal(h.calls.length, 2);
});
test('coalesces requests and supports per-widget cancellation', async () => {
  const h = harness(); let a = false, b = false;
  const cancel = h.cache.request({ source: 'flowchart TD\nA-->B', identity: identity(), onComplete: () => { a = true; } });
  h.cache.request({ source: 'flowchart TD\nA-->B', identity: identity({ documentId: 'doc-b' }), onComplete: () => { b = true; } });
  cancel(); await h.flush();
  assert.equal(a, false); assert.equal(b, true); assert.equal(h.calls.length, 1);
});
test('last subscriber cancellation suppresses render', async () => {
  const h = harness();
  const cancel = h.cache.request({ source: 'flowchart TD\nA-->B', identity: identity(), onComplete() {} });
  cancel(); await h.flush();
  assert.equal(h.calls.length, 0);
});
test('LRU memory and entry limits are enforced', async () => {
  const h = harness({ maxEntries: 1, maxBytes: 1024 });
  for (const source of ['flowchart TD\nA-->B', 'flowchart TD\nA-->C']) {
    h.cache.request({ source, identity: identity(), onComplete() {} }); await h.flush();
  }
  assert.equal(h.cache.getStats().entries, 1);
  assert.ok(h.cache.getStats().bytes <= 1024);
});
test('clear and dispose invalidate pending and cached work', async () => {
  const h = harness();
  h.cache.request({ source: 'flowchart TD\nA-->B', identity: identity(), onComplete() {} });
  await h.flush();
  h.cache.clear(); assert.equal(h.cache.getStats().entries, 0);
  h.cache.dispose();
  assert.throws(() => h.cache.request({ source: 'flowchart TD\nA-->B', identity: identity(), onComplete() {} }), /mermaid_render_cache_disposed/);
});
test('rejects invalid identity and configuration', () => {
  const h = harness();
  assert.throws(() => h.cache.request({ source: 'x', identity: identity({ revision: -1 }), onComplete() {} }), /invalid_mermaid_render_request/);
  assert.throws(() => new MermaidRenderCache({ maxEntries: 0 }), /invalid_mermaid_render_cache_configuration/);
});
