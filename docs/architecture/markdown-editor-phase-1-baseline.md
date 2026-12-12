# Markdown editor rebuild — Phase 1 baseline and architecture map

This document records the repository inspection required by Phase 1. It is a map of the existing implementation, not a replacement design specification. The five-phase implementation plan remains authoritative.

## Current data flow

`NoteMarkdownEditorScreen`
- Owns the editing TextEditingController, metadata controllers, FocusNode, undo/redo snapshots, attachment staging, save lifecycle, and autosave coordinator.
- Uses `NoteMarkdownLiveEditor` as the current editing surface.
- Sends Markdown source to `NotesRepository.saveMarkdownContent`.

`NoteMarkdownLiveEditor`
- Parses the source with `NoteMarkdownEngine`.
- Renders non-active blocks through `NoteMarkdownView`.
- Opens a block's source in a block-local TextEditingController when it becomes active.
- Converts local selection/composing offsets to global source offsets and reports a full source value to the screen.

`NoteMarkdownEngine`
- Uses `package:markdown` with the GitHub Flavored Markdown extension set.
- Prepares supported Observant syntax, parses the full document, maps parser nodes to the source, normalizes extension nodes, attaches explicit anchors, validates footnotes/Mermaid, and extracts references.
- Its current `_SourceMapper` locates inline text in the source and can fall back to a line or parent range. These ranges are sufficient for the current renderer/reference workflow but are not yet a complete source/display mapping contract.

`NoteMarkdownRenderer`
- Is a read-only Flutter renderer over the ephemeral AST.
- Resolves neither local files nor remote resources directly; those concerns are delegated through injected callbacks.
- Contains the existing Toggle, Callout, table, code, math, Mermaid, and inline rendering behavior.

## Persistence boundary

- Canonical current body: `note_pages.content_md`.
- Canonical body model: `NotePage.contentMd`.
- Save boundary: `NotesRepository.saveMarkdownContent`.
- Saves are transactional, use `contentVersion` optimistic concurrency, capture Markdown revisions, and validate page-owned managed attachments.
- The FTS5 index is disposable and rebuilt from canonical page content. It is not a body store.
- Phase 1 introduces no schema change, no parallel durable body, and no serialized AST.

## Existing behavior to preserve

- Markdown/GFM parsing and current Observant extensions.
- Existing Renderer behavior, including Toggle expansion.
- Attachment resolution, page ownership, cleanup, import/export, revision history, and autosave retry/flush lifecycle.
- Search/reference indexing and optimistic content-version conflict detection.
- The current block editor remains available as the fallback while later phases build and validate the unified surface.

## Phase 1 boundary

Phase 1 establishes a source-centric editing model below the UI. It does not replace the renderer or ship the finished Live Preview interaction. It must provide:
1. A single document state containing source, selection, composing range, revision, AST, decorations, position map, and invalidated ranges.
2. One transaction entry point for source edits, with selection/composition updates and bounded undo/redo.
3. AST metadata for stable node identity and exact source syntax ranges.
4. Source/display mapping that is explicit about hidden syntax and UTF-16 offsets, and that can snap to grapheme boundaries.
5. Regression tests for Unicode, nested markup, edits, history, and exact source preservation.

## Decisions

- Use UTF-16 code-unit offsets at the Flutter adapter boundary because Flutter selections use them.
- Add grapheme-boundary snapping as a separate operation; never treat a UTF-16 code unit as a user-perceived character.
- Parse synchronously and fully after Phase 1 transactions. Incremental parsing is Phase 2 and must be proven against the full parser.
- Keep document editing models independent of Widgets where practical; keep Flutter selection adapters at the editor boundary.
- Treat Decorations and position maps as derived immutable values for a document revision.
- Preserve original Markdown bytes/code units; AST enrichment must not normalize or rewrite source.
- Do not remove the legacy editing surface in Phase 1.
