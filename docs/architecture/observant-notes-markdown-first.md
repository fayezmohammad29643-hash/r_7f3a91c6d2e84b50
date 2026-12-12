# Observant Notes — Markdown-first Architecture

**Status:** Active architecture after Phase 9  
**Scope:** Local notes content, editing, rendering, persistence, references, attachments and transfer  
**Normative syntax contract:** [Observant Markdown Specification](../notes-markdown-specification.md)

## 1. Source of truth

`note_pages.content_md` is the one durable source of the current note body.

The current page row also owns independent Metadata: title, summary, category, aliases/properties/tags in `properties_json`, pin/favorite/archive/trash state, dates and timestamps. Those values are not duplicated into Markdown frontmatter.

Historical revisions are immutable restore snapshots in `note_revisions.content_md`. Templates hold their own template source in `note_templates.content_md`. Neither is a competing editable copy of the current note body.

Attachments are page-owned binary files with independent metadata. Markdown refers to them through stable `observant-attachment://<attachment-id>` URIs; file paths and paragraph positions are not content identities.

## 2. Editing and saving

`NoteMarkdownEditorScreen` owns one live text buffer: its `TextEditingController`. Typing, selection, formatting shortcuts, find/replace and paste operate on that Markdown string.

`NoteMarkdownAutosaveCoordinator` controls debounce, lifecycle flush, serialized persistence and retry. It is transient coordination state; it does not create a durable draft file, a second SQLite body, a Block list or a Delta document.

`NotesRepository.saveMarkdownContent` accepts the exact Markdown string and expected content version. Its transaction validates the page/version, records eligible Markdown revision snapshots, writes `note_pages.content_md`, increments `content_version` only when the source changes, and commits atomically. Metadata updates use separate repository operations so an old editor snapshot cannot rewrite current Metadata.

## 3. Parsing and rendering

`NoteMarkdownEngine` is the canonical parser/reference-extraction boundary. It produces an ephemeral AST from Markdown. The AST is an in-memory read model only.

`NoteMarkdownView` / `NoteMarkdownRenderer` render the AST for preview. Rendering does not modify the source, persist an AST, or serialize another document representation. Unknown or malformed syntax must remain recoverable from the original Markdown string.

The editor preview and derived reference extraction share the same Markdown syntax and parser contract. There is no Quill controller, Delta conversion, NoteBlock codec or block-based reading renderer.

## 4. Derived search and reference indexes

- `NotesSearchIndex` maintains rebuildable FTS/search projections from Markdown, titles, summaries and permitted Metadata.
- `NoteReferenceIndex` extracts Markdown references and writes version-stamped rows to `note_markdown_references`; backlinks are queries over this derived index.
- Index state records the source `content_version`. Stale extraction results must not replace results for a newer source version.
- Deleting derived rows never deletes or alters `content_md`; search and references can be rebuilt.

## 5. Attachments and transfer

`NoteAttachmentResolver` validates an attachment URI, checks page ownership and resolves the managed file through `NoteFileStore`. `NoteAttachmentCleanupService` respects retained revision references before queueing managed files for deletion.

`NoteTransferService` exports the exact Markdown source as `.md` or writes a bundle containing one `content.md`, a Metadata manifest and attachment files. Import validates bundle paths/limits, restores attachments and rewrites their stable IDs where necessary before saving Markdown.

## 6. Revisions and templates

- Revisions store one immutable `content_md` snapshot with revision identity/order/timestamp.
- Restoring a revision replaces the current Markdown string through the repository and advances `content_version`; Metadata remains unchanged.
- Templates store `content_md` with independent template Metadata. Creating a note from a template copies the Markdown source, not a collection of content blocks.

## 7. Retired architecture

The active Notes implementation does not contain or depend on `NoteBlock`, `NoteDocument`, `NoteUnifiedEditor`, `NoteReadingView`, Quill/Delta controllers, block-to-Delta converters, block-based media hydration, or block autosave journals. The `flutter_quill` and `dart_quill_delta` dependencies are not part of the application dependency graph.

The legacy identifiers `note_blocks`, `block_id` and `blocks_json` remain only in the one-time local schema upgrade logic and tests that assert their absence. The migration checks and drops those old development artifacts; the current schema does not create them. Historical phase documents are retained with explicit notices and are not architecture instructions.

## 8. Scope and synchronization

Notes remain local/offline-first. This architecture does not enable cloud notes synchronization, collaboration, CRDTs, a plugin framework or any additional content model. No live Supabase data is modified by local schema or code cleanup.
