# Phase 5.0.A — Rendering Feasibility and Unified Editor Ownership

**Branch inspected:** `work/phase-1-markdown-editor-foundation-20261212`  
**Inspected HEAD:** `29ba3c3a3fee8e7d143376c17f8b4ee23f7f774c`  
**Package result:** 5.0.A feasibility audit and architecture recommendation completed. This document does not approve production virtualization or claim that 5.1.B is complete.

## 1. Executive decision

The existing Markdown editor is a working, source-centric editor. Do not replace its document controller, split the document into multiple editable fields, or introduce a custom RenderObject as the first rendering optimization.

The lowest-risk path is to preserve the canonical document and the single document-wide editable surface while prototyping a separate, source-ordered rendering composition. That prototype must demonstrate selection, caret, IME composition, table editing, undo/redo, search, save/restore and accessibility equivalence before it can become production rendering.

The current implementation does have a presentation limitation: interactive widgets are built in type-grouped lists before the complete-document TextField, rather than interleaved at their Markdown source positions. This is a verified structural fact, not a claim that the canonical source is out of order.

## 2. Current ownership and lifecycle

### 2.1 Ownership map

| Object | Created/owned by | Responsibility | Disposal/lifecycle rule |
|---|---|---|---|
| `NoteMarkdownDocumentController` | `_NoteMarkdownEditorScreenState` | Canonical Markdown source, revision, selection, composing range, parsed document, decorations, position map, dirty state, undo/redo and transactions | Screen disposes it in `dispose()`; child editor must not dispose it |
| `NoteMarkdownDocumentState` | Document controller | Immutable revision snapshot; AST/decorations/map are derived from source | Replaced atomically on source-changing transactions; never independently mutated |
| `_bodyFocus` | Editor screen | Focus ownership for the single body editing surface | Passed to Live Editor; disposed by screen |
| `_LivePreviewTextEditingController` | `_NoteMarkdownLiveEditorState` | Flutter editing adapter; exposes projected display text and maps editing values back to source | Listener removed and controller disposed by Live Editor |
| `NoteMarkdownLivePreviewProjection` | Live Editor state | Derived mapping between source-space and syntax-hidden display-space values | Rebuilt when document, decorations, source or selection inputs change; not canonical state |
| `NoteMarkdownTableController` | Live Editor state | Table-cell navigation/serialization adapter over the document controller | Recreated if the supplied document controller changes; it does not own the document |
| Interactive element controllers/sessions | Their interactive widgets/actions | Capture a target node/revision and submit guarded edits | Must commit through shared helpers and the canonical controller; stale sessions are rejected |
| Title/summary TextEditingControllers | Editor screen | Metadata editing only; not Markdown body state | Screen removes listeners and disposes them |
| Autosave coordinator | Editor screen | Captures immutable save snapshots and persists them asynchronously | Screen disposes it; lifecycle transitions request a flush |
| Performance recorder | Editor screen | Bounded frame and transaction observations without note content | Screen cancels it on disposal; explicit stop exports a report |

The body `TextField` does not own the canonical Markdown document. It owns only a Flutter adapter over a projection. The screen owns the canonical controller and the FocusNode.

### 2.2 Initialization and document load

1. Screen `initState()` constructs the repository/services, an empty `NoteMarkdownDocumentController`, title/summary controllers, autosave coordinator and body FocusNode.
2. The screen loads the selected note. The canonical source is installed with controller `reset()`; the reset advances the revision, clears transient history and establishes the saved baseline when `markAsSaved` is true.
3. The screen builds `NoteMarkdownLiveEditor` from the controller's current source, AST, decorations, selection and composing range.
4. Live Editor builds its source/display projection and a private `_LivePreviewTextEditingController`, then attaches the supplied FocusNode to the one body TextField.

### 2.3 User edit and commit path

```text
Keyboard / IME
  -> Flutter TextField
  -> _LivePreviewTextEditingController (display-space value)
  -> NoteMarkdownLivePreviewProjection.toSourceValue(...)
  -> table-cell serialization when table navigation is active
  -> screen _applyBodyValue(...)
  -> NoteMarkdownDocumentController.applyTextEditingValue(...)
  -> grapheme-aware minimal diff
  -> NoteEditTransaction(expectedRevision, source range, insert, selection, composing)
  -> revision/range validation
  -> Markdown parse + AST reuse where safe
  -> decorations + PositionMap
  -> atomic NoteMarkdownDocumentState replacement + notifyListeners
  -> screen save scheduling / UI rebuild
```

All source offsets are UTF-16 offsets. The controller's diff uses grapheme clusters so edits do not split surrogate pairs, combining sequences or joined emoji. Every source-changing transaction is tied to an expected revision; stale revisions are rejected.

### 2.4 IME composition and history

- A non-collapsed composing range establishes a composition baseline.
- Intermediate composing updates may update source/revision, but are not individually appended to undo history.
- When composition ends, one baseline entry is committed to history if the source changed.
- Interactive commits reject while a non-collapsed composition is active.
- Undo/redo finish any active composition before restoring a prior source snapshot.
- Selection and composing ranges remain in canonical source coordinates; the projection maps them to/from display coordinates.

Do not detach or replace the active editable surface while composition is active until a physical-device IME test proves that this is safe.

### 2.5 Save, restore and disposal

- Save snapshots read `_document.state.source`; they do not read a stale copy of the TextField projection.
- After persistence succeeds, the screen/controller advances the saved baseline. The controller's `markSaved()` changes dirty state without incrementing the document revision.
- Loading/import/restore uses controller reset semantics; it does not create a second canonical source.
- On screen disposal: remove the lifecycle observer, cancel active performance capture, dispose autosave, dispose the document controller, remove metadata listeners, dispose metadata controllers, dispose undo history and dispose the body FocusNode.
- Live Editor separately removes its listener and disposes its private projected TextEditingController. It must not dispose the screen-owned FocusNode or document controller.

The `_savedBody` field is a screen-level save/dirty comparison snapshot. It is not a second editing source. The controller's `state.source` remains canonical.

## 3. Unified TextField contract

The current Live Editor creates exactly one editable body `TextField`, keyed `note-markdown-content-field`:

- `keyboardType: TextInputType.multiline`
- `textInputAction: TextInputAction.newline`
- `minLines: 1`, `maxLines: null`
- supplied screen-owned FocusNode
- private projection-backed TextEditingController
- syntax-hidden display text with decoration spans
- selection/composing conversion through PositionMap
- paragraph direction resolved from text, with an LTR override while the selection is inside a code block
- input formatters and table navigation remain attached to the same editing surface.

The field contains the complete projected document, not only the active paragraph. A code preview may add a separate read-only EditableText surface; that does not make it a second canonical document editor.

The projection controller's `buildTextSpan` maps decorations from source ranges to display ranges. On a user change, the listener converts the new display value back to source coordinates before calling the screen. On widget updates, `didUpdateWidget` rebuilds projection inputs and synchronizes the projected TextEditingValue under a guard to avoid feeding programmatic synchronization back as a user edit.

**Invariant:** one canonical source, one document controller, one body TextField and one source/display mapping contract. Do not create per-block TextFields as a shortcut to viewport rendering.

## 4. Rendering feasibility findings

### 4.1 Verified current tree

`NoteMarkdownLiveEditor.build` currently returns:

```text
SingleChildScrollView
  -> Column
       -> all Callout editor widgets
       -> all Table editor widgets
       -> all Math editor widgets
       -> all Mermaid editor widgets
       -> all Code Block editor widgets
       -> one complete-document TextField
```

Consequences:

- interactive widgets are eagerly constructed for the whole AST;
- the widget order is grouped by type, not Markdown source order;
- the TextField still receives the complete projected document;
- this is not a source-ordered segment renderer;
- this is not Widget, RenderObject or text-layout virtualization;
- the viewport layout index is a derived geometry/source model, not a widget tree or a rendering scheduler;
- the safe-composition prototype validates source ownership/recomposition, not live IME-safe widget detachment.

### 4.2 Candidate approaches

| Approach | Feasibility | Main risk | 5.0.A decision |
|---|---|---|---|
| Keep one full-document TextField and current separate interactive widgets | Already implemented and preserves the existing edit path | Eager widgets and non-source visual ordering | Retain as behavioral baseline, not the final rendering architecture |
| Split the document into per-block TextFields and interleave widgets | Technically conceivable, but not a safe incremental change | Cross-field selection, IME composition, bidi, undo/redo, find/replace, accessibility, focus and scroll continuity | Reject as first implementation |
| Replace EditableText with a custom RenderObject/editor | Requires rebuilding input connection, selection, semantics, text layout and platform editing contracts | High correctness and maintenance risk without evidence that Flutter's editable surface is the bottleneck | No-go until a measured need and a separate ADR |
| Use Slivers around the current complete TextField | Can lazily build siblings, but cannot virtualize the text inside the single full-document EditableText | Does not solve the dominant full-document text layout or source-order composition problem | Not a complete virtualization solution |
| Prototype a source-ordered segment composition while preserving canonical source/controller contracts | Can validate segment ownership and adapter boundaries without changing production input | Must prove IME/selection and state restoration before detachment | Preferred next experiment; prototype only |

### 4.3 Required architecture boundary

- The Markdown source and document controller remain authoritative.
- AST nodes describe semantics; they are not render objects.
- Decorations and PositionMap remain derived mappings.
- Segment identity/layout/viewport state must be revision-bound and disposable.
- Rendering adapters may be recreated; document source, history and IME state may not be lost.
- Interactive edits must return through revision-checked transactions.
- A future scheduler/cache must define cancellation, stale-result rejection, memory bounds and disposal before expensive Mermaid/Math widgets are deferred.
- Scroll anchoring must wait for stable segment identity and measured-height reconciliation.

## 5. 5.6.A baseline coverage update

The existing 5.6.A package already preserves parser/controller VM timings, interactive build observations, and a 600-paragraph structural inventory. The added `test/performance/note_markdown_text_layout_baseline_test.dart` measures a separate, explicitly scoped `TextPainter.layout` observation using the committed Phase 5 fixture and the controller's syntax-hidden display projection.

The test reports:

- source and projected UTF-16 lengths;
- fixed logical layout width and text style;
- line count and laid-out geometry;
- two warmups and six measured layout samples;
- min/P50/P95/max/mean and raw sample durations.

This is a Flutter test-VM TextPainter baseline only. It is not a measurement of the actual RenderEditable's complete layout pipeline, physical device typing latency, frame jank, raster/GPU work or process memory. The report must keep those categories separate.

### Evidence still requiring the reference handset

A GitHub-hosted workflow cannot interact with the realme C11 2021 handset. The device Profile capture remains pending until the owner runs the existing device guide and returns its JSON report. No device numbers are inferred from the model name or fabricated from VM timing.

The accepted Phase 3 physical-device validation remains accepted. It is not reopened by this package and is not substituted for Phase 5 rendering evidence.

## 6. Acceptance and handoff

5.0.A is complete when this feasibility decision and ownership contract are reviewed alongside the current source. It does not authorize production rendering changes.

5.6.A is expanded by the deterministic TextPainter layout observation, while its physical-device portion remains explicitly pending. The next safe work is to review the captured CI JSON, then use the source-order/IME constraints here as the entry criteria for the 5.1.B prototype.

### Reproduction

```bash
flutter test --no-pub --reporter expanded test/performance/note_markdown_text_layout_baseline_test.dart
flutter test --no-pub --reporter expanded test/performance/note_markdown_viewport_baseline_test.dart
flutter test --no-pub --reporter expanded test/performance/note_markdown_render_pipeline_benchmark_test.dart
```


## 7. Captured TextPainter layout observation

The added benchmark ran successfully in Markdown editor Phase 1 validation workflow **50446688640**, job **155655252750**, on commit `d1cbe428b1d3172c529c0bccb6dd637bf5f1568d`. Environment: Flutter 3.47.5, GitHub-hosted Ubuntu 26.04, Flutter test VM.

| Metric | Observed value |
|---|---:|
| Fixture source | 34,343 UTF-16 units |
| Projected display text | 31,902 UTF-16 units |
| Layout width | 324 logical px |
| Font size / line height | 16 px / 1.65 |
| Laid-out lines | 2,428 |
| Laid-out height | 63,128 logical px |
| Warmups / measured samples | 2 / 6 |
| Layout duration min / P50 / P95 / max | 1,894 / 2,085 / 2,643 / 2,643 µs |
| Mean layout duration | 2,240 µs |
| Raw samples | 2,643; 2,085; 2,618; 2,281; 1,921; 1,894 µs |

The measurement times only the explicit `TextPainter.layout` call for the full projected display string. It excludes TextSpan construction, widget build, EditableText/RenderEditable integration, rasterization, GPU resources, device memory and physical keyboard/IME latency. It is a useful reproducible text-layout proxy, not a substitute for Profile traces from the reference handset.

**Updated package status:** 5.0.A feasibility audit and ownership documentation are complete. 5.6.A now includes parser/controller VM observations, structural render-tree counts and a dedicated TextPainter layout proxy. Its physical-device Profile evidence remains pending and must not be reported as complete until the reference-device JSON capture is reviewed.


## 8. Repeatability note from the final PR validation

The final documentation-bearing commit was also measured in workflow **50447042819**, job **155656375849**, commit `65a157a60b9d3c2f95f6685bbadf5e3ad255af98`. It ran the same fixture, style, width, warmup count and sample count:

| Metric | First capture (run 50446688640) | Final validation (run 50447042819) |
|---|---:|---:|
| Source / projected UTF-16 | 34,343 / 31,902 | 34,343 / 31,902 |
| Line count / height | 2,428 / 63,128 | 2,428 / 63,128 |
| TextPainter.layout min | 1,894 µs | 2,686 µs |
| P50 | 2,085 µs | 2,771 µs |
| P95 / max | 2,643 µs | 3,514 µs |
| Mean | 2,240 µs | 3,034 µs |
| Raw samples | 2,643; 2,085; 2,618; 2,281; 1,921; 1,894 | 3,100; 2,710; 2,686; 3,425; 3,514; 2,771 |

The variation confirms why these CI numbers are observations rather than acceptance thresholds or cross-run performance claims. Both runs agree on the structural result (same source/projection lengths, line count and geometry); timing differences are runner/runtime noise until measured on a matched device.
