import mermaid from 'mermaid';
import { MERMAID_RUNTIME_VERSION } from './mermaid_runtime_version.js';

// Keep rendering deterministic and fail closed. Mermaid's strict security
// level disables interactive callbacks and sanitizes generated SVG; Observant
// additionally rebuilds the SVG through its own element/attribute allowlist.
mermaid.initialize({
  startOnLoad: false,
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

window.ObservantMermaidRuntime = Object.freeze({
  version: MERMAID_RUNTIME_VERSION,
  render: mermaid.render.bind(mermaid),
});
