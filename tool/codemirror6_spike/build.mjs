import { createHash } from 'node:crypto';
import { readFile, writeFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'vite';

const workspace = dirname(fileURLToPath(import.meta.url));
const packageMetadata = JSON.parse(await readFile(resolve(workspace, 'package.json'), 'utf8'));
const assetRoot = resolve(workspace, '../../assets/notes_editor/codemirror6');
const protocolVersion = packageMetadata.observantProtocolVersion;

if (packageMetadata.name !== 'observant-notes-codemirror6-editor-assets') {
  throw new Error('Unexpected CodeMirror asset package name');
}
if (!Number.isInteger(protocolVersion) || protocolVersion < 1) {
  throw new Error('package.json must declare a positive observantProtocolVersion');
}

await build({ configFile: resolve(workspace, 'vite.config.js') });

const assetPaths = [
  'index.html',
  'generated/editor.bundle.js',
  'generated/editor.css',
  'generated/chunks/dart-language.js',
];
const assets = {};
for (const assetPath of assetPaths) {
  const bytes = await readFile(resolve(assetRoot, assetPath));
  if (bytes.length === 0) throw new Error(`Required CodeMirror asset is empty: ${assetPath}`);
  assets[assetPath] = {
    sha256: createHash('sha256').update(bytes).digest('hex'),
    sizeBytes: bytes.length,
  };
}

const manifest = {
  schemaVersion: 1,
  protocolVersion,
  package: { name: packageMetadata.name, version: packageMetadata.version },
  entrypoint: 'index.html',
  assets,
};
await writeFile(
  resolve(assetRoot, 'manifest.json'),
  `${JSON.stringify(manifest, null, 2)}\n`,
  'utf8',
);
console.log(`Built ${packageMetadata.name}@${packageMetadata.version}, protocol v${protocolVersion}`);
