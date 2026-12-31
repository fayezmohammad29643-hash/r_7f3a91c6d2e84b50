import mermaid from 'mermaid';
import { MERMAID_RUNTIME_VERSION } from './mermaid_runtime_version.js';

// Mermaid must never auto-scan or render arbitrary DOM content. P14.3 will
// supply the final rendering policy; this runtime only exposes the local API.
mermaid.initialize({ startOnLoad: false });

window.ObservantMermaidRuntime = Object.freeze({
  version: MERMAID_RUNTIME_VERSION,
  render: mermaid.render.bind(mermaid),
});
