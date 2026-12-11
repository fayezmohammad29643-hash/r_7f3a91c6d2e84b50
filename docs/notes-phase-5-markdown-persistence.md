# Notes Phase 5 — Markdown persistence, autosave and revisions

> **Historical phase record — superseded where it describes the retired Quill/NoteBlock implementation.** This document is retained for audit context, not as the current architecture or an active implementation requirement. The current contract is [Observant Markdown Specification](notes-markdown-specification.md); see [the Markdown-first architecture](architecture/observant-notes-markdown-first.md) for the final system.


**Branch:** `feature/observant-phase-0-diagnostics-copy`

## Persistence contract

- `note_pages.content_md` is the only persisted current note-body source.
- Content writes use a SQLite transaction and compare `content_version` before updating.
- The version increments only when the Markdown string changes; an unchanged save does not create a revision or increment the version.
- A stale writer receives `NoteContentConflictException`; the newer database body is not overwritten and the editor keeps its in-memory source.
- Metadata writes do not write `content_md` or `content_version`, including the broad `updatePage(NotePage)` compatibility API.
- The block-backed `savePageDraft`, `addBlock`, `updateBlock`, `replaceBlocks`, and `deleteBlock` repository write APIs have been removed. The public `NotePageEditorScreen` is a thin route adapter to `NoteMarkdownEditorScreen`; the retired private Quill editor is no longer instantiated or shipped in that screen file.

## Autosave

- The Markdown editor's `TextEditingController` is its single live source buffer.
- `NoteMarkdownAutosaveCoordinator` serializes writes, debounces for 600 ms, applies a 2-second max-wait, and retries transient failures with bounded exponential backoff.
- A newer edit made during an in-flight save is captured and persisted after that save finishes; writes are not concurrent.
- App lifecycle transitions to inactive, paused or detached flush the latest controller text.
- The Markdown path does not create, read or replay a second durable draft journal.
- A failed save leaves the source in the controller and blocks navigation away through the editor's close flow.
- A content-version conflict is not retried blindly. The current buffer remains available for an explicit resolution rather than overwriting newer content.

## Revisions

- `note_revisions.content_md` stores the complete Markdown snapshot; no Blocks JSON, Delta, title snapshot or attachment snapshot is stored in the revision model.
- Automatic snapshots are captured before content changes, at most once per five-minute window.
- The latest 20 revisions are retained per page.
- Restoring a revision snapshots the current source first, replaces only `content_md` atomically, increments `content_version`, and leaves title, summary, properties and category Metadata unchanged.
- The Markdown editor exposes revision history, previews the source text, confirms restoration and reloads the restored Markdown into the same controller.
- Revision cadence and the 20-entry retention bound have repository tests.

## Attachments and deletion

- New Markdown attachment writes are page-owned, validate that the submitted Markdown contains the attachment URI, and do not write `block_id`.
- Removing a reference from the current body does not immediately delete an attachment row; retained revisions may still reference the file.
- Permanent page deletion cascades page-owned revisions, attachments and source-owned links. Inbound note references are not rewritten; their source Markdown remains unchanged.
- Managed paths are collected from page Metadata and attachment records, not from Block payloads. Physical-file retention and cleanup remain part of Phase 7.

## Verification coverage

The Phase 5 validation suite covers:
- Markdown source editing, lifecycle flush, serialized autosave, retry and close protection.
- Exact Markdown persistence, stale-write rejection, unchanged-save behavior and Metadata-only updates.
- Revision snapshots, cadence, retention and restore without Metadata changes.
- Page-owned attachment persistence and retention.
- No Markdown draft-journal creation or replay.
- The public compatibility route delegating to the Markdown editor.

The Phase 5 gate is focused on the Markdown persistence boundary. Full search/reference-index rebuild behavior is Phase 6; attachment URI resolution and cleanup remain Phase 7; templates/import-export remain Phase 8; final removal of remaining Quill/Block model and dependency artifacts remains Phase 9.

## Verification

The dedicated Phase 5 workflow checks formatting, focused `flutter analyze`, and Markdown engine, persistence, revision, autosave, editor and repository acceptance tests. It does not claim a full application platform build or a real-device IME/accessibility pass.

The test runner may emit a non-fatal warning that `assets/audio/` is absent from the repository checkout while loading the project's Flutter asset declarations. This unrelated asset-directory warning is not part of the Markdown persistence gate.
