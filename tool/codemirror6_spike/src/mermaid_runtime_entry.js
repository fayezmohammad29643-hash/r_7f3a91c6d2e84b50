import mermaid from 'mermaid';
import packageMetadata from '../package.json';

// Mermaid must never auto-scan or render arbitrary DOM content. P14.3 will
// supply the final rendering policy; this runtime only exposes the local API.
mermaid.initialize({ startOnLoad: false });

window.ObservantMermaidRuntime = Object.freeze({
  version: packageMetadata.dependencies.mermaid,
  render: mermaid.render.bind(mermaid),
});
