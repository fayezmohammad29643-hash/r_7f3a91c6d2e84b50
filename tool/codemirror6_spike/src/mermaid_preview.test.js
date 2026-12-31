import assert from 'node:assert/strict';
import test from 'node:test';

import {
  MERMAID_RENDER_LIMITS,
  renderMermaidPreview,
  sanitizeMermaidSvg,
  validateMermaidSource,
} from './mermaid_preview.js';

const accepted = 'flowchart TD\n  A[Source] --> B[Export]';

function element(name, attributes = {}, children = []) {
  return {
    nodeType: 1,
    localName: name,
    namespaceURI: 'http://www.w3.org/2000/svg',
    attributes: Object.entries(attributes).map(([key, value]) => ({ name: key, value })),
    childNodes: children,
    get textContent() {
      return this.childNodes.map(child =>
        child.nodeType === 3 ? child.nodeValue ?? '' : child.textContent ?? '',
      ).join('');
    },
    appendChild(child) { this.childNodes.push(child); },
    setAttribute(name, value) { this.attributes.push({ name, value }); },
  };
}

function textNode(value) {
  return { nodeType: 3, nodeValue: value };
}

function parserFor(root) {
  return class {
    parseFromString() {
      return {
        documentElement: root,
        getElementsByTagName() { return []; },
      };
    }
  };
}

function outputDocument() {
  return {
    createElementNS(namespaceURI, name) {
      return element(name, { xmlns: namespaceURI });
    },
    createTextNode: textNode,
  };
}

test('accepts only the evidence-backed flowchart TD source and preserves Unicode labels', () => {
  assert.deepEqual(validateMermaidSource(accepted), { ok: true, code: 'accepted' });
  assert.equal(validateMermaidSource('flowchart TD\n A[عربي 🙂] --> B[English]').ok, true);
  assert.equal(validateMermaidSource('flowchart LR\n A --> B').code, 'unsupported_diagram_type');
  assert.equal(validateMermaidSource('sequenceDiagram\n A->>B: hi').code, 'unsupported_diagram_type');
});

test('rejects empty, oversized, deeply populated and control-character source before Mermaid parsing', () => {
  assert.equal(validateMermaidSource('  ').code, 'empty_source');
  assert.equal(validateMermaidSource('flowchart TD\n' + 'x'.repeat(
    MERMAID_RENDER_LIMITS.sourceCodeUnits,
  )).code, 'source_too_large');
  assert.equal(validateMermaidSource('flowchart TD\n' + Array(302).fill('A --> B').join('\n')).code,
    'source_complexity_limit');
  assert.equal(validateMermaidSource('flowchart TD\nA[bad\u0000label] --> B').code,
    'control_character');
  assert.equal(validateMermaidSource('flowchart TD\n' + Array(202).fill('A --> B').join('\n')).code,
    'edge_limit');
});

test('rejects HTML, entity payloads, directives, links and interactive callbacks', () => {
  for (const payload of [
    'flowchart TD\n A[<img src=x onerror=alert(1)>] --> B',
    'flowchart TD\n A[&lt;script&gt;] --> B',
    'flowchart TD\n %%{init: {securityLevel: "loose"}}%%',
    'flowchart TD\n click A "javascript:alert(1)"',
    'flowchart TD\n A --> B\n linkStyle 0 stroke:red',
    'flowchart TD\n A[href="https://example.test"] --> B',
  ]) {
    assert.equal(validateMermaidSource(payload).ok, false, payload);
  }
});

test('rebuilds SVG through element and attribute allowlists, dropping active content', () => {
  const script = element('script', {}, [textNode('alert(1)')]);
  const foreign = element('foreignObject', {}, [element('div', {}, [textNode('unsafe')])]);
  const link = element('a', { href: 'https://evil.test' }, [element('text', {}, [textNode('link')])]);
  const path = element('path', {
    id: 'safe-path',
    d: 'M0 0 L10 10',
    onload: 'alert(1)',
    fill: 'url(https://evil.test/payload.svg#x)',
    style: 'background:url(https://evil.test/x)',
  });
  const root = element('svg', { viewBox: '0 0 10 10', onload: 'alert(1)' },
    [script, foreign, link, path]);
  const safe = sanitizeMermaidSvg('<svg/>', outputDocument(), parserFor(root));

  assert.equal(safe.localName, 'svg');
  assert.deepEqual(safe.childNodes.map(child => child.localName), ['path']);
  assert.deepEqual(safe.attributes.map(item => item.name), ['xmlns', 'viewBox']);
  assert.deepEqual(safe.childNodes[0].attributes.map(item => item.name), ['xmlns', 'id', 'd']);
});

test('rejects malformed or unavailable SVG sanitization instead of inserting renderer HTML', () => {
  assert.throws(() => sanitizeMermaidSvg('<svg/>', null, null), /svg_sanitization_unavailable/);
  const parser = class {
    parseFromString() {
      return {
        documentElement: element('html'),
        getElementsByTagName() { return []; },
      };
    }
  };
  assert.throws(() => sanitizeMermaidSvg('<html/>', outputDocument(), parser), /svg_parse_failed/);
});

test('renders only after source preflight and returns sanitized SVG nodes', async () => {
  const path = element('path', { d: 'M0 0 L1 1' });
  const root = element('svg', { viewBox: '0 0 1 1' }, [path]);
  const calls = [];
  const runtime = {
    async render(id, source) {
      calls.push({ id, source });
      return { svg: '<svg/>' };
    },
  };
  const rendered = await renderMermaidPreview({
    runtime,
    source: accepted,
    documentRef: outputDocument(),
    Parser: parserFor(root),
    id: 'observant-test',
  });
  assert.equal(rendered.localName, 'svg');
  assert.equal(calls.length, 1);
  assert.equal(calls[0].id, 'observant-test');
  assert.equal(calls[0].source, accepted);

  await assert.rejects(renderMermaidPreview({
    runtime,
    source: 'flowchart LR\n A --> B',
    documentRef: outputDocument(),
    Parser: parserFor(root),
  }), /unsupported_diagram_type/);
  assert.equal(calls.length, 1, 'rejected source must never reach Mermaid');
});

test('retains inert renderer styles but drops CSS at-rules and external resource rules', () => {
  const safeStyle = element('style', {}, [textNode('.node { fill: #fff; stroke: #222; }')]);
  const unsafeStyle = element('style', {}, [textNode('@import url(https://evil.test/x); .node{fill:red}')]);
  const escapedUrlStyle = element('style', {}, [
    textNode(String.raw`.node { fill: u\\72l(//evil.test/x); }`),
  ]);
  const root = element('svg', { viewBox: '0 0 10 10' }, [
    safeStyle, unsafeStyle, escapedUrlStyle,
  ]);
  const safe = sanitizeMermaidSvg('<svg/>', outputDocument(), parserFor(root));
  assert.equal(safe.childNodes.length, 1);
  assert.equal(safe.childNodes[0].localName, 'style');
  assert.equal(safe.childNodes[0].childNodes[0].nodeValue,
    '.node { fill: #fff; stroke: #222; }');
});

test('rejects oversized renderer SVG before parsing it', async () => {
  let parsed = false;
  const Parser = class {
    parseFromString() { parsed = true; return {}; }
  };
  assert.throws(() => sanitizeMermaidSvg(
    'x'.repeat(MERMAID_RENDER_LIMITS.svgCodeUnits + 1),
    outputDocument(),
    Parser,
  ), /svg_sanitization_unavailable/);
  assert.equal(parsed, false);
});

test('permits only same-SVG fragment references in presentation attributes and styles', () => {
  const style = element('style', {}, [
    textNode('.node { marker-end: url(#arrowhead); fill: #fff; }'),
  ]);
  const path = element('path', {
    d: 'M0 0 L10 10',
    fill: 'url(#safe-gradient)',
    stroke: 'url(https://evil.test/x)',
  });
  const root = element('svg', { viewBox: '0 0 10 10' }, [style, path]);
  const safe = sanitizeMermaidSvg('<svg/>', outputDocument(), parserFor(root));
  assert.equal(safe.childNodes.length, 2);
  assert.equal(safe.childNodes[0].localName, 'style');
  assert.equal(safe.childNodes[1].attributes.some(item =>
    item.name === 'fill' && item.value === 'url(#safe-gradient)'), true);
  assert.equal(safe.childNodes[1].attributes.some(item => item.name === 'stroke'), false);
});

test('rejects excessive SVG nesting before creating the unsafe subtree', () => {
  let nested = element('path', { d: 'M0 0 L1 1' });
  for (let depth = 0; depth < MERMAID_RENDER_LIMITS.svgDepth; depth += 1) {
    nested = element('g', {}, [nested]);
  }
  const root = element('svg', { viewBox: '0 0 1 1' }, [nested]);
  assert.throws(() => sanitizeMermaidSvg(
    '<svg/>',
    outputDocument(),
    parserFor(root),
  ), /svg_depth_limit/);
});
