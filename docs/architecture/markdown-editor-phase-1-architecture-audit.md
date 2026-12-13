# Markdown editor Phase 1 — architecture audit

**Audit date:** 2026-12-13  
**Audited ref:** `work/phase-1-markdown-editor-foundation-20261212`  
**Audited commit:** `c2de0afd97f1b072a3abb2ca93bc55a78e823342`  
**Scope:** Document State, edit transaction flow, local editor adapter, AST identity contract, selection/caret ownership, and persistence boundary.

This is an architecture audit of the Phase 1 implementation. It does not claim that the remaining Phase 1 acceptance tests have been completed, and it does not change editor UX or introduce incremental parsing.

## Executive result

The current architecture has a coherent source-of-truth boundary: `NoteMarkdownDocumentController` owns the canonical in-memory Markdown body and derived document state; `NoteMarkdownEditorScreen` owns orchestration and persistence; `NoteMarkdownLiveEditor` is a block-oriented input/rendering adapter. The current adapter's local text buffer is temporary and is not a second persisted document model.

**Audit disposition: PASS WITH FOLLOW-UP ITEMS.** The overall design is sound enough to continue with the targeted hardening work. Two contracts need to be made explicit before Phase 1 is signed off and before Phase 2 relies on them: stale-revision enforcement for every public transaction entry point, and the intended lifetime/meaning of AST node identity. The adapter's external-selection synchronization also needs a focused regression test.

## 1. Document State ownership

### Verified

- `NoteMarkdownDocumentController` owns the canonical source through `NoteMarkdownDocumentState.document.source`.
- The same state snapshot carries revision, source-space selection, composing range, AST document, decorations, position map, invalidated ranges, parse status, dirty state, undo/redo depth, and last transaction.
- Source edits rebuild AST and derived values before publishing the next state; observers do not see a partially updated document.
- Selection/composition-only updates do not increment the source revision.
- `reset` clears history and establishes the requested save baseline. The screen uses it for initial document loading and explicit revision restoration, not as a routine edit operation.
- Persistence reads the controller's source and writes canonical Markdown through `NotesRepository.saveMarkdownContent`; the AST and editor-derived structures are not persisted.

### Assessment

**PASS.** There is one canonical in-memory body model and one durable body field. The synchronous full parse is appropriate to the Phase 1 correctness baseline; incremental parsing remains out of scope here.

## 2. Editing transaction flow

### Verified

- The screen's body-edit callback funnels typing, formatting, line-prefix changes, insertion, link creation, find/replace, and attachment-reference removal through `_applyBodyValue`.
- `_applyBodyValue` delegates to `applyTextEditingValue`; that method computes a grapheme-aware minimal diff and applies it as a `NoteEditTransaction`.
- The generated transaction includes the controller's current revision.
- Undo/redo restore source through the same internal transaction application path, with history recording disabled for the restore itself.
- Transaction application validates source bounds, snaps edit ranges to grapheme boundaries, updates dirty/history state, rebuilds derived state, and publishes one new snapshot.

### Finding A — stale-revision protection is optional on the public transaction API

**Severity: medium; Phase 1 hardening required.**

`NoteEditTransaction.expectedRevision` is nullable, and `_apply` rejects a stale transaction only when that field is non-null. The normal screen path supplies the current revision via `applyTextEditingValue`, and undo/redo supply it internally. However, callers can invoke the public `apply(NoteEditTransaction)` API without a revision and bypass the stale-write guard.

This means the implementation is safe along the currently inspected screen path, but the public transaction contract is weaker than the architecture document's stated stale-revision protection.

**Required closure:**
1. Make the expected revision mandatory for externally submitted edit transactions, or make the unchecked transaction path private and expose only a revision-checked API.
2. Keep history restore as a controlled internal operation that explicitly uses the current revision.
3. Add tests proving that every public source-edit entry point rejects a stale revision and that a current-revision transaction succeeds.
4. Update all transaction construction sites and tests; do not silently substitute the current revision at a boundary that may be holding a stale edit.

## 3. Live editor adapter and local source mirror

### Verified

- `NoteMarkdownLiveEditor` holds a temporary `_workingSource` plus a `TextEditingController` for only the active block.
- The active-block controller listener splices the local edit into `_workingSource`, translates local selection/composition to global UTF-16 offsets, and emits the complete source value to the screen.
- The screen sends that complete value to the document controller. The adapter therefore does not own save state, undo history, AST metadata, or a separate durable source.
- When the parent source changes (for example undo/redo, restore, or toolbar transformation), `didUpdateWidget` replaces the adapter's working source and reactivates the block at the supplied caret.
- Undo/redo keyboard shortcuts are delegated to the document controller.

### Finding B — in-range external selection synchronization is not demonstrated

**Severity: medium; regression test required.**

In `didUpdateWidget`, the adapter switches active blocks when the incoming selection moves outside the active source range. If the parent changes the selection but the new selection remains inside the same active range, the adapter does not explicitly synchronize `_activeController.selection` from `widget.selection`.

The inspected architecture does not establish that an in-range external selection change can never occur. Toolbar actions usually change the source and trigger the source-refresh path, but other selection producers (for example an anchor jump or a future command) can change selection independently.

**Required closure:**
1. Add a widget test that changes the parent selection to a different offset within the active block without changing source.
2. Verify the TextField caret/selection follows the parent selection and does not jump back on the next local edit.
3. If the test demonstrates a real desynchronization, synchronize the local selection while preserving active IME composition and avoiding feedback loops.
4. Add a complementary test for an external selection that moves to another block.

### Assessment

**PASS WITH TEST FOLLOW-UP.** The local buffer is a legitimate UI adapter, not an architectural second source of truth. Do not remove it or redesign the editing UX as part of this audit.

## 4. AST identity contract

### Verified

The baseline document explicitly defines current `stableId` values as deterministic, transient identities derived from parent, node type/content fingerprint, and occurrence order among equal siblings. They are stable within a parsed tree but are not guaranteed to follow a particular indistinguishable node across insertions or deletions. The existing tests cover preservation when unrelated preceding content is inserted.

### Finding C — identity semantics must remain explicit

**Severity: medium; Phase 2 dependency.**

The current implementation is internally consistent with its documented transient-ID contract. It does **not** provide edit-stable identity for duplicate siblings. A change to one identical sibling can change the occurrence identity of another identical sibling.

This is not a newly discovered implementation defect if transient per-parse identity is the accepted Phase 1 requirement. It becomes a defect only if downstream consumers assume identities persist across edits or use them as incremental-parser cache keys.

**Required closure:**
1. Keep the current IDs explicitly transient for Phase 1; prohibit persistence and cross-revision cache ownership based solely on these IDs.
2. Before Phase 2, decide whether incremental parsing requires edit-stable identity for unaffected duplicate siblings.
3. If yes, introduce an old/new tree reconciliation strategy with tests for duplicate paragraphs/nodes, insertion before a duplicate, deletion of the first duplicate, and edits inside one duplicate.
4. If no, record that Phase 2 caches are keyed by explicit source ranges/revision-aware identity and cannot assume durable node identity.

## 5. Caret, selection, and composition ownership

### Verified

- The document controller stores selection and composing ranges in source-space UTF-16 offsets, matching Flutter's editing contract.
- Selection and composition are normalized against source length and extended grapheme-cluster boundaries.
- The active editor converts local offsets into full-document offsets before notifying the screen.
- The position map separately handles source/display mapping and grapheme-safe offset snapping.

### Assessment

**PASS AT ARCHITECTURE LEVEL.** Correctness at syntax boundaries, nested hidden ranges, reverse selections, mixed RTL/LTR text, and composition transitions still belongs to the dedicated position-map and editor integration regression suite. This audit does not replace those tests.

## 6. Persistence and reset boundaries

### Verified

- The screen saves the controller's canonical source, not rendered text or AST output.
- Successful saves update the saved-source baseline through `markSaved`; failed saves do not mark the source as clean.
- Initial load and revision restore use `reset` to replace the document and clear transient history.
- Repository persistence retains the existing content-version optimistic concurrency boundary.

### Assessment

**PASS.** No second durable Markdown body or serialized editor-derived state was found in the inspected path.

## Closure checklist for the next implementation batch

- [ ] Make revision validation mandatory for public edit transactions (or restrict unchecked application to private internals).
- [ ] Add current/stale revision tests for public transaction entry points and history restore invariants.
- [ ] Add an in-range external-selection synchronization test for `NoteMarkdownLiveEditor`.
- [ ] Add an external cross-block selection test.
- [ ] Preserve the explicit transient AST identity contract in Phase 1; make a deliberate Phase 2 decision about duplicate-sibling reconciliation.
- [ ] Re-run targeted controller/editor tests, then the complete Markdown editor validation workflow.

## Files inspected

- `lib/features/notes/markdown/editor/note_markdown_document_controller.dart`
- `lib/features/notes/markdown/editor/note_markdown_position_map.dart`
- `lib/features/notes/markdown/editor/note_markdown_decorations.dart`
- `lib/features/notes/markdown/note_markdown_ast_metadata.dart`
- `lib/features/notes/widgets/note_markdown_live_editor.dart`
- `lib/features/notes/screens/note_markdown_editor_screen.dart`
- `lib/features/notes/data/notes_repository.dart`
- `docs/architecture/markdown-editor-phase-1-baseline.md`
- `test/features/notes/markdown/editor/note_markdown_document_controller_test.dart`
- `test/features/notes/markdown/editor/note_markdown_live_editor_test.dart`
- `test/features/notes/note_markdown_editor_screen_test.dart`
- `test/features/notes/note_markdown_autosave_coordinator_test.dart`

**Validation note:** This audit used source inspection on GitHub. No local Flutter command, test, build, commit, or workflow run was executed as part of the audit itself.
