import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vite';

const calloutsValue = process.env.OBSERVANT_ENABLE_CALLOUTS;
if (calloutsValue !== undefined && calloutsValue !== 'true' && calloutsValue !== 'false') {
  throw new Error('OBSERVANT_ENABLE_CALLOUTS must be true or false');
}
const calloutsEnabled = calloutsValue !== 'false';
const mathValue = process.env.OBSERVANT_ENABLE_MATH;
if (mathValue !== undefined && mathValue !== 'true' && mathValue !== 'false') {
  throw new Error('OBSERVANT_ENABLE_MATH must be true or false');
}
const mathEnabled = mathValue !== 'false';
const mermaidValue = process.env.OBSERVANT_ENABLE_MERMAID;
if (mermaidValue !== undefined && mermaidValue !== 'true' && mermaidValue !== 'false') {
  throw new Error('OBSERVANT_ENABLE_MERMAID must be true or false');
}
const mermaidEnabled = mermaidValue !== 'false';
const mermaidQaValue = process.env.OBSERVANT_ENABLE_MERMAID_QA;
if (mermaidQaValue !== undefined &&
    mermaidQaValue !== 'true' && mermaidQaValue !== 'false') {
  throw new Error('OBSERVANT_ENABLE_MERMAID_QA must be true or false');
}
const mermaidQaEnabled = mermaidQaValue === 'true';

const outputDirectory = fileURLToPath(
  new URL('../../assets/notes_editor/codemirror6/generated/', import.meta.url),
);

export default defineConfig({
  define: {
    __OBSERVANT_CALLOUTS_ENABLED__: JSON.stringify(calloutsEnabled),
    __OBSERVANT_MATH_ENABLED__: JSON.stringify(mathEnabled),
    __OBSERVANT_MERMAID_ENABLED__: JSON.stringify(mermaidEnabled),
    __OBSERVANT_MERMAID_QA__: JSON.stringify(mermaidQaEnabled),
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
