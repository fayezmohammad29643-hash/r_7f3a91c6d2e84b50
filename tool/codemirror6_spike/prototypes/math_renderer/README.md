# Isolated Math Renderer Prototype

KaTeX 0.19.4 is evaluated independently from CodeMirror and production Flutter assets.

From `tool/codemirror6_spike` run `npm ci --no-audit --no-fund`, `npm run build:math-prototype`, then open `.generated/math_renderer/index.html` from a local static server. Run tests with `node --test prototypes/math_renderer/renderer.test.js`.

The prototype has no Markdown parser, document state, persistence, CodeMirror import, production asset copy, or runtime network access. KaTeX is configured with `trust:false`, bounded expansion/size, HTML+MathML output, and inert text fallback. Device performance and TalkBack acceptance remain pending.
