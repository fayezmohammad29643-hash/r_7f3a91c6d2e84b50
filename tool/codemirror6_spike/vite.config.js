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
  },
  build: {
    outDir: outputDirectory,
    emptyOutDir: true,
    lib: {
      entry: fileURLToPath(new URL('./src/main.js', import.meta.url)),
      name: 'ObservantCodeMirror',
      formats: ['es'],
      fileName: () => 'editor.bundle.js',
      cssFileName: 'editor',
    },
    rollupOptions: {
      output: {
        // Keep the Dart mode out of the initial editor download. The path is
        // fixed so the native WebView allowlist can remain exact.
        chunkFileNames: 'chunks/[name].js',
        manualChunks(id) {
          if (id.includes('/node_modules/@codemirror/legacy-modes/mode/clike')) {
            return 'dart-language';
          }
        },
      },
    },
  },
});
