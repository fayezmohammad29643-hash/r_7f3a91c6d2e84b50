import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'vite';
const root = dirname(fileURLToPath(import.meta.url));
await build({configFile:false,root:resolve(root,'prototypes/math_renderer'),base:'./',build:{outDir:resolve(root,'.generated/math_renderer'),emptyOutDir:true,assetsInlineLimit:0,rollupOptions:{output:{entryFileNames:'assets/math-renderer.js',chunkFileNames:'assets/[name]-[hash].js',assetFileNames:'assets/[name]-[hash][extname]'}}}});
console.log('Built isolated KaTeX prototype outside production assets.');
