# Notes editor phase 2: unified editor surface

> **Historical phase record — superseded where it describes the retired Quill/NoteBlock implementation.** This document is retained for audit context, not as the current architecture or an active implementation requirement. The current contract is [Observant Markdown Specification](notes-markdown-specification.md); see [the Markdown-first architecture](architecture/observant-notes-markdown-first.md) for the final system.


## Architectural invariant

The editable note is one Quill document with one `QuillController`. `NoteBlock` remains the canonical persistence model; custom embeds remain the storage representation for structured blocks. Markdown source is a temporary projection in the existing Quill document, never a second document or a nested editor.

## Entering source mode

When an editable rich block is activated, `NoteLivePreviewSyntax.embedSource` produces its source representation:

- Callouts: Obsidian callout Markdown.
- Math: fenced display LaTeX.
- Diagrams and charts: fenced Mermaid.
- Tables: pipe-table Markdown.
- External links: `[label](url)`.
- Page links and note embeds: wiki-link syntax.

The editor replaces the one embed position with that source using a transient remote Delta on the main controller. The controller identity and document history stay with the host editor. Table pointer routing resolves the tapped row and column, then chooses the equivalent Markdown cell caret offset.

## Editing and persistence

Local text operations remain normal Quill operations. The active source range is mapped through each Delta so inserts and deletes do not detach it from the block. Snapshot publication parses only the projected block while it is active; unchanged blocks are reused from the prior snapshot. The projection is normalized back to one `NoteBlock` with its original ID and unrelated metadata, so autosave never receives the temporary split paragraphs as separate persisted blocks.

When the selection leaves the source range, the editor parses the source, replaces the range with the original custom embed type and stable block ID, and restores a caret position in the same Quill document. The conversion Delta is transient; user-authored text edits remain in the main editor's undo/redo history.

## Rendered mode

Callouts render as in-flow content with a narrow semantic accent rule instead of a card. Math and Mermaid blocks render directly on the editor surface. External links, page links, and note embeds render as underlined inline text; tapping keeps their existing open/navigation behavior, while a long press reveals their Markdown source. Note embeds no longer instantiate a nested read-only Quill document.

Footnote definitions are stored as ordinary Quill text paragraphs rather than custom embeds. Their `[^label]: ` marker is revealed by the existing cursor-sensitive Live Preview mechanism and removed from the canonical snapshot. Changing the label while the marker is visible is handled without consuming adjacent body text.

## Regression coverage

The phase-2 test suite covers Markdown source serialization/parsing, unknown metadata preservation, footnote paragraph round-trips, main-controller identity, callout/math/diagram/table projection, link projection, stable block IDs, callout rendering without a card surface, and callout undo/redo across source-mode exit.


## Unified-surface acceptance details

- Every editable note remains one `QuillController` and one `Document`. Rich-source entry and exit are transient projection Deltas on that controller; edits to the source are normal local Quill edits and share the document undo/redo history.
- While a rich block is projected, the snapshot path updates that one logical `NoteBlock` in place. It does not decode temporary Markdown lines against the canonical neighbour list, so following blocks retain their IDs and metadata.
- Table-cell activation maps the tapped cell to a caret offset in the main document's Markdown table projection. No table-cell `TextField` is mounted in the unified-editor path.
- Table direction is resolved from explicit block metadata, an editor direction override, or inherited `Directionality` after dependency initialization. Inherited-widget reads are not performed in `initState`.
- Callouts use an explicit transparent surface and semantic side accent. Unknown future blocks remain in-flow and expose their source on the same editor surface rather than falling back to a card.
- Footnote definitions stay normal Quill paragraphs. Their `[^label]: ` marker is a temporary cursor-sensitive projection and does not absorb the following paragraph.
- Links preserve their primary tap action for opening/navigation; source is exposed from the same document with the secondary long-press gesture so editing does not break navigation.

## Regression gates

The widget suite covers controller identity, table-cell Markdown caret placement, stable table IDs and neighbour IDs, metadata preservation, source-mode exit, callout undo/redo, footnote marker round-trips, link source projections, no nested table fields, and in-flow unknown blocks. The required CI gate is a clean `flutter analyze` and full `flutter test`. Real-device IME, touch, scroll, and frame-timing validation remains a separate device pass; CI does not claim that validation.

- The final empty caret line inserted after a terminal block embed is tagged as editor-only synthetic content. It is omitted from persisted snapshots while remaining available for input; once the user types into it, it becomes a normal paragraph block.


## Transaction and history guarantees

- Temporary Markdown projection deltas are applied with Quill history recording suppressed, then the existing undo/redo stacks are transformed through those deltas. Selection changes and source visibility transitions are not user undo steps.
- Edits made while the source is visible remain ordinary local operations in the primary Quill history. On exit, those history steps are translated to canonical NoteBlock embed replacement deltas carrying the previous and next block payloads. Undo and redo therefore remain meaningful after the element returns to its rendered representation.
- Embed exit replaces the source range and its existing paragraph separator atomically. The resulting document contains exactly one embed and one terminating newline; Quill cannot auto-append a second newline to the end of the Delta.
- Source snapshots are correlated with Quill history depth, preserving grouped typing, undo, redo, and redo-branch invalidation while retaining the original block ID and unrelated metadata.
