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
      formats: ['iife'],
      fileName: () => 'editor.bundle.js',
      cssFileName: 'editor',
    },
    rollupOptions: {
      output: {
        inlineDynamicImports: true,
      },
    },
  },
});
