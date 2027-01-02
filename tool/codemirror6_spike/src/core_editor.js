import { defaultKeymap, history, historyKeymap } from '@codemirror/commands';
import {
  defaultHighlightStyle,
  syntaxHighlighting,
} from '@codemirror/language';
import { Compartment, EditorState } from '@codemirror/state';
import {
  EditorView,
  highlightActiveLine,
  highlightSpecialChars,
  keymap,
} from '@codemirror/view';
import { markdownKeymap } from '@codemirror/lang-markdown';

import { createPresentationExtensions } from './presentation.js';
import { mermaidRuntimeExtension } from './mermaid_runtime_extension.js';
import { normalizeClipboardInput } from './clipboard_input.js';
import { observantMarkdownSupport } from './markdown_language.js';
import { createLivePreviewExtension, livePreviewExtension } from './markdown_live_preview.js';
import { calloutBackspaceCommand, calloutEnterCommand, calloutInteractionExtension } from './callout_interactions.js';
import { TABLE_KEYMAP, tableCellPointerExtension } from './table_editing.js';
import {
  tableDeleteColumnCommand,
  tableDeleteRowCommand,
  tableInsertColumnCommand,
} from './table_structure.js';


const MAX_EDITOR_EXTENSION_EXCEPTIONS = 20;
const editorExtensionExceptions = [];

/**
 * CodeMirror deactivates a ViewPlugin when its constructor or update method
 * throws. Keep the original exception because view.plugin(plugin) then
 * returns null and a DOM-only acceptance report otherwise loses the cause.
 */
export function readEditorExtensionExceptions() {
  return editorExtensionExceptions.map(exception => ({ ...exception }));
}

function recordEditorExtensionException(exception) {
  const detail = {
    timestamp: new Date().toISOString(),
    name: exception instanceof Error ? exception.name : typeof exception,
    message: exception instanceof Error ? exception.message : String(exception),
    stack: exception instanceof Error ? exception.stack ?? null : null,
  };
  editorExtensionExceptions.push(detail);
  if (editorExtensionExceptions.length > MAX_EDITOR_EXTENSION_EXCEPTIONS) {
    editorExtensionExceptions.shift();
  }

  // Preserve the host's normal error-reporting path while retaining a
  // structured copy for the P12 report, including errors thrown at startup.
  if (typeof window !== 'undefined' && typeof window.onerror === 'function') {
    try {
      const handled = window.onerror(
        detail.message,
        'CodeMirror plugin crashed',
        undefined,
        undefined,
        exception,
      );
      if (handled) return;
    } catch {
      // A host error handler must not hide the original extension exception.
    }
  }
  if (typeof console !== 'undefined' && typeof console.error === 'function') {
    console.error('CodeMirror plugin crashed:', exception);
  }
}

export const livePreviewWithoutCalloutsExtension = createLivePreviewExtension({ calloutsEnabled: false });

export const TABLE_STRUCTURE_COMMANDS = Object.freeze({
  insertColumn: tableInsertColumnCommand,
  deleteColumn: tableDeleteColumnCommand,
  deleteRow: tableDeleteRowCommand,
});

export const readOnlyCompartment = new Compartment();

// LanguageSupport supplies syntax trees; this extension maps their tags to
// visible token styles, including nested fenced-code parsers.
export const CODE_SYNTAX_HIGHLIGHTING = syntaxHighlighting(
  defaultHighlightStyle,
  { fallback: true },
);

export const CALLOUT_KEYMAP = Object.freeze([
  { key: 'Enter', run: calloutEnterCommand },
  { key: 'Backspace', run: calloutBackspaceCommand },
]);

export const CORE_EDITOR_KEYMAP = Object.freeze([
  ...TABLE_KEYMAP,
  ...CALLOUT_KEYMAP,
  ...markdownKeymap,
  ...defaultKeymap,
  ...historyKeymap,
]);

/**
 * Keeps CodeMirror's DOM editable so focus, touch selection and native
 * clipboard actions remain available. EditorState.readOnly blocks
 * user-originated document changes and editing commands; explicit host
 * transactions (such as a restore) can still update the source.
 */
export function createReadOnlyExtensions(readOnly) {
  if (typeof readOnly !== 'boolean') {
    throw new TypeError('editor_read_only_must_be_boolean');
  }

  return [
    EditorState.readOnly.of(readOnly),
    EditorView.editable.of(true),
    EditorView.contentAttributes.of({
      'aria-readonly': String(readOnly),
    }),
  ];
}

/**
 * Small, notes-oriented editing profile. We intentionally do not install
 * drawSelection(): CodeMirror then leaves selection rendering to the browser,
 * preserving the native WebView text-selection and context-menu path.
 */
export function createCoreEditorExtensions({
  presentationCompartment,
  presentation,
  automaticLineDirection,
  readOnly = false,
  calloutsEnabled = true,
  mathEnabled = true,
  mermaidEnabled = true,
  getMathRenderContext = null,
}) {
  if (!presentationCompartment ||
      typeof presentationCompartment.of !== 'function') {
    throw new TypeError('editor_presentation_compartment_required');
  }
  if (!presentation || typeof presentation !== 'object') {
    throw new TypeError('editor_presentation_required');
  }
  if (!automaticLineDirection) {
    throw new TypeError('editor_line_direction_extension_required');
  }
  if (typeof calloutsEnabled !== 'boolean') {
    throw new TypeError('editor_callouts_enabled_must_be_boolean');
  }
  if (typeof mathEnabled !== 'boolean') {
    throw new TypeError('editor_math_enabled_must_be_boolean');
  }
  if (typeof mermaidEnabled !== 'boolean') {
    throw new TypeError('editor_mermaid_enabled_must_be_boolean');
  }

  const activeKeymap = calloutsEnabled
    ? CORE_EDITOR_KEYMAP
    : Object.freeze([...TABLE_KEYMAP, ...markdownKeymap, ...defaultKeymap, ...historyKeymap]);
  const calloutExtensions = calloutsEnabled ? [calloutInteractionExtension] : [];
  const mermaidExtensions = mermaidEnabled ? [mermaidRuntimeExtension] : [];
  const previewExtension = getMathRenderContext || !mathEnabled
    ? createLivePreviewExtension({ calloutsEnabled, mathEnabled, getMathRenderContext })
    : calloutsEnabled
      ? livePreviewExtension
      : livePreviewWithoutCalloutsExtension;

  return [
    EditorView.exceptionSink.of(recordEditorExtensionException),
    history({ minDepth: 100, newGroupDelay: 500 }),
    keymap.of(activeKeymap),
    tableCellPointerExtension,
    highlightSpecialChars(),
    highlightActiveLine(),
    // Install the Markdown-specific Enter/Backspace bindings above, rather
    // than allowing markdown() to add an implicit second keymap. Commands
    // fall through to the standard keymap outside Markdown markup contexts.
    // No indentOnInput or closeBrackets extension is installed: the browser
    // and CodeMirror retain native control of an active IME pre-edit range.
    observantMarkdownSupport,
    ...mermaidExtensions,
    ...calloutExtensions,
    CODE_SYNTAX_HIGHLIGHTING,
    previewExtension,
    EditorView.lineWrapping,
    EditorState.allowMultipleSelections.of(false),
    EditorView.contentAttributes.of({ spellcheck: 'true' }),
    // Keep clipboard operations in CodeMirror's native DOM event pipeline.
    // Normalize platform line endings only; never trim, parse HTML, or send
    // clipboard contents through the Flutter bridge.
    EditorView.clipboardInputFilter.of(normalizeClipboardInput),
    presentationCompartment.of(
      createPresentationExtensions(presentation),
    ),
    readOnlyCompartment.of(createReadOnlyExtensions(readOnly)),
    automaticLineDirection,
    EditorView.perLineTextDirection.of(true),
  ];
}
