# Markdown editor — Mermaid Package 5.2

## Scope

Adds source editing and live preview to Mermaid blocks in the existing unified Markdown editor. No secondary document model, persistence path, or undo stack is introduced.

## Editing contract

- Mermaid AST nodes are discovered from the current `NoteMarkdownDocument`.
- Each editing model is bound to the current document revision and exact fenced source slice.
- The editable body range is resolved from the original fence; fence character, length, info string, and surrounding source are preserved.
- Draft text remains transient. Typing in the draft does not mutate canonical Markdown, dirty state, autosave, selection, or document history.
- Live preview uses the 5.1 fail-closed validator. Empty, invalid, unsafe, unsupported, or stale content remains selectable source; only valid safe content reaches `MermaidView`.
- Commit rechecks revision and exact source, then replaces only the body range in one `NoteEditTransaction` with origin `interactive`. The existing document controller owns parsing, history, and persistence.
- Cancel discards the draft without changing document state.

## Safety and recovery

The validator applies the existing safety policy before invoking the installed parser. Unsafe drafts are never passed to the renderer. Parser/renderer errors fall back to source text, and the original fenced block remains canonical until explicit valid commit. A stale revision prevents editing/commit and requires reopening the current block.

## Non-goals

No independent undo/redo, no second Markdown string, no database changes, no renderer replacement, and no speculative parser coordinates.
