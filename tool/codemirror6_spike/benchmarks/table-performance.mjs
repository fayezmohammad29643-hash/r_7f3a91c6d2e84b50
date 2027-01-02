import { performance } from 'node:perf_hooks';

import { EditorState } from '@codemirror/state';
import { ensureSyntaxTree } from '@codemirror/language';

import { observantMarkdownSupport } from '../src/markdown_language.js';
import { buildLivePreviewDecorations } from '../src/markdown_live_preview.js';
import { tableInsertColumnCommand } from '../src/table_structure.js';

const scenarios = [
  { name: 'small', rows: 6, columns: 4, visibleRows: 6 },
  { name: 'medium', rows: 100, columns: 12, visibleRows: 24 },
  { name: 'large', rows: 1000, columns: 24, visibleRows: 24 },
  { name: 'dense', rows: 250, columns: 48, visibleRows: 24 },
];
const samples = Number.parseInt(process.env.OBSERVANT_BENCH_SAMPLES ?? '9', 10);
if (!Number.isInteger(samples) || samples < 3 || samples > 100) {
  throw new Error('OBSERVANT_BENCH_SAMPLES must be between 3 and 100');
}

function fixture({ rows, columns }) {
  const header = Array.from({ length: columns }, (_, column) => ` H${column} `);
  const delimiter = Array.from({ length: columns }, (_, column) =>
    column % 3 === 0 ? ' :---: ' : column % 3 === 1 ? ' ---: ' : ' --- ',
  );
  const body = Array.from({ length: rows }, (_, row) =>
    '| ' + Array.from({ length: columns }, (_, column) =>
      `r${row}c${column}-عربي`,
    ).join(' | ') + ' |',
  );
  return ['|' + header.join('|') + '|', '|' + delimiter.join('|') + '|', ...body, '', 'outside'].join('\n');
}

function percentile(values, fraction) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.min(sorted.length - 1, Math.ceil(sorted.length * fraction) - 1)];
}

function summarize(values) {
  return {
    p50Ms: Number(percentile(values, 0.5).toFixed(3)),
    p95Ms: Number(percentile(values, 0.95).toFixed(3)),
    maxMs: Number(Math.max(...values).toFixed(3)),
  };
}

function stateFor(source, cursor = 0) {
  return EditorState.create({
    doc: source,
    selection: { anchor: cursor },
    extensions: [observantMarkdownSupport],
  });
}

const results = [];
for (const scenario of scenarios) {
  const source = fixture(scenario);
  const state = stateFor(source, source.length);
  const parseTimes = [];
  let parsed = null;
  for (let index = 0; index < samples + 2; index += 1) {
    const parseState = stateFor(source, state.selection.main.head);
    const start = performance.now();
    parsed = ensureSyntaxTree(parseState, parseState.doc.length, 5000);
    const elapsed = performance.now() - start;
    if (index >= 2) parseTimes.push(elapsed);
  }
  if (!parsed || parsed.length !== state.doc.length) {
    throw new Error(`Lezer did not fully parse the ${scenario.name} table fixture`);
  }
  const decorationTree = ensureSyntaxTree(state, state.doc.length, 5000);
  if (!decorationTree || decorationTree.length !== state.doc.length) {
    throw new Error(`Lezer decoration state is incomplete for ${scenario.name}`);
  }

  const middleRow = Math.max(2, Math.floor(scenario.rows / 2));
  const firstVisible = Math.max(1, middleRow - Math.floor(scenario.visibleRows / 2));
  const lastVisible = Math.min(state.doc.lines, firstVisible + scenario.visibleRows - 1);
  const visible = [{
    from: state.doc.line(firstVisible).from,
    to: state.doc.line(lastVisible).to,
  }];

  const decorationTimes = [];
  let decorationCount = 0;
  for (let index = 0; index < samples + 2; index += 1) {
    const start = performance.now();
    const decorations = buildLivePreviewDecorations(state, visible, decorationTree);
    const elapsed = performance.now() - start;
    let count = 0;
    decorations.between(0, state.doc.length, () => { count += 1; });
    if (index >= 2) {
      decorationTimes.push(elapsed);
      decorationCount = count;
    }
  }

  if (decorationCount === 0) {
    throw new Error(`No table decorations were built for the ${scenario.name} visible range`);
  }

  const structuralTimes = [];
  for (let index = 0; index < samples + 2; index += 1) {
    const editState = stateFor(source, source.indexOf('H1'));
    ensureSyntaxTree(editState, editState.doc.length, 5000);
    const view = {
      state: editState,
      dispatch(spec) { this.state = this.state.update(spec).state; },
    };
    const start = performance.now();
    const changed = tableInsertColumnCommand(view);
    const elapsed = performance.now() - start;
    if (!changed) throw new Error(`Structural edit failed for ${scenario.name} table`);
    if (index >= 2) structuralTimes.push(elapsed);
  }

  results.push({
    scenario: scenario.name,
    rows: scenario.rows,
    columns: scenario.columns,
    documentBytes: Buffer.byteLength(source),
    visibleRows: scenario.visibleRows,
    visibleSourceBytes: visible[0].to - visible[0].from,
    decorationCount,
    parse: summarize(parseTimes),
    decorationBuild: summarize(decorationTimes),
    structuralInsertColumn: summarize(structuralTimes),
  });
}

process.stdout.write(JSON.stringify({
  benchmark: 'observant-codemirror-gfm-table-performance',
  runtime: process.version,
  samplesPerMetric: samples,
  methodology: 'Node/Lezer deterministic microbenchmark; warm-up excluded; p50/p95/max reported; not a substitute for Android WebView device profiling.',
  results,
}, null, 2) + '\n');
