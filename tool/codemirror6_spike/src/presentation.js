import { EditorView } from '@codemirror/view';

export const DEFAULT_PRESENTATION = Object.freeze({
  brightness: 'light',
  languageTag: 'en',
  fallbackDirection: 'ltr',
  fontSize: 16,
  lineHeight: 1.65,
  fontFamily: 'monospace',
  surface: '#FFFFFF',
  foreground: '#202124',
  muted: '#5F6368',
  accent: '#3659A9',
  border: '#DADCE0',
  selectionBackground: '#DCE7FF',
  activeLineBackground: '#F5F7FA',
  gutterBackground: '#F8F9FA',
  gutterForeground: '#6B7280',
  cursor: '#202124',
  viewportWidth: 0,
  viewportHeight: 0,
  devicePixelRatio: 1,
  safeAreaTop: 0,
  safeAreaBottom: 0,
  keyboardInsetBottom: 0,
  keyboardVisible: false,
});

const PRESENTATION_KEYS = Object.keys(DEFAULT_PRESENTATION);
const COLOR_KEYS = [
  'surface',
  'foreground',
  'muted',
  'accent',
  'border',
  'selectionBackground',
  'activeLineBackground',
  'gutterBackground',
  'gutterForeground',
  'cursor',
];
const SAFE_LANGUAGE_TAG = /^[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*$/;
const SAFE_COLOR = /^#[0-9A-Fa-f]{6}$/;

function inRange(value, minimum, maximum) {
  return typeof value === 'number' &&
    Number.isFinite(value) &&
    value >= minimum &&
    value <= maximum;
}

/// Accepts only the versioned primitive presentation schema sent by Flutter.
/// No arbitrary CSS strings, class names, or HTML reach the WebView.
export function normalizePresentation(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null;

  const keys = Object.keys(value);
  if (keys.length !== PRESENTATION_KEYS.length ||
      keys.some((key) => !PRESENTATION_KEYS.includes(key))) {
    return null;
  }

  if ((value.brightness !== 'light' && value.brightness !== 'dark') ||
      typeof value.languageTag !== 'string' ||
      value.languageTag.length > 35 ||
      !SAFE_LANGUAGE_TAG.test(value.languageTag) ||
      (value.fallbackDirection !== 'ltr' &&
       value.fallbackDirection !== 'rtl') ||
      !inRange(value.fontSize, 12, 64) ||
      !inRange(value.lineHeight, 1.2, 2.2) ||
      (value.fontFamily !== 'system' &&
       value.fontFamily !== 'monospace') ||
      !COLOR_KEYS.every((key) =>
        typeof value[key] === 'string' && SAFE_COLOR.test(value[key])) ||
      !inRange(value.viewportWidth, 0, 4096) ||
      !inRange(value.viewportHeight, 0, 8192) ||
      !inRange(value.devicePixelRatio, 0.5, 8) ||
      !inRange(value.safeAreaTop, 0, 512) ||
      !inRange(value.safeAreaBottom, 0, 512) ||
      !inRange(value.keyboardInsetBottom, 0, 2048) ||
      typeof value.keyboardVisible !== 'boolean') {
    return null;
  }

  return Object.freeze({ ...value });
}

/// Theme extension is kept in a CodeMirror Compartment. Reconfiguring this
/// extension changes the visual contract without replacing EditorState,
/// document text, selection, history, composition, or the EditorView.
function colorLuminance(hex) {
  const channels = hex.slice(1).match(/.{2}/g).map(channel => {
    const value = parseInt(channel, 16) / 255;
    return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2];
}

function contrastRatio(first, second) {
  const values = [colorLuminance(first), colorLuminance(second)].sort((a, b) => b - a);
  return (values[0] + 0.05) / (values[1] + 0.05);
}

/// Focus indicators require at least 3:1 contrast against the editor surface.
/// Preserve the theme accent when it qualifies; otherwise choose the stronger
/// of black and white. Inputs have passed the strict hex color schema.
export function accessibleFocusIndicator(presentation) {
  if (contrastRatio(presentation.accent, presentation.surface) >= 3) {
    return presentation.accent;
  }
  return contrastRatio('#000000', presentation.surface) >=
      contrastRatio('#FFFFFF', presentation.surface)
    ? '#000000'
    : '#FFFFFF';
}

export function createPresentationTheme(presentation) {
  const fontFamily = presentation.fontFamily === 'system'
    ? 'system-ui, sans-serif'
    : 'ui-monospace, SFMono-Regular, Menlo, monospace';

  return EditorView.theme({
    '&': {
      height: '100%',
      color: presentation.foreground,
      backgroundColor: presentation.surface,
      fontSize: `${presentation.fontSize}px`,
      '--cm-focus-indicator': accessibleFocusIndicator(presentation),
    },
    '.cm-scroller': {
      fontFamily,
      lineHeight: String(presentation.lineHeight),
      overflow: 'auto',
      overscrollBehavior: 'contain',
    },
    '.cm-content': {
      minHeight: '100%',
      boxSizing: 'border-box',
      padding: '8px 12px 24px',
      fontFamily,
      whiteSpace: 'pre-wrap',
      overflowWrap: 'anywhere',
      userSelect: 'text',
      WebkitUserSelect: 'text',
      caretColor: presentation.cursor,
    },
    '.cm-activeLine': {
      backgroundColor: presentation.activeLineBackground,
    },
    '.cm-tooltip': {
      backgroundColor: presentation.surface,
      color: presentation.foreground,
      border: `1px solid ${presentation.border}`,
    },
    '.cm-tooltip-autocomplete ul li[aria-selected]': {
      backgroundColor: presentation.selectionBackground,
      color: presentation.foreground,
    },
  }, { dark: presentation.brightness === 'dark' });
}

/// Reconfigures visual theme and semantic content attributes together. Keeping
/// them in one Compartment ensures locale/direction updates are atomic with the
/// corresponding visual contract while preserving the current document state
/// and EditorView instead of creating a new editor.
export function createPresentationExtensions(presentation) {
  return [
    createPresentationTheme(presentation),
    EditorView.contentAttributes.of({
      dir: presentation.fallbackDirection,
      lang: presentation.languageTag,
      role: 'textbox',
      'aria-label': presentation.languageTag.toLowerCase().startsWith('ar')
        ? 'محتوى الملاحظة'
        : 'Note content',
      'aria-multiline': 'true',
    }),
  ];
}
