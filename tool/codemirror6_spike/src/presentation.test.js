import assert from 'node:assert/strict';
import test from 'node:test';
import { EditorView } from '@codemirror/view';

import {
  Compartment,
  EditorSelection,
  EditorState,
  StateField,
} from '@codemirror/state';
import {
  createPresentationExtensions,
  DEFAULT_PRESENTATION,
  normalizePresentation,
  accessibleFocusIndicator,
} from './presentation.js';

test('normalizes the exact bounded Flutter presentation schema', () => {
  const normalized = normalizePresentation({ ...DEFAULT_PRESENTATION });
  assert.ok(normalized);
  assert.equal(normalized.brightness, 'light');
  assert.equal(normalized.languageTag, 'en');
  assert.equal(normalized.fontSize, 16);
  assert.equal(normalized.viewportHeight, 0);
});

test('rejects unknown fields and unsafe theme or locale values', () => {
  for (const change of [
    { unexpected: true },
    { brightness: 'system' },
    { languageTag: 'ar"><script>' },
    { fontFamily: 'url(https://attacker.invalid)' },
    { surface: 'red; background-image:url(https://attacker.invalid)' },
    { fontSize: 1000 },
    { lineHeight: Number.NaN },
    { viewportHeight: 90000 },
    { keyboardInsetBottom: -1 },
    { keyboardVisible: 'true' },
  ]) {
    assert.equal(
      normalizePresentation({ ...DEFAULT_PRESENTATION, ...change }),
      null,
    );
  }
});

test('theme reconfiguration preserves document, selection and surrounding state fields', () => {
  const original = {
    ...DEFAULT_PRESENTATION,
    languageTag: 'ar',
    fallbackDirection: 'rtl',
  };
  const updated = {
    ...DEFAULT_PRESENTATION,
    brightness: 'dark',
    languageTag: 'en',
    fontSize: 21,
    surface: '#101318',
    foreground: '#F4F6F8',
  };
  const compartment = new Compartment();
  const retainedField = StateField.define({
    create: () => 'retained',
    update: (value) => value,
  });
  const document = '# محفوظ كما هو\n\nمرحبا CodeMirror 🙂';
  const selection = EditorSelection.range(4, 10);
  const initialState = EditorState.create({
    doc: document,
    selection,
    extensions: [
      compartment.of(createPresentationExtensions(original)),
      retainedField,
    ],
  });

  const nextState = initialState.update({
    effects: compartment.reconfigure(createPresentationExtensions(updated)),
  }).state;

  assert.equal(nextState.doc.toString(), document);
  assert.equal(nextState.selection.main.anchor, selection.anchor);
  assert.equal(nextState.selection.main.head, selection.head);
  assert.equal(nextState.doc, initialState.doc);
  assert.equal(nextState.field(retainedField), 'retained');
});


test('keeps a visible focus indicator at or above 3:1 contrast', () => {
  const lowContrastAccent = {
    ...DEFAULT_PRESENTATION,
    surface: '#FFFFFF',
    accent: '#EEEEEE',
  };
  assert.equal(accessibleFocusIndicator(lowContrastAccent), '#000000');

  const darkSurface = {
    ...DEFAULT_PRESENTATION,
    surface: '#101010',
    accent: '#202020',
  };
  assert.equal(accessibleFocusIndicator(darkSurface), '#FFFFFF');

  const accessibleAccent = {
    ...DEFAULT_PRESENTATION,
    surface: '#FFFFFF',
    accent: '#3659A9',
  };
  assert.equal(accessibleFocusIndicator(accessibleAccent), '#3659A9');
});

test('exposes a localized multiline textbox semantic role to WebView accessibility', () => {
  const arabic = EditorState.create({
    doc: 'محتوى الملاحظة',
    extensions: createPresentationExtensions({
      ...DEFAULT_PRESENTATION,
      languageTag: 'ar',
      fallbackDirection: 'rtl',
    }),
  });
  const english = EditorState.create({
    doc: 'Note content',
    extensions: createPresentationExtensions(DEFAULT_PRESENTATION),
  });

  assert.deepEqual(arabic.facet(EditorView.contentAttributes), [{
    dir: 'rtl',
    lang: 'ar',
    role: 'textbox',
    'aria-label': 'محتوى الملاحظة',
    'aria-multiline': 'true',
  }]);
  assert.equal(english.facet(EditorView.contentAttributes)[0]['aria-label'], 'Note content');
});
