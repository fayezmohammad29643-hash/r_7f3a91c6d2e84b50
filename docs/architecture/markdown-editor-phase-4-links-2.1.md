# Markdown Editor — Phase 4.2.1: Link Resolution Architecture

## Scope

This document records the implementation boundary for package 2.1 (Link
Resolution & Navigation Architecture). It does not claim that rendered-link
callbacks are wired into the live editor; that is package 2.2.

## Existing components reused

- `NoteMarkdownEngine` parses Markdown links and emits
  `NoteMarkdownReference` values without rewriting the source.
- `NoteMarkdownReferenceType` distinguishes note, embed, attachment, Quran,
  dhikr, schedule, project, external, anchor, wiki, tag and invalid references.
- `NoteLinkReferenceCodec` owns stable Quran and dhikr identifiers.
- `NotesRepository.findPagesByExactTitle` returns up to two exact active
  title/alias matches, allowing a caller to distinguish missing and ambiguous
  wiki targets. The existing singular method remains compatible and returns a
  page only for exactly one match.
- `NoteLinkNavigation` remains the application's route/launch adapter for
  persisted `NoteLink` values. It is not duplicated by this package.

## Resolution contract

`NoteMarkdownLinkResolver` maps parsed references into typed
`NoteMarkdownLinkTarget` values. Resolution is side-effect free: it does not
launch a URI, push a route, mutate Markdown, or write persistence data.

- HTTP and HTTPS destinations require an authority and host.
- Mailto remains supported for compatibility with the current parser and
  navigation policy.
- URI credentials and all other schemes are rejected.
- Internal note references are checked against active page state.
- Wiki links resolve only on one exact active title/alias match. Zero matches
  are unresolved; multiple matches are explicitly ambiguous.
- Local `#heading-slug` fragments are parsed as in-note anchors and resolved
  against document headings. Unicode letters, combining marks and numbers are
  retained; duplicate heading slugs receive deterministic numeric suffixes.
- Local `#^block-id` fragments remain distinct from heading slugs and resolve
  only when the corresponding explicit block anchor exists.
- Quran, dhikr and schedule references retain their typed target identity for
  the existing application navigation adapter.
- Attachments remain owned by the attachment resolver. Reserved project
  references remain inert. Tags are not treated as navigation actions.
- Missing targets never cause Markdown source to be rewritten.

## Package 2.2 boundary

The next package must pass the current document, current note identity and
resolved target through the actual preview/live-editor callback path, then
delegate route launching to the existing navigation adapter. It must not
reimplement URI validation or title matching inside widgets.

## Validation

Unit tests cover URI allow/deny cases, Unicode slug normalization, duplicate
heading behavior and parser extraction of heading/block fragments. Repository
resolution paths require the project's Flutter test suite and database-backed
tests; no claim of runtime navigation integration is made in this package.
