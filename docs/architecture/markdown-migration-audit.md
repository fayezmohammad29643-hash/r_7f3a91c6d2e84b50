# Observant Notes — Markdown Migration Audit

**Audit date:** 2026-12-10  
**Repository:** fayezmohammad29643-hash/Observant  
**Audited branch:** feature/observant-phase-0-diagnostics-copy  
**Audited HEAD before Phase 2:** 9c42cdc0340b15aa73cbca93bd875121db91273d  
**Purpose:** Record the pre-migration implementation verified in source before changing the local notes schema.

> **Reading guide:** Sections 1–12 are a historical baseline audit of the implementation as it existed on 2026-12-10, before the Markdown-first migration. Descriptions such as “current implementation” in those sections refer to that audited baseline, not to the present branch. The active design is documented in [Observant Notes — Markdown-first Architecture](observant-notes-markdown-first.md); Phase 9 completion is recorded in §14.

## 1. Executive finding

The audited implementation is still block/Quill based. Markdown exists as a projection/export and preview format, but it is not the durable current note body. The database is at schema version 14.

The branch already contains a substantial normative Markdown specification at docs/notes-markdown-specification.md. This audit is the missing Phase 0 deliverable. The implementation map below is based on the code and the diagnostics document, not on treating the old diagnostics description as a target architecture.

## 2. Repository and baseline

- The target branch exists and was one commit ahead of feature/observant-phase-0-diagnostics at the audited HEAD. The additional commit was docs(notes): define markdown content specification.
- The target branch was based directly on main at that time; it was 95 commits ahead and not behind.
- The reviewed code has no local Supabase SQLite migration history. Local database schema changes are coordinated by LocalUserDB in lib/core/database/local_user_db.dart.
- LocalUserDB._databaseVersion was 14 before this migration.
- The old implementation and old docs are pre-migration evidence only; they do not override the Markdown-first contract.

## 3. Current content and persistence path

| Concern | Verified current implementation | Markdown-first replacement |
|---|---|---|
| Editor screen | lib/features/notes/screens/note_page_editor_screen.dart; owns an ordered List<NoteBlock>, loads blocks, uses NoteUnifiedEditor, and imports Quill's ChangeSource | One Markdown text buffer |
| Editor widget | lib/features/notes/widgets/note_unified_editor.dart | Direct text editor plus renderer preview |
| Content model | lib/features/notes/models/note_block.dart and note_document.dart | No durable block/document content model |
| Current body | note_blocks.data_json, ordered by order_index | note_pages.content_md |
| Page Metadata | note_pages columns plus note_links rows of type obsidian_alias / obsidian_property | Independent page columns and properties_json |
| Save path | NotesRepository.savePageDraft replaces blocks and synchronizes attachments in a SQLite transaction | A Markdown-only content write |
| Autosave | NoteAutosaveCoordinator captures editor snapshots; repository initialization replays durable local recovery journals | Repeated direct Markdown saves, version checks and lifecycle-safe flush |
| Revisions | note_revisions.blocks_json, plus attachment snapshot JSON and a title snapshot | note_revisions.content_md |
| Templates | note_templates.blocks_json | note_templates.content_md |
| Search | FTS5 projection reads note_blocks.data_json, aliases/properties in note_links, and attachment names | FTS derived from content_md, title/summary and allowed Metadata/attachment fields |
| Attachments | note_attachments.block_id is a nullable FK to note_blocks; paths and file metadata are in the attachment row | Page-owned attachment identified only by attachment ID in Markdown |
| Export | NoteExportService builds Markdown from ordered NoteBlock data | Export exact content_md |

## 4. Verified database shape before Phase 2

The pre-migration NotesSchema creates:

- note_categories
- note_pages (title, summary, category, dates, pin/favorite/archive/trash and timestamps; no content_md)
- note_blocks (page FK, type, data_json, order)
- note_attachments (page FK and block_id FK, local path, size/checksum and lifecycle columns)
- note_links (page FK, target type/id, metadata_json)
- note_revisions (title snapshot, blocks_json, attachments_json)
- note_templates (blocks_json plus template Metadata)
- note_library_meta
- note_file_cleanup_queue
- disposable FTS and batching tables/triggers created by NotesSearchIndex

The page lookup, archive/trash, block order, attachments, links, revisions and template access paths are indexed. The FTS trigger set includes page, block, link and attachment triggers. The block index and FTS triggers must be removed with the block tables; merely adding a Markdown column would leave active block dependencies.

## 5. Content feature inventory found in editor/export/render code

The current renderer/editor/export code includes these semantic types or operations:

- Paragraphs and headings.
- Ordered and unordered lists, checklists, quotes, callouts and collapsible toggles.
- Code blocks, inline formatting/marks, links and dividers.
- Tables, including the headerless-table handling path.
- Math, diagram/Mermaid and chart rendering.
- Images and files, including inline/media embeds.
- Footnote definitions, page links and note embeds.
- Tags, structured properties and an explicit Markdown-source projection.
- Arabic/RTL and mixed-direction text handling is implemented in supporting editor/reading-view code.

The Phase 1 Markdown specification now defines canonical syntax and loss-preservation rules for these capabilities. It also defines the distinction between an ordinary Markdown checklist and an external Schedule Task reference.

## 6. Existing references and navigation

- NoteObsidianSyntax extracts legacy [[Page]], aliases, embeds, headings/block fragments and inline tags. It uses separate helpers for comments and code ranges.
- NoteLinkReferenceCodec declares quran_ayah, dhikr, schedule_task and project.
- Quran IDs use the existing s{surah}:a{ayah} shape and are validated through the Quran navigation/data boundary.
- Dhikr identity uses the existing category + exact Arabic text encoded as a Base64URL ID.
- Schedule task identity is the authoritative ScheduleTask.id; it is not the text of a Markdown checklist.
- The current NoteLinkNavigation has concrete Quran, Dhikr, Schedule Task and legacy note/block navigation paths. Project has a codec constant but no verified Project model/navigation implementation; the specification correctly reserves the URI and requires it to remain unresolved.
- Legacy obsidian_block links and block_id metadata are operational dependencies and must not survive as canonical references.

## 7. Attachment ownership and files

- NoteAttachment carries pageId, blockId, file name, MIME type, local path, size, checksum and lifecycle timestamps.
- NoteMediaResolver hydrates Block payloads by attachment ID, local path and, as a fallback, parent block ID. It strips some file metadata before persisting block payloads.
- NoteFileStore copies selected files into app-owned storage under a page-scoped notes/pages/{pageId}/... directory and supports safe cleanup/rebasing.
- Removing the block relationship is a schema change, but physical media paths should not be mass-deleted. Phase 2 preserves page-owned attachment rows/files and removes only the obsolete block association. Attachment URI resolution and retention-aware cleanup remain later work.

## 8. Data lifecycle and failure handling

- NotesRepository.initialize runs local library initialization and replays pending autosave journals before note rows are read.
- savePageDraft persists page Metadata, ordered Blocks and the current attachment set in a transaction, and captures bounded revisions before a change.
- Revision history currently snapshots serialized Blocks and attachment metadata; there is no Markdown revision source yet.
- Removing a block can remove or refresh inbound block references. The repository has several block CRUD and wiki-link reconciliation paths that must be replaced, not merely renamed.
- The current recovery journal is separate from the SQLite canonical rows and is replayed during repository initialization. The Markdown-first plan disallows a competing durable draft body; that behavior is therefore a later autosave/repository redesign item and must not be copied into the new design.

## 9. Supabase status (verified)

- lib/core/services/supabase_sync_service.dart initializes optional profile synchronization and upserts only user_accounts; its comments explicitly state that notes and attachments remain local.
- supabase/migrations/20261108162000_notes_cloud_sync.sql is a historical migration that created a notes cloud schema and block replacement function.
- supabase/migrations/20261127142000_remove_notes_cloud_sync.sql subsequently drops the cloud notes tables/functions/policies and records that note content/media are device-local.
- These migration files are historical records and are not to be edited as part of this work. No live Supabase database was changed or inspected by this repository audit.

## 10. Dependency inventory

Relevant packages in pubspec.yaml before the Markdown engine/editor phases:

- flutter_quill and dart_quill_delta: active editor dependencies.
- flutter_math_fork: math presentation.
- mermaid_flutter: diagram/chart presentation.
- SQLite: sqflite with sqflite_common_ffi in tests.

Quill dependencies must not be removed until phases 4 and 9 verify that no other application code still uses them. Math/Mermaid packages are independent presentation dependencies and should remain unless later implementation proves otherwise.

## 11. Phase 2 migration policy

The app is pre-release and the agreed plan permits dropping legacy note-body development data rather than preserving a parallel Block representation.

The local v15 migration therefore:

1. Preserves user_account, note categories and note_pages rows/Metadata.
2. Adds content_md, content_version and properties_json to note_pages.
3. Moves existing alias/property Metadata from note_links into properties_json.
4. Preserves page-owned attachment records and their managed local files while dropping block_id.
5. Clears the old derived note_links projection so it can later be rebuilt from Markdown.
6. Recreates revisions with content_md and discards old Block-based revision snapshots.
7. Rebuilds custom templates with content_md while retaining their IDs, names, title/summary templates and timestamps; old Block template bodies become empty.
8. Drops note_blocks, old Blocks FTS triggers/indexes and obsolete search batch state.
9. Rebuilds the FTS projection from Markdown, Metadata and attachment names.
10. Does not alter Supabase migrations or enable note cloud synchronization.

**Explicit data effect:** existing note pages keep their titles/categories/lifecycle Metadata, but their old Block-based body becomes an empty Markdown body. Old Block-based revisions are removed. Existing custom templates retain their independent Metadata but get empty Markdown content. Attachments are retained with page ownership and no block association. This is intentional under the pre-release data policy; it is not a claim that legacy Block content was losslessly converted.

## 12. Remaining staged work

After Phase 2, the old editor/repository/media/revision/template call sites still need their assigned phases. In particular:

- Phase 3: one parser/renderer/reference AST.
- Phase 4: direct Markdown editing and preview.
- Phase 5: Markdown save/autosave/revisions and independent Metadata writes.
- Phase 6: rebuild FTS and references from Markdown.
- Phase 7: attachment URI resolver and retention-aware cleanup without block IDs.
- Phase 8: Markdown templates/import/export.
- Phase 9: remove NoteBlock/Quill models, APIs, converters and dependencies.
- Phase 10: full end-to-end migration, static analysis, tests and platform build.

A successful Phase 2 schema migration alone does not mean the editor is already operational on Markdown.

## 13. Phase 2 execution result — local SQLite v15

This section records the resulting schema in the implementation, rather than only the migration policy above.

### 13.1 Final notes-table inventory

| Object | Result after v15 migration | Ownership / purpose |
|---|---|---|
| `note_categories` | Preserved | Category Metadata |
| `note_pages` | Preserved and extended with `properties_json`, `content_md`, `content_version` | Current note Metadata and the sole current body |
| `note_attachments` | Rebuilt when the old `block_id` column exists | Page-owned attachment Metadata; no block association |
| `note_links` | Table preserved; legacy rows cleared | Disposable relationship projection to be rebuilt from Markdown |
| `note_revisions` | Rebuilt | Markdown snapshots in `content_md` |
| `note_templates` | Rebuilt when block-backed | Template Metadata plus `content_md` |
| `note_library_meta` | Preserved or created | Notes-library state |
| `note_file_cleanup_queue` | Preserved or created | Deferred physical-file cleanup |
| `note_search_index_batch` | Retained; stale rows cleared | Short-lived FTS batching guard, not content storage |
| `note_pages_fts` | Legacy instance dropped; recreated when FTS5 is available | Disposable search projection |
| `user_account` | Preserved outside NotesSchema | Independent application account data |

The migration removes `note_blocks` and `note_sync_queue`. It also removes the old FTS triggers, the old FTS virtual table, and obsolete block/alias indexes. The `note_links` table itself is not removed because the new architecture still uses it as a derived relationship index; only its legacy projections are cleared.

### 13.2 Final foreign-key ownership

- `note_pages.category_id → note_categories.id`: `ON DELETE RESTRICT`.
- `note_attachments.page_id → note_pages.id`: `ON DELETE CASCADE`.
- `note_links.page_id → note_pages.id`: `ON DELETE CASCADE`.
- `note_revisions.page_id → note_pages.id`: `ON DELETE CASCADE`.
- No attachment foreign key or column references a block.

### 13.3 Phase 2 verification

The migration test constructs a v14-style database, migrates it, checks preserved account/category/page Metadata and page-owned attachment records, checks the new revision/template columns, runs `PRAGMA foreign_key_check`, and verifies Markdown FTS search. The fixture also includes the legacy FTS table, legacy direct/batch triggers, stale batch state and obsolete indexes so the cleanup path is exercised rather than inferred.

The clean-database test verifies that the new schema is created without Block storage. The separate schema-index and FTS tests cover idempotent indexes, query plans, Markdown indexing, attachment Metadata indexing and batch-trigger behavior.

### 13.4 Work intentionally assigned to later phases

The remaining `NoteBlock` call sites found in the repository are not unassigned Phase 2 omissions:

- Repository save/read APIs, direct Markdown persistence, concurrency, autosave and Markdown revisions: Phase 5.
- Markdown-derived link/backlink rebuilding and content-version-aware indexing: Phase 6.
- Attachment model, URI resolution and retention-aware cleanup: Phase 7.
- Markdown templates and import/export: Phase 8.
- Removal of the legacy models, Quill codecs, APIs and unused dependencies: Phase 9.
- End-to-end and platform validation: Phase 10.

Therefore, the old Repository/Revision/Template/Attachment model references must remain tracked as staged work; they must not be mistaken for a defect in the Phase 2 SQLite migration or “fixed” by reintroducing compatibility columns into the new schema.


## 14. Phase 9 execution record — removal of legacy content architecture

**Execution branch:** `ci/phase-8-validation-20261211`  
**Scope:** Phase 9 only. Phase 10 performance, platform-build and final end-to-end work remain outside this change.

### 14.1 Active Markdown path retained

- `NoteMarkdownEditorScreen` edits a single `TextEditingController` string.
- `NoteMarkdownAutosaveCoordinator` coordinates transient debounce/flush/retry; it does not write a second durable draft or journal.
- `NotesRepository.saveMarkdownContent` persists the exact string to `note_pages.content_md` with optimistic `content_version` checking and atomic SQLite writes.
- `NoteMarkdownEngine` parses source to an ephemeral AST; `NoteMarkdownView` renders that AST without changing or serializing the source.
- `NotesSearchIndex` and `NoteReferenceIndex` build rebuildable projections from Markdown and Metadata.
- `NoteAttachmentResolver`, `NoteFileStore` and `NoteAttachmentCleanupService` manage page-owned files independently of paragraph identity. `NoteTransferService` imports/exports Markdown and bundles.
- Revisions and templates store `content_md`; Metadata remains independent.

### 14.2 Removed legacy runtime and test artifacts

The Phase 9 cleanup removes the old `NoteBlock` and `NoteDocument` models; Quill and Delta codecs; the block-based unified editor and reading view; Quill embed builders; the old block autosave journal/coordinator; the old block media resolver; block-based attachment reconciliation; and the clipboard importer that produced NoteBlock collections. Tests whose subject was those retired implementations are removed. Markdown engine/editor, repository, autosave, GFM table parsing/rendering, attachment, revision, transfer and derived-index tests remain the acceptance coverage for their Markdown-first replacements. The obsolete `NoteTableModel` helper and its `data_json`-shaped unit/stress tests are removed; tables are edited as ordinary Markdown source and remain parsed/rendered by the Markdown engine.

The old revision compatibility getters that synthesized title/Blocks/attachment snapshots are also removed. The public editor route now accepts an explicit Markdown anchor ID rather than a legacy block ID.

### 14.3 Residual legacy identifiers — intentional classifications

| Identifier family | Remaining use | Classification |
|---|---|---|
| `note_blocks`, `block_id`, old FTS trigger/index names | `NotesSchema.upgradeToMarkdownV1` checks old development schemas and drops legacy tables, foreign-key columns, triggers and indexes. | Migration cleanup only. These names are not created by the current schema and are not used by active reads/writes. |
| `blocks_json` | The schema migration checks for and removes old revision/template body columns; tests assert those columns are absent. | Migration cleanup and negative architecture assertions only. |
| `NoteBlock`, Quill and old document codec names | Preserved only in dated phase records/audit history that now carry a superseded/historical notice. | Historical documentation only; no current runtime model, converter, package or test dependency. |
| Supabase `20261108162000_notes_cloud_sync.sql` and `20261127142000_remove_notes_cloud_sync.sql` | Historical create-then-remove cloud-sync migration pair. Both are retained unchanged to preserve migration history; the later migration drops the old remote notes tables and functions. | Historical Supabase migration records only; cloud notes sync remains disabled. |
| Markdown block syntax terminology | Markdown headings, lists, quotes, tables and AST nodes remain ordinary Markdown concepts. | Not a persistent Block model or parallel content representation. |

The one-time development migration deliberately retains its legacy DROP/check statements. Removing those statements would prevent an existing development database from being safely cleaned when it is upgraded. Historical migrations are not rewritten.

### 14.4 Scope boundaries

- No Supabase migration or live cloud data was changed; note content remains device-local.
- No replacement block model, compatibility adapter, dual-write path or durable Markdown draft journal was introduced.
- The existing Markdown specification remains the normative content contract.
- Phase 10 is not claimed complete by this cleanup. Android/platform builds, performance measurements and the final end-to-end QA report remain the next phase.

### 14.5 Remaining Phase 9 cleanup

- Removed the no-op `removeIncomingReferencesForDeletedBlock` compatibility method. Current page deletion invalidates Markdown-derived references by page identity; there is no block-ID repository API.
- Removed the obsolete `NoteTableModel` JSON helper and its unit/stress tests. GFM tables remain supported by the Markdown parser and renderer, and a widget test now verifies that a table is edited and autosaved as the exact Markdown source string.
- The Phase 9 CI audit now searches tracked repository files for the legacy model, schema, repository API, Quill, and table-JSON identifiers. Each match is printed with its path and line and classified as migration cleanup, migration-test evidence, historical phase documentation, or current specification/audit documentation. Any unclassified runtime/source match fails CI.
- `pubspec.yaml` has no direct Quill dependencies.
- The final repository-wide inventory classifies retained hits in the local SQLite upgrade/reset code, the historical Supabase create/remove pair, migration fixtures/negative assertions, superseded phase records, the current architecture/specification documents, and the CI guard itself. Any hit outside those explicitly named paths fails the workflow. This branch does not track `pubspec.lock`; CI additionally inspects the resolved Flutter dependency graph after `flutter pub get` to ensure neither `flutter_quill` nor `dart_quill_delta` is brought in transitively.
