import assert from 'node:assert/strict';
import test from 'node:test';
import {
  clearRenderDiagnostics,
  readRenderDiagnostics,
  recordRenderDiagnostic,
} from './render_diagnostics.js';

test('normalizes diagnostics to a strict safe schema without reflecting source or exception text', () => {
  clearRenderDiagnostics();
  recordRenderDiagnostic({
    feature: 'mermaid',
    stage: 'sanitize',
    code: 'private renderer stack with source text',
    mode: 'fenced_block',
    sourceLength: 42,
    source: 'confidential diagram source',
    message: 'secret exception message',
    stack: 'private stack trace',
    documentId: 'private-document-id',
  });

  const [record] = readRenderDiagnostics();
  assert.deepEqual(record, {
    feature: 'mermaid',
    stage: 'sanitize',
    code: 'render_failed',
    mode: 'fenced_block',
    sourceLength: 42,
  });
  assert.deepEqual(Object.keys(record).sort(),
    ['code', 'feature', 'mode', 'sourceLength', 'stage']);
  assert.equal(JSON.stringify(record).includes('confidential'), false);
  assert.equal(JSON.stringify(record).includes('secret'), false);
  assert.equal(JSON.stringify(record).includes('private-document-id'), false);
});

test('keeps a bounded cross-feature ring and filters without exposing internal entries', () => {
  clearRenderDiagnostics();
  for (let index = 0; index < 45; index += 1) {
    recordRenderDiagnostic({
      feature: index % 2 === 0 ? 'math' : 'mermaid',
      stage: 'render',
      code: 'render_failed',
      mode: index % 2 === 0 ? 'inline' : 'fenced_block',
      sourceLength: index,
    });
  }

  const all = readRenderDiagnostics();
  assert.equal(all.length, 40);
  assert.equal(all[0].sourceLength, 5);
  assert.equal(readRenderDiagnostics({ feature: 'math' }).length, 20);
  assert.equal(readRenderDiagnostics({ feature: 'mermaid' }).length, 20);
  all[0].code = 'mutated';
  assert.equal(readRenderDiagnostics()[0].code, 'render_failed');
});

test('rejects unknown feature categories and clamps malformed metadata to safe defaults', () => {
  clearRenderDiagnostics();
  assert.equal(recordRenderDiagnostic({ feature: 'bridge', code: 'x' }), null);
  recordRenderDiagnostic({
    feature: 'math',
    stage: 'unknown-stage',
    code: 'unknown-code',
    mode: 'source',
    sourceLength: Number.MAX_SAFE_INTEGER,
  });
  assert.deepEqual(readRenderDiagnostics(), [{
    feature: 'math',
    stage: 'render',
    code: 'render_failed',
    mode: 'unknown',
    sourceLength: 0,
  }]);
  clearRenderDiagnostics();
  assert.deepEqual(readRenderDiagnostics(), []);
});
