# Phase 7 — Comprehensive QA & Stress Testing

> **Historical QA record.** Some editor defects below refer to the retired Quill/NoteBlock editor and remain here only as prior investigation evidence. This document is retained for audit context, not as the current architecture or an active implementation requirement. The current contract is [Observant Markdown Specification](notes-markdown-specification.md); see [the Markdown-first architecture](architecture/observant-notes-markdown-first.md) for the final system.


## Objective

Phase 7 is a verification and defect-removal phase. It does not introduce user-facing features. The test strategy treats Observant as an adversarial target: operations are repeated, interrupted, interleaved, and applied at boundary values to expose data loss, incorrect focus, stale state, layout regressions, and interaction conflicts.

## Execution rules

For each reproducible defect:

1. Record the exact setup and action sequence.
2. Identify the owning layer (widget interaction, document codec, repository, persistence, or platform integration).
3. Fix the root cause rather than masking the symptom.
4. Add a focused regression test.
5. Run the focused suite, then the complete Flutter suite and static analysis.

A green automated suite is not evidence that every physical device, keyboard, screen density, or pixel-level layout has been visually verified. Those checks are kept separate below.

## Coverage matrix

| Area | Scenarios | Automated coverage / evidence | Status |
|---|---|---|---|
| Table cell activation | Tap an inactive cell; ensure only one cell editor is active and the text selection is a caret, not a whole-cell selection | `note_unified_editor_table_focus_test.dart`; `note_table_text_editing_stress_test.dart` | Automated |
| Table text editing | Backspace, Delete, selected-range deletion, deletion at cell boundaries, grapheme-aware emoji/combining-mark deletion, Unicode, RTL/LTR cell text | `note_table_text_editing_stress_test.dart`; `note_unified_editor_table_focus_test.dart` | Automated |
| Table focus and persistence | Change cells before debounce, flush pending text, switch between tables, dispose editor with pending cell edit | `note_unified_editor_table_focus_test.dart`; `note_table_text_editing_stress_test.dart` | Automated |
| Table structure | Insert/remove/move rows and columns, minimum/maximum bounds, keep column alignment metadata aligned | `note_table_model_test.dart`; `note_table_edge_controls_test.dart`; `note_table_context_menu_test.dart` | Automated |
| Table keyboard | Tab, Shift+Tab, Enter, Shift+Enter, arrow navigation at text boundaries, append final row | `note_table_keyboard_navigation_test.dart`; `note_unified_editor_table_focus_test.dart` | Automated |
| Table import/clipboard | Markdown table paste into the editor; parser coverage for delimited text and malformed clipboard input; cell text copy/cut/paste through selection-toolbar callbacks with a mocked platform clipboard | `note_unified_editor_clipboard_paste_test.dart`; `note_clipboard_import_parser_test.dart`; `note_table_text_editing_stress_test.dart` | Automated editor selection-toolbar callbacks; native Android selection-toolbar gestures still need device verification |
| Table layout | Equal default column widths, minimum cell height, RTL/LTR direction, header and alignment parity, horizontal scrolling controls | `note_table_text_editing_stress_test.dart`; `note_table_reading_parity_test.dart`; `note_table_edge_controls_test.dart` | Automated geometry assertions; pixel-level visual pass requires device screenshots |
| Table size limits | 100 × 20 model bounds and repeated structural edits; no ragged rows or mutation of the input snapshot | `note_table_model_test.dart` | Automated model stress |
| Autosave/recovery | Debounce/max-wait, in-flight writes, retry, journal replay, stale journal after permanent delete | `note_autosave_coordinator_test.dart`; `note_autosave_recovery_test.dart` | Automated |
| Data/media lifecycle | Attachment URI ownership, managed-path safety, file existence, current/revision retention, orphan grace period, cleanup queue retry, archive/trash/permanent deletion | `note_attachment_resolver_test.dart`; `note_attachment_cleanup_test.dart`; `note_media_storage_integration_test.dart`; `note_archive_repository_test.dart`; `note_revision_test.dart` | Automated |
| Relationships/search | Backlinks, active-only graph edges/nodes, tag connections, reference parsing, v15→v16 index migration and literal fallback when FTS MATCH is unavailable | `note_relationships_repository_test.dart`; `note_reference_index_test.dart`; `notes_schema_v15_migration_test.dart`; `note_search_fallback_test.dart`; search-index tests | Automated |
| Performance | Large-library incremental writes, FTS, previews, pagination, RSS sampling | `test/performance/notes_performance_benchmark_test.dart`; `note_page_previews_performance_test.dart` | Automated benchmark; timing is runner-specific |
| Real-device interaction | IME-specific Backspace/Delete, soft keyboard paste, touch slop, long-press gesture arbitration, screen reader semantics, frame pacing | No emulator/device farm is configured in the inspected workflow | Manual device verification pending |

The repository now includes the declared `assets/audio/` directory marker so Flutter's full-project asset validation can run without a missing-directory warning.

## Phase 7 attachment implementation

Markdown attachment references now resolve through the stable attachment ID only. The resolver validates the URI scheme and identifier, confirms that the attachment row belongs to the currently opened page, rejects deleted records and non-managed paths, checks every relevant directory for symlinks, rebases legacy managed paths when the application documents root changes, and verifies that the file exists before the renderer receives a path. Markdown never supplies a filesystem path to the renderer.

The preview renders verified raster images from app-managed storage and renders other file types as a metadata card. Missing rows, deleted records, cross-page IDs, unsafe paths and missing binaries remain visible as non-destructive unresolved placeholders. Tapping a verified file shares that managed file through the platform share sheet.

Cleanup is retention-aware and uses the Markdown AST rather than regex or editor/block identifiers. A reconciliation pass examines the current body and every retained revision, distinguishes repeated/current/revision-only/broken references, reactivates a soft-deleted attachment that is still referenced, and deletes an attachment row only when no retained source references its ID. Orphan files without metadata are eligible only after a seven-day grace period. Non-managed paths and symlink targets are never queued for deletion.

File deletion is separated from SQLite mutation. Cleanup requests are inserted into `note_file_cleanup_queue` before attachment rows are removed; the queue has no page foreign key, so it survives permanent page deletion. Failed deletions retain the queue row and increment its retry metadata. Repository initialization resumes queued deletion requests, and explicit maintenance entry points are available through `cleanupPageAttachments` and `runAttachmentMaintenance`.

Automated coverage is provided by `note_attachment_resolver_test.dart` and `note_attachment_cleanup_test.dart`, alongside the existing media-storage and revision tests. Real-device opening/sharing, Android document-provider edge cases, and visual inspection remain part of the manual device pass below.

## Table interaction contract under test

The implementation renders one active `TextField` inside the table embed. Tapping a cell should activate that cell and place a caret at the tapped text position; it should not select the whole cell's text or delete the table when text is edited. Backspace/Delete are expected to edit the active cell's text, while structural row/column operations remain available through the table action sheet and edge controls. The model enforces a rectangular table with 2–100 rows and 2–20 columns.

The table's default layout uses equal fixed-width columns with a 136 logical-pixel minimum width per column and a 46 logical-pixel minimum cell height. Wider tables use horizontal scrolling. These constraints are asserted in widget tests; exact rendered appearance remains device/theme/text-scale dependent.

## Known verification boundaries

- Flutter widget tests can assert render geometry and detect framework exceptions, but they do not prove pixel-perfect appearance on every Android device.
- The checked-in APK workflow runs static analysis, the full Flutter test suite, and an Android 32-bit release build. It does not launch an emulator or execute real IME/clipboard gestures.
- Native clipboard copy/paste, soft-keyboard composition, accessibility services, scrolling physics, long-press feel, and frame-time profiling require real-device verification.
- Do not interpret runner RSS or benchmark timing as a guarantee for low-memory Android hardware.

## Defects found and repaired in the initial adversarial pass

### Table-cell deletion keys leaking into the host editor

**Reproduction:** open a table cell, place the caret within the cell (or at its start/end), then press Backspace/Delete. Repeat while text is selected.

**Observed failure:** the cell-editing TextField and the enclosing Quill editor both observed the deletion key. The key could escape the embedded cell editor and be interpreted as a document-level embed deletion, corrupting/removing the table while the cell was being edited.

**Root cause:** the table's parent `Focus.onKeyEvent` returned `ignored` for Backspace/Delete. The event therefore continued through the focus chain into the host Quill editor.

**Fix:** the table now owns Backspace/Delete while a cell is active. It deletes the selected range or one Unicode grapheme in the requested direction, consumes a boundary no-op, updates the cell through the normal change/persistence path, and prevents the key from escaping into Quill's embed deletion handling.

**Regression coverage:** `note_table_text_editing_stress_test.dart` verifies backward deletion, forward deletion, selected-range deletion, boundary no-ops, table-embed survival, caret-only cell activation, cell-to-cell focus changes before the debounce interval, and multilingual/long-content persistence. `note_table_model_stress_test.dart` runs repeated insert/remove/move operations while asserting rectangular dimensions, maximum bounds, and input immutability.

This is a confirmed, reproducible defect found by the Phase 7 adversarial tests, not a speculative code concern.


### Additional table text/clipboard stress coverage

The table-cell regression suite also exercises deletion of a complete emoji ZWJ grapheme and a decomposed combining-mark grapheme. The clipboard test invokes the `EditableText` copy/cut/paste callbacks used by the platform selection toolbar through a mocked platform clipboard, then verifies that only the active cell changes and adjacent cells remain unchanged. This validates the editor callbacks and data scoping; it does not claim that real Android hardware-keyboard shortcuts or native selection-toolbar gestures have been verified.


### Additional confirmed defect — flush returned before autosave journal cleanup

**Reproduction:** dirty a note, allow the autosave drain to enter its persistence callback, then call `flush()` while the same drain is completing. The full-suite CI run exposed a race in which the snapshot had been marked as saved but the recovery journal removal had not yet completed.

**Root cause:** `flush()` checked `hasPendingChanges` before joining `_drainFuture`. The active drain advances the saved generation immediately before awaiting durable journal removal. A concurrent flush could therefore return `true` in that narrow interval while a stale recovery journal still existed.

**Fix:** `flush()` now joins an existing drain before taking the no-pending-changes fast path. Completion now includes the active drain's journal cleanup.

**Regression coverage:** the existing max-wait autosave test asserts that after a successful flush the journal is absent. This assertion was the one that exposed the race under the expanded suite.


## Automated validation snapshot

GitHub Actions run [#47675885193](https://github.com/fayezmohammad29643-hash/Observant/actions/runs/47675885193) on commit `efc650f` completed successfully:

- `flutter analyze --no-pub`: **No issues found**.
- `flutter test --no-pub --reporter expanded`: **391 tests passed**.
- Flutter quality gate: passed.
- Android 32-bit ARM release APK: built successfully (**43.3 MB**).
- Telegram delivery and GitHub artifact upload: successful.
- Artifact: [Observant-Release-32bit](https://github.com/fayezmohammad29643-hash/Observant/actions/runs/47675885193/artifacts/15999004713), ZIP size **25,908,235 bytes**.

The run also executed the 64-page / 6,144-block benchmark. GitHub-runner measurements: seed **2,338.446 ms**; incremental write p50/p95 **20.200/64.446 ms**; FTS search p50/p95 **44.824/95.164 ms**; preview batch **32.883 ms**; collection-window p50/p95 **16.596/18.565 ms**; RSS delta **30,277,632 bytes**; six incremental writes produced **123 SQLite row changes**. These measurements are useful for regression trends but are not Android-device performance guarantees.

This is an automated verification snapshot, not a declaration that all of Phase 7 is complete. Real-device checks listed above remain outstanding, and the QA matrix should continue to grow as additional application flows and discovered edge cases are exercised.

### Additional confirmed defect — Markdown link text in page previews

**Reproduction:** create a Markdown note whose body contains a link, then load its library preview.

**Observed failure:** the preview emitted the literal replacement token `$1` instead of the link label. The full Phase 7 CI suite caught this regression in `note_page_previews_performance_test.dart`.

**Root cause:** the preview normalizer used a replacement string for a regular-expression capture group. That replacement form did not reliably resolve the captured link label in this code path.

**Fix:** use `replaceAllMapped` and return capture group 1 explicitly. The existing Markdown preview regression test asserts that the human-readable link label is retained.
