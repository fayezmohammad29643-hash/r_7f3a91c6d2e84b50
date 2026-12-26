import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { test } from 'node:test';

import { encodeUtf8Strict, sha256Bytes, sha256Utf8 } from './snapshot_checksum.js';

test('SHA-256 matches standard empty, ASCII and UTF-8 vectors', async () => {
  assert.equal(sha256Bytes(new Uint8Array()), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
  assert.equal(sha256Bytes(encodeUtf8Strict('hello')), '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824');
  assert.equal(await sha256Utf8('abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  assert.equal(await sha256Utf8('hello'), '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824');
});

test('SHA-256 uses exact UTF-8 bytes for Arabic, combining marks and emoji', async () => {
  const document = 'سَلَامٌ 😀\n\ne\u0301';
  assert.equal(encodeUtf8Strict(document).length, 24);
  const expected = 'a35394afa58bbbb9bc2abe634a0d2f50181c77e378dba9f395b73f1fe8fbdcfb';
  const bytes = encodeUtf8Strict(document);
  assert.equal(sha256Bytes(bytes), expected);
  assert.equal(await sha256Utf8(document), expected);
});

test('Unicode normalization is not applied before hashing', async () => {
  assert.notEqual(await sha256Utf8('é'), await sha256Utf8('e\u0301'));
});

test('malformed UTF-16 is rejected instead of replacement-encoded', async () => {
  await assert.rejects(sha256Utf8('\ud800'), /malformed_utf16/);
  await assert.rejects(sha256Utf8('\udc00'), /malformed_utf16/);
});

test('the byte hashing API rejects other input types', () => {
  assert.throws(() => sha256Bytes('hello'), /uint8array/);
});

test('pure SHA-256 fallback matches Node across padding and block boundaries', () => {
  for (const length of [0, 1, 55, 56, 63, 64, 65, 127, 128, 129, 4096, 65536, 2097152]) {
    const bytes = Uint8Array.from(
      { length },
      (_, index) => (index * 37 + 11) & 0xff,
    );
    const expected = createHash('sha256').update(bytes).digest('hex');
    assert.equal(sha256Bytes(bytes), expected, 'byte length ' + length);
  }
});
