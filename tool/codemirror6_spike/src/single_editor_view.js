/**
 * Builds a fresh document state from the authoritative Markdown source.
 *
 * Offsets in CodeMirror and JavaScript strings both use UTF-16 code units, so
 * placing the initial cursor at document.length is consistent for Unicode
 * text, including supplementary-plane characters.
 */
export function createEditorStateFromDocument({
  EditorState,
  document,
  extensions = [],
}) {
  if (!EditorState || typeof EditorState.create !== 'function') {
    throw new TypeError('editor_state_factory_required');
  }
  if (typeof document !== 'string') {
    throw new TypeError('editor_document_must_be_string');
  }
  if (!Array.isArray(extensions)) {
    throw new TypeError('editor_extensions_must_be_array');
  }

  return EditorState.create({
    doc: document,
    selection: { anchor: document.length },
    extensions,
  });
}

/**
 * Maintains a single EditorView for one WebView page.
 *
 * The first document creates the view from its already-populated EditorState.
 * Subsequent document sessions replace only the state, not the DOM view.
 */
export function attachSingleEditorView({
  currentView = null,
  state,
  parent = null,
  createView,
}) {
  if (!state) throw new TypeError('editor_state_required');

  if (currentView) {
    if (typeof currentView.setState !== 'function') {
      throw new TypeError('editor_view_set_state_required');
    }
    currentView.setState(state);
    return { view: currentView, created: false };
  }

  if (!parent) throw new Error('editor_mount_missing');
  if (typeof createView !== 'function') {
    throw new TypeError('editor_view_factory_required');
  }

  const view = createView({ state, parent });
  if (!view || typeof view.setState !== 'function' ||
      typeof view.destroy !== 'function') {
    throw new TypeError('invalid_editor_view');
  }

  return { view, created: true };
}
