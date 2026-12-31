import assert from 'node:assert/strict';
import test from 'node:test';
import { readFile } from 'node:fs/promises';

import {
  defaultKeymap,
  historyKeymap,
  redo,
  undo,
} from '@codemirror/commands';
import { Compartment, EditorState } from '@codemirror/state';
import { EditorView } from '@codemirror/view';

import { automaticLineDirection } from './bidi.js';
import {
  CALLOUT_KEYMAP,
  CORE_EDITOR_KEYMAP,
  createCoreEditorExtensions,
  createReadOnlyExtensions,
  readOnlyCompartment,
  CODE_SYNTAX_HIGHLIGHTING,
  TABLE_STRUCTURE_COMMANDS,
  readEditorExtensionExceptions,
} from './core_editor.js';
import { markdownKeymap } from '@codemirror/lang-markdown';
import { calloutBackspaceCommand, calloutEnterCommand, calloutInteractionExtension } from './callout_interactions.js';
import { observantMarkdownSupport } from './markdown_language.js';
import { livePreviewExtension } from './markdown_live_preview.js';
import { mermaidRuntimeExtension } from './mermaid_runtime_extension.js';
import { normalizeClipboardInput } from './clipboard_input.js';
import { TABLE_KEYMAP, tableCellPointerExtension, tableInsertRowCommand, tableNextCellCommand, tablePreviousCellCommand } from './table_editing.js';

import { DEFAULT_PRESENTATION } from './presentation.js';

function createState(document = '') {
  const presentationCompartment = new Compartment();
  return EditorState.create({
    doc: document,
    extensions: createCoreEditorExtensions({
      presentationCompartment,
      presentation: DEFAULT_PRESENTATION,
      automaticLineDirection,
    }),
  });
}

class StateCommandView {
  constructor(state) {
    this.state = state;
    // CodeMirror StateCommands may extract view.dispatch before invoking it.
    this.dispatch = this.dispatch.bind(this);
  }

  dispatch(transaction) {
    this.state = transaction.state;
  }
}

test('installs table cell pointer mapping in the single CodeMirror view extension set', () => {
  const extensions = createCoreEditorExtensions({
    presentationCompartment: new Compartment(),
    presentation: DEFAULT_PRESENTATION,
    automaticLineDirection,
  });
  assert.ok(extensions.includes(tableCellPointerExtension));
});

test('provides standard Enter, deletion, cursor, selection, undo and redo key bindings', () => {
  const keys = new Set(CORE_EDITOR_KEYMAP.map(binding => binding.key));

  for (const key of [
    'Enter',
    'Backspace',
    'Delete',
    'ArrowLeft',
    'ArrowRight',
    'ArrowUp',
    'ArrowDown',
    'Mod-a',
    'Mod-z',
    'Mod-y',
  ]) {
    assert.ok(keys.has(key), `missing default editor key binding: ${key}`);
  }

  assert.strictEqual(CALLOUT_KEYMAP[0].run, calloutEnterCommand);
  assert.strictEqual(CALLOUT_KEYMAP[1].run, calloutBackspaceCommand);
  assert.deepEqual(
    CORE_EDITOR_KEYMAP.slice(TABLE_KEYMAP.length + CALLOUT_KEYMAP.length, TABLE_KEYMAP.length + CALLOUT_KEYMAP.length + markdownKeymap.length),
    markdownKeymap,
  );
  assert.deepEqual(CORE_EDITOR_KEYMAP.slice(0, TABLE_KEYMAP.length), TABLE_KEYMAP);
  assert.deepEqual(TABLE_KEYMAP.map(binding => binding.key), ['Tab', 'Shift-Tab', 'Enter']);
  assert.strictEqual(TABLE_KEYMAP[0].run, tableNextCellCommand);
  assert.strictEqual(TABLE_KEYMAP[1].run, tablePreviousCellCommand);
  assert.strictEqual(TABLE_KEYMAP[2].run, tableInsertRowCommand);
  assert.strictEqual(CORE_EDITOR_KEYMAP[TABLE_KEYMAP.length].run, calloutEnterCommand);
  assert.strictEqual(
    CORE_EDITOR_KEYMAP.find(binding => binding.key === 'Backspace').run,
    calloutBackspaceCommand,
  );
  for (const key of ['Delete', 'ArrowLeft', 'ArrowRight']) {
    assert.strictEqual(
      CORE_EDITOR_KEYMAP.find(binding => binding.key === key),
      defaultKeymap.find(binding => binding.key === key),
    );
  }
  assert.ok(CORE_EDITOR_KEYMAP.some(binding => binding.run === undo));
  assert.ok(CORE_EDITOR_KEYMAP.some(binding => binding.run === redo));
  assert.ok(CORE_EDITOR_KEYMAP.some(binding => defaultKeymap.includes(binding)));
  assert.ok(CORE_EDITOR_KEYMAP.some(binding => historyKeymap.includes(binding)));
});

test('inserts, replaces and deletes Markdown source with UTF-16 positions intact', () => {
  const source = 'مرحبا 🙂';
  let state = createState(source);

  state = state.update({
    changes: { from: state.doc.length, insert: '\nالسطر الثاني' },
  }).state;
  assert.equal(state.doc.lines, 2);
  assert.equal(state.doc.toString(), 'مرحبا 🙂\nالسطر الثاني');

  state = state.update({
    selection: { anchor: 0, head: 5 },
  }).state;
  assert.equal(
    state.sliceDoc(state.selection.main.from, state.selection.main.to),
    'مرحبا',
  );

  state = state.update({
    changes: {
      from: state.selection.main.from,
      to: state.selection.main.to,
      insert: 'ملاحظة',
    },
  }).state;
  assert.equal(state.doc.toString(), 'ملاحظة 🙂\nالسطر الثاني');

  state = state.update({
    changes: { from: 0, to: 'ملاحظة'.length, insert: '' },
  }).state;
  assert.equal(state.doc.toString(), ' 🙂\nالسطر الثاني');
});

test('Undo and Redo restore the exact document using the configured history extension', () => {
  const view = new StateCommandView(createState('محتوى أصلي 🙂'));
  const original = view.state.doc.toString();

  view.dispatch(view.state.update({
    changes: { from: view.state.doc.length, insert: ' — تعديل' },
  }));
  assert.equal(view.state.doc.toString(), 'محتوى أصلي 🙂 — تعديل');

  assert.equal(undo(view), true);
  assert.equal(view.state.doc.toString(), original);

  assert.equal(redo(view), true);
  assert.equal(view.state.doc.toString(), 'محتوى أصلي 🙂 — تعديل');
});

test('ReadOnly preserves focusable native selection while blocking editing commands', () => {
  const view = new StateCommandView(createState('source'));
  view.dispatch(view.state.update({
    changes: { from: 6, insert: ' edit' },
  }));
  const edited = view.state.doc.toString();

  view.dispatch(view.state.update({
    effects: readOnlyCompartment.reconfigure(createReadOnlyExtensions(true)),
  }));

  assert.equal(view.state.readOnly, true);
  assert.equal(view.state.facet(EditorState.readOnly), true);
  assert.equal(view.state.facet(EditorView.editable), true);
  assert.equal(view.state.doc.toString(), edited);
  assert.equal(undo(view), false);

  view.dispatch(view.state.update({
    effects: readOnlyCompartment.reconfigure(createReadOnlyExtensions(false)),
  }));
  assert.equal(view.state.readOnly, false);
  assert.equal(undo(view), true);
  assert.equal(view.state.doc.toString(), 'source');
});

test('ReadOnly still permits an explicit programmatic replacement transaction', () => {
  const view = new StateCommandView(createState('locked'));
  view.dispatch(view.state.update({
    effects: readOnlyCompartment.reconfigure(createReadOnlyExtensions(true)),
  }));

  view.dispatch(view.state.update({
    changes: { from: 0, to: view.state.doc.length, insert: 'restored' },
  }));
  assert.equal(view.state.doc.toString(), 'restored');
  assert.equal(view.state.readOnly, true);
});

test('configures line wrapping and a single selection range for note editing', () => {
  const extensions = createCoreEditorExtensions({
    presentationCompartment: new Compartment(),
    presentation: DEFAULT_PRESENTATION,
    automaticLineDirection,
  });
  assert.ok(extensions.includes(EditorView.lineWrapping));
  const state = EditorState.create({ doc: 'long line', extensions });
  assert.equal(state.facet(EditorState.allowMultipleSelections), false);
  assert.equal(state.facet(EditorView.perLineTextDirection), true);
});

test('installs the Observant Markdown language support in the core editor', () => {
  const extensions = createCoreEditorExtensions({
    presentationCompartment: new Compartment(),
    presentation: DEFAULT_PRESENTATION,
    automaticLineDirection,
  });

  assert.ok(extensions.includes(observantMarkdownSupport));
  assert.ok(extensions.includes(calloutInteractionExtension));
  assert.ok(extensions.includes(CODE_SYNTAX_HIGHLIGHTING));
  assert.ok(extensions.includes(livePreviewExtension));
});

test('registers a structured exception sink for deactivated CodeMirror view plugins', () => {
  const state = createState('table preview diagnostics');
  const sinks = state.facet(EditorView.exceptionSink);
  assert.equal(sinks.length, 1);
  assert.equal(typeof sinks[0], 'function');
  assert.deepEqual(readEditorExtensionExceptions(), []);
});

test('rejects invalid ReadOnly and incomplete core-editor configuration', () => {
  assert.throws(
    () => createReadOnlyExtensions('true'),
    /editor_read_only_must_be_boolean/,
  );
  assert.throws(
    () => createCoreEditorExtensions({
      presentationCompartment: new Compartment(),
      presentation: DEFAULT_PRESENTATION,
      automaticLineDirection: null,
    }),
    /editor_line_direction_extension_required/,
  );
});

test('keeps CodeMirror content selectable by the native WebView text-selection and clipboard path', async () => {
  const css = await readFile(new URL('./style.css', import.meta.url), 'utf8');
  const contentRule = css.match(/\.cm-content\s*\{[^}]*\}/s)?.[0] ?? '';

  assert.match(contentRule, /user-select:\s*text/);
  assert.match(contentRule, /-webkit-user-select:\s*text/);
  assert.doesNotMatch(contentRule, /user-select:\s*none/);

  const readOnly = createReadOnlyExtensions(true);
  const state = EditorState.create({ doc: 'نص قابل للتحديد 🙂', extensions: readOnly });
  assert.equal(state.facet(EditorState.readOnly), true);
  assert.equal(state.facet(EditorView.editable), true);
});

test('preserves plain-text and multiline Markdown paste as exact source transactions', () => {
  const plainText = 'first line\n\nsecond line';
  let state = createState('beforeafter');
  state = state.update({
    changes: { from: 6, insert: plainText },
    selection: { anchor: 6 + plainText.length, head: 6 + plainText.length },
  }).state;
  assert.equal(state.doc.toString(), 'beforefirst line\n\nsecond lineafter');
  assert.equal(state.selection.main.anchor, 6 + plainText.length);

  const markdown = [
    '## عنوان',
    '',
    '- بند أول',
    '- بند ثان',
    '',
    '| الاسم | القيمة |',
    '| --- | --- |',
    '| Observant | 42 |',
    '',
    '[مرجع](https://example.invalid/path)',
    '![صورة مرجعية](obsidian://open?vault=private&file=image.png)',
  ].join('\n');
  state = createState('startend');
  state = state.update({
    changes: { from: 5, insert: markdown },
    selection: { anchor: 5 + markdown.length, head: 5 + markdown.length },
  }).state;
  assert.equal(state.doc.toString(), 'start' + markdown + 'end');
  assert.equal(state.doc.toString().includes('![صورة مرجعية](obsidian://open?vault=private&file=image.png)'), true);
  assert.equal(state.selection.main.anchor, 5 + markdown.length);
});


test('normalizes clipboard line endings without changing Markdown or Unicode content', () => {
  const pasted = [
    'عنوان عربي مُشكّل 🙂',
    '',
    '- بند أول',
    '- بند ثان',
    '',
    '| الاسم | القيمة |',
    '| --- | --- |',
    '| Observant | 42 |',
    '',
    '[رابط](https://example.invalid)',
    '![صورة](obsidian://open?file=photo.png)',
  ].join('\r\n');

  const normalized = normalizeClipboardInput(pasted);
  assert.equal(normalized, pasted.replace(/\r\n/g, '\n'));
  assert.equal(normalized.includes('\n\n'), true);
  assert.equal(normalized.includes('🙂'), true);
  assert.equal(normalized.includes('مُشكّل'), true);
  assert.equal(normalized.includes('![صورة](obsidian://open?file=photo.png)'), true);
});

test('clipboard normalization preserves whitespace and does not reinterpret rich text', () => {
  const source = '  leading spaces\rtrailing spaces  \r\n\t\n';
  assert.equal(normalizeClipboardInput(source), '  leading spaces\ntrailing spaces  \n\t\n');
  assert.equal(normalizeClipboardInput('**bold** <script>alert(1)</script>'), '**bold** <script>alert(1)</script>');
});

test('rejects non-string clipboard input at the extension boundary', () => {
  assert.throws(() => normalizeClipboardInput(null), /clipboard_text_must_be_string/);
});


test('exposes read-only state to assistive technology without disabling selection', () => {
  const state = EditorState.create({
    doc: 'نص للقراءة',
    extensions: [
      ...createReadOnlyExtensions(true),
      EditorView.contentAttributes.of({
        role: 'textbox',
        'aria-label': 'محتوى الملاحظة',
        'aria-multiline': 'true',
      }),
    ],
  });
  assert.equal(state.facet(EditorState.readOnly), true);
  assert.equal(state.facet(EditorView.editable), true);
  assert.ok(state.facet(EditorView.contentAttributes).some(attributes => attributes['aria-readonly'] === 'true'));
  assert.ok(state.facet(EditorView.contentAttributes).some(attributes => attributes.role === 'textbox'));
});


test('Callout opt-out preserves Core Editor and leaves its Markdown source unchanged', () => {
  const extensions = createCoreEditorExtensions({
    presentationCompartment: new Compartment(),
    presentation: DEFAULT_PRESENTATION,
    automaticLineDirection,
    calloutsEnabled: false,
  });
  assert.ok(!extensions.includes(calloutInteractionExtension));
  assert.ok(extensions.includes(observantMarkdownSupport));
  assert.ok(extensions.includes(CODE_SYNTAX_HIGHLIGHTING));
  const source = '> [!NOTE] Title\n> Body';
  const state = EditorState.create({ doc: source, extensions });
  assert.equal(state.doc.toString(), source);
});

test('rejects invalid independent Callout feature settings', () => {
  assert.throws(
    () => createCoreEditorExtensions({
      presentationCompartment: new Compartment(),
      presentation: DEFAULT_PRESENTATION,
      automaticLineDirection,
      calloutsEnabled: 'false',
    }),
    /editor_callouts_enabled_must_be_boolean/,
  );
});


test('keeps table commands installed when Callout interactions are disabled', () => {
  const extensions = createCoreEditorExtensions({
    presentationCompartment: new Compartment(),
    presentation: DEFAULT_PRESENTATION,
    automaticLineDirection,
    calloutsEnabled: false,
  });
  assert.ok(extensions.some(extension => extension));
  const source = '| A | B |\n| --- | --- |\n| one | two |';
  const view = {
    state: EditorState.create({ doc: source, selection: { anchor: source.indexOf('one') }, extensions }),
    dispatch(spec) { this.state = this.state.update(spec).state; },
  };
  assert.equal(tableNextCellCommand(view), true);
  assert.equal(view.state.selection.main.head, source.indexOf('two'));
});


test('exposes structural table commands through the shared Core Editor API', () => {
  assert.equal(typeof TABLE_STRUCTURE_COMMANDS.insertColumn, 'function');
  assert.equal(typeof TABLE_STRUCTURE_COMMANDS.deleteColumn, 'function');
  assert.equal(typeof TABLE_STRUCTURE_COMMANDS.deleteRow, 'function');
});


test('Mermaid opt-out keeps the core editor and exact fenced Markdown source editable', () => {
  const source = 'before\n\n```mermaid\nflowchart TD\n A --> B\n```\n\nafter';
  const extensions = createCoreEditorExtensions({
    presentationCompartment: new Compartment(),
    presentation: DEFAULT_PRESENTATION,
    automaticLineDirection,
    mermaidEnabled: false,
  });
  assert.equal(extensions.includes(mermaidRuntimeExtension), false);
  assert.ok(extensions.includes(observantMarkdownSupport));
  assert.ok(extensions.includes(CODE_SYNTAX_HIGHLIGHTING));
  const state = EditorState.create({ doc: source, extensions });
  assert.equal(state.doc.toString(), source);
});

test('rejects invalid independent Mermaid feature settings', () => {
  assert.throws(
    () => createCoreEditorExtensions({
      presentationCompartment: new Compartment(),
      presentation: DEFAULT_PRESENTATION,
      automaticLineDirection,
      mermaidEnabled: 'false',
    }),
    /editor_mermaid_enabled_must_be_boolean/,
  );
});

test('rejects invalid independent Math feature settings', () => {
  assert.throws(
    () => createCoreEditorExtensions({
      presentationCompartment: new Compartment(),
      presentation: DEFAULT_PRESENTATION,
      automaticLineDirection,
      mathEnabled: 'false',
    }),
    /editor_math_enabled_must_be_boolean/,
  );
});
