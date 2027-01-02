import { createHash } from 'node:crypto';
import { readFile, stat } from 'node:fs/promises';
import { dirname, isAbsolute, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const workspace = dirname(fileURLToPath(import.meta.url));
const DEFAULT_ASSET_ROOT = resolve(workspace, '../../assets/notes_editor/codemirror6');
const DEFAULT_PACKAGE_PATH = resolve(workspace, 'package.json');
const REQUIRED_ASSETS = [
  'index.html',
  'generated/editor.bundle.js',
  'generated/editor.css',
  'generated/mermaid.runtime.js',
  'generated/mermaid.LICENSE.txt',
];
const SHA256_PATTERN = /^[a-f0-9]{64}$/;
const MAX_MANIFEST_BYTES = 32 * 1024;
const MAX_ASSET_BYTES = 8 * 1024 * 1024;

function assert(condition, message) {
  if (!condition) throw new Error(message);
}

export function validateContentSecurityPolicy(html) {
  const policies = [
    ...html.matchAll(
      /<meta\s+http-equiv=["']Content-Security-Policy["']\s+content="([^"]+)"/gi,
    ),
  ];
  assert(policies.length === 1,
    'index.html must declare exactly one Content-Security-Policy meta tag');

  const expected = {
    'default-src': ["'none'"],
    'script-src': ["'self'"],
    'style-src': ["'self'", "'unsafe-inline'"],
    'img-src': ["'self'"],
    'font-src': ["'self'", 'data:'],
    'connect-src': ["'none'"],
    'frame-src': ["'none'"],
    'object-src': ["'none'"],
    'base-uri': ["'none'"],
    'form-action': ["'none'"],
  };
  const actual = new Map();
  for (const directiveText of policies[0][1].split(';')) {
    const tokens = directiveText.trim().split(/\s+/).filter(Boolean);
    if (tokens.length === 0) continue;
    const name = tokens.shift().toLowerCase();
    assert(!actual.has(name), `CSP contains duplicate directive: ${name}`);
    actual.set(name, tokens.sort());
  }

  assert(actual.size === Object.keys(expected).length,
    'CSP must contain exactly the approved directive set');
  for (const [name, sources] of Object.entries(expected)) {
    assert(actual.has(name), `CSP is missing required directive: ${name}`);
    assert(
      JSON.stringify(actual.get(name)) === JSON.stringify([...sources].sort()),
      `CSP directive has an unapproved source: ${name}`,
    );
  }

  const stylesheets = [...html.matchAll(/<link\b([^>]*)>/gi)];
  assert(
    stylesheets.length === 1 &&
      /^\s+rel=["']stylesheet["']\s+href=["']generated\/editor\.css["']\s*$/i.test(
        stylesheets[0][1],
      ),
    'index.html must load only the packaged local stylesheet',
  );
  const scripts = [...html.matchAll(/<script\b([^>]*)>/gi)];
  assert(
    scripts.length === 1 &&
      /^\s+src=["']generated\/editor\.bundle\.js["']\s*$/i.test(
        scripts[0][1],
      ),
    'index.html must load only the packaged classic editor bundle without inline code',
  );

  return true;
}

export async function verifyAssets({
  assetRoot = DEFAULT_ASSET_ROOT,
  packageJsonPath = DEFAULT_PACKAGE_PATH,
} = {}) {
  const packageMetadata = JSON.parse(await readFile(packageJsonPath, 'utf8'));
  const manifestPath = resolve(assetRoot, 'manifest.json');
  const manifestStat = await stat(manifestPath);
  assert(manifestStat.size > 0 && manifestStat.size <= MAX_MANIFEST_BYTES,
    'manifest.json has an invalid size');

  const manifest = JSON.parse(await readFile(manifestPath, 'utf8'));
  assert(manifest && typeof manifest === 'object' && !Array.isArray(manifest),
    'manifest root must be an object');
  assert(manifest.schemaVersion === 1, 'unsupported manifest schemaVersion');
  assert(manifest.protocolVersion === packageMetadata.observantProtocolVersion,
    'manifest protocolVersion does not match package.json');
  assert(Number.isInteger(manifest.protocolVersion) && manifest.protocolVersion > 0,
    'manifest protocolVersion must be a positive integer');
  assert(manifest.package?.name === packageMetadata.name,
    'manifest package name does not match package.json');
  assert(manifest.package?.version === packageMetadata.version,
    'manifest package version does not match package.json');
  assert(manifest.entrypoint === 'index.html', 'unexpected WebView entrypoint');

  const listedAssets = manifest.assets;
  assert(listedAssets && typeof listedAssets === 'object' && !Array.isArray(listedAssets),
    'manifest assets must be an object');
  const listedPaths = Object.keys(listedAssets).sort();
  const expectedPaths = [...REQUIRED_ASSETS].sort();
  assert(JSON.stringify(listedPaths) === JSON.stringify(expectedPaths),
    'manifest must contain exactly the allowlisted WebView assets');

  for (const assetPath of REQUIRED_ASSETS) {
    const targetPath = resolve(assetRoot, assetPath);
    const rel = relative(assetRoot, targetPath);
    assert(!isAbsolute(rel) && rel !== '..' && !rel.startsWith(`..${sep}`),
      `asset path escapes package root: ${assetPath}`);

    const entry = listedAssets[assetPath];
    assert(entry && typeof entry === 'object' && !Array.isArray(entry),
      `invalid manifest entry: ${assetPath}`);
    assert(Number.isSafeInteger(entry.sizeBytes) && entry.sizeBytes > 0 &&
      entry.sizeBytes <= MAX_ASSET_BYTES, `invalid sizeBytes: ${assetPath}`);
    assert(typeof entry.sha256 === 'string' && SHA256_PATTERN.test(entry.sha256),
      `invalid SHA-256: ${assetPath}`);

    const fileStat = await stat(targetPath);
    assert(fileStat.isFile(), `asset is not a regular file: ${assetPath}`);
    assert(fileStat.size === entry.sizeBytes, `asset size mismatch: ${assetPath}`);
    const digest = createHash('sha256').update(await readFile(targetPath)).digest('hex');
    assert(digest === entry.sha256, `asset SHA-256 mismatch: ${assetPath}`);
  }

  const html = await readFile(resolve(assetRoot, 'index.html'), 'utf8');
  validateContentSecurityPolicy(html);
  assert(
    !/<(?:iframe|frame|object|embed|form|base)\b/i.test(html),
    'index.html must not embed frames, executable objects, forms or base overrides',
  );
  assert(!/\son[a-z]+\s*=/i.test(html),
    'index.html must not contain inline event-handler attributes');
  assert(!/<(?:script|link)[^>]+(?:https?:)?\/\//i.test(html),
    'index.html must not reference remote scripts or stylesheets');

  const bundle = await readFile(resolve(assetRoot, 'generated/editor.bundle.js'), 'utf8');
  assert(bundle.includes('ObservantCodeMirror'), 'bundle does not expose the expected editor bridge');
  assert(bundle.includes('ObservantCodeMirrorProtocolVersion'),
    'bundle does not expose its protocol version marker');
  assert(!/^\s*(?:import|export)\s/m.test(bundle),
    'editor bundle must be a self-contained classic script without module imports or exports');
  assert(!/\bimport\s*\(/.test(bundle),
    'editor bundle must not lazy-load modules from the file origin');

  const mermaidRuntime = await readFile(
    resolve(assetRoot, 'generated/mermaid.runtime.js'),
    'utf8',
  );
  assert(mermaidRuntime.includes('ObservantMermaidRuntime'),
    'Mermaid runtime does not expose the expected local API marker');
  assert(!/^\s*(?:import|export)\s/m.test(mermaidRuntime),
    'Mermaid runtime must be a self-contained classic script');
  assert(!/\bimport\s*\(/.test(mermaidRuntime),
    'Mermaid runtime must not fetch secondary modules');
  const mermaidLicense = await readFile(
    resolve(assetRoot, 'generated/mermaid.LICENSE.txt'),
    'utf8',
  );
  assert(mermaidLicense.includes('MIT License'),
    'the bundled Mermaid MIT license notice is missing');

  return manifest;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    const manifest = await verifyAssets();
    console.log(`Verified ${Object.keys(manifest.assets).length} local assets for ${manifest.package.name}@${manifest.package.version} (protocol v${manifest.protocolVersion}).`);
  } catch (error) {
    console.error(`CodeMirror asset verification failed: ${error.message}`);
    process.exitCode = 1;
  }
}
