# Markdown editor rebuild — Phase 1 baseline and architecture map

This document records the repository inspection and the source-of-truth decisions for Phase 1. It separates parser-provided semantic ranges from syntax-token ranges that can be verified directly against the original Markdown source.

## Current data flow

`NoteMarkdownEditorScreen`
- Owns one `NoteMarkdownDocumentController` for the canonical in-memory body state, along with metadata controllers, focus, attachment staging, save lifecycle, and autosave.
- Reads the body only from `_document.state.source`; formatting actions, imports, history restores, typing, and undo/redo all update this state.
- Sends the saved Markdown string to `NotesRepository.saveMarkdownContent`.

`NoteMarkdownLiveEditor`
- Parses source with `NoteMarkdownEngine`, renders inactive blocks through `NoteMarkdownView`, and opens only the active block's original source in a temporary local `TextEditingController`.
- That local controller is an input adapter, not a second document model. It converts local selection and IME composition offsets to full-document UTF-16 offsets and emits the complete source value to `NoteMarkdownDocumentController`.
- Keyboard undo/redo shortcuts call the document controller's history callbacks; the body does not use an independent TextField undo stack.

`NoteMarkdownDocumentController`
- Is the only in-memory owner of editable body source, source-space selection, composing range, revision, AST, decorations, position map, invalidated ranges, dirty state, and bounded undo/redo history.
- Applies text edits through `NoteEditTransaction`. Flutter editing values are reduced to one grapheme-safe source edit before the same transaction path is used.
- Rebuilds the full AST and derived state synchronously after each source edit in Phase 1. Incremental parsing remains Phase 2 work.

`NoteMarkdownEngine`
- Uses `package:markdown` with the GitHub Flavored Markdown extension set.
- Prepares supported Observant syntax, parses the full document, maps parser nodes back to source, normalizes extension nodes, attaches anchors, validates footnotes/Mermaid, and extracts references.
- The current package AST does not provide original-source token spans. The engine's semantic node mapper therefore remains a best-effort text-to-source mapper and can fall back to a parent/line range. Do not interpret every semantic `node.range` as a parser-authored exact span.

`NoteMarkdownAstMetadata`
- Adds deterministic, transient node identities.
- Records syntax spans only where a literal source marker can be positively matched and bounded in the original source. Nested delimiters are assigned without claiming already-allocated parent markers.
- Uses a fail-closed rule: when a delimiter pair or source position is ambiguous, it leaves that syntax visible instead of hiding an estimated range. Syntax metadata is not a source rewrite and is not persisted.

`NoteMarkdownRenderer`
- Remains a read-only Flutter renderer over the AST.
- Continues to provide the existing Toggle, Callout, table, code, math, Mermaid, and inline rendering behavior.
- Does not resolve local files or remote resources directly; those concerns remain delegated through injected callbacks.

## Persistence boundary

- Canonical durable body: `note_pages.content_md`.
- Canonical body model: `NotePage.contentMd`.
- Save boundary: `NotesRepository.saveMarkdownContent`.
- Saves remain transactional, use `contentVersion` optimistic concurrency, capture Markdown revisions, and validate page-owned managed attachments.
- FTS5 is a disposable search index rebuilt from canonical page content; it is not a second body store.
- Phase 1 adds no schema migration, no parallel durable body, and no serialized AST, decorations, position map, or editor history.

## Existing behavior preserved

- Markdown/GFM parsing and the current Observant extensions.
- Existing renderer behavior, including Toggle expansion.
- Attachment resolution, ownership, cleanup, import/export, revision history, and autosave retry/flush lifecycle.
- Search/reference indexing and optimistic content-version conflict detection.
- The existing block-oriented editor remains in place as the editing surface while the document-state foundation is validated. This phase does not claim that the final Live Preview UX has shipped.

## Phase 1 implementation contract

1. One source-centric document state for body, selection, composing range, revision, AST, decorations, position map, invalidation, dirty state, and history.
2. One transaction path for source edits, with stale-revision protection and bounded undo/redo.
3. Stable AST identity and exact literal syntax-token spans when source markers can be validated; ambiguous markers stay visible. Semantic node ranges remain separately identified as best-effort until a future source-aware parser replaces the mapper.
4. Source/display mapping uses Flutter-compatible UTF-16 offsets and explicit boundary bias, with extended-grapheme snapping for caret, selection, composition, and edits.
5. Regression coverage for Arabic and mixed RTL/LTR content, emoji/ZWJ, combining marks, escaped markup, inline code, nested markup, history, and full-source editor callbacks.
6. Preserve the canonical `note_pages.content_md` persistence boundary and all existing save/concurrency invariants.

## Decisions

- Use UTF-16 code-unit offsets at the Flutter adapter boundary because Flutter selections use them.
- Apply grapheme-boundary snapping as a separate operation; never treat one UTF-16 code unit as a user-perceived character.
- Parse synchronously and fully after Phase 1 transactions. Incremental parsing is Phase 2 and must be proven equivalent to full parsing.
- Keep document state independent of Widgets where practical; isolate Flutter selection adapters in the editor layer.
- Treat decorations and position maps as immutable derived values for a parsed document revision.
- Preserve the original Markdown string code-unit-for-code-unit; AST enrichment never normalizes or rewrites it.
- Keep the existing renderer and block-oriented editing surface; Phase 1 establishes the editing-state contract rather than replacing the full UX.

## Delivery boundary

This document describes Phase 1 only. The shared draft pull request remains open while the subsequent planned phases are implemented; Phase 1 does not imply that the five-phase editor rebuild is complete.
