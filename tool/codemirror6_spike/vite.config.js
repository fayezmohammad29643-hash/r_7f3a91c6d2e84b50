import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vite';

const outputDirectory = fileURLToPath(
  new URL('../../assets/notes_editor/codemirror6/generated/', import.meta.url),
);

export default defineConfig({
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
