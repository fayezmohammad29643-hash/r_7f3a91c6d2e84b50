import assert from 'node:assert/strict';
import { cp, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

import {
  validateContentSecurityPolicy,
  verifyAssets,
} from '../verify-assets.mjs';

const workspace = fileURLToPath(new URL('..', import.meta.url));
const assetRoot = resolve(workspace, '../../assets/notes_editor/codemirror6');
const packageJsonPath = resolve(workspace, 'package.json');

test('generated local asset manifest matches package version, protocol and SHA-256 hashes', async () => {
  const manifest = await verifyAssets();
  assert.equal(manifest.schemaVersion, 1);
  assert.equal(manifest.protocolVersion, 1);
  assert.equal(manifest.package.name, 'observant-notes-codemirror6-editor-assets');
  assert.equal(manifest.package.version, '0.2.0');
  assert.deepEqual(
    Object.keys(manifest.assets).sort(),
    [
      'generated/editor.bundle.js',
      'generated/editor.css',
      'generated/mermaid.runtime.js',
      'generated/mermaid.LICENSE.txt',
      'index.html',
    ].sort(),
  );
});

test('editor entry is a self-contained classic script compatible with Android file assets', async () => {
  const html = await readFile(join(assetRoot, 'index.html'), 'utf8');
  const bundle = await readFile(join(assetRoot, 'generated/editor.bundle.js'), 'utf8');

  assert.match(html, /<script src=["']generated\/editor\.bundle\.js["']><\/script>/);
  assert.doesNotMatch(html, /<script\s+type=["']module["']/i);
  assert.ok(bundle.includes('ObservantCodeMirrorProtocolVersion'));
  assert.doesNotMatch(bundle, /^\s*(?:import|export)\s/m);
  assert.doesNotMatch(bundle, /\bimport\s*\(/);

  const runtime = await readFile(join(assetRoot, 'generated/mermaid.runtime.js'), 'utf8');
  const license = await readFile(join(assetRoot, 'generated/mermaid.LICENSE.txt'), 'utf8');
  assert.ok(runtime.includes('ObservantMermaidRuntime'));
  assert.doesNotMatch(runtime, /^\s*(?:import|export)\s/m);
  assert.doesNotMatch(runtime, /\bimport\s*\(/);
  assert.match(license, /MIT License/);
});

test('asset verifier rejects modified bundle bytes', async (t) => {
  const temporaryRoot = await mkdtemp(join(tmpdir(), 'observant-codemirror-assets-'));
  t.after(() => rm(temporaryRoot, { recursive: true, force: true }));

  const copiedAssets = join(temporaryRoot, 'assets');
  const copiedPackage = join(temporaryRoot, 'package.json');
  await cp(assetRoot, copiedAssets, { recursive: true });
  await cp(packageJsonPath, copiedPackage);

  const bundlePath = join(copiedAssets, 'generated/editor.bundle.js');
  const original = await readFile(bundlePath, 'utf8');
  await writeFile(bundlePath, `${original}\n/* tampered */\n`);

  await assert.rejects(
    () => verifyAssets({ assetRoot: copiedAssets, packageJsonPath: copiedPackage }),
    /asset size mismatch|asset SHA-256 mismatch/,
  );
});

test('asset verifier rejects CSP source expansion and duplicate directives', async () => {
  const html = await readFile(join(assetRoot, 'index.html'), 'utf8');

  assert.throws(
    () => validateContentSecurityPolicy(
      html.replace("connect-src 'none'", 'connect-src https:'),
    ),
    /CSP directive has an unapproved source: connect-src/,
  );

  assert.throws(
    () => validateContentSecurityPolicy(
      html.replace(
        "script-src 'self'",
        "script-src 'self'; script-src https:",
      ),
    ),
    /CSP contains duplicate directive: script-src/,
  );

  assert.throws(
    () => validateContentSecurityPolicy(
      html.replace(
        "script-src 'self'",
        "script-src 'self' 'unsafe-inline'",
      ),
    ),
    /CSP directive has an unapproved source: script-src/,
  );
});
