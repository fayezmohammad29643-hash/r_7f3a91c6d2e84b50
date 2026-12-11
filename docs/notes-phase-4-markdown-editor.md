# Notes Phase 4 — Direct Markdown editor

> **Historical phase record — superseded where it describes the retired Quill/NoteBlock implementation.** This document is retained for audit context, not as the current architecture or an active implementation requirement. The current contract is [Observant Markdown Specification](notes-markdown-specification.md); see [the Markdown-first architecture](architecture/observant-notes-markdown-first.md) for the final system.


**Status:** Implemented on `feature/observant-phase-0-diagnostics-copy`

## Phase 4 responsibilities

The Phase 0 migration audit assigns Phase 4 two deliverables: direct Markdown editing and preview.

- The note body is edited in one `TextEditingController` whose text is the exact Markdown source. No Quill Delta, NoteBlock list, serialized AST or second body buffer participates in editing.
- Formatting toolbar actions insert Markdown delimiters and list/heading prefixes into the same source buffer.
- Enter continues list, task-list, ordered-list, quote and indentation markers; a second Enter on an empty list item exits the list.
- Preview reparses the current source with `NoteMarkdownEngine` and renders `NoteMarkdownView`. It is read-only and does not replace or normalize the source.
- Arabic/English direction is inferred for the editor input; code fragments and mixed-direction rendering are delegated to the Phase 3 renderer.
- The previous `NotePageEditorScreen` constructor remains as a compatibility facade, but it now opens `NoteMarkdownEditorScreen`. Category, Explore, knowledge-graph, context-launch and link-navigation entry points all lead to the Markdown editor.

## Persistence boundary

A minimal versioned Markdown write path and debounced save glue currently support the editor's usable integration. They are preliminary groundwork only. The full Phase 5 scope remains separate: autosave/recovery guarantees, revision snapshots and retention, conflict handling across editor sessions, and the complete Metadata persistence contract. A successful Phase 4 check must not be reported as completion of Phase 5.

## Explicit later-phase boundaries

- Phase 5: canonical save/autosave/recovery/revisions and independent Metadata writes.
- Phase 6: Markdown-derived search/reference/backlink indexes and rebuild behavior.
- Phase 7: attachment URI lookup, ownership/file-existence validation, actual image/file rendering and retention-aware cleanup.
- Phase 8: Markdown templates and import/export.
- Phase 9: remove legacy Quill/NoteBlock models, APIs, converters and dependencies.
- Phase 10: full end-to-end migration, broad static analysis, all tests and platform builds.

Image/file selection currently copies bytes into app-managed storage and inserts stable `observant-attachment://ID` references. The Markdown renderer deliberately shows a safe placeholder until the Phase 7 resolver is implemented.

## Verification

The Phase 4 CI gate checks formatting, focused analysis of the Markdown editor and public navigation adapters, parser/renderer regressions, repository transaction/version behavior, editor widget behavior and legacy-route delegation. It does not claim a full application platform build or a real-device IME/accessibility pass.
