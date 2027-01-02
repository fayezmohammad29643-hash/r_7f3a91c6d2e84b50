import { createHash } from 'node:crypto';
import { gzipSync } from 'node:zlib';
import { readFile, readdir, writeFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'vite';
import { MERMAID_RUNTIME_VERSION } from './src/mermaid_runtime_version.js';

const workspace = dirname(fileURLToPath(import.meta.url));
const packageMetadata = JSON.parse(await readFile(resolve(workspace, 'package.json'), 'utf8'));
const assetRoot = resolve(workspace, '../../assets/notes_editor/codemirror6');
const protocolVersion = packageMetadata.observantProtocolVersion;

// Fingerprint the exact editor sources and lockfile before bundling. This is
// embedded in the runtime so a device report can prove which source build ran.
async function collectJavaScriptFiles(directory, prefix = '') {
  const entries = await readdir(directory, { withFileTypes: true });
  const files = [];
  for (const entry of entries.sort((a, b) => a.name.localeCompare(b.name))) {
    const relativePath = prefix ? prefix + '/' + entry.name : entry.name;
    const absolutePath = resolve(directory, entry.name);
    if (entry.isDirectory()) {
      files.push(...await collectJavaScriptFiles(absolutePath, relativePath));
    } else if (entry.isFile() && entry.name.endsWith('.js')) {
      files.push({ relativePath, absolutePath });
    }
  }
  return files;
}

const fingerprint = createHash('sha256');
fingerprint.update(await readFile(resolve(workspace, 'package.json')));
fingerprint.update(await readFile(resolve(workspace, 'package-lock.json')));
for (const source of await collectJavaScriptFiles(resolve(workspace, 'src'))) {
  fingerprint.update(source.relativePath);
  fingerprint.update(await readFile(source.absolutePath));
}
process.env.OBSERVANT_BUILD_FINGERPRINT = fingerprint.digest('hex').slice(0, 24);

if (packageMetadata.name !== 'observant-notes-codemirror6-editor-assets') {
  throw new Error('Unexpected CodeMirror asset package name');
}
if (!Number.isInteger(protocolVersion) || protocolVersion < 1) {
  throw new Error('package.json must declare a positive observantProtocolVersion');
}

await build({ configFile: resolve(workspace, 'vite.config.js') });

await build({
  configFile: false,
  root: workspace,
  base: './',
  build: {
    outDir: resolve(assetRoot, 'generated'),
    emptyOutDir: false,
    target: 'es2020',
    lib: {
      entry: resolve(workspace, 'src/mermaid_runtime_entry.js'),
      name: 'ObservantMermaidRuntime',
      formats: ['iife'],
      fileName: () => 'mermaid.runtime.js',
    },
    rollupOptions: { output: { inlineDynamicImports: true } },
  },
});

const mermaidPackage = JSON.parse(await readFile(
  resolve(workspace, 'node_modules/mermaid/package.json'),
  'utf8',
));
if (mermaidPackage.version !== packageMetadata.dependencies.mermaid ||
    mermaidPackage.version !== MERMAID_RUNTIME_VERSION ||
    mermaidPackage.license !== 'MIT') {
  throw new Error('Mermaid version or MIT license does not match the pinned package contract');
}
const mermaidLicense = await readFile(
  resolve(workspace, 'node_modules/mermaid/LICENSE'),
  'utf8',
);
if (!mermaidLicense.trim()) throw new Error('Mermaid MIT license file is empty');
await writeFile(
  resolve(assetRoot, 'generated/mermaid.LICENSE.txt'),
  mermaidLicense,
  'utf8',
);
const mermaidRuntimeBytes = await readFile(
  resolve(assetRoot, 'generated/mermaid.runtime.js'),
);
const mermaidRuntimeGzipBytes = gzipSync(mermaidRuntimeBytes).length;
if (mermaidRuntimeBytes.length > 8 * 1024 * 1024 ||
    mermaidRuntimeGzipBytes > 2 * 1024 * 1024) {
  throw new Error('Mermaid runtime exceeds its 8 MiB raw / 2 MiB gzip budget');
}
console.log('Mermaid ' + mermaidPackage.version + ' (MIT): ' +
  mermaidRuntimeBytes.length + ' bytes raw, ' + mermaidRuntimeGzipBytes + ' bytes gzip.');

const bundledCss = await readFile(resolve(assetRoot, 'generated/editor.css'), 'utf8');
if (!bundledCss.includes('.katex')) {
  throw new Error('The CodeMirror stylesheet is missing the KaTeX renderer styles');
}
if (!/url\(["']?data:font\/woff2;base64,/i.test(bundledCss)) {
  throw new Error('KaTeX WOFF2 fonts must be embedded in the local editor stylesheet');
}
if (/url\(["']?https?:\/\//i.test(bundledCss)) {
  throw new Error('The local editor stylesheet must not reference remote resources');
}

const assetPaths = [
  'index.html',
  'generated/editor.bundle.js',
  'generated/editor.css',
  'generated/mermaid.runtime.js',
  'generated/mermaid.LICENSE.txt',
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
