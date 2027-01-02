import { redo, undo } from '@codemirror/commands';
import { ensureSyntaxTree, syntaxTree } from '@codemirror/language';
import { Compartment, EditorState, Transaction } from '@codemirror/state';
import { EditorView } from '@codemirror/view';
import { automaticLineDirection } from './bidi.js';
import { mapTableCellPointerToSource, tableInsertRowCommand, tableNextCellCommand, tablePreviousCellCommand } from './table_editing.js';
import './style.css';
import 'katex/dist/katex.min.css';
import packageMetadata from '../package.json';
import { ensureSingletonRuntime } from './runtime_singleton.js';
import {
  TABLE_STRUCTURE_COMMANDS,
  createCoreEditorExtensions,
  createReadOnlyExtensions,
  readOnlyCompartment,
  livePreviewWithoutCalloutsExtension,
  readEditorExtensionExceptions,
} from './core_editor.js';
import {
  attachSingleEditorView,
  createEditorStateFromDocument,
} from './single_editor_view.js';
import { sha256Utf8 } from './snapshot_checksum.js';
import { createInitializedMessage } from './initialized_message.js';
import { summarizeDeviceProbes, summarizeSamples } from './table_performance_metrics.js';
import {
  buildLivePreviewDecorations,
  livePreviewExtension,
  readFoldingEffectDiagnostics,
} from './markdown_live_preview.js';
import { readRenderDiagnostics } from './render_diagnostics.js';
import {
  applyExternalDocumentReplacement,
  createDocumentChangeBatch,
  createDocumentChangeFilter,
  measureDocumentUtf8Bytes,
  getDocumentChangeFailureCode,
} from './transaction_flow.js';
import { RevisionChangeOutbox } from './change_outbox.js';
import { createSelectionMessage } from './selection_bridge.js';
import { createAttachmentBridge } from './attachment_bridge.js';
import { applyToolbarCommand } from './toolbar_commands.js';
import { buildReplaceAllChanges, buildReplaceNextChange, findNextMatch } from './find_replace.js';
import {
  compositionGuardResult,
  createImeCompositionExtension,
  ImeCompositionFence,
} from './ime_composition.js';
import {
  createPresentationExtensions,
  DEFAULT_PRESENTATION,
  normalizePresentation,
} from './presentation.js';

const protocolVersion = packageMetadata.observantProtocolVersion;
// Independent Callout switch; does not control whether CodeMirror is mounted.
const CALLOUTS_ENABLED = __OBSERVANT_CALLOUTS_ENABLED__;
const MATH_ENABLED = __OBSERVANT_MATH_ENABLED__;
const MERMAID_ENABLED = __OBSERVANT_MERMAID_ENABLED__;
window.ObservantCodeMirrorMermaidEnabled = MERMAID_ENABLED;
window.ObservantCodeMirrorProtocolVersion = protocolVersion;
window.ObservantCodeMirrorBuildFingerprint = __OBSERVANT_BUILD_FINGERPRINT__;
let editorId = null;
let documentId = null;
let sessionId = null;
let revision = 0;
let documentUtf8ByteLength = 0;
let trackedDocument = null;
let suppressOutboundChanges = false;
let view = null;
let editorFontSize = 16;
let activePresentation = DEFAULT_PRESENTATION;
let editorReadOnly = false;
let compositionSequence = 0;
let selectionSequence = 0;
const presentationCompartment = new Compartment();
let editorResizeObserver = null;
let resizeFrame = null;
window.ObservantMermaidRenderContext = () => ({ documentId, sessionId, revision, theme: activePresentation.brightness });

function isValidIdentity(value) {
  return typeof value === 'string' &&
    value.length > 0 &&
    value.length <= 256 &&
    !/[\x00-\x1f\x7f]/.test(value);
}

function serializeBridgeMessage(message) {
  return JSON.stringify({
    protocolVersion,
    editorId,
    ...message,
  });
}

function postSerialized(serialized) {
  const channel = window.ObservantBridge;
  if (!channel || typeof channel.postMessage !== 'function') return false;
  channel.postMessage(serialized);
  return true;
}

function post(message) {
  try {
    return postSerialized(serializeBridgeMessage(message));
  } catch {
    return false;
  }
}

function postInitializationError(code, stage, error = null) {
  post({
    type: 'error',
    code,
    diagnosticStage: stage,
    ...(error ? {
      exceptionType: String(error.name || 'Error').slice(0, 80),
      exceptionStack: String(error.stack || `${error.name || 'Error'}: ${error.message || error}`).slice(0, 6000),
    } : {}),
  });
}

const attachmentBridge = createAttachmentBridge({
  post,
  getIdentity: () => ({ editorId, documentId, sessionId }),
  getRevision: () => revision,
  dispatch: detail => window.dispatchEvent(
    new CustomEvent('observant:attachment-resolved', { detail }),
  ),
});

function postCompositionState(composing) {
  if (!view || !editorId || !documentId || !sessionId) return;
  if (compositionSequence >= Number.MAX_SAFE_INTEGER) {
    post({ type: 'error', code: 'protocol_mismatch' });
    return;
  }
  compositionSequence += 1;
  post({
    type: 'composition',
    documentId,
    sessionId,
    revision,
    compositionSequence,
    composing,
  });
}

const compositionFence = new ImeCompositionFence({
  onChange: postCompositionState,
  setTimer: (callback, delay) => window.setTimeout(callback, delay),
  clearTimer: timer => window.clearTimeout(timer),
});

function compositionBlockReason() {
  return compositionGuardResult(compositionFence, view);
}

function createChangeOutbox() {
  return new RevisionChangeOutbox({
    measureBytes: message =>
      new TextEncoder().encode(serializeBridgeMessage(message)).length,
    send: message => post(message),
    onOverflow: detail => post({
      type: 'outboxOverflow',
      sequence: detail.sequence,
      observedRevision: detail.observedRevision,
      acknowledgedRevision: detail.acknowledgedRevision,
      queueDepth: detail.queueDepth,
      queuedBytes: detail.queuedBytes,
      pendingBatches: detail.pendingBatches,
      pendingBytes: detail.pendingBytes,
      inFlight: detail.inFlight,
      lastAckLatencyMs: detail.lastAckLatencyMs,
      queueAgeMs: detail.queueAgeMs,
      inFlightAgeMs: detail.inFlightAgeMs,
      lastSentRevision: detail.lastSentRevision,
      reason: detail.reason,
      failureStage: detail.failureStage,
      failureCode: detail.failureCode,
      documentId,
      sessionId,
    }),
  });
}

let changeOutbox = createChangeOutbox();

function readRuntimeDiagnostics() {
  const memory = performance.memory;
  return {
    jsHeapUsedBytes: memory && Number.isFinite(memory.usedJSHeapSize)
      ? Math.round(memory.usedJSHeapSize)
      : null,
    jsHeapTotalBytes: memory && Number.isFinite(memory.totalJSHeapSize)
      ? Math.round(memory.totalJSHeapSize)
      : null,
    jsHeapMeasurementSupported: Boolean(memory &&
      Number.isFinite(memory.usedJSHeapSize) &&
      Number.isFinite(memory.totalJSHeapSize)),
    jsHeapMeasurement: 'Point-in-time performance.memory sample; no forced GC or retained-size attribution.',
  };
}

function waitForAnimationFrame() {
  return new Promise(resolve => window.requestAnimationFrame(resolve));
}

function visibleTableForCurrentViewport() {
  if (!view) return null;
  const tree = syntaxTree(view.state);
  for (const range of view.visibleRanges) {
    for (
      let node = tree.resolveInner(range.from, 1);
      node;
      node = node.parent
    ) {
      if (node.name === 'Table') return node;
    }
  }
  return null;
}

/**
 * Device-side QA probe. It toggles only the selection between a visible table
 * and the adjacent source region, measuring actual WebView frame latency,
 * forced layout reads, DOM mutations and heap where the engine exposes it.
 * The original selection and bridge silence are restored in all cases.
 */
async function runTablePerformanceProbe() {
  if (!view || typeof MutationObserver !== 'function') {
    return { supported: false, reason: 'editor_or_mutation_observer_unavailable' };
  }
  if (compositionBlockReason() === 'composition_active') {
    return { supported: false, reason: 'composition_active' };
  }

  const table = visibleTableForCurrentViewport();
  if (!table) return { supported: false, reason: 'no_table_in_visible_ranges' };

  const originalSelection = view.state.selection.main;
  const originalSuppress = suppressOutboundChanges;
  const inside = Math.min(table.to, table.from + 1);
  let outside = null;
  if (table.to < view.state.doc.length) outside = table.to + 1;
  else if (table.from > 0) outside = table.from - 1;
  if (outside === null) {
    return { supported: false, reason: 'table_covers_entire_document' };
  }
  let mutationCount = 0;
  let mutationRecords = 0;
  const observer = new MutationObserver(records => {
    mutationRecords += records.length;
    mutationCount += records.reduce((sum, record) =>
      sum + record.addedNodes.length + record.removedNodes.length, 0);
  });
  observer.observe(view.dom, {
    subtree: true,
    childList: true,
    attributes: true,
    characterData: true,
  });

  const measureSelectionFrame = async position => {
    const start = performance.now();
    view.dispatch({ selection: { anchor: position, head: position } });
    await waitForAnimationFrame();
    const frameMs = performance.now() - start;
    const records = observer.takeRecords();
    mutationRecords += records.length;
    mutationCount += records.reduce((sum, record) =>
      sum + record.addedNodes.length + record.removedNodes.length, 0);
    const layoutStart = performance.now();
    const editorRect = view.dom.getBoundingClientRect();
    const contentRect = view.contentDOM.getBoundingClientRect();
    const layoutReadMs = performance.now() - layoutStart;
    return {
      frameMs: Number(frameMs.toFixed(3)),
      layoutReadMs: Number(layoutReadMs.toFixed(3)),
      editorWidth: Math.round(editorRect.width),
      contentHeight: Math.round(contentRect.height),
      mutationRecords,
      mutatedNodes: mutationCount,
    };
  };

  suppressOutboundChanges = true;
  try {
    const preview = await measureSelectionFrame(outside);
    mutationRecords = 0;
    mutationCount = 0;
    const tableEdit = await measureSelectionFrame(inside);
    const domNodeCount = view.dom.querySelectorAll('*').length;
    return {
      supported: true,
      documentBytes: documentUtf8ByteLength,
      tableSourceBytes: table.to - table.from,
      visibleRangeBytes: view.visibleRanges.reduce(
        (sum, range) => sum + range.to - range.from, 0,
      ),
      visibleRangeCount: view.visibleRanges.length,
      domNodeCount,
      preview,
      tableEdit,
      ...readRuntimeDiagnostics(),
      note: 'Frame timings and DOM mutations are measured in the active WebView; repeat on the same physical device and fixture for p50/p95.',
    };
  } finally {
    view.dispatch({
      selection: {
        anchor: originalSelection.anchor,
        head: originalSelection.head,
      },
    });
    await waitForAnimationFrame();
    observer.disconnect();
    suppressOutboundChanges = originalSuppress;
  }
}

/**
 * Exercises real CodeMirror history transactions against the isolated QA
 * fixture. Every edit is undone before the next iteration.
 */
async function runTableEditHistoryProbe(iterations = 30) {
  if (!view || editorReadOnly) return { supported: false, reason: 'editor_unavailable_or_read_only' };
  if (compositionBlockReason() === 'composition_active') return { supported: false, reason: 'composition_active' };
  if (!Number.isSafeInteger(iterations) || iterations < 1 || iterations > 200) {
    return { supported: false, reason: 'invalid_iteration_count' };
  }
  const baseline = view.state.doc.toString();
  const originalSelection = view.state.selection.main;
  const originalSuppress = suppressOutboundChanges;
  const samplesMs = [];
  const failures = [];
  suppressOutboundChanges = true;
  try {
    for (let index = 0; index < iterations; index += 1) {
      const marker = `\n<!-- observant-stress-${index} -->`;
      const startedAt = performance.now();
      view.dispatch({ changes: { from: view.state.doc.length, insert: marker } });
      const inserted = view.state.doc.toString() === baseline + marker;
      const undoApplied = undo(view);
      const undone = view.state.doc.toString() === baseline;
      const redoApplied = redo(view);
      const redone = view.state.doc.toString() === baseline + marker;
      const finalUndoApplied = undo(view);
      const restored = view.state.doc.toString() === baseline;
      if (!inserted || !undoApplied || !undone || !redoApplied || !redone ||
          !finalUndoApplied || !restored) {
        failures.push(index);
        if (view.state.doc.toString() !== baseline) {
          view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: baseline } });
        }
      }
      samplesMs.push(Number((performance.now() - startedAt).toFixed(3)));
      if ((index + 1) % 5 === 0) await waitForAnimationFrame();
    }
    return {
      supported: true,
      iterations,
      failures,
      passed: failures.length === 0 && view.state.doc.toString() === baseline,
      documentRestored: view.state.doc.toString() === baseline,
      documentBytes: measureDocumentUtf8Bytes(view.state.doc.toString()),
      samplesMs,
    };
  } finally {
    if (view.state.doc.toString() !== baseline) {
      view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: baseline } });
    }
    trackedDocument = view.state.doc;
    documentUtf8ByteLength = measureDocumentUtf8Bytes(baseline);
    view.dispatch({
      selection: {
        anchor: Math.min(originalSelection.anchor, view.state.doc.length),
        head: Math.min(originalSelection.head, view.state.doc.length),
      },
    });
    await waitForAnimationFrame();
    suppressOutboundChanges = originalSuppress;
  }
}

async function runTableStressSuite(iterations = 30) {
  const count = Number.isSafeInteger(iterations) ? Math.max(1, Math.min(100, iterations)) : 30;
  try {
    const editProbe = await runTableEditHistoryProbe(count);
    const tableProbes = [];
    for (let index = 0; index < count; index += 1) {
      tableProbes.push(await runTablePerformanceProbe());
      if ((index + 1) % 5 === 0) await waitForAnimationFrame();
    }
    const report = {
      supported: editProbe.supported && tableProbes.every(item => item.supported),
      iterationCount: count,
      editProbe,
      tableProbes,
      runtime: readRuntimeDiagnostics(),
    };
    post({ type: 'stressReport', report });
    return report;
  } catch (error) {
    const report = { supported: false, error: error instanceof Error ? error.name : 'stress_suite_failed' };
    post({ type: 'stressReport', report });
    return report;
  }
}


function collectTableStructure(state) {
  const tree = ensureSyntaxTree(state, state.doc.length, 3000) ?? syntaxTree(state);
  const tables = [];
  const visit = node => {
    if (node.name === 'Table') {
      let rowCount = 0;
      for (let child = node.firstChild; child; child = child.nextSibling) {
        if (child.name === 'TableHeader' || child.name === 'TableRow') rowCount += 1;
      }
      tables.push({ from: node.from, to: node.to, rowCount });
    }
    for (let child = node.firstChild; child; child = child.nextSibling) visit(child);
  };
  visit(tree.topNode);
  return tables;
}

function countTableDecorationSet(state, decorationSet) {
  const counts = { total: 0, rows: 0, cells: 0, headers: 0, delimiters: 0 };
  if (!decorationSet || typeof decorationSet.between !== 'function') {
    return { ...counts, available: false };
  }
  decorationSet.between(0, state.doc.length, (_from, _to, decoration) => {
    counts.total += 1;
    const classes = String(decoration.spec.class ?? '').split(/\s+/);
    if (classes.includes('cm-observant-table-row')) counts.rows += 1;
    if (classes.includes('cm-observant-table-cell')) counts.cells += 1;
    if (classes.includes('cm-observant-table-header')) counts.headers += 1;
    if (classes.includes('cm-observant-table-delimiter')) counts.delimiters += 1;
  });
  return { ...counts, available: true };
}

function inspectTableSyntaxTree(tree, expectedTable) {
  const result = {
    available: Boolean(tree),
    treeLength: tree?.length ?? null,
    tableFound: false,
    tableRows: 0,
    rowNodes: [],
    directChildren: [],
  };
  if (!tree?.topNode) return result;
  const visit = node => {
    if (node.name === 'Table' &&
        node.from === expectedTable.from &&
        node.to === expectedTable.to) {
      result.tableFound = true;
      for (let child = node.firstChild; child; child = child.nextSibling) {
        result.directChildren.push({ name: child.name, from: child.from, to: child.to });
        if (child.name === 'TableHeader' || child.name === 'TableRow') {
          result.tableRows += 1;
          result.rowNodes.push({ name: child.name, from: child.from, to: child.to });
        }
      }
    }
    for (let child = node.firstChild; child; child = child.nextSibling) visit(child);
  };
  visit(tree.topNode);
  return result;
}

/**
 * Read-only diagnostics across Lezer, direct decoration construction, the
 * installed ViewPlugin model, and the actual EditorView DOM.
 */
function captureTableDecorationDiagnostics(phase, expectedTable) {
  const state = view.state;
  const currentTree = syntaxTree(state);
  const ensuredTree = ensureSyntaxTree(state, expectedTable.to, 3000);
  const visibleRanges = view.visibleRanges.map(range => ({ from: range.from, to: range.to }));
  const plugin = (() => {
    try {
      return view.plugin(CALLOUTS_ENABLED
        ? livePreviewExtension
        : livePreviewWithoutCalloutsExtension);
    } catch (error) {
      return { diagnosticLookupError: error instanceof Error ? error.message : String(error) };
    }
  })();
  const buildDirectCounts = tree => {
    try {
      return {
        available: true,
        error: null,
        counts: countTableDecorationSet(
          state,
          buildLivePreviewDecorations(state, visibleRanges, tree),
        ),
      };
    } catch (error) {
      return {
        available: false,
        error: error instanceof Error ? error.name + ': ' + error.message : String(error),
        counts: null,
      };
    }
  };
  const directBuild = {
    currentSyntaxTree: buildDirectCounts(currentTree),
    ensuredSyntaxTree: buildDirectCounts(ensuredTree ?? currentTree),
  };

  const rows = Array.from(view.dom.querySelectorAll('.cm-observant-table-row'));
  const cells = Array.from(view.dom.querySelectorAll('.cm-observant-table-cell'));
  const lineSamples = Array.from(view.dom.querySelectorAll('.cm-line'))
    .filter(line => line.classList.contains('cm-observant-table-row') ||
      line.textContent.includes('| Name |') ||
      line.textContent.includes('| عربي'))
    .slice(0, 12)
    .map(line => ({ className: line.className, text: line.textContent.slice(0, 120) }));
  const pluginModel = plugin && plugin.model ? {
    visibleRanges: Array.isArray(plugin.model.visibleRanges)
      ? plugin.model.visibleRanges.map(range => ({ from: range.from, to: range.to }))
      : null,
    decorations: countTableDecorationSet(state, plugin.model.decorations),
  } : null;

  return {
    phase,
    runtimeBuild: {
      protocolVersion,
      buildFingerprint: window.ObservantCodeMirrorBuildFingerprint,
      calloutsEnabled: CALLOUTS_ENABLED,
    },
    foldingEffectDiagnostics: readFoldingEffectDiagnostics(),
    documentLength: state.doc.length,
    selection: {
      anchor: state.selection.main.anchor,
      head: state.selection.main.head,
      empty: state.selection.main.empty,
    },
    expectedTable,
    editorVisibleRanges: visibleRanges,
    syntaxTree: {
      current: inspectTableSyntaxTree(currentTree, expectedTable),
      ensured: inspectTableSyntaxTree(ensuredTree, expectedTable),
    },
    directDecorationBuild: directBuild,
    viewPlugin: {
      lookup: plugin?.diagnosticLookupError ? 'error' : plugin ? 'available' : 'missing',
      lookupError: plugin?.diagnosticLookupError ?? null,
      model: pluginModel,
    },
    editorExtensionExceptions: readEditorExtensionExceptions(),
    dom: {
      rowCount: rows.length,
      cellCount: cells.length,
      rows: rows.slice(0, 12).map(row => ({
        className: row.className,
        text: row.textContent.slice(0, 120),
      })),
      lineSamples,
      editorClassName: view.dom.className,
    },
  };
}

function replaceQaDocument(source) {
  if (!view) throw new Error('editor_unavailable');
  const previousSuppress = suppressOutboundChanges;
  suppressOutboundChanges = true;
  try {
    view.dispatch({
      changes: { from: 0, to: view.state.doc.length, insert: source },
      selection: { anchor: 0, head: 0 },
      annotations: Transaction.addToHistory.of(false),
    });
    trackedDocument = view.state.doc;
    documentUtf8ByteLength = measureDocumentUtf8Bytes(source);
  } finally {
    suppressOutboundChanges = previousSuppress;
  }
}

function makeTableFixture(rows, columns, dense) {
  const header = Array.from({ length: columns }, (_, column) => 'Column ' + (column + 1));
  const delimiter = Array.from({ length: columns }, (_, column) =>
    column % 3 === 0 ? ':---' : column % 3 === 1 ? ':---:' : '---:',
  );
  const lines = [
    '| ' + header.join(' | ') + ' |',
    '| ' + delimiter.join(' | ') + ' |',
  ];
  for (let row = 0; row < rows; row += 1) {
    const cells = Array.from({ length: columns }, (_, column) => {
      if ((row + column) % 31 === 0) return '';
      if ((row + column) % 19 === 0) return 'escaped\\|pipe';
      if (column % 7 === 0) return 'عربي ' + (row + 1) + ' 🙂';
      if (dense && column % 11 === 0) return '**R' + (row + 1) + 'C' + (column + 1) + '** with wrapping text';
      return 'R' + (row + 1) + 'C' + (column + 1);
    });
    lines.push('| ' + cells.join(' | ') + ' |');
  }
  lines.push('', 'QA sentinel: OBSERVANT-TABLE-END-' + rows + 'x' + columns);
  return lines.join('\n');
}

async function runTableAcceptanceSuite() {
  if (!view || editorReadOnly || compositionBlockReason() === 'composition_active') {
    const report = {
      passed: false,
      supported: false,
      cases: [{ name: 'editor_ready', status: 'FAIL', details: 'Editor unavailable, read-only, or IME composition active.' }],
      tableProbes: [],
    };
    post({ type: 'tableAcceptanceReport', report });
    return report;
  }

  const baseline = view.state.doc.toString();
  const baselineSelection = view.state.selection.main;
  // P12 uses real EditorView transactions as test fixtures, but those edits
  // must never escape into Flutter's document-delta bridge. Keep the bridge
  // fenced for the complete suite and restore the exact original document
  // before releasing the fence.
  const previousSuppressOutboundChanges = suppressOutboundChanges;
  suppressOutboundChanges = true;
  const cases = [];
  const tableProbes = [];
  const diagnostics = {};
  const runtimeErrors = [];
  const onWindowError = event => {
    runtimeErrors.push({
      type: 'error',
      message: event.message ?? null,
      filename: event.filename ?? null,
      line: event.lineno ?? null,
      column: event.colno ?? null,
      error: event.error ? {
        name: event.error.name ?? null,
        message: event.error.message ?? null,
        stack: event.error.stack ?? null,
      } : null,
    });
    if (runtimeErrors.length > 30) runtimeErrors.shift();
  };
  const onUnhandledRejection = event => {
    const reason = event.reason;
    runtimeErrors.push({
      type: 'unhandledrejection',
      reason: reason instanceof Error
        ? { name: reason.name, message: reason.message, stack: reason.stack ?? null }
        : String(reason),
    });
    if (runtimeErrors.length > 30) runtimeErrors.shift();
  };
  window.addEventListener('error', onWindowError);
  window.addEventListener('unhandledrejection', onUnhandledRejection);
  const record = async (name, action) => {
    const started = performance.now();
    try {
      const details = await action();
      cases.push({ name, status: 'PASS', elapsedMs: Number((performance.now() - started).toFixed(3)), details });
    } catch (error) {
      cases.push({
        name,
        status: 'FAIL',
        elapsedMs: Number((performance.now() - started).toFixed(3)),
        details: error instanceof Error ? error.message : 'table_assertion_failed',
      });
    }
  };
  const expect = (condition, message) => {
    if (!condition) throw new Error(message);
  };
  const reset = async source => {
    replaceQaDocument(source);
    await waitForAnimationFrame();
    await waitForAnimationFrame();
  };
  const countRows = () => collectTableStructure(view.state)[0]?.rowCount ?? 0;
  const small = [
    '| Name | Empty | Detail |',
    '| :--- | :---: | ---: |',
    '| عربي 🙂 | | **bold** |',
    '| alpha | escaped\\|pipe | inline-code |',
    '| beta | line one<br>line two | done |',
    '',
    'Outside table sentinel.',
  ].join('\n');

  try {
    await record('small_table_gfm_parser_and_round_trip', async () => {
      await reset(small);
      const tables = collectTableStructure(view.state);
      expect(tables.length === 1, 'expected_exactly_one_gfm_table');
      expect(tables[0].rowCount === 4, 'header_and_three_body_rows_not_preserved');
      expect(view.state.doc.toString() === small, 'source_round_trip_changed_markdown');
      return { rows: tables[0].rowCount, sourceBytes: measureDocumentUtf8Bytes(small) };
    });

    await record('empty_cells_inline_markdown_rtl_emoji_and_escaped_pipes', async () => {
      await reset(small);
      const source = view.state.doc.toString();
      expect(source.includes('| عربي 🙂 | | **bold** |'), 'empty_cell_fixture_missing');
      expect(source.includes('escaped\\|pipe'), 'escaped_pipe_fixture_missing');
      expect(!source.includes('escaped\\\\|pipe'), 'escaped_pipe_fixture_has_even_backslash_count');
      expect(source.includes('<br>'), 'multiline_cell_fixture_missing');
      expect(Boolean(collectTableStructure(view.state)[0]), 'gfm_table_not_parsed');
      return { emptyCells: 1, rtlEmoji: true, escapedPipe: true, inlineMarkdown: true, multilineCell: true };
    });

    await record('table_decorations_remain_active_during_cell_editing', async () => {
      await reset(small);
      const table = collectTableStructure(view.state)[0];
      expect(Boolean(table), 'table_not_found_for_decoration_probe');
      view.dispatch({
        selection: { anchor: view.state.doc.length },
        effects: EditorView.scrollIntoView(table.from, { y: 'start' }),
      });
      await waitForAnimationFrame();
      await waitForAnimationFrame();
      expect(
        view.visibleRanges.some(range => range.from <= table.to && range.to >= table.from),
        'table_not_in_editor_visible_ranges',
      );
      diagnostics.tableDecorationsBeforeEdit = captureTableDecorationDiagnostics(
        'caret_outside_table', table,
      );
      const renderedRows = diagnostics.tableDecorationsBeforeEdit.dom.rowCount;
      const renderedCells = diagnostics.tableDecorationsBeforeEdit.dom.cellCount;
      expect(renderedRows >= 4, 'table_rows_not_decorated:' + renderedRows);
      expect(renderedCells >= 9, 'table_cells_not_decorated:' + renderedCells);

      const activeCell = view.state.doc.toString().indexOf('alpha');
      expect(activeCell >= 0, 'active_table_cell_not_found');
      view.dispatch({
        selection: { anchor: activeCell + 2, head: activeCell + 2 },
        scrollIntoView: true,
      });
      await waitForAnimationFrame();
      diagnostics.tableDecorationsWhileEditing = captureTableDecorationDiagnostics(
        'caret_inside_table', table,
      );
      const activeRows = diagnostics.tableDecorationsWhileEditing.dom.rowCount;
      const activeCells = diagnostics.tableDecorationsWhileEditing.dom.cellCount;
      expect(activeRows >= 4, 'table_rows_disappeared_while_editing:' + activeRows);
      expect(activeCells >= 9, 'table_cells_disappeared_while_editing:' + activeCells);
      const delimiterElement = view.dom.querySelector('.cm-observant-table-delimiter');
      expect(Boolean(delimiterElement), 'table_delimiter_dom_missing');
      expect(window.getComputedStyle(delimiterElement).display === 'none',
        'table_alignment_markers_visible_while_editing');
      const rowTexts = Array.from(view.dom.querySelectorAll('.cm-observant-table-row'))
        .map(row => row.textContent ?? '');
      expect(rowTexts.some(text => text.includes('alpha')), 'cell_text_missing_from_visual_table');
      expect(!rowTexts.some(text => /^\s*\|/.test(text)), 'structural_pipe_prefix_visible');
      expect(view.state.doc.toString() === small, 'table_preview_probe_mutated_source');
      return { renderedRows, renderedCells, activeRows, activeCells, delimiterHidden: true };
    });

    await record('table_cell_click_maps_into_empty_rtl_cell', async () => {
      await reset(small);
      const source = view.state.doc.toString();
      const table = collectTableStructure(view.state)[0];
      expect(Boolean(table), 'table_not_found_for_cell_pointer_probe');
      view.dispatch({
        selection: { anchor: source.length },
        effects: EditorView.scrollIntoView(table.from, { y: 'start' }),
      });
      await waitForAnimationFrame();
      await waitForAnimationFrame();

      const rowLine = view.state.doc.lineAt(source.indexOf('| عربي'));
      const row = view.dom.querySelector(
        `.cm-observant-table-row[data-observant-table-line-from="${rowLine.from}"]`,
      );
      expect(Boolean(row), 'target_table_row_not_rendered');
      const rect = row.getBoundingClientRect();
      expect(rect.width > 0 && rect.height > 0, 'target_table_row_has_no_layout');
      const columns = Number(row.getAttribute('data-observant-table-columns'));
      expect(columns === 3, 'target_table_column_count_mismatch:' + columns);
      const direction = window.getComputedStyle(row).direction;
      const logicalOffset = rect.width * (1.5 / columns);
      const clientX = direction === 'rtl'
        ? rect.right - logicalOffset
        : rect.left + logicalOffset;
      const clientY = rect.top + rect.height / 2;
      row.dispatchEvent(new MouseEvent('click', {
        bubbles: true, cancelable: true, detail: 1, button: 0, clientX, clientY,
      }));
      await waitForAnimationFrame();

      const selection = view.state.selection.main;
      expect(selection.empty, 'cell_click_did_not_place_a_caret');
      const target = mapTableCellPointerToSource({
        lineText: rowLine.text, lineFrom: rowLine.from, columns,
        inlineOffset: logicalOffset, inlineSize: rect.width, position: selection.head,
      });
      expect(target?.column === 1, 'cell_click_mapped_to_wrong_column');
      expect(selection.head >= target.from && selection.head <= target.to,
        'cell_click_caret_outside_target_source_range');
      view.dispatch({
        changes: { from: selection.head, insert: 'tap-edit' }, userEvent: 'input',
      });
      expect(view.state.doc.toString().includes('tap-edit'), 'clicked_empty_cell_not_editable');
      expect(collectTableStructure(view.state).length === 1, 'click_edit_broke_gfm_table');
      return { mappedColumn: target.column, sourceRange: { from: target.from, to: target.to }, sourceRemainsMarkdown: true };
    });

    await record('cell_edit_undo_redo_and_exact_source_restore', async () => {
      await reset(small);
      const source = view.state.doc.toString();
      const from = source.indexOf('alpha');
      expect(from >= 0, 'editable_cell_not_found');
        view.dispatch({ changes: { from, to: from + 5, insert: 'edited' }, userEvent: 'input' });
        expect(view.state.doc.toString().includes('edited'), 'cell_edit_not_applied');
      expect(undo(view), 'cell_edit_undo_unavailable');
      expect(view.state.doc.toString() === source, 'undo_did_not_restore_exact_source');
      expect(redo(view), 'cell_edit_redo_unavailable');
      expect(view.state.doc.toString().includes('edited'), 'redo_did_not_restore_edit');
      expect(undo(view), 'final_cell_edit_undo_unavailable');
      expect(view.state.doc.toString() === source, 'cell_edit_left_source_mutated');
      return { undo: true, redo: true, exactRestore: true };
    });

    await record('tab_and_shift_tab_navigation_including_empty_cells', async () => {
      await reset(small);
      const source = view.state.doc.toString();
      const empty = source.indexOf('| |') + 1;
      expect(empty > 0, 'empty_cell_cursor_not_found');
      view.dispatch({ selection: { anchor: empty } });
      expect(tableNextCellCommand(view), 'tab_not_handled_in_table');
      const next = view.state.selection.main.head;
      expect(next > empty, 'tab_did_not_advance_to_next_cell');
      expect(tablePreviousCellCommand(view), 'shift_tab_not_handled_in_table');
      expect(view.state.selection.main.head <= next, 'shift_tab_did_not_move_back');
      expect(view.state.doc.toString() === source, 'navigation_mutated_markdown');
      return { emptyCellVisited: true, tab: true, shiftTab: true, sourceUnchanged: true };
    });

    await record('enter_inserts_row_and_history_is_atomic', async () => {
      await reset(small);
      const source = view.state.doc.toString();
      view.dispatch({ selection: { anchor: source.indexOf('alpha') + 2 } });
      expect(tableInsertRowCommand(view), 'enter_row_command_not_handled');
      expect(countRows() === 5, 'enter_did_not_insert_one_body_row');
      expect(undo(view), 'enter_row_undo_unavailable');
      expect(view.state.doc.toString() === source, 'enter_undo_did_not_restore_source');
      expect(redo(view), 'enter_row_redo_unavailable');
      expect(countRows() === 5, 'enter_redo_did_not_restore_row');
      expect(undo(view), 'enter_final_undo_unavailable');
      return { insertedRows: 1, undo: true, redo: true };
    });

    await record('insert_column_preserves_all_rows_and_alignment', async () => {
      await reset(small);
      const source = view.state.doc.toString();
      view.dispatch({ selection: { anchor: source.indexOf('Name') + 1 } });
      expect(TABLE_STRUCTURE_COMMANDS.insertColumn(view), 'insert_column_command_rejected');
      const changed = view.state.doc.toString();
      expect(changed.includes('| :--- | --- | :---: | ---: |'), 'insert_column_lost_alignment_or_shape');
      expect(changed.includes('escaped\\|pipe'), 'insert_column_lost_escaped_pipe');
      expect(undo(view), 'insert_column_undo_unavailable');
      expect(view.state.doc.toString() === source, 'insert_column_undo_lost_source');
      expect(redo(view), 'insert_column_redo_unavailable');
      expect(undo(view), 'insert_column_final_undo_unavailable');
      return { rowsAndCellsPreserved: true, alignmentPreserved: true, undoRedo: true };
    });

    await record('delete_column_merges_content_without_data_loss', async () => {
      await reset(small);
      const source = view.state.doc.toString();
      view.dispatch({ selection: { anchor: source.indexOf('Empty') + 1 } });
      expect(TABLE_STRUCTURE_COMMANDS.deleteColumn(view), 'delete_column_command_rejected');
      const changed = view.state.doc.toString();
      expect(changed.includes('Name <br> Empty'), 'header_column_content_not_merged');
      expect(changed.includes('alpha <br> escaped\\|pipe'), 'body_column_content_not_merged');
      expect(changed.includes('bold'), 'neighbor_cell_content_lost');
      expect(undo(view), 'delete_column_undo_unavailable');
      expect(view.state.doc.toString() === source, 'delete_column_undo_lost_source');
      expect(redo(view), 'delete_column_redo_unavailable');
      expect(undo(view), 'delete_column_final_undo_unavailable');
      return { contentMerged: true, noDataLoss: true, undoRedo: true };
    });

    await record('delete_row_merges_cells_and_preserves_source_order', async () => {
      await reset(small);
      const source = view.state.doc.toString();
      view.dispatch({ selection: { anchor: source.indexOf('alpha') + 1 } });
      expect(TABLE_STRUCTURE_COMMANDS.deleteRow(view), 'delete_row_command_rejected');
      const changed = view.state.doc.toString();
      expect(changed.includes('alpha <br> beta'), 'deleted_row_not_merged_into_neighbor');
      expect(undo(view), 'delete_row_undo_unavailable');
      expect(view.state.doc.toString() === source, 'delete_row_undo_lost_source');
      expect(redo(view), 'delete_row_redo_unavailable');
      expect(undo(view), 'delete_row_final_undo_unavailable');
      return { mergedInSourceOrder: true, undoRedo: true };
    });

    await record('incomplete_and_malformed_tables_keep_raw_markdown', async () => {
      const incompleteHeader = '| Header A | Header B |';
      const incompleteBody = [
        '| Header A | Header B |',
        '| --- | --- |',
        '| قيمة جزئية |',
      ].join('\n');
      const malformedSeparator = [
        '| Header A | Header B |',
        '| --- | not-a-delimiter |',
        '| value | other |',
      ].join('\n');
      await reset(incompleteHeader);
      expect(collectTableStructure(view.state).length === 0, 'incomplete_header_unexpectedly_rendered_as_table');
      expect(view.state.doc.toString() === incompleteHeader, 'incomplete_header_source_rewritten');
      await reset(incompleteBody);
      expect(collectTableStructure(view.state).length === 1, 'partial_body_lost_gfm_table_context');
      expect(view.state.doc.toString() === incompleteBody, 'partial_body_source_rewritten');
      await reset(malformedSeparator);
      expect(collectTableStructure(view.state).length === 0, 'malformed_separator_unexpectedly_rendered_as_table');
      expect(view.state.doc.toString() === malformedSeparator, 'malformed_separator_source_rewritten');
      return { incompleteHeaderRaw: true, partialBodyRetainsTableContext: true, malformedSeparatorRaw: true };
    });

    const performanceFixtures = [
      { name: 'small', rows: 4, columns: 3, dense: false },
      { name: 'medium', rows: 40, columns: 8, dense: false },
      { name: 'large', rows: 1000, columns: 8, dense: false },
      { name: 'dense', rows: 250, columns: 48, dense: true },
    ];
    const performanceWarmupIterations = 2;
    const performanceMeasuredIterations = 9;
    for (const fixture of performanceFixtures) {
      await record('performance_' + fixture.name + '_' + fixture.rows + 'x' + fixture.columns, async () => {
        const source = makeTableFixture(fixture.rows, fixture.columns, fixture.dense);
        await reset(source);
        const parsed = collectTableStructure(view.state);
        expect(parsed.length === 1, 'performance_fixture_not_parsed');

        const measuredProbes = [];
        const parseAndProbeSamples = [];
        const totalIterations = performanceWarmupIterations + performanceMeasuredIterations;
        for (let index = 0; index < totalIterations; index += 1) {
          const started = performance.now();
          const probe = await runTablePerformanceProbe();
          const elapsed = Number((performance.now() - started).toFixed(3));
          expect(probe.supported === true, 'device_probe_unsupported:' + (probe.reason ?? 'unknown'));
          if (index >= performanceWarmupIterations) {
            measuredProbes.push(probe);
            parseAndProbeSamples.push(elapsed);
          }
          if ((index + 1) % 3 === 0) await waitForAnimationFrame();
        }

        const devicePerformance = summarizeDeviceProbes(measuredProbes);
        const parseAndProbe = summarizeSamples(parseAndProbeSamples);
        expect(devicePerformance.sampleCount === performanceMeasuredIterations,
          'device_performance_sample_count_mismatch');
        expect(Number.isFinite(devicePerformance.preview.frameMsP95),
          'preview_frame_percentile_missing');
        expect(Number.isFinite(devicePerformance.tableEdit.frameMsP95),
          'source_reveal_percentile_missing');

        const item = {
          name: fixture.name,
          rows: fixture.rows,
          columns: fixture.columns,
          parseAndProbeMs: parseAndProbe.p50,
          performance: {
            warmupIterations: performanceWarmupIterations,
            measuredIterations: performanceMeasuredIterations,
            parseAndProbe,
            ...devicePerformance,
          },
          samples: measuredProbes.map((probe, index) => ({
            sample: index + 1,
            parseAndProbeMs: parseAndProbeSamples[index],
            preview: probe.preview,
            tableEdit: probe.tableEdit,
            domNodeCount: probe.domNodeCount,
            jsHeapUsedBytes: probe.jsHeapUsedBytes,
            jsHeapTotalBytes: probe.jsHeapTotalBytes,
            jsHeapMeasurementSupported: probe.jsHeapMeasurementSupported,
          })),
          ...devicePerformance,
        };
        tableProbes.push(item);
        return {
          rows: fixture.rows,
          columns: fixture.columns,
          sourceBytes: measureDocumentUtf8Bytes(source),
          warmupIterations: performanceWarmupIterations,
          measuredIterations: performanceMeasuredIterations,
          parseAndProbeP50Ms: parseAndProbe.p50,
          parseAndProbeP95Ms: parseAndProbe.p95,
          previewFrameP50Ms: devicePerformance.preview.frameMsP50,
          previewFrameP95Ms: devicePerformance.preview.frameMsP95,
          tableEditFrameP50Ms: devicePerformance.tableEdit.frameMsP50,
          tableEditFrameP95Ms: devicePerformance.tableEdit.frameMsP95,
          domNodeCountP50: devicePerformance.domNodeCountP50,
          jsHeapUsedBytesP50: devicePerformance.jsHeapUsedBytesP50,
          jsHeapMeasurementSupported: devicePerformance.jsHeapMeasurementSupported,
        };
      });
    }

    await record('document_source_restored_after_all_table_tests', async () => {
      await reset(baseline);
      view.dispatch({
        selection: {
          anchor: Math.min(baselineSelection.anchor, view.state.doc.length),
          head: Math.min(baselineSelection.head, view.state.doc.length),
        },
      });
      await waitForAnimationFrame();
      expect(view.state.doc.toString() === baseline, 'baseline_document_not_restored');
      return { restoredExactly: true, sourceBytes: measureDocumentUtf8Bytes(baseline) };
    });
  } finally {
    if (view && view.state.doc.toString() !== baseline) replaceQaDocument(baseline);
    if (view) {
      view.dispatch({
        selection: {
          anchor: Math.min(baselineSelection.anchor, view.state.doc.length),
          head: Math.min(baselineSelection.head, view.state.doc.length),
        },
      });
      await waitForAnimationFrame();
    }
    suppressOutboundChanges = previousSuppressOutboundChanges;
    window.removeEventListener('error', onWindowError);
    window.removeEventListener('unhandledrejection', onUnhandledRejection);
  }

  const passed = cases.length > 0 && cases.every(item => item.status === 'PASS') &&
    view.state.doc.toString() === baseline;
  const report = {
    supported: true,
    passed,
    cases,
    tableProbes,
    diagnostics: {
      ...diagnostics,
      runtimeBuild: {
        protocolVersion,
        buildFingerprint: window.ObservantCodeMirrorBuildFingerprint,
        calloutsEnabled: CALLOUTS_ENABLED,
      },
      foldingEffectDiagnostics: readFoldingEffectDiagnostics(),
      editorExtensionExceptions: readEditorExtensionExceptions(),
      runtimeErrors,
    },
    summary: {
      passed,
      totalCases: cases.length,
      passedCases: cases.filter(item => item.status === 'PASS').length,
      failedCases: cases.filter(item => item.status !== 'PASS').length,
      performanceFixtures: tableProbes.map(item => ({
        name: item.name, rows: item.rows, columns: item.columns,
        warmupIterations: item.performance?.warmupIterations,
        measuredIterations: item.performance?.measuredIterations,
        parseAndProbeP50Ms: item.performance?.parseAndProbe?.p50,
        parseAndProbeP95Ms: item.performance?.parseAndProbe?.p95,
        previewFrameP50Ms: item.performance?.preview?.frameMsP50,
        previewFrameP95Ms: item.performance?.preview?.frameMsP95,
        tableEditFrameP50Ms: item.performance?.tableEdit?.frameMsP50,
        tableEditFrameP95Ms: item.performance?.tableEdit?.frameMsP95,
        domNodeCountP50: item.performance?.domNodeCountP50,
        jsHeapUsedBytesP50: item.performance?.jsHeapUsedBytesP50,
        jsHeapMeasurementSupported: item.performance?.jsHeapMeasurementSupported,
      })),
      baselineRestored: view.state.doc.toString() === baseline,
      runtime: readRuntimeDiagnostics(),
    },
    completedAt: new Date().toISOString(),
  };
  post({ type: 'tableAcceptanceReport', report });
  return report;
}

function requestEditorMeasure() {
  if (!view || resizeFrame !== null) return;
  resizeFrame = window.requestAnimationFrame(() => {
    resizeFrame = null;
    if (view) view.requestMeasure();
  });
}

function startEditorSizeObservation(mount) {
  stopEditorSizeObservation();
  if (typeof ResizeObserver === 'function') {
    editorResizeObserver = new ResizeObserver(requestEditorMeasure);
    editorResizeObserver.observe(mount);
    editorResizeObserver.observe(view.dom);
  }
  window.addEventListener('resize', requestEditorMeasure, { passive: true });
  if (window.visualViewport) {
    window.visualViewport.addEventListener('resize', requestEditorMeasure, {
      passive: true,
    });
    window.visualViewport.addEventListener('scroll', requestEditorMeasure, {
      passive: true,
    });
  }
}

function stopEditorSizeObservation() {
  if (editorResizeObserver) {
    editorResizeObserver.disconnect();
    editorResizeObserver = null;
  }
  window.removeEventListener('resize', requestEditorMeasure);
  if (window.visualViewport) {
    window.visualViewport.removeEventListener('resize', requestEditorMeasure);
    window.visualViewport.removeEventListener('scroll', requestEditorMeasure);
  }
  if (resizeFrame !== null) {
    window.cancelAnimationFrame(resizeFrame);
    resizeFrame = null;
  }
}

function applyPresentation(value) {
  const next = normalizePresentation(value);
  if (!next) return false;

  activePresentation = next;
  editorFontSize = next.fontSize;
  const root = document.documentElement;
  const fontFamily = next.fontFamily === 'system'
    ? 'system-ui, sans-serif'
    : 'ui-monospace, SFMono-Regular, Menlo, monospace';

  root.lang = next.languageTag;
  root.dir = next.fallbackDirection;
  root.dataset.theme = next.brightness;
  root.dataset.keyboardVisible = next.keyboardVisible ? 'true' : 'false';
  root.style.colorScheme = next.brightness;
  root.style.setProperty('--cm-font-size', `${next.fontSize}px`);
  root.style.setProperty('--cm-line-height', String(next.lineHeight));
  root.style.setProperty('--cm-font-family', fontFamily);
  root.style.setProperty('--cm-surface', next.surface);
  root.style.setProperty('--cm-foreground', next.foreground);
  root.style.setProperty('--cm-muted', next.muted);
  root.style.setProperty('--cm-accent', next.accent);
  root.style.setProperty('--cm-border', next.border);
  root.style.setProperty('--cm-selection', next.selectionBackground);
  root.style.setProperty('--cm-active-line', next.activeLineBackground);
  root.style.setProperty('--cm-gutter-background', next.gutterBackground);
  root.style.setProperty('--cm-gutter-foreground', next.gutterForeground);
  root.style.setProperty('--cm-cursor', next.cursor);
  root.style.setProperty(
    '--cm-flutter-viewport-width',
    `${next.viewportWidth}px`,
  );
  root.style.setProperty(
    '--cm-flutter-viewport-height',
    `${next.viewportHeight}px`,
  );
  root.style.setProperty('--cm-flutter-device-pixel-ratio', String(next.devicePixelRatio));
  root.style.setProperty('--cm-safe-area-top', `${next.safeAreaTop}px`);
  root.style.setProperty('--cm-safe-area-bottom', `${next.safeAreaBottom}px`);
  root.style.setProperty(
    '--cm-keyboard-inset-bottom',
    `${next.keyboardInsetBottom}px`,
  );

  if (view) {
    view.contentDOM.lang = next.languageTag;
    view.contentDOM.dir = next.fallbackDirection;
    // Reconfigure only the presentation compartment. The document,
    // selection, history, focus and active IME composition remain in the
    // existing EditorView.
    view.dispatch({
      effects: presentationCompartment.reconfigure(
        createPresentationExtensions(next),
      ),
    });
    requestEditorMeasure();
  }
  return true;
}

function postSelection() {
  if (!view || !editorId || suppressOutboundChanges) return false;
  if (selectionSequence >= Number.MAX_SAFE_INTEGER) {
    post({ type: 'error', code: 'protocol_mismatch' });
    return false;
  }

  const selection = view.state.selection.main;
  const nextSequence = selectionSequence + 1;
  let message;
  try {
    message = createSelectionMessage({
      anchor: selection.anchor,
      head: selection.head,
      hasFocus: view.hasFocus,
      revision,
      selectionSequence: nextSequence,
    });
  } catch {
    post({ type: 'error', code: 'protocol_mismatch' });
    return false;
  }

  if (!post(message)) return false;
  selectionSequence = nextSequence;
  return true;
}

function createEditorState(documentText) {
  const state = createEditorStateFromDocument({
    EditorState,
    document: documentText,
    extensions: [
      ...createCoreEditorExtensions({
        presentationCompartment,
        presentation: activePresentation,
        automaticLineDirection,
        readOnly: editorReadOnly,
        calloutsEnabled: CALLOUTS_ENABLED,
        mathEnabled: MATH_ENABLED,
        mermaidEnabled: MERMAID_ENABLED,
        getMathRenderContext: () => ({ documentId, sessionId, theme: activePresentation.brightness }),
      }),
      createImeCompositionExtension(compositionFence),
      createDocumentChangeFilter({
        getRevision: () => revision,
        getDocumentUtf8ByteLength: (baseDocument) =>
          baseDocument === trackedDocument
            ? documentUtf8ByteLength
            : measureDocumentUtf8Bytes(baseDocument.toString()),
        onReject: (reason) => {
          document.documentElement.dataset.editorEditRejected = reason;
        },
      }),
      EditorView.updateListener.of((update) => {
        if (update.docChanged) {
          compositionFence.documentChanged(update.view);
          attachmentBridge.clear();
        }
        if (update.docChanged && !suppressOutboundChanges) {
          let batch;
          try {
            batch = createDocumentChangeBatch({
              changeSet: update.changes,
              baseDocument: update.startState.doc,
              nextDocument: update.state.doc,
              baseRevision: revision,
              baseDocumentUtf8ByteLength: documentUtf8ByteLength,
            });
          } catch (error) {
            const failureCode = getDocumentChangeFailureCode(error);
            // The state filter normally rejects invalid/oversized transactions.
            // If an invariant still fails after dispatch, block deltas and
            // recover from one authoritative snapshot rather than dropping it.
            if (revision < Number.MAX_SAFE_INTEGER) {
              revision += 1;
              try {
                documentUtf8ByteLength = measureDocumentUtf8Bytes(
                  update.state.doc.toString(),
                );
              } catch {
                documentUtf8ByteLength = Number.MAX_SAFE_INTEGER;
              }
              trackedDocument = update.state.doc;
              changeOutbox.invalidate('invalid_batch', revision, {
                failureStage: 'change_batch_creation',
                failureCode,
              });
            } else {
              post({ type: 'error', code: 'protocol_mismatch' });
            }
          }

          if (batch) {
            revision = batch.message.sequence;
            documentUtf8ByteLength = batch.documentUtf8ByteLength;
            trackedDocument = update.state.doc;
            delete document.documentElement.dataset.editorEditRejected;

            try {
              const enqueued = changeOutbox.enqueue(batch.message);
              if (enqueued !== true && !changeOutbox.stats.blocked) {
                changeOutbox.invalidate('invalid_batch', revision, {
                  failureStage: 'outbox_enqueue',
                  failureCode: 'enqueue_rejected_without_overflow',
                });
              }
            } catch {
              // enqueue is downstream of ChangeBatch creation; preserve the
              // already-consumed revision and never mislabel it as serialization.
              changeOutbox.invalidate('invalid_batch', revision, {
                failureStage: 'outbox_enqueue',
                failureCode: 'enqueue_exception',
              });
            }
          }
        }

        if (update.selectionSet || update.focusChanged) {
          postSelection();
        }
      }),
    ],
  });
  trackedDocument = state.doc;
  return state;
}

function initializeEditor(documentText) {
  const mount = view ? null : document.querySelector('#editor');
  const result = attachSingleEditorView({
    currentView: view,
    state: createEditorState(documentText),
    parent: mount,
    createView: options => new EditorView(options),
  });

  view = result.view;
  if (result.created) startEditorSizeObservation(mount);
}

function setFontSize(nextSize) {
  if (!Number.isFinite(nextSize)) return;
  const bounded = Math.max(14, Math.min(64, Math.round(nextSize)));
  applyPresentation({ ...activePresentation, fontSize: bounded });
}

function setReadOnly(readOnly) {
  if (typeof readOnly !== 'boolean' || !view || !editorId) return false;
  if (compositionBlockReason() === 'composition_active') {
    return 'composition_active';
  }
  if (editorReadOnly === readOnly) return true;

  try {
    view.dispatch({
      effects: readOnlyCompartment.reconfigure(
        createReadOnlyExtensions(readOnly),
      ),
    });
    editorReadOnly = readOnly;
    return true;
  } catch {
    return false;
  }
}

function undoEditorChange() {
  if (!view || !editorId || editorReadOnly) return false;
  if (compositionBlockReason() === 'composition_active') {
    return 'composition_active';
  }
  return Boolean(undo(view));
}

function redoEditorChange() {
  if (!view || !editorId || editorReadOnly) return false;
  if (compositionBlockReason() === 'composition_active') {
    return 'composition_active';
  }
  return Boolean(redo(view));
}

const runtime = ensureSingletonRuntime(window, protocolVersion, () => {
  return {
  initialize(payload) {
    if (!payload ||
        !isValidIdentity(payload.editorId) ||
        !isValidIdentity(payload.documentId) ||
        !isValidIdentity(payload.sessionId) ||
        typeof payload.document !== 'string' ||
        (payload.readOnly !== undefined && typeof payload.readOnly !== 'boolean') ||
        !Number.isSafeInteger(payload.revision) ||
        payload.revision < 0) {
      postInitializationError('invalid_initialize_payload', 'payload_validation');
      return;
    }

    const requestedReadOnly = payload.readOnly ?? false;
    let initialDocumentUtf8ByteLength;
    try {
      initialDocumentUtf8ByteLength = measureDocumentUtf8Bytes(
        payload.document,
      );
    } catch (error) {
      postInitializationError('invalid_initialize_payload', 'document_size_validation', error);
      return;
    }

    // Repeated initialization for the same identity must never replace a
    // document that may already contain accepted or in-flight user edits.
    if (editorId === payload.editorId) {
      const sameSession =
        documentId === payload.documentId &&
        sessionId === payload.sessionId &&
        view !== null &&
        revision === payload.revision &&
        editorReadOnly === requestedReadOnly &&
        view.state.doc.toString() === payload.document;
      if (!sameSession) {
        postInitializationError('protocol_mismatch', 'repeated_session_invariant');
        return;
      }

      const previousSuppress = suppressOutboundChanges;
      suppressOutboundChanges = true;
      let presentationAccepted = false;
      try {
        presentationAccepted = applyPresentation(
          payload.presentation ?? DEFAULT_PRESENTATION,
        );
      } catch (error) {
        postInitializationError('protocol_mismatch', 'presentation_apply', error);
        return;
      } finally {
        suppressOutboundChanges = previousSuppress;
      }
      if (!presentationAccepted) {
        postInitializationError('protocol_mismatch', 'presentation_validation');
        return;
      }

      post(createInitializedMessage(revision, readRuntimeDiagnostics()));
      postSelection();
      return;
    }

    // A session starts with a fresh immutable EditorState built directly from
    // the accepted Markdown source. The EditorView itself is created lazily
    // once per page and reused for later document sessions via setState().
    // A new editor identity cannot inherit a preedit range from the previous
    // document. Reset silently so an old state event is never labelled with
    // the next document's bridge identity.
    compositionFence.reset();
    attachmentBridge.clear();
    compositionSequence = 0;
    selectionSequence = 0;
    editorReadOnly = requestedReadOnly;
    documentUtf8ByteLength = initialDocumentUtf8ByteLength;
    editorId = payload.editorId;
    documentId = payload.documentId;
    sessionId = payload.sessionId;
    revision = payload.revision;
    changeOutbox.reset(revision);

    const previousSuppress = suppressOutboundChanges;
    suppressOutboundChanges = true;
    try {
      if (!applyPresentation(payload.presentation ?? DEFAULT_PRESENTATION)) {
        postInitializationError('protocol_mismatch', 'presentation_validation');
        return;
      }
      initializeEditor(payload.document);
    } catch (error) {
      postInitializationError('protocol_mismatch', 'editor_state_or_view_creation', error);
      return;
    } finally {
      suppressOutboundChanges = previousSuppress;
    }

    post(createInitializedMessage(revision, readRuntimeDiagnostics()));
    postSelection();
  },

  replaceDocument(payload) {
    if (!view || !editorId) return false;
    if (compositionBlockReason() === 'composition_active') {
      return 'composition_active';
    }
    try {
      return applyExternalDocumentReplacement({
        view,
        payload,
        currentRevision: revision,
        currentEditorId: editorId,
        currentDocumentId: documentId,
        currentSessionId: sessionId,
      });
    } catch {
      post({ type: 'error', code: 'invalid_replace_document_payload' });
      return false;
    }
  },

  async requestSnapshot(
    requestId,
    requestedDocumentId,
    requestedSessionId,
    isResync = false,
  ) {
    if (typeof requestId !== 'string' ||
        requestId.length > 64 ||
        !/^host-snapshot-[1-9][0-9]*$/.test(requestId) ||
        !view ||
        !editorId ||
        requestedDocumentId !== documentId ||
        requestedSessionId !== sessionId) {
      return;
    }

    // A snapshot must never persist an in-flight preedit buffer. Wait for the
    // platform's compositionend and CodeMirror's final input transaction, then
    // capture the document/revision/selection tuple atomically.
    const requestedEditorId = editorId;
    if (compositionBlockReason() === 'composition_active') {
      await compositionFence.whenSettled();
    }
    if (editorId !== requestedEditorId ||
        documentId !== requestedDocumentId ||
        sessionId !== requestedSessionId ||
        !view) {
      return;
    }
    const snapshotEditorId = editorId;
    const snapshotDocumentId = documentId;
    const snapshotSessionId = sessionId;
    const snapshotRevision = revision;
    if (isResync &&
        !changeOutbox.beginSnapshotFence(requestId, snapshotRevision)) {
      post({
        type: 'error',
        requestId,
        documentId: snapshotDocumentId,
        sessionId: snapshotSessionId,
        code: 'snapshot_fence_failed',
      });
      return;
    }
    const snapshotDocument = view.state.doc.toString();
    const selection = {
      anchor: view.state.selection.main.anchor,
      head: view.state.selection.main.head,
    };

    try {
      const checksum = await sha256Utf8(snapshotDocument);
      if (editorId !== snapshotEditorId ||
          documentId !== snapshotDocumentId ||
          sessionId !== snapshotSessionId) {
        return;
      }
      const posted = post({
        type: 'snapshot',
        requestId,
        documentId: snapshotDocumentId,
        sessionId: snapshotSessionId,
        sequence: snapshotRevision,
        document: snapshotDocument,
        checksum,
        selection,
      });
      if (posted) {
        if (isResync) {
          changeOutbox.markSnapshotSent(requestId, snapshotRevision);
        }
        // Re-announce the authoritative selection after the snapshot. The
        // Host buffers it until the reconciled mirror is visible to Flutter.
        postSelection();
      }
    } catch {
      if (editorId === snapshotEditorId &&
          documentId === snapshotDocumentId &&
          sessionId === snapshotSessionId) {
        post({
          type: 'error',
          requestId,
          documentId: snapshotDocumentId,
          sessionId: snapshotSessionId,
          code: 'snapshot_checksum_failed',
        });
      }
    }
  },

  requestAttachment(attachmentId) {
    return attachmentBridge.request(attachmentId);
  },

  resolveAttachment(payload) {
    return attachmentBridge.resolve(payload);
  },

  acknowledgeChangeBatch(acceptedRevision) {
    if (!Number.isSafeInteger(acceptedRevision) || acceptedRevision < 0) {
      return false;
    }
    return changeOutbox.acknowledge(acceptedRevision);
  },

  // Diagnostic variant keeps ACK acceptance and queue timing correlated to
  // the exact revision without changing the existing boolean API.
  acknowledgeChangeBatchWithDiagnostics(acceptedRevision) {
    const accepted = Number.isSafeInteger(acceptedRevision) &&
      acceptedRevision >= 0 &&
      changeOutbox.acknowledge(acceptedRevision);
    return JSON.stringify({ accepted, ...changeOutbox.stats });
  },

  resumeOutboxFromSnapshot(requestId, acceptedRevision, acceptedDocumentId, acceptedSessionId) {
    if (acceptedDocumentId !== documentId ||
        acceptedSessionId !== sessionId ||
        !Number.isSafeInteger(acceptedRevision) ||
        acceptedRevision < 0) {
      return false;
    }
    return changeOutbox.resumeFromSnapshot(requestId, acceptedRevision);
  },

  applyToolbarCommand(payload) {
    if (!view || !editorId) return false;
    return applyToolbarCommand({
      view,
      payload,
      currentRevision: revision,
      isComposing: compositionBlockReason() === 'composition_active',
    });
  },

  findNext(payload) {
    if (!view || !editorId || !payload ||
        Object.keys(payload).some(key => !['query', 'expectedRevision', 'backwards'].includes(key)) ||
        typeof payload.query !== 'string' || payload.query.length === 0 ||
        !Number.isSafeInteger(payload.expectedRevision) ||
        payload.expectedRevision !== revision ||
        typeof payload.backwards !== 'boolean') return false;
    if (compositionBlockReason() === 'composition_active') return 'composition_active';
    const selection = view.state.selection.main;
    const match = findNextMatch({
      document: view.state.doc.toString(),
      query: payload.query,
      from: payload.backwards ? selection.from : selection.to,
      direction: payload.backwards ? 'backward' : 'forward',
    });
    if (!match) return false;
    view.dispatch({
      selection: { anchor: match.index, head: match.index + match[0].length },
      scrollIntoView: true,
    });
    view.focus();
    return true;
  },

  replaceNext(payload) {
    if (!view || !editorId || !payload ||
        Object.keys(payload).some(key => !['query', 'replacement', 'expectedRevision'].includes(key)) ||
        typeof payload.query !== 'string' || payload.query.length === 0 ||
        typeof payload.replacement !== 'string' ||
        !Number.isSafeInteger(payload.expectedRevision) ||
        payload.expectedRevision !== revision) return false;
    if (compositionBlockReason() === 'composition_active') return 'composition_active';
    if (view.state.facet(EditorState.readOnly)) return 'editor_read_only';
    const selection = view.state.selection.main;
    const result = buildReplaceNextChange({
      document: view.state.doc.toString(),
      query: payload.query,
      replacement: payload.replacement,
      from: selection.from,
    });
    if (!result) return false;
    try {
      if (measureDocumentUtf8Bytes(result.document) > 2 * 1024 * 1024) {
        return 'document_too_large';
      }
      const nextMatch = findNextMatch({
        document: result.document,
        query: payload.query,
        from: result.selection.head,
        direction: 'forward',
      });
      const transaction = view.state.update({
        changes: result.change,
        selection: nextMatch
          ? { anchor: nextMatch.index, head: nextMatch.index + nextMatch[0].length }
          : result.selection,
        scrollIntoView: true,
      });
      if (transaction.newDoc.toString() !== result.document) return false;
      view.dispatch(transaction);
      view.focus();
      return true;
    } catch {
      return false;
    }
  },

  replaceAll(payload) {
    if (!view || !editorId || !payload ||
        Object.keys(payload).some(key => !['query', 'replacement', 'expectedRevision'].includes(key)) ||
        typeof payload.query !== 'string' || payload.query.length === 0 ||
        typeof payload.replacement !== 'string' ||
        !Number.isSafeInteger(payload.expectedRevision) ||
        payload.expectedRevision !== revision) return false;
    if (compositionBlockReason() === 'composition_active') return 'composition_active';
    if (view.state.facet(EditorState.readOnly)) return 'editor_read_only';
    const result = buildReplaceAllChanges({
      document: view.state.doc.toString(),
      query: payload.query,
      replacement: payload.replacement,
    });
    if (!result) return false;
    if (result.replacementCount === 0) return 0;
    try {
      if (measureDocumentUtf8Bytes(result.document) > 2 * 1024 * 1024) {
        return 'document_too_large';
      }
      const transaction = view.state.update({
        changes: result.changes,
        selection: result.selection,
        scrollIntoView: true,
      });
      if (transaction.newDoc.toString() !== result.document) return false;
      view.dispatch(transaction);
      view.focus();
      return result.replacementCount;
    } catch {
      return false;
    }
  },

  goToSourceRange(payload) {
    if (!view || !editorId || !payload ||
        Object.keys(payload).length !== 3 ||
        !Number.isSafeInteger(payload.from) ||
        !Number.isSafeInteger(payload.to) ||
        !Number.isSafeInteger(payload.expectedRevision) ||
        payload.expectedRevision !== revision ||
        payload.from < 0 || payload.to <= payload.from ||
        payload.to > view.state.doc.length) return false;
    if (compositionBlockReason() === 'composition_active') return 'composition_active';
    const document = view.state.doc.toString();
    const isBoundary = offset => !(offset > 0 && offset < document.length &&
      document.charCodeAt(offset - 1) >= 0xd800 &&
      document.charCodeAt(offset - 1) <= 0xdbff &&
      document.charCodeAt(offset) >= 0xdc00 &&
      document.charCodeAt(offset) <= 0xdfff);
    if (!isBoundary(payload.from) || !isBoundary(payload.to)) return false;
    view.dispatch({
      selection: { anchor: payload.from, head: payload.to },
      scrollIntoView: true,
    });
    view.focus();
    return true;
  },

  selectAll() {
    if (!view || !editorId) return false;
    if (compositionBlockReason() === 'composition_active') {
      return 'composition_active';
    }
    view.dispatch({
      selection: {
        anchor: 0,
        head: view.state.doc.length,
      },
    });
    view.focus();
    postSelection();
    return true;
  },

  focusEditor() {
    if (!view) return false;
    view.focus();
    postSelection();
    return true;
  },

  blurEditor() {
    if (!view) return false;
    view.contentDOM.blur();
    compositionFence.blur(view);
    postSelection();
    return true;
  },

  undo: undoEditorChange,
  redo: redoEditorChange,
  setReadOnly,
  setFontSize,

  setPresentation(presentation) {
    if (!applyPresentation(presentation)) {
      post({ type: 'error', code: 'invalid_presentation' });
    }
  },

  closeDocument() {
    if (!view) return false;
    if (compositionBlockReason() === 'composition_active') {
      return 'composition_active';
    }
    editorId = null;
    documentId = null;
    sessionId = null;
    attachmentBridge.clear();
    compositionFence.reset();
    compositionSequence = 0;
    selectionSequence = 0;
    revision = 0;
    documentUtf8ByteLength = 0;
    trackedDocument = null;
    changeOutbox.reset(0);
    const previousSuppress = suppressOutboundChanges;
    suppressOutboundChanges = true;
    try {
      editorReadOnly = false;
      view.dispatch({
        changes: {
          from: 0,
          to: view.state.doc.length,
          insert: '',
        },
        selection: { anchor: 0, head: 0 },
        effects: readOnlyCompartment.reconfigure(
          createReadOnlyExtensions(false),
        ),
      });
    } finally {
      trackedDocument = view.state.doc;
      suppressOutboundChanges = previousSuppress;
    }
    return true;
  },

  readRenderDiagnostics,
  runTablePerformanceProbe,
  runTableEditHistoryProbe,
  runTableStressSuite,
  runTableAcceptanceSuite,

  healthCheck() {
    return Boolean(view && view.dom.isConnected);
  },

  isComposing() {
    return compositionBlockReason() === 'composition_active';
  },

  disposeEditor() {
    editorId = null;
    documentId = null;
    sessionId = null;
    attachmentBridge.clear();
    revision = 0;
    documentUtf8ByteLength = 0;
    trackedDocument = null;
    editorReadOnly = false;
    compositionFence.reset();
    compositionSequence = 0;
    selectionSequence = 0;
    changeOutbox.reset(0);
    stopEditorSizeObservation();
    if (heartbeatTimer !== null) {
      window.clearInterval(heartbeatTimer);
      heartbeatTimer = null;
    }
    if (view) {
      view.destroy();
      view = null;
    }
    if (window.__observantCodeMirrorRuntime?.api === api) {
      delete window.__observantCodeMirrorRuntime;
    }
    if (window.ObservantCodeMirror === api) {
      window.ObservantCodeMirror = null;
    }
  },
  };
});

const api = runtime.api;
window.ObservantCodeMirror = api;
let heartbeatTimer = null;
if (runtime.created) {
  heartbeatTimer = window.setInterval(() => {
    if (editorId) {
      post({ type: 'heartbeat', timestamp: Date.now() });
    }
  }, 1000);

  window.addEventListener('pagehide', () => {
    if (heartbeatTimer !== null) {
      window.clearInterval(heartbeatTimer);
      heartbeatTimer = null;
    }
    api.disposeEditor();
  });
}

post({ type: 'ready' });
