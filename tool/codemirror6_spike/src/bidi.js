import { Decoration, ViewPlugin } from '@codemirror/view';

// HTML's dir="auto" delegates paragraph base-direction detection to the
// browser's Unicode bidirectional implementation. CodeMirror then reads the
// computed direction through perLineTextDirection for cursor movement/layout.
const automaticDirection = Decoration.line({
  attributes: { dir: 'auto' },
});

function buildVisibleLineDecorations(view) {
  const decorations = [];
  let previousLineFrom = -1;
  const document = view.state.doc;

  for (const range of view.visibleRanges) {
    // visibleRanges are half-open. An empty range contributes no rendered
    // text, and a range ending at the next line's start must not decorate it.
    if (range.to <= range.from) continue;
    let position = range.from;
    while (position < range.to) {
      const line = document.lineAt(position);
      if (line.from !== previousLineFrom) {
        decorations.push(automaticDirection.range(line.from));
        previousLineFrom = line.from;
      }

      if (line.to >= range.to || line.to >= document.length) break;
      position = line.to + 1;
    }
  }

  return Decoration.set(decorations, true);
}

export class AutomaticLineDirectionPlugin {
  constructor(view) {
    this.decorations = buildVisibleLineDecorations(view);
  }

  update(update) {
    if (update.docChanged || update.viewportChanged) {
      this.decorations = buildVisibleLineDecorations(update.view);
    }
  }
}

export const automaticLineDirection = ViewPlugin.fromClass(
  AutomaticLineDirectionPlugin,
  {
    decorations: (plugin) => plugin.decorations,
  },
);
