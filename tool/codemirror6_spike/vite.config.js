import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vite';

const calloutsValue = process.env.OBSERVANT_ENABLE_CALLOUTS;
if (calloutsValue !== undefined && calloutsValue !== 'true' && calloutsValue !== 'false') {
  throw new Error('OBSERVANT_ENABLE_CALLOUTS must be true or false');
}
const calloutsEnabled = calloutsValue !== 'false';

const outputDirectory = fileURLToPath(
  new URL('../../assets/notes_editor/codemirror6/generated/', import.meta.url),
);

export default defineConfig({
  define: {
    __OBSERVANT_CALLOUTS_ENABLED__: JSON.stringify(calloutsEnabled),
    __OBSERVANT_BUILD_FINGERPRINT__: JSON.stringify(
      process.env.OBSERVANT_BUILD_FINGERPRINT ?? 'unfingerprinted-development-build',
    ),
  },
  build: {
    outDir: outputDirectory,
    emptyOutDir: true,
    // Embed KaTeX WOFF2 fonts into the one allowlisted local stylesheet.
    assetsInlineLimit: 1024 * 1024,
    lib: {
      entry: fileURLToPath(new URL('./src/main.js', import.meta.url)),
      name: 'ObservantCodeMirror',
      formats: ['iife'],
      fileName: () => 'editor.bundle.js',
      cssFileName: 'editor',
    },
  },
});
