# Markdown editor Phase 1 — implementation audit

**Audited ref:** `work/phase-1-markdown-editor-foundation-20261212`  
**Audited code revision:** `1045f43a9c00964ef057931d6b7481eb07f48bc1`  
**Scope:** architectural verification only. This audit does not implement Phase 2 incremental parsing or the Phase 3 live-preview interaction model.

## Executive result

The Phase 1 foundation is present and the main ownership boundaries are coherent. The editor does not need a rewrite. The AST unchanged-span identity contract and position-mapping boundaries are covered by regression tests. The live-editor adapter synchronization contract has focused integration coverage for parent echoes, external source replacement, cross-block selection changes, and IME composition offsets. The final transaction-safety gap is now closed: every `NoteEditTransaction` requires a non-null expected revision, and the controller unconditionally rejects a transaction whose revision does not match the current document revision.

## Verified architecture

### 1. Canonical document state

**Status: implemented.**

`NoteMarkdownDocumentController` owns the canonical body source through `state.document.source`. Its state also carries revision, source-space selection, composing range, decorations, position map, invalidated ranges, parse status, dirty state, history depths, and the last transaction.

The controller rebuilds the AST and derived values synchronously after a source edit. This matches the Phase 1 full-parse boundary; incremental parsing remains Phase 2.

The screen owns one controller instance and loads/reset its source from the repository. Save snapshots read the body from `_document.state.source`; successful persistence marks that source saved. The durable boundary remains `NotesRepository.saveMarkdownContent` and `note_pages.content_md`.

### 2. Editing transaction flow

**Status: implemented; stale-revision protection is mandatory.**

The screen's body mutation helper calls `applyTextEditingValue`. Formatting, line-prefix, insertion, link, find/replace, and other screen-level transformations submit a complete `TextEditingValue` through that helper. Typing from the live editor returns through the same callback. `applyTextEditingValue` computes a grapheme-safe minimal edit and supplies the current revision. Undo/redo also construct transactions with the current revision.

`NoteEditTransaction.expectedRevision` is a required non-null integer at construction time. The public `apply(NoteEditTransaction)` path checks it unconditionally before validating or mutating the source. `applyTextEditingValue` and history restoration capture the current revision when constructing their transactions. There is no public unchecked transaction path.

Regression coverage verifies that a stale transaction cannot overwrite a newer edit and that a transaction captured before `reset` is rejected after the document revision advances.

### 3. Live editor adapter and source ownership

**Status: implemented with focused adapter synchronization regression coverage.**

`NoteMarkdownLiveEditor` maintains `_workingSource`, an active-range `TextEditingController`, and active source bounds. This is a local editing adapter, not the persistence model:

- inactive blocks are rendered from a parse of the current source;
- the active controller contains only the selected source range;
- its listener splices the active text into `_workingSource` and emits the complete source plus document-coordinate selection/composition to the parent;
- the screen sends that value to the document controller;
- when the parent supplies a different source (for example undo/redo, import, or restore), `didUpdateWidget` replaces the working source and reselects the active range.

Existing widget tests verify complete-source callbacks with global offsets and that keyboard undo/redo delegate to the document history callbacks. Screen tests cover source autosave, table editing, undo/redo, pasted multi-block content, and Arabic direction.

Focused integration coverage now verifies:

- a local edit is echoed by the parent without replacing the active `TextEditingController` or replaying the edit;
- an authoritative external source replacement refreshes the active source window;
- moving the canonical selection to another block switches the active editor range;
- composing and selection offsets from a non-zero local block range are translated into document coordinates.

Together with the existing Arabic IME test, this provides regression evidence that the adapter remains a temporary view over the canonical document source rather than a competing source of truth.

### 4. AST ranges and identity

**Status: source-range foundation implemented; bounded cross-revision identity contract implemented.**

The engine uses the semantic Markdown parser for application AST behavior and a source-span parser to map source ranges. The metadata pass records syntax ranges only when delimiters can be matched; the baseline documents fail-closed behavior for ambiguous ranges.

The initial identity implementation fingerprints node type/content and occurrence order among equal siblings, scoped by parent identity. Phase 1 now adds edit-aware reconciliation: the document controller supplies the previous document and the exact transaction range; nodes wholly before the edit retain their IDs, nodes wholly after it retain their IDs with translated source offsets, and nodes overlapping the edited span receive new identities. This source-range mapping distinguishes identical siblings when the transaction identifies which occurrence was inserted or removed. A standalone parse without a previous document remains deterministic and parse-local.

The guarantee is intentionally bounded: identity is preserved only when the complete node source span survives unchanged outside the transaction range. Nodes whose own source is edited are assigned a new identity. Full structural reconciliation for arbitrary multi-region transformations, imports, and whole-document replacement is not claimed; these paths safely fall back to newly generated identities.

**Closure result:** unrelated edits and insertions/deletions around duplicate siblings are covered by transaction-aware reconciliation and regression tests. Phase 2 may build on this contract, but must preserve the unchanged-span guarantee and prove equivalence for any broader incremental strategy.

### 5. Selection, caret, composition, and position mapping

**Status: implemented foundation; targeted boundary coverage added.**

Selections and composing ranges are stored in source-space UTF-16 offsets. The controller normalizes them to grapheme boundaries. The live editor translates active-range local offsets to full-source offsets. The position map provides source/display conversion with explicit boundary bias.

The regression suite covers forward/backward boundary bias, visible-offset round trips, directional and reverse selections, nested/overlapping/adjacent hidden syntax ranges, mixed RTL/LTR text around hidden markers, caret and composing-range conversion at display boundaries, Arabic combining marks, emoji modifiers, ZWJ sequences, and source-space composition. These tests validate the position-map contract; they do not claim that final caret-sensitive Live Preview UX has shipped.

## Scope boundaries

- Incremental parsing and incremental AST reconciliation are Phase 2 work; Phase 1 remains a synchronous full parse.
- The final caret-sensitive Live Preview UX is not claimed as delivered by the current block-oriented editor.
- Decorations are currently derived metadata. Their presence does not imply that all future preview-decoration interactions are implemented.
- No persistence schema change or second durable Markdown store is introduced by this phase.

## Phase 1 closure checklist

| Area | Audit result | Closure evidence required |
| --- | --- | --- |
| Canonical document state | Implemented | Regression tests keep screen, adapter, and controller source synchronized, including parent echoes and external replacement |
| Single edit path | Implemented for inspected screen flows | Screen mutation helpers route complete editing values through the controller; existing screen, paste, history, and integration tests remain green |
| Revision protection | Implemented | Non-null expected revision is required at construction and checked unconditionally; stale-after-edit and stale-after-reset regressions remain green |
| AST source ranges | Implemented foundation | Keep parser-span and fail-closed regression suite green |
| AST identity | Edit-aware unchanged-span reconciliation implemented | Preserve transaction-range mapping and duplicate-sibling regression coverage |
| Position mapping | Implemented foundation with boundary regression coverage | Keep reverse-selection, nested/overlap, boundary-caret, and mixed-direction tests green |
| Persistence and autosave | Existing integration present | Keep save, conflict, retry, and dirty-state tests green |
| CI coverage | Implemented | Screen/integration/autosave tests and this audit doc trigger Phase 1 validation |

## Validation record

The earlier baseline validation records are historical. The final Phase 1 revision is validated by the GitHub Actions run attached to the completed implementation and audit commits; the required checks are changed-Dart formatting, complete Flutter analysis, and the complete Flutter test suite.

The final transaction-safety change makes the revision precondition mandatory without changing Markdown source, persistence formats, or the canonical storage boundary. Phase 1 closes with synchronous full parsing; incremental parsing remains Phase 2, and the final caret-sensitive Live Preview interaction model remains outside this phase.
