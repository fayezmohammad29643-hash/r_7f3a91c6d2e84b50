# Notes Phase 6 — Markdown Search and Relationship Indexes

> **Historical phase record — superseded where it describes the retired Quill/NoteBlock implementation.** This document is retained for audit context, not as the current architecture or an active implementation requirement. The current contract is [Observant Markdown Specification](notes-markdown-specification.md); see [the Markdown-first architecture](architecture/observant-notes-markdown-first.md) for the final system.


**Branch:** `feature/observant-phase-0-diagnostics-copy`  
**Database schema:** v16  
**Status:** Implemented in source; CI verification is performed by `.github/workflows/notes-phase6-validation.yml`.

## Objective and source-of-truth boundary

Phase 6 makes search and note relationships disposable projections of the canonical Markdown source. The current note body remains exclusively `note_pages.content_md`. The reference index, FTS table, and index-state rows can be dropped and rebuilt; they are never an alternate body store and must never rewrite Markdown.

The legacy `note_links` table continues to hold page aliases and typed page properties. Markdown-derived references are stored separately in `note_markdown_references`. No content relationship is persisted by reading `NoteBlock` data or `note_blocks`.

## Schema additions

Schema v16 adds:

- `note_index_state`: one state row per page and index (`search` or `references`), containing `source_content_version`, `indexed_at`, `status`, `last_error`, and `updated_at`.
- `note_markdown_references`: one disposable row per reference occurrence, including source page, source content version, target type and stable target ID, original URI, label, anchor ID, embed flag, resolution status, source range, metadata and indexing timestamp.
- Lookup indexes by source/version/position, target/type/status, and pending-index state.

Both derived tables are created for new databases and are created idempotently when upgrading a v15 database. Existing Markdown content is not changed by this migration.

## Search projection

`NotesSearchIndex` builds FTS5 from:

- Page title and summary.
- The canonical `content_md` body.
- Structured page properties and alias/property metadata.
- Active page-owned attachment names and MIME types.

The FTS5 tokenizer is `unicode61 remove_diacritics 2`. Search ranks title above summary and body, while preserving the existing pinned-page priority. When FTS5 is unavailable or the projection is pending/failed, repository search uses a literal substring fallback against the current Markdown, title, summary, aliases/properties and attachments.

Page, alias/property and attachment triggers invalidate the relevant search state. A rebuild marks the projection current only after the FTS update and its recorded source version commit together in a SQLite transaction. A full rebuild first marks all search states pending so readers use the fallback rather than treating a partially rebuilt FTS table as current. Hard deletion also removes the page's FTS row.

## Markdown reference extraction

`NoteMarkdownEngine.parse(content_md)` is the single extraction pipeline. The AST supplies reference type, URI, stable target identifier, label, source range, anchor information and embed status.

The index resolves and records:

| Markdown reference | Indexed target type | Status behavior |
|---|---|---|
| `observant://note/<page-id>` and note embeds | `obsidian_page` | `resolved` or `broken` |
| Note URI with `#^anchor` and legacy wiki links | `obsidian_page` or `legacy_wiki_link` | `resolved`, `unresolved_anchor`, `broken`, or `ambiguous` |
| Quran Ayah | `quran_ayah` | Syntax-validated `valid` |
| Dhikr | `dhikr` | Stable category + exact Arabic text key, syntax-validated `valid` |
| Schedule task | `schedule_task` | Stable task ID, syntax-validated `valid` |
| Project | `project` | `reserved` until a project navigation owner exists |
| HTTP(S) or mailto | `external_link` | Allow-listed `valid` |
| `observant-attachment://` | `attachment` | `unresolved`; URI resolution/retention is Phase 7 |
| Markdown tags | `obsidian_tag` | Normalized `valid` |
| Local anchors | `anchor` / `anchor_definition` | `resolved` or `broken` for links; definitions are indexed but not shown as outgoing links |
| Unsafe or unsupported destinations | `invalid` | `inert` |

A checklist item remains Markdown checklist content. It is not converted into a Schedule Task reference. Legacy wiki-link resolution uses page IDs as the persisted target after resolving an unambiguous active title/alias; the original Markdown is preserved even when a target is missing or ambiguous.

Quran, Dhikr and Schedule references use the existing feature navigation adapters. Safe external links open through the external application handler. Project references remain explicitly reserved because this branch has no project data/navigation owner. Attachment references remain indexed as unresolved until the attachment resolver and retention work in Phase 7.

## Freshness, atomicity and recovery

- Content/version, page-title, alias/property and target lifecycle triggers invalidate the affected derived states.
- Every reference projection records its exact source `content_version`.
- Reference rebuilding parses a source snapshot, then rechecks the version inside the replacement transaction. If the note changed meanwhile, the old result is rejected and the page remains pending with `stale_snapshot`.
- The replacement transaction deletes and inserts only the source page's derived reference rows and updates the index state atomically.
- Search page rebuilds run in a single transaction, so the FTS contents and their indexed version cannot commit from different source snapshots.
- Failed indexing stores only an error class in `last_error`, emits a content-free `NoteLogService` diagnostic, leaves the canonical Markdown unchanged, and keeps the projection pending.
- Repository initialization retries pending pages. Explicit maintenance entry points are `rebuildNoteIndex(pageId)` and `rebuildAllNoteIndexes()`; `refreshObsidianReferencesForPages` and `refreshAllObsidianReferences` remain compatibility entry points that now use Markdown.

All relationship-facing reads join to the matching indexed state/version. If a rebuild fails, stale rows are not presented as current Backlinks, tags, graph edges, smart connections or outgoing links.

## Repository and UI behavior

Backlinks, tags, smart connections, the knowledge graph and typed-entity lookups read the Markdown-derived index. Relationship rows cannot be manually added or removed; the user edits the Markdown source instead. The Connections screen opens the Markdown editor for that operation and displays broken, ambiguous, missing-anchor, reserved and inactive states.

No inbound reference deletion rewrites another note's body. A deleted/archived target leaves its source URI intact and causes the reference to be reclassified on the next rebuild.

## Verification coverage

The Phase 6 workflow checks formatting and static analysis for every touched production/test source, then runs:

- Markdown parser/renderer tests.
- Search batch, v12/v13 search-index and Markdown schema-migration tests.
- A dedicated v15 → v16 upgrade test that rebuilds search/reference projections while proving Markdown, content versions and page-owned attachment metadata remain unchanged; the upgrade test calls the same `LocalUserDB.upgradeToV16` entry point used by `onUpgrade`.
- Fallback-search acceptance tests that simulate a runtime SQLite build without FTS5 `MATCH` support and a failed/pending projection, proving literal English/Arabic Markdown searches continue to work in both states.
- Reference extraction, typed IDs, embeds, anchors, broken/deleted targets and Backlinks.
- Single-page/full rebuild idempotence and proof that Markdown plus its content version remain unchanged.
- A deterministic concurrent-edit test proving a stale reference snapshot cannot replace a newer source.
- Alias/property FTS invalidation and rebuild, and Arabic/English full-text search.
- Repository Backlinks, graph, smart-connection, tag and compatibility-write tests.

This workflow is a focused Phase 6 gate; it does not claim an end-to-end app build or replace the attachment URI/retention, templates/import-export, or final Quill/Block cleanup responsibilities assigned to later phases.
