# ADR-003: Unified Markdown Editing Surface and Live Preview

- **Status:** Production implementation accepted by automated validation; physical Android IME gate remains pending.
- **Original decision date:** 2026-12-14
- **Implementation record updated:** 2026-12-15
- **Scope:** One document-wide editing surface, source/display projection, editing transactions, performance evidence, and platform-validation boundaries.
- **Related records:** `markdown-editor-phase-1-baseline.md`, `markdown-editor-phase-2-adr.md`, `markdown-editor-phase-1-implementation-audit.md`.

## 1. Context and invariants

The Markdown editor rebuild uses one canonical in-memory document state and one durable body:

- `NoteMarkdownDocumentController` owns the current source, revision, source-space selection and composing range, history, AST, decorations, position map, parse status, and dirty state.
- `NoteEditTransaction` is the source mutation contract. Each transaction carries a mandatory expected revision; stale revisions are rejected.
- `NoteMarkdownEngine` owns semantic Markdown parsing and the Phase 2 incremental parsing path.
- `NoteMarkdownDecorations` derives syntax and preview-style ranges from the parsed document.
- `NoteMarkdownPositionMap` maps UTF-16 source/display offsets and selections, snapping public boundaries to extended grapheme clusters.
- `NoteMarkdownRenderer` remains the read-only renderer for non-editing views and richer embedded content.
- `note_pages.content_md` remains the only durable body. AST, decorations, position maps, selection, composition, and editor history are transient.

No editor implementation may introduce a second durable body, serialize transient editor state, mutate Markdown outside the controller's transaction path, or weaken the existing persistence/concurrency boundary.

## 2. Alternatives considered

### A. One source-backed EditableText

A single Flutter `EditableText` / `TextField` receives the canonical Markdown source directly.

**Strengths**
- Flutter selection, replacement ranges, clipboard, keyboard navigation, autocorrect, and IME composition use the same UTF-16 coordinate space as the canonical source.
- Ordinary edits need no source/display translation.
- Input can be reduced to one grapheme-safe source edit and applied through the document controller.

**Limitations**
- Markdown delimiters remain visible while editing.
- Styling a `TextSpan` cannot safely hide source characters while pretending display offsets still refer to the unchanged source.
- It does not alone provide the intended Live Preview presentation.

### B. One display-projection-backed EditableText

A single Flutter editing field displays a transient projection derived from the current document's decorations and position map. Display edits, selections, and composing ranges are translated to canonical source coordinates.

**Strengths**
- Formatted text can be shown while inactive Markdown syntax is hidden.
- The existing AST/decorations and source/display mapping contract are reused; no second AST or content model is needed.
- Untouched Markdown delimiters can be preserved while edits are translated back to the source.
- One field avoids per-block focus and controller hand-offs.

**Risks**
- Selection, composing ranges, replacement ranges, and post-edit caret positions require explicit mapping.
- Projection and position map must correspond to the same document revision.
- IME composition must not be disrupted by changing the projection while the platform is composing text.
- A mapping error can corrupt source syntax or move the caret; ambiguous mappings must fail safely.

## 3. Historical prototype decisions

### Batch 1 — mapping prototype

The first batch implemented a deterministic, test-only projection adapter to exercise the highest-risk mapping boundary. It covered:
1. A revision-matched document and position map.
2. Display diffing on extended-grapheme boundaries.
3. Translation of changed display ranges into source ranges with explicit boundary bias.
4. Mapping selection/caret positions back into source coordinates.
5. Application through the existing transaction contract and expected revision.
6. Deferral of composing edits until composition ends, against a stable source/projection baseline.

The prototype covered preserving bold delimiters, nested inline syntax, Arabic and joined-emoji offsets, and deferred IME composition. It did not establish real-device IME compatibility.

### Batch 2 — unified editing surface

The next decision selected one long-lived, source-backed Flutter text field as the safe production editing foundation:
- One editing controller and one focus node span the complete document.
- Parent echoes and document restores update the existing controller.
- Edits are routed through `NoteMarkdownDocumentController.applyTextEditingValue`, then through `NoteEditTransaction`.
- The widget does not parse the document or create block-local fields.
- Native Markdown delimiters were initially retained while the widget-level input lifecycle was proven.

This was a deliberate intermediate safety boundary. It did not mean the final editor would permanently expose syntax delimiters.

## 4. Current production decision

**The production editor now uses one document-wide TextField with a transient Live Preview projection.** This supersedes the earlier intermediate source-backed-only presentation while preserving its single-field and canonical-source invariants.

The implementation is in:
- `lib/features/notes/widgets/note_markdown_live_editor.dart`
- `lib/features/notes/markdown/editor/note_markdown_live_preview_projection.dart`
- `lib/features/notes/markdown/editor/note_markdown_position_map.dart`
- `lib/features/notes/markdown/editor/note_markdown_document_controller.dart`

The production behavior is:

1. `NoteMarkdownLiveEditor` owns one long-lived `_LivePreviewTextEditingController` and uses the caller's single `FocusNode` for the whole document.
2. The projection is built only when the supplied document source matches the widget source and the document/decorations are available. Otherwise, the field safely falls back to the source value.
3. Decorations for the selected/active formatted node keep its syntax visible for editing. Inactive inline syntax is hidden; structural list and blockquote markers may be replaced with same-length display markers. Ordered-list numbers are retained, and `)` is normalized to `.` without changing UTF-16 length.
4. `NoteMarkdownPositionMap` translates source/display offsets, selections, and composing ranges. Its immutable mapping uses UTF-16 offsets at the Flutter boundary and extended-grapheme snapping for safe boundaries.
5. The editing controller builds styled spans from mapped decorations; the renderer is not repurposed as the editable surface.
6. A display edit is diffed, mapped to a source edit, and emitted as a source-space `TextEditingValue`. The owning screen/controller remains responsible for applying that value through the document controller and transaction pipeline.
7. Document updates refresh the existing editing controller rather than replacing the field/controller/focus node.

The projection is transient presentation state. It does not rewrite or persist a rendered copy of the note. The canonical source remains exact Markdown.

### Editing and composition constraints

- Source, selection, composing range, and transactions use Flutter-compatible UTF-16 offsets.
- Grapheme snapping protects surrogate pairs, combining marks, and joined emoji.
- The document controller computes a grapheme-safe minimal edit and rejects stale transaction revisions.
- Composition is tracked as a document-controller baseline so intermediate IME updates do not create separate undo entries; composition completion closes the grouped history entry.
- Projection updates must remain synchronized with the source/document revision. No code may treat a display offset as a source offset without using the position map.
- Automated widget tests exercise simulated text-input updates, Arabic/mixed text, composition, commit, and history. These are not a substitute for a physical device and real keyboard.

## 5. Performance evidence and limits

The render-pipeline benchmark is maintained at `test/performance/note_markdown_render_pipeline_benchmark_test.dart`.

It records observational timings for small (about 2.5k UTF-16 units), medium (about 15k), large (about 60k), and dense Markdown inputs. It measures:
- Full parse and AST reuse.
- Decoration construction.
- Position-map construction and 64 offset round-trips.
- Projection construction.
- Document update including parse and derived state.
- `buildTextSpan` and unchanged widget updates for non-large cases.

The benchmark uses two warmups and six measured samples, reports p50/p95, and deliberately has no brittle CI timing thresholds. It runs in the Flutter test VM; results are runner/runtime-specific and must not be presented as device frame-time guarantees. The large case does not measure `buildTextSpan` or widget updates. Decoration instances are rebuilt per revision; the benchmark explicitly records zero reused decoration instances. The AST reuse measurement does not imply incremental decoration reuse or viewport virtualization.

The position map now caches source and display grapheme-boundary lists lazily per immutable map instance. This avoids rebuilding grapheme boundaries for every lookup. The benchmark is measurement infrastructure, not proof that every stage is faster under every workload.

## 6. Android IME validation gate

The physical-device checklist is maintained at `docs/testing/markdown-editor-android-ime-device-checklist.md`.

It requires validation on a physical Android device with the named keyboard for:
- Arabic typing inside Bold while composition/suggestions are active.
- Mixed Arabic/English direction changes, selection, replacement, and deletion.
- IME composition and commit lifecycle without lost or duplicated text.
- Autocorrect in Bold and Italic.
- Emoji, diacritics/tashkeel, and multiline clipboard paste.
- Keyboard/focus lifecycle and Undo/Redo.

The tested commit, device model, Android/API version, keyboard/version, and scenario outcomes must be recorded. Each scenario must be checked against both the visible editor and the saved/reopened Markdown source.

**Status at this ADR update: NOT YET VERIFIED ON A PHYSICAL DEVICE.** Widget tests and GitHub Actions do not satisfy this gate. Therefore the production projection is implemented and automated-test validated, but full platform IME acceptance remains conditional on the checklist being completed on a real device.

## 7. Automated acceptance evidence as of 2026-12-15

At commit `0c099c33080a979277e7554191e1ba4bbc2cf388`:
- The complete Flutter test suite passed: 422 tests.
- The push workflow run `49506816443` completed successfully.
- The pull-request workflow run `49506822757` completed successfully.
- Both workflows completed formatting verification, full application analysis, and the complete Flutter test suite successfully.
- PR #3 remains open, Draft, and unmerged, as required.

These results establish automated repository validation for the recorded commit. They do not establish the outstanding physical-device IME gate, nor do they convert observational benchmark measurements into performance budgets.

## 8. Non-goals and preserved invariants

- No second durable Markdown body, database column, or serialized AST/decorations/position map/editor history.
- No direct source mutation outside `NoteEditTransaction`.
- No per-paragraph or per-block editing fields.
- No use of the read-only renderer as the editable surface.
- No claim of viewport virtualization or complete incremental rendering.
- No claim of real-device IME acceptance until the physical-device checklist is completed.
- No change to the `note_pages.content_md` persistence boundary or existing save/concurrency behavior.
- Keep PR #3 open as Draft; do not mark it ready or merge it as part of this package.

## 9. Package 5 decision and closure criteria

This package updates the architecture decision record to match the implemented production behavior and the evidence available at the time of the ADR. It records the progression from the test-only prototype, through the source-backed single-field foundation, to the current single-field Live Preview projection. It also distinguishes automated validation, observational performance measurements, and the physical Android validation status as it stood at that time.

Package 5 is complete when this ADR is committed, the repository's full validation workflow passes on the new commit, and PR #3 remains open as Draft. This documentation update does not waive the separate physical-device acceptance gate described in Section 6.

## 8. Post-ADR physical-device status update

**Current project status: user-reported complete.**

On 2026-12-16, the project owner explicitly confirmed that Phase 3 was tested on a physical phone. This supersedes the earlier “NOT YET VERIFIED ON A PHYSICAL DEVICE” status as the current project status; that statement remains a historical record of the evidence available when this ADR was written.

This documentation update does not claim that the assistant independently repeated the phone test. The device model, Android/API version, keyboard/version, tested build, and individual checklist outcomes were not supplied in this conversation. They should be added to the device checklist if the owner wants a reproducible device record.

Phase 3 must not be reopened solely because the original ADR contains its historical pending status. The Android IME checklist remains useful as regression guidance for later phases, and any new Phase 4 device validation must be recorded separately.

