# Markdown Editor — Mermaid Package 5.3

## Status

Implementation scope for hardening the Mermaid editor/preview path after Packages 5.1 and 5.2. This package closes renderer-recovery and end-to-end integration gaps without adding another document model or persistence mechanism.

## Scope

- Keep validation results revision-scoped to the current Mermaid model and avoid rerunning the synchronous Mermaid parser on unrelated widget rebuilds.
- Make renderer failures deterministic: when the current preview cannot render, show its exact selectable Mermaid source rather than retaining a previously rendered diagram that no longer represents the current draft.
- Prove the editable surface is wired into the live Markdown editor, that drafts remain transient, and that commits use exactly one shared interactive document transaction.
- Prove that a source revision change invalidates an open draft before it can be committed.
- Exercise CRLF documents and non-default fence lengths while preserving the original fence, info string, line-ending convention, and surrounding Markdown.
- Verify shared undo/redo behavior through the canonical document controller.

## Source and transaction invariants

- The Markdown source owned by NoteMarkdownDocumentController remains the only canonical in-memory document source.
- note_pages.content_md remains the only durable Markdown body.
- Draft text is transient and never updates dirty state, autosave, or history before explicit commit.
- Commit replaces only the verified Mermaid body range, checks the expected revision and exact source slice, and produces one NoteEditTransaction with origin interactive.
- The fence marker, marker length, info string, line endings, and source outside the Mermaid body remain unchanged.
- Cancel and failed/stale validation do not mutate the document or its history.
- Parser diagnostics remain content-free; unsafe input is not passed to the Mermaid parser or renderer.
- No database schema, Supabase policy, or persistence behavior is changed.

## CRLF source-map hardening

The semantic Markdown parser and the source-span parser must consume the same
newline-normalized input. The prepared-source adapter now normalizes CRLF and
lone CR to LF once, while composing a UTF-16 boundary map back to the untouched
canonical source. Source ranges therefore continue to slice the exact original
Markdown, including CRLF pairs, and are not estimated from normalized text.
This fixes fenced Mermaid block discovery with CRLF documents without changing
the persisted source or its line-ending convention.

The CRLF/four-character-fence widget regression is an acceptance test for the
full path: AST discovery, revision-bound model creation, transient edit,
validated commit, and shared undo/redo.

## Renderer recovery

MermaidView is configured not to retain a last-good scene after a render failure. This is intentional for source editing: showing an old diagram beside a changed source can misrepresent the current draft. The renderer errorBuilder therefore presents the exact source as selectable text. Successful rendering continues to use the installed Mermaid dependency and the existing fail-closed validator.

The widget reuses its initial model validation between unrelated rebuilds. Validation is refreshed when a draft changes, when a new revision-bound editor is created, or when the user explicitly begins/cancels an edit; it is not repeated on every unrelated build.

## Regression coverage

Focused Mermaid widget coverage includes:

- Explicit commit, cancel, unsafe-draft gating, and stale-model rejection.
- CRLF source preservation with a four-character tilde fence, including undo/redo.
- Renderer failure fallback to selectable source.
- No repeated parser invocation on unrelated rebuilds.
- Integration through NoteMarkdownLiveEditor with one canonical document controller and one shared history.
- One-transaction Mermaid body commit followed by shared undo/redo.
- Rejection of an open draft after an external source revision change.

## Non-goals

- No second Markdown source, AST, document controller, or undo/redo stack.
- No per-block durable state or new database columns.
- No renderer replacement, external JavaScript execution, WebView, network fetching, or callbacks.
- No claims about Android/iOS device profiling or visual performance beyond the CI checks.
