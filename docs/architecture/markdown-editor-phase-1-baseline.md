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

`In-session edit route audit`
- Screen-level formatting, line-prefix, insertion, link, find/replace, and attachment-reference removal actions all submit a complete `TextEditingValue` through `_applyBodyValue`, which calls `NoteMarkdownDocumentController.applyTextEditingValue`.
- The live editor's local `replaceRange` only updates its temporary active-block adapter; its listener emits the complete source value back through the same screen callback. `TextInputFormatter` results also return through that adapter callback.
- Undo/redo restore through controller history and `NoteEditTransaction`. The two `reset` call sites are document loading and a confirmed persisted-revision restore; selection-only updates do not change source text.

`NoteMarkdownEngine`
- Keeps `package:markdown` with the GitHub Flavored Markdown extension set as the semantic parser, preserving the existing Observant normalization and rendering behavior.
- Uses `package:dart_markdown` as a source-location parser. Its AST exposes source-span start/end offsets for block and inline nodes.
- `_SourceMapper` aligns semantic nodes to source-location nodes by node kind and text content inside the already-matched parent range. Returned offsets come from the source parser's spans and are translated through `_PreparedMarkdown.offsetMap` back to the original Markdown string.
- The mapper does not search for a first token or expand a guessed line range. If a semantic node cannot be aligned, it retains the enclosing range and emits a `markdown-source-range-unmapped` diagnostic so the mismatch is visible and testable.
- Custom Observant syntax still uses its dedicated source scanners and verified literal delimiters. Both parsers consume the same prepared source, and the canonical Markdown source is never rewritten.

## Source-span parser decision

The current application parser remains authoritative for semantic Markdown and all Observant-specific normalization. `package:dart_markdown` is a source-location sidecar only:

- It parses the same prepared source and supplies UTF-16 source spans for syntax nodes.
- Its nodes are not rendered, serialized, stored, or used as an alternative content model.
- Semantic nodes are aligned by type and text content within the already-matched parent source range. Repeated text is disambiguated by a per-sibling cursor. Multi-line blockquote paragraph children have a structural-order fallback scoped to the matched blockquote parent; inline nodes remain content-verified.
- A failed alignment does not fall back to a token guess or line expansion. The enclosing range is retained and a `markdown-source-range-unmapped` error diagnostic is emitted.
- Multi-line blockquotes with explicit continuation markers use a narrowly scoped structural fallback for paragraph children when parser text content differs because of quote prefixes or nested Markdown delimiters. The paragraph order is matched only inside an already-matched blockquote, and every returned range still comes from `package:dart_markdown` source spans. Inline descendants continue to require exact node/content alignment or an exact literal match; ambiguous cases remain fail-closed and emit `markdown-source-range-unmapped`.
- The two-parser approach deliberately preserves existing Observant behavior at the cost of a second synchronous parse in Phase 1. This is a correctness-first adapter; future parser consolidation must keep the same source-range regression contract and must not be confused with Phase 2 incremental parsing.

`NoteMarkdownAstMetadata`
- Adds deterministic, transient node identities.
- Identity contract: IDs are deterministic within a parsed tree and are derived from parent identity, node type/content fingerprint, and occurrence order among equal siblings. They are not durable IDs and are not guaranteed to track a particular indistinguishable node across insertions/deletions. Inserting or deleting an identical sibling can renumber later occurrences; consumers must not persist these IDs or treat them as edit-stable identity. Cross-revision reconciliation requires an explicit old/new tree matching strategy and is outside this Phase 1 contract.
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
3. Stable AST identity and parser-derived source ranges. Semantic nodes are aligned to source-span AST nodes within their parent range; unmatched nodes are reported instead of assigned an estimated token or line range. Literal syntax-token spans remain fail-closed when the exact delimiter cannot be verified.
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
