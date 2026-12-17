# Phase 4 — Package 6.2: Code Editing UI & Integration

## Scope

Integrate the 6.1 source-mapping/controller foundation into the existing unified Markdown Live Editor. The implementation adds a focused code-block card without introducing another document, persistence store, or undo stack.

## User experience

- Eligible fenced ordinary code blocks are projected as source-backed cards alongside the existing Math, Mermaid, table, and callout interactions.
- Each card shows the language and selectable source, supports copy-to-clipboard, and opens a transient editing form.
- The form exposes independent body and language commits. This keeps each intent narrow and avoids composing two edits against one now-stale revision-bound session.
- Cancel discards the local draft. Typing in the card does not mutate canonical Markdown, dirty state, autosave, selection, or document history.
- Body and language commits use the 6.1 controller and shared interactive transaction helper. Successful commits notify the existing editor host so the normal document/autosave pipeline observes the change.
- Stale revisions and serializer rejections are surfaced without applying a partial edit.

## Integration boundary

- `NoteMarkdownLiveEditor` discovers ordinary `codeBlock` AST nodes and builds a card only when the 6.1 source mapper can verify the exact current node and source slice.
- Unsupported container-prefixed, indented, malformed, or ambiguous forms remain editable in the unified source TextField; the UI does not guess or rewrite their prefixes.
- The card is transient UI state only. It does not own the canonical Markdown source, document history, persistence, or a parallel editor session.
- Math and Mermaid aliases remain excluded from ordinary Code Block language changes and continue to use their dedicated editors.
- No database, Supabase/RLS, schema, or persistence changes are included.

## Regression coverage

- Widget tests verify transient body drafts, explicit commit, undo, cancel, and language-only commit.
- Live-editor integration tests verify card discovery, shared transaction labels/origin, undo/redo, and fail-closed behavior for unsupported container code.
- Existing 6.1 serializer/controller suites continue to cover fence collision, LF/CRLF preservation, stale revision, IME composition, and source-range invariants.

## Validation

Validation is tracked by GitHub Actions on the implementation branch. The package is complete only after changed-Dart formatting, full Flutter analysis, and the complete Flutter test suite pass on the final documentation-inclusive head commit. No APK/device build or physical-device profiling is claimed by this package.
