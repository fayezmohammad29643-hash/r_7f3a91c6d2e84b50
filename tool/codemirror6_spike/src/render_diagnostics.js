const MAX_RENDER_DIAGNOSTICS = 40;
const VALID_FEATURES = new Set(['math', 'mermaid']);
const VALID_STAGES = new Set([
  'preflight', 'identity', 'render', 'sanitize', 'cache', 'output',
]);
const VALID_MODES = Object.freeze({
  math: new Set(['inline', 'display', 'unknown']),
  mermaid: new Set(['fenced_block', 'unknown']),
});
const VALID_CODES = Object.freeze({
  math: new Set([
    'source_too_large', 'render_failed', 'output_too_large',
    'cache_unavailable', 'identity_unavailable',
  ]),
  mermaid: new Set([
    'empty_source', 'source_too_large', 'control_character',
    'source_complexity_limit', 'unsupported_diagram_type', 'unsafe_source',
    'edge_limit', 'identity_unavailable', 'renderer_unavailable',
    'renderer_id_invalid', 'renderer_output_invalid', 'output_too_large',
    'cache_unavailable', 'scheduler_unavailable', 'render_failed',
    'svg_sanitization_unavailable', 'svg_parse_failed', 'svg_depth_limit',
    'svg_element_limit', 'svg_root_rejected',
  ]),
});
const diagnostics = [];

/**
 * Append only allow-listed, bounded renderer metadata. Source text,
 * document/session IDs, exception messages and stacks are never retained.
 */
export function recordRenderDiagnostic(input) {
  if (!input || typeof input !== 'object' ||
      !VALID_FEATURES.has(input.feature)) return null;

  const feature = input.feature;
  const code = VALID_CODES[feature].has(input.code) ? input.code : 'render_failed';
  const stage = VALID_STAGES.has(input.stage) ? input.stage : 'render';
  const mode = VALID_MODES[feature].has(input.mode) ? input.mode : 'unknown';
  const sourceLength = Number.isSafeInteger(input.sourceLength) &&
    input.sourceLength >= 0 && input.sourceLength <= 1_000_000
    ? input.sourceLength
    : 0;
  const record = Object.freeze({ feature, stage, code, mode, sourceLength });
  diagnostics.push(record);
  if (diagnostics.length > MAX_RENDER_DIAGNOSTICS) diagnostics.shift();
  return { ...record };
}

/** Return copies only; callers cannot mutate the internal diagnostic ring. */
export function readRenderDiagnostics({ feature } = {}) {
  const selected = feature === undefined
    ? diagnostics
    : diagnostics.filter(item => item.feature === feature);
  return selected.map(item => ({ ...item }));
}

/** Test-only reset hook; it never touches renderer caches or editor state. */
export function clearRenderDiagnostics(feature) {
  if (feature === undefined) {
    diagnostics.length = 0;
    return;
  }
  for (let index = diagnostics.length - 1; index >= 0; index -= 1) {
    if (diagnostics[index].feature === feature) diagnostics.splice(index, 1);
  }
}
