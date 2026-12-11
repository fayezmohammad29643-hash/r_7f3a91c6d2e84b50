# Notes editor — Phase 3 known functional fixes

> **Historical phase record — superseded where it describes the retired Quill/NoteBlock implementation.** This document is retained for audit context, not as the current architecture or an active implementation requirement. The current contract is [Observant Markdown Specification](notes-markdown-specification.md); see [the Markdown-first architecture](architecture/observant-notes-markdown-first.md) for the final system.


This phase fixes confirmed behavior without changing the persistence model or the single-controller editor architecture.

## Callouts

- Consecutive quoted callout headers terminate the preceding callout instead of being consumed as body text.
- The edit surface keeps callouts in flow on a transparent surface with a narrow semantic accent and type icon.
- Tapping the callout heading or body reveals the Markdown source in the primary Quill document. The edit path does not introduce a nested field or a second history.

## Footnotes

- Footnote definitions stay normal document paragraphs and render in their original document position.
- A compact numbered marker is used when a reference exists; unreferenced definitions receive a subtle marker and remain visible.
- Text direction is resolved for each definition independently, so Arabic and English definitions can coexist in one note.

## Links and embeds

- Page links and note embeds remain underlined text, with different source forms for `[[page]]` and `![[note embed]]`.
- Existing page targets open directly. Missing targets are resolved through the existing create-and-open path when activated.
- The saved block type and ID remain distinct; page-link behavior is not conflated with note-embed behavior.

## Math and live editing

- Rendered math uses text-style sizing derived from the body text theme instead of forced display style and a fixed 21 px font.
- The edit screen no longer exposes a separate preview-only mode. The primary Quill editor is always active and uses live rendered embeds with same-document Markdown source projection.
- NoteBlock remains the structured persistence model; no schema migration or database rebuild is part of this phase.

## Regression coverage

- Adjacent callouts in Markdown clipboard input.
- Callout heading activation and same-controller source projection.
- Footnote document order and per-block RTL/LTR direction.
- Flat callout rendering and normal math typography.
