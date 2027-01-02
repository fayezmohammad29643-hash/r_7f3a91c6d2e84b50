import mermaid from 'mermaid';
import { MERMAID_RUNTIME_VERSION } from './mermaid_runtime_version.js';

// Keep rendering deterministic and fail closed. Mermaid's strict security
// level disables interactive callbacks and sanitizes generated SVG; Observant
// additionally rebuilds the SVG through its own element/attribute allowlist.
mermaid.initialize({
  startOnLoad: false,
  theme: 'default',
  securityLevel: 'strict',
  htmlLabels: false,
  suppressErrorRendering: true,
  maxTextSize: 16_384,
  maxEdges: 200,
  flowchart: {
    htmlLabels: false,
    curve: 'linear',
  },
});

let activeTheme = 'light';
async function renderMermaid(id, source, theme = 'light') {
  const next = theme === 'dark' ? 'dark' : 'default';
  const current = activeTheme === 'dark' ? 'dark' : 'default';
  if (next !== current) {
    mermaid.initialize({ startOnLoad: false, theme: next, securityLevel: 'strict',
      htmlLabels: false, suppressErrorRendering: true, maxTextSize: 16384, maxEdges: 200,
      flowchart: { htmlLabels: false, curve: 'linear' } });
    activeTheme = theme === 'dark' ? 'dark' : 'light';
  }
  return mermaid.render(id, source);
}
window.ObservantMermaidRuntime = Object.freeze({ version: MERMAID_RUNTIME_VERSION, render: renderMermaid });
