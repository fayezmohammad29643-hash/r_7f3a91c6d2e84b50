const COMMANDS = new Set([
  'bold', 'italic', 'heading', 'bulletList', 'numberedList',
  'checklist', 'quote', 'code', 'link',
]);

function selectedRange(view) {
  const selection = view.state.selection.main;
  return { from: selection.from, to: selection.to, selected: view.state.sliceDoc(selection.from, selection.to) };
}

function linePrefix(view, prefix) {
  const { from, to } = selectedRange(view);
  const doc = view.state.doc;
  const first = doc.lineAt(from);
  const last = doc.lineAt(to);
  const changes = [];
  for (let number = first.number; number <= last.number; number += 1) {
    const line = doc.line(number);
    changes.push({ from: line.from, insert: prefix });
  }
  const map = view.state.changes ? null : undefined;
  const selection = { anchor: from + prefix.length, head: to + prefix.length * changes.length };
  return { changes, selection };
}

export function applyToolbarCommand({ view, payload, currentRevision, isComposing }) {
  if (!view || !payload || typeof payload !== 'object' ||
      !COMMANDS.has(payload.command) ||
      !Number.isSafeInteger(payload.expectedRevision) ||
      payload.expectedRevision < 0 ||
      payload.expectedRevision !== currentRevision) return 'stale_editor_revision';
  if (isComposing) return 'composition_active';
  if (view.state.readOnly) return false;

  const { from, to, selected } = selectedRange(view);
  let changes;
  let selection;
  if (payload.command === 'heading' || payload.command === 'bulletList' ||
      payload.command === 'numberedList' || payload.command === 'checklist' ||
      payload.command === 'quote') {
    const prefix = ({
      heading: '## ', bulletList: '- ', numberedList: '1. ',
      checklist: '- [ ] ', quote: '> ',
    })[payload.command];
    const doc = view.state.doc;
    const first = doc.lineAt(from);
    const last = doc.lineAt(to);
    changes = [];
    let added = 0;
    for (let number = first.number; number <= last.number; number += 1) {
      const line = doc.line(number);
      changes.push({ from: line.from, insert: prefix });
      added += prefix.length;
    }
    selection = { anchor: from + prefix.length, head: to + added };
  } else {
    let prefix = '', suffix = '', placeholder = '';
    switch (payload.command) {
      case 'bold': prefix = '**'; suffix = '**'; placeholder = 'bold text'; break;
      case 'italic': prefix = '*'; suffix = '*'; placeholder = 'italic text'; break;
      case 'code': prefix = '~~~\\n'; suffix = '\\n~~~'; placeholder = 'code'; break;
      case 'link': prefix = '['; suffix = '](https://example.com)'; placeholder = 'Link text'; break;
    }
    const inner = selected || placeholder;
    changes = { from, to, insert: prefix + inner + suffix };
    selection = selected
      ? { anchor: from + prefix.length + inner.length + suffix.length, head: from + prefix.length + inner.length + suffix.length }
      : payload.command === 'link'
        ? { anchor: from + prefix.length, head: from + prefix.length + inner.length }
        : { anchor: from + prefix.length, head: from + prefix.length + inner.length };
  }
  try {
    view.dispatch({ changes, selection, scrollIntoView: true });
    view.focus();
    return true;
  } catch {
    return false;
  }
}
