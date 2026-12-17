# Markdown Editor — Phase 4.2.2 Link Interaction Integration

## Scope

This package connects the Phase 4.2.1 typed link resolver to the source-backed
live Markdown editor and the existing `NoteLinkNavigation` implementation.
It does not introduce a second route/navigation stack and does not rewrite
Markdown when a link is activated.

## Interaction path

1. The live editor displays `NoteMarkdownLivePreviewProjection` text while
   `NoteMarkdownDocumentController` retains canonical Markdown source.
2. A tap updates the TextField caret. The live editor maps its display-space
   selection back to a source-space offset through the projection position map.
3. The editor selects the smallest parsed reference range containing that
   offset. Tags, attachment references, and explicit anchor declarations are
   excluded from this generic link activation path.
4. The screen resolves the reference through
   `NoteMarkdownLinkResolver` using the current AST and note ID.
5. Local heading and block-anchor references update the source selection and
   return focus to the existing editor. No source transaction is created.
6. External, note, Wiki, Quran, Dhikr, and schedule references are adapted to
   the existing `NoteLink` contract and passed to `NoteLinkNavigation.open`.
7. Unresolved, invalid, ambiguous, and inert destinations are reported by the
   existing navigation feedback path. The source remains unchanged.

## State and safety guarantees

- Reference hit testing uses source ranges, not display-string substring
  matching; hidden Markdown delimiters and Unicode grapheme boundaries are
  handled by the existing position map.
- Navigation does not apply an edit transaction. The tapped selection remains
  in the document controller, and the previous editor route remains mounted
  while another note is opened.
- External links pass through the resolver URI policy and are validated again
  by the existing navigation adapter before launch.
- Note embeds continue through the note navigation path.
- Attachments remain owned by the attachment builder and are deliberately not
  treated as ordinary Markdown links.
- Inline code and fenced code are not link activation surfaces.
- Duplicate heading slugs are matched in document order, consistently with
  the resolver's slug generation.
- The live editor exposes link activation through tap, Ctrl/Command+Enter, and
  a screen-reader custom semantic action. Read-only renderer links and Wiki
  links expose link semantics.

## Validation

The focused widget tests cover live-preview link activation, preservation of
Markdown source and document revision, and isolation of Markdown-looking text
inside inline code. The resolver test suite remains part of the same CI job.
