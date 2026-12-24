import { EditorState } from '@codemirror/state';

const COMMAND_PREFIXES = Object.freeze({
  heading: '## ',
  bulletList: '- ',
  numberedList: '1. ',
  checklist: '- [ ] ',
  quote: '> ',
});
const SUPPORTED_COMMANDS = new Set([
  'bold', 'italic', 'heading', 'bulletList', 'numberedList',
  'checklist', 'quote', 'code', 'link',
]);

function mapPositionAfterLinePrefixes(doc, position, firstLine, lastLine, prefixLength) {
  let count = 0;
  for (let number = firstLine.number; number <= lastLine.number; number += 1) {
    if (doc.line(number).from <= position) count += 1;
  }
  return position + count * prefixLength;
}

/** Applies a bounded semantic operation to the live EditorState. */
export function applyToolbarCommand({ view, payload, currentRevision, isComposing }) {
  if (!view || !payload || typeof payload !== 'object' ||
      Object.keys(payload).length !== 2 ||
      !Object.prototype.hasOwnProperty.call(payload, 'command') ||
      !Object.prototype.hasOwnProperty.call(payload, 'expectedRevision') ||
      !SUPPORTED_COMMANDS.has(payload.command)) {
    return 'invalid_toolbar_command';
  }
  if (!Number.isSafeInteger(payload.expectedRevision) ||
      payload.expectedRevision < 0 ||
      payload.expectedRevision >= Number.MAX_SAFE_INTEGER ||
      payload.expectedRevision !== currentRevision) {
    return 'stale_editor_revision';
  }
  if (isComposing) return 'composition_active';
  if (view.state.facet(EditorState.readOnly)) return false;

  const currentSelection = view.state.selection.main;
  const from = currentSelection.from;
  const to = currentSelection.to;
  const selected = view.state.sliceDoc(from, to);
  let changes;
  let selection;

  if (Object.prototype.hasOwnProperty.call(COMMAND_PREFIXES, payload.command)) {
    const doc = view.state.doc;
    const firstLine = doc.lineAt(from);
    const endpointLine = doc.lineAt(to);
    const lastLine = to > from && endpointLine.from === to
      ? doc.lineAt(to - 1)
      : endpointLine;
    const prefix = COMMAND_PREFIXES[payload.command];
    changes = [];
    for (let number = firstLine.number; number <= lastLine.number; number += 1) {
      changes.push({ from: doc.line(number).from, insert: prefix });
    }
    const mappedAnchor = mapPositionAfterLinePrefixes(
      doc, currentSelection.anchor, firstLine, lastLine, prefix.length,
    );
    const mappedHead = mapPositionAfterLinePrefixes(
      doc, currentSelection.head, firstLine, lastLine, prefix.length,
    );
    selection = { anchor: mappedAnchor, head: mappedHead };
  } else {
    let prefix = '';
    let suffix = '';
    let placeholder = '';
    switch (payload.command) {
      case 'bold':
        prefix = '**'; suffix = '**'; placeholder = 'bold text'; break;
      case 'italic':
        prefix = '*'; suffix = '*'; placeholder = 'italic text'; break;
      case 'code':
        prefix = '~~~\\n'; suffix = '\\n~~~'; placeholder = 'code'; break;
      case 'link':
        prefix = '['; suffix = '](https://example.com)'; placeholder = 'Link text'; break;
    }
    const inner = selected || placeholder;
    changes = { from, to, insert: prefix + inner + suffix };
    if (selected) {
      const forward = currentSelection.anchor <= currentSelection.head;
      selection = forward
        ? { anchor: from + prefix.length, head: from + prefix.length + inner.length }
        : { anchor: from + prefix.length + inner.length, head: from + prefix.length };
    } else {
      selection = { anchor: from + prefix.length, head: from + prefix.length + inner.length };
    }
  }

  try {
    view.dispatch({ changes, selection, scrollIntoView: true });
    view.focus();
    return true;
  } catch {
    return false;
  }
}
