import test from 'node:test';
import assert from 'node:assert/strict';
import { createAttachmentBridge } from './attachment_bridge.js';
function fixture() {
  const sent = [], received = [];
  let revision = 4;
  let identity = { editorId: 'editor-1', documentId: 'page-1', sessionId: 'session-1' };
  const bridge = createAttachmentBridge({ post: value => (sent.push(value), true), getIdentity: () => identity, getRevision: () => revision, dispatch: value => received.push(value) });
  return { bridge, sent, received, setRevision: value => revision = value, setIdentity: value => identity = value };
}
test('requests only opaque attachment IDs bound to the active editor revision', () => {
  const f = fixture();
  const id = f.bridge.request('asset_123');
  assert.equal(id, 'attachment-1');
  assert.deepEqual(f.sent[0], { type: 'resolveAttachment', requestId: id, attachmentId: 'asset_123', revision: 4 });
  for (const invalid of ['', '../secret', 'file:///etc/passwd', 'a'.repeat(129)]) assert.equal(f.bridge.request(invalid), false);
});
test('accepts correlated display metadata without a path or URL', () => {
  const f = fixture(), id = f.bridge.request('asset_123');
  assert.equal(f.bridge.resolve({ requestId: id, revision: 4, status: 'available', kind: 'image', fileName: 'photo.png', mimeType: 'image/png', sizeBytes: 123 }), true);
  assert.deepEqual(f.received[0], { requestId: id, revision: 4, status: 'available', kind: 'image', fileName: 'photo.png', mimeType: 'image/png', sizeBytes: 123 });
});
test('delivers unavailable attachments as status-only placeholder events', () => {
  const f = fixture();
  const id = f.bridge.request('missing_asset');
  assert.equal(f.bridge.resolve({ requestId: id, revision: 4, status: 'unavailable' }), true);
  assert.deepEqual(f.received, [
    { requestId: id, revision: 4, status: 'unavailable' },
  ]);
});

test('rejects stale, replayed, path-bearing and unsafe metadata responses', () => {
  const f = fixture();
  let id = f.bridge.request('asset_1'); f.setRevision(5);
  assert.equal(f.bridge.resolve({ requestId: id, revision: 4, status: 'unavailable' }), false);
  assert.equal(f.bridge.resolve({ requestId: id, revision: 4, status: 'unavailable' }), false);
  f.setRevision(4); id = f.bridge.request('asset_2');
  assert.equal(f.bridge.resolve({ requestId: id, revision: 4, status: 'available', kind: 'file', fileName: '../secret', mimeType: 'application/pdf' }), false);
  id = f.bridge.request('asset_3');
  assert.equal(f.bridge.resolve({ requestId: id, revision: 4, status: 'available', kind: 'file', fileName: 'x.pdf', mimeType: 'application/pdf', path: '/private/file' }), false);
  assert.equal(f.received.length, 0);
});
test('clears lifecycle-pending requests and applies bounded backpressure', () => {
  const f = fixture();
  for (let i = 0; i < 32; i++) assert.ok(f.bridge.request(`asset_${i}`));
  assert.equal(f.bridge.request('overflow'), false);
  f.bridge.clear(); assert.equal(f.bridge.pendingCount, 0);
  f.setIdentity({ editorId: 'editor-2', documentId: 'page-2', sessionId: 'session-2' });
  assert.equal(f.bridge.resolve({ requestId: 'attachment-1', revision: 4, status: 'unavailable' }), false);
});
