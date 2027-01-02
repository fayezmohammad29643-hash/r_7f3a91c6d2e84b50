import { syntaxTree } from '@codemirror/language';
import { Decoration, WidgetType } from '@codemirror/view';

import { ensureMermaidRuntime } from './mermaid_runtime_loader.js';
import { MermaidRenderCache, hashMermaidSource } from './mermaid_render_cache.js';
import { recordRenderDiagnostic } from './render_diagnostics.js';

const defaultMermaidRenderCache = new MermaidRenderCache();

export const MERMAID_RENDER_LIMITS = Object.freeze({
  sourceCodeUnits: 16_384,
  sourceLines: 300,
  lineCodeUnits: 1_000,
  edges: 200,
  svgCodeUnits: 1_000_000,
  svgElements: 8_000,
  svgDepth: 48,
});

const SVG_NS = 'http://www.w3.org/2000/svg';
let nextMermaidRenderId = 0;
const MERMAID_FALLBACK_CODES = new Set([
  'empty_source', 'source_too_large', 'control_character',
  'source_complexity_limit', 'unsupported_diagram_type', 'unsafe_source',
  'edge_limit', 'identity_unavailable', 'renderer_unavailable',
  'renderer_id_invalid', 'renderer_output_invalid', 'output_too_large',
  'cache_unavailable', 'scheduler_unavailable', 'render_failed',
  'svg_sanitization_unavailable', 'svg_parse_failed', 'svg_depth_limit',
  'svg_element_limit', 'svg_root_rejected',
]);
const MERMAID_FALLBACK_MESSAGES = Object.freeze({
  empty_source: 'The Mermaid source is empty.',
  source_too_large: 'The Mermaid source exceeds the supported size limit.',
  control_character: 'The Mermaid source contains unsupported control characters.',
  source_complexity_limit: 'The Mermaid diagram exceeds the supported complexity limit.',
  unsupported_diagram_type: 'This Mermaid diagram type is not supported.',
  unsafe_source: 'The Mermaid source contains unsupported or unsafe content.',
  edge_limit: 'The Mermaid diagram exceeds the supported edge limit.',
  identity_unavailable: 'The preview session could not be verified.',
  renderer_unavailable: 'The local Mermaid renderer is unavailable.',
  renderer_id_invalid: 'The Mermaid render request was rejected.',
  renderer_output_invalid: 'The Mermaid renderer returned an invalid result.',
  output_too_large: 'The Mermaid preview output exceeds the supported size limit.',
  cache_unavailable: 'The Mermaid preview cache is unavailable.',
  scheduler_unavailable: 'The Mermaid preview could not be scheduled.',
  render_failed: 'The Mermaid preview could not be rendered.',
  svg_sanitization_unavailable: 'The Mermaid SVG sanitizer is unavailable.',
  svg_parse_failed: 'The Mermaid SVG output could not be parsed safely.',
  svg_depth_limit: 'The Mermaid SVG output exceeds the supported nesting limit.',
  svg_element_limit: 'The Mermaid SVG output exceeds the supported element limit.',
  svg_root_rejected: 'The Mermaid SVG output was rejected by the safety policy.',
});

function mermaidDiagnosticStage(code, requestedStage) {
  if (requestedStage) return requestedStage;
  if (['empty_source', 'source_too_large', 'control_character',
    'source_complexity_limit', 'unsupported_diagram_type', 'unsafe_source',
    'edge_limit'].includes(code)) return 'preflight';
  if (code === 'identity_unavailable') return 'identity';
  if (code === 'cache_unavailable' || code === 'scheduler_unavailable') return 'cache';
  if (code === 'output_too_large') return 'output';
  if (code.startsWith('svg_')) return 'sanitize';
  return 'render';
}
const ALLOWED_ELEMENTS = new Set([
  'svg', 'g', 'path', 'rect', 'circle', 'ellipse', 'line', 'polygon',
  'polyline', 'text', 'tspan', 'title', 'desc', 'defs', 'marker',
  'pattern', 'linearGradient', 'radialGradient', 'stop', 'clipPath',
  'mask', 'style',
]);
const ALLOWED_ATTRIBUTES = new Set([
  'xmlns', 'viewBox', 'width', 'height', 'x', 'y', 'x1', 'x2', 'y1', 'y2',
  'cx', 'cy', 'r', 'rx', 'ry', 'd', 'points', 'transform', 'fill',
  'fill-rule', 'fill-opacity', 'stroke', 'stroke-width', 'stroke-linecap',
  'stroke-linejoin', 'stroke-dasharray', 'stroke-dashoffset', 'stroke-opacity',
  'opacity', 'font-size', 'font-family', 'font-weight', 'font-style',
  'text-anchor', 'dominant-baseline', 'alignment-baseline', 'class', 'id',
  'offset', 'stop-color', 'stop-opacity', 'markerWidth', 'markerHeight',
  'refX', 'refY', 'orient', 'markerUnits', 'preserveAspectRatio',
  'clip-path', 'mask', 'marker-start', 'marker-mid', 'marker-end',
]);
const SAFE_STYLE_PROPERTIES = new Set([
  'color', 'fill', 'fill-opacity', 'fill-rule', 'stroke', 'stroke-width',
  'stroke-linecap', 'stroke-linejoin', 'stroke-dasharray', 'stroke-dashoffset',
  'stroke-opacity', 'opacity', 'font-size', 'font-family', 'font-weight',
  'font-style', 'text-anchor', 'dominant-baseline', 'alignment-baseline',
  'letter-spacing', 'word-spacing',
]);
const FORBIDDEN_SOURCE = /(?:%%\s*\{|\b(?:click|href|callback|init|classDef|linkStyle)\b|javascript\s*:|data\s*:|https?\s*:|<\s*\/?[a-z!]|&(?:#|[a-z]{2,});)/i;

export function validateMermaidSource(source) {
  if (typeof source !== 'string' || source.trim().length === 0) {
    return { ok: false, code: 'empty_source' };
  }
  if (source.length > MERMAID_RENDER_LIMITS.sourceCodeUnits) {
    return { ok: false, code: 'source_too_large' };
  }
  if (/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(source)) {
    return { ok: false, code: 'control_character' };
  }
  const lines = source.split(/\r\n|\n|\r/);
  if (lines.length > MERMAID_RENDER_LIMITS.sourceLines ||
      lines.some(line => line.length > MERMAID_RENDER_LIMITS.lineCodeUnits)) {
    return { ok: false, code: 'source_complexity_limit' };
  }
  const first = lines.find(line => line.trim().length > 0)?.trim() ?? '';
  if (!/^flowchart\s+TD(?:\s|$)/i.test(first)) {
    return { ok: false, code: 'unsupported_diagram_type' };
  }
  if (FORBIDDEN_SOURCE.test(source)) {
    return { ok: false, code: 'unsafe_source' };
  }
  const edges = (source.match(/(?:-->|---|==>|-\.->|~~~)/g) ?? []).length;
  if (edges > MERMAID_RENDER_LIMITS.edges) {
    return { ok: false, code: 'edge_limit' };
  }
  return { ok: true, code: 'accepted' };
}

function safeStyleText(value) {
  if (typeof value !== 'string' || value.length > 32_000) return false;
  const withoutLocalReferences = value.replace(
    /url\(\s*#[A-Za-z_][A-Za-z0-9_.:-]{0,127}\s*\)/gi,
    '',
  );
  if (/[@<>\\]|expression\s*\(|javascript\s*:|data\s*:|url\s*\(|behavior\s*:|-moz-binding/i.test(withoutLocalReferences)) {
    return false;
  }
  return value.includes('{') && value.includes('}');
}

function safeStyleAttribute(value) {
  if (typeof value !== 'string' || value.length > 2_000 ||
      /url\s*\(|expression\s*\(|javascript\s*:|data\s*:/i.test(value)) return '';
  const accepted = [];
  for (const declaration of value.split(';')) {
    const separator = declaration.indexOf(':');
    if (separator <= 0) continue;
    const property = declaration.slice(0, separator).trim().toLowerCase();
    const content = declaration.slice(separator + 1).trim();
    if (SAFE_STYLE_PROPERTIES.has(property) &&
        content.length > 0 && content.length <= 256 &&
        !/[<>\\{}]/.test(content)) {
      accepted.push(property + ':' + content);
    }
  }
  return accepted.join(';');
}

function safeAttributeValue(name, value) {
  if (typeof value !== 'string' || value.length > 8_192 ||
      /[\u0000-\u001f\u007f]/.test(value) ||
      /javascript\s*:|data\s*:|https?\s*:/i.test(value)) return null;
  if (name === 'id') return /^[A-Za-z_][A-Za-z0-9_.:-]{0,127}$/.test(value) ? value : null;
  if (name === 'class') return /^[A-Za-z0-9 _-]{0,512}$/.test(value) ? value : null;
  if (name === 'd') return /^[0-9eE.,+\-\sMmLlHhVvCcSsQqTtAaZz]*$/.test(value) ? value : null;
  if (name === 'transform') return /^[A-Za-z0-9(),.+\-\s]*$/.test(value) ? value : null;
  if (['fill', 'stroke', 'clip-path', 'mask', 'marker-start', 'marker-mid', 'marker-end'].includes(name) &&
      /url\s*\(/i.test(value)) {
    return /^url\(#[A-Za-z_][A-Za-z0-9_.:-]{0,127}\)$/.test(value) ? value : null;
  }
  if (['width', 'height', 'x', 'y', 'x1', 'x2', 'y1', 'y2', 'cx', 'cy', 'r', 'rx', 'ry',
    'stroke-width', 'opacity', 'fill-opacity', 'stroke-opacity', 'font-size',
    'offset', 'stop-opacity', 'markerWidth', 'markerHeight', 'refX', 'refY'].includes(name)) {
    return /^[0-9.eE%+\-\s]+$/.test(value) ? value : null;
  }
  if (name === 'points') return /^[0-9.eE,+\-\s]*$/.test(value) ? value : null;
  return value;
}

/**
 * Rebuilds SVG using a strict element/attribute allowlist. It never assigns
 * renderer output to innerHTML and never imports foreignObject, links, images,
 * scripts, event handlers, or external resource references.
 */
export function sanitizeMermaidSvg(svg, documentRef = globalThis.document,
  Parser = globalThis.DOMParser) {
  if (typeof svg !== 'string' || svg.length === 0 ||
      svg.length > MERMAID_RENDER_LIMITS.svgCodeUnits ||
      !documentRef || typeof Parser !== 'function') {
    throw new Error('svg_sanitization_unavailable');
  }
  const parsed = new Parser().parseFromString(svg, 'image/svg+xml');
  const root = parsed?.documentElement;
  if (!root || root.localName !== 'svg' || root.namespaceURI !== SVG_NS ||
      parsed.getElementsByTagName('parsererror').length > 0) {
    throw new Error('svg_parse_failed');
  }

  let elementCount = 0;
  function copyNode(sourceNode, depth) {
    if (depth > MERMAID_RENDER_LIMITS.svgDepth) throw new Error('svg_depth_limit');
    if (sourceNode.nodeType === 3) {
      return documentRef.createTextNode(sourceNode.nodeValue ?? '');
    }
    if (sourceNode.nodeType !== 1) return null;
    const name = sourceNode.localName;
    if (!ALLOWED_ELEMENTS.has(name) || sourceNode.namespaceURI !== SVG_NS) return null;
    elementCount += 1;
    if (elementCount > MERMAID_RENDER_LIMITS.svgElements) throw new Error('svg_element_limit');
    if (name === 'style' && !safeStyleText(sourceNode.textContent ?? '')) return null;

    const target = documentRef.createElementNS(SVG_NS, name);
    for (const attribute of Array.from(sourceNode.attributes ?? [])) {
      const key = attribute.name;
      if (key.toLowerCase().startsWith('on') || key === 'style' ||
          !ALLOWED_ATTRIBUTES.has(key)) {
        if (key === 'style') {
          const cleaned = safeStyleAttribute(attribute.value);
          if (cleaned) target.setAttribute('style', cleaned);
        }
        continue;
      }
      const value = safeAttributeValue(key, attribute.value);
      if (value !== null) target.setAttribute(key, value);
    }
    for (const child of Array.from(sourceNode.childNodes ?? [])) {
      const safeChild = copyNode(child, depth + 1);
      if (safeChild) target.appendChild(safeChild);
    }
    return target;
  }

  const safeRoot = copyNode(root, 0);
  if (!safeRoot) throw new Error('svg_root_rejected');
  return safeRoot;
}

export async function renderMermaidPreview({
  runtime, source, documentRef = globalThis.document,
  Parser = globalThis.DOMParser, id = 'observant-mermaid-preview', theme = 'light',
}) {
  const validation = validateMermaidSource(source);
  if (!validation.ok) throw new Error(validation.code);
  if (!runtime || typeof runtime.render !== 'function') {
    throw new Error('renderer_unavailable');
  }
  if (!/^[A-Za-z][A-Za-z0-9_-]{0,63}$/.test(id)) {
    throw new Error('renderer_id_invalid');
  }
  const result = await runtime.render(id, source, theme);
  const svg = typeof result === 'string' ? result : result?.svg;
  if (typeof svg !== 'string') throw new Error('renderer_output_invalid');
  return sanitizeMermaidSvg(svg, documentRef, Parser);
}

function childNodes(node) {
  const result = [];
  for (let child = node.firstChild; child; child = child.nextSibling) result.push(child);
  return result;
}

function readFenceSource(state, node) {
  const rawSource = state.sliceDoc(node.from, node.to);
  const firstBreak = /\r\n|\n|\r/.exec(rawSource);
  if (!firstBreak) return null;
  const lastBreakPattern = /\r\n|\n|\r/g;
  let lastBreak = null;
  for (const match of rawSource.matchAll(lastBreakPattern)) lastBreak = match;
  if (!lastBreak || lastBreak.index <= firstBreak.index) return null;
  const closingLine = rawSource.slice(lastBreak.index + lastBreak[0].length);
  if (!/^[ \t]*(?:`{3,}|~{3,})[ \t]*$/.test(closingLine)) return null;
  const bodyOffset = firstBreak.index + firstBreak[0].length;
  const body = rawSource.slice(bodyOffset, lastBreak.index);
  return {
    rawSource,
    source: body,
    bodyFrom: node.from + bodyOffset,
  };
}

function isMermaidInfo(info) {
  return typeof info === 'string' &&
    info.trim().split(/\s+/, 1)[0].toLowerCase() === 'mermaid';
}

function intersectsSelection(node, selection) {
  return selection.empty
    ? selection.head >= node.from && selection.head <= node.to
    : selection.from < node.to && selection.to > node.from;
}

function validIdentity(value) {
  return value && typeof value === 'object' &&
    ['documentId', 'sessionId', 'blockIdentity'].every(key =>
      typeof value[key] === 'string' && value[key].length > 0 &&
      value[key].length <= 256 && !/[\x00-\x1f\x7f]/.test(value[key])) &&
    Number.isSafeInteger(value.revision) && value.revision >= 0 &&
    (value.theme === 'light' || value.theme === 'dark');
}

function stableBlockIdentity(state, targetNode, rawSource) {
  let occurrence = 0;
  const fingerprint = hashMermaidSource(rawSource);
  syntaxTree(state).iterate({
    from: 0, to: targetNode.from,
    enter(ref) {
      if (ref.name !== 'FencedCode') return;
      const node = ref.node;
      const info = childNodes(node).find(child => child.name === 'CodeInfo');
      if (!info || !isMermaidInfo(state.sliceDoc(info.from, info.to))) return false;
      const prior = readFenceSource(state, node);
      if (prior?.rawSource === rawSource) occurrence += 1;
      return false;
    },
  });
  return 'mermaid-' + fingerprint + '-' + occurrence.toString(36);
}

export class MermaidPreviewWidget extends WidgetType {
  constructor({ source, rawSource, bodyFrom, fenceFrom, fenceTo, blockIdentity,
    renderContext, getCurrentIdentity, renderCache = defaultMermaidRenderCache,
    loadRuntime = ensureMermaidRuntime }) {
    super();
    this.source = source;
    this.rawSource = rawSource;
    this.bodyFrom = bodyFrom;
    this.fenceFrom = fenceFrom;
    this.fenceTo = fenceTo;
    this.blockIdentity = blockIdentity;
    this.renderContext = renderContext ? { ...renderContext, blockIdentity } : null;
    this.getCurrentIdentity = getCurrentIdentity;
    this.renderCache = renderCache;
    this.loadRuntime = loadRuntime;
    this.pendingByDom = new WeakMap();
  }

  eq(other) {
    return other instanceof MermaidPreviewWidget &&
      other.source === this.source && other.rawSource === this.rawSource &&
      other.bodyFrom === this.bodyFrom && other.fenceFrom === this.fenceFrom &&
      other.fenceTo === this.fenceTo && other.blockIdentity === this.blockIdentity &&
      other.renderCache === this.renderCache && other.loadRuntime === this.loadRuntime &&
      other.renderContext?.documentId === this.renderContext?.documentId &&
      other.renderContext?.sessionId === this.renderContext?.sessionId &&
      other.renderContext?.revision === this.renderContext?.revision &&
      other.renderContext?.theme === this.renderContext?.theme;
  }

  toDOM(view) {
    const dom = document.createElement('div');
    dom.className = 'cm-observant-mermaid-widget';
    dom.tabIndex = 0;
    dom.textContent = this.rawSource;
    dom.setAttribute('data-observant-mermaid-state', 'loading');
    dom.setAttribute('aria-busy', 'true');
    dom.setAttribute('role', 'group');
    dom.setAttribute('aria-label', 'Mermaid diagram preview; activate to edit source');
    const revealSource = () => {
      view.dispatch({ selection: { anchor: this.bodyFrom }, scrollIntoView: true });
      view.focus();
    };
    dom.addEventListener('click', revealSource);
    dom.addEventListener('keydown', event => {
      if (event.key !== 'Enter' && event.key !== ' ') return;
      event.preventDefault(); event.stopPropagation(); revealSource();
    });
    dom.addEventListener('copy', event => {
      if (!event.clipboardData?.setData) return;
      event.clipboardData.setData('text/plain', this.rawSource);
      event.preventDefault();
    });

    const documentSnapshot = view.state.doc;
    const captured = this.renderContext;
    const isCurrent = resultIdentity => {
      if (view.state.doc !== documentSnapshot || dom.isConnected === false ||
          view.dom?.isConnected === false ||
          view.state.sliceDoc(this.fenceFrom, this.fenceTo) !== this.rawSource ||
          view.state.sliceDoc(this.bodyFrom, this.bodyFrom + this.source.length) !== this.source) {
        return false;
      }
      if (!validIdentity(captured) || !validIdentity(resultIdentity) ||
          typeof this.getCurrentIdentity !== 'function') return 'identity_unavailable';
      let current;
      try { current = this.getCurrentIdentity(); } catch { return 'identity_unavailable'; }
      if (!validIdentity(current)) return 'identity_unavailable';
      return current.documentId === captured.documentId &&
        current.sessionId === captured.sessionId && current.revision === captured.revision &&
        current.theme === captured.theme &&
        resultIdentity.documentId === captured.documentId &&
        resultIdentity.sessionId === captured.sessionId &&
        resultIdentity.revision === captured.revision &&
        resultIdentity.theme === captured.theme &&
        resultIdentity.blockIdentity === this.blockIdentity;
    };
    let fallbackRecorded = false;
    const fallback = (code, requestedStage) => {
      const safeCode = MERMAID_FALLBACK_CODES.has(code) ? code : 'render_failed';
      const stage = mermaidDiagnosticStage(safeCode, requestedStage);
      const message = MERMAID_FALLBACK_MESSAGES[safeCode] ?? MERMAID_FALLBACK_MESSAGES.render_failed;
      dom.textContent = this.rawSource;
      dom.setAttribute('data-observant-mermaid-state', 'fallback');
      dom.setAttribute('data-observant-mermaid-error', safeCode);
      dom.setAttribute('data-observant-mermaid-diagnostic-stage', stage);
      dom.setAttribute('data-observant-mermaid-error-message', message);
      dom.setAttribute('aria-busy', 'false');
      dom.setAttribute('aria-label', 'Diagram preview unavailable. ' + message +
        ' Original Markdown source follows.');
      dom.setAttribute('title', message + ' The original Mermaid source remains available for editing.');
      if (!fallbackRecorded) {
        fallbackRecorded = true;
        recordRenderDiagnostic({
          feature: 'mermaid',
          stage,
          code: safeCode,
          mode: 'fenced_block',
          sourceLength: this.source.length,
        });
      }
    };
    if (!validIdentity(captured) || typeof this.getCurrentIdentity !== 'function') {
      fallback('identity_unavailable');
      return dom;
    }
    const validation = validateMermaidSource(this.source);
    if (!validation.ok) {
      fallback(validation.code);
      return dom;
    }

    const customRender = this.loadRuntime === ensureMermaidRuntime ? undefined :
      async (source, theme) => {
        const runtime = await this.loadRuntime();
        const id = 'observant-mermaid-' + (++nextMermaidRenderId).toString(36);
        const result = await runtime.render(id, source, theme);
        const svg = typeof result === 'string' ? result : result?.svg;
        if (typeof svg !== 'string') throw new Error('renderer_output_invalid');
        return svg;
      };
    try {
      const cancel = this.renderCache.request({
        source: this.source, theme: captured.theme, identity: captured, render: customRender,
        onComplete: result => {
          const current = isCurrent(result?.identity);
          if (current === 'identity_unavailable') {
            fallback('identity_unavailable', 'identity');
            return;
          }
          if (!current) return;
          if (typeof result?.svg !== 'string') { fallback(result?.error); return; }
          try {
            const svg = sanitizeMermaidSvg(result.svg, dom.ownerDocument);
            const shadow = dom.attachShadow({ mode: 'open' });
            svg.style.display = 'block'; svg.style.maxWidth = '100%';
            svg.style.height = 'auto'; svg.style.marginInline = 'auto';
            shadow.appendChild(svg);
            dom.textContent = '';
            dom.setAttribute('data-observant-mermaid-state', 'rendered');
            dom.setAttribute('aria-busy', 'false');
          } catch (error) {
            fallback(error instanceof Error ? error.message : 'render_failed', 'sanitize');
          }
        },
      });
      if (typeof cancel === 'function') this.pendingByDom.set(dom, cancel);
    } catch { fallback('cache_unavailable'); }
    return dom;
  }

  destroy(dom) {
    try { this.pendingByDom.get(dom)?.(); } catch {
      // Widget teardown must not escape into CodeMirror's view lifecycle.
    }
    this.pendingByDom.delete(dom);
  }
}

export function buildMermaidPreviewDecorations(state, visibleRanges, {
  loadRuntime = ensureMermaidRuntime,
  getRenderContext = () => globalThis.ObservantMermaidRenderContext?.() ?? null,
  renderCache = defaultMermaidRenderCache,
} = {}) {
  const decorations = [];
  const seenFences = new Set();
  const tree = syntaxTreeForMermaid(state);
  if (!tree) return Decoration.none;
  let context = null;
  try { context = getRenderContext?.() ?? null; } catch { /* fail closed */ }
  for (const range of visibleRanges) {
    tree.iterate({
      from: range.from, to: range.to,
      enter(nodeRef) {
        if (nodeRef.name !== 'FencedCode') return;
        const node = nodeRef.node;
        if (node.to <= range.from || node.from >= range.to ||
            intersectsSelection(node, state.selection.main)) return false;
        const fenceKey = node.from + ':' + node.to;
        if (seenFences.has(fenceKey)) return false;
        seenFences.add(fenceKey);
        const info = childNodes(node).find(child => child.name === 'CodeInfo');
        if (!info || !isMermaidInfo(state.sliceDoc(info.from, info.to))) return false;
        const fence = readFenceSource(state, node);
        if (!fence) return false;
        const blockIdentity = stableBlockIdentity(state, node, fence.rawSource);
        const widget = new MermaidPreviewWidget({
          ...fence, fenceFrom: node.from, fenceTo: node.to, blockIdentity,
          renderContext: context, getCurrentIdentity: getRenderContext, renderCache, loadRuntime,
        });
        decorations.push(Decoration.replace({ widget, block: true }).range(node.from, node.to));
        return false;
      },
    });
  }
  return decorations.length ? Decoration.set(decorations, true) : Decoration.none;
}

function syntaxTreeForMermaid(state) {
  return syntaxTree(state);
}
