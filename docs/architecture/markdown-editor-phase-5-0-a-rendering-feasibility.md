# Phase 5.0.A — Markdown Rendering Feasibility

**Status:** CI measurement harness and full Flutter validation passed; physical-device validation and final feasibility decision remain pending.  
**Repository:** `fayezmohammad29643-hash/r_7f3a91c6d2e84b50`  
**Base branch:** `work/phase-1-markdown-editor-foundation-20261212`  
**Base commit:** `29ba3c3a3fee8e7d143376c17f8b4ee23f7f774c`  
**Work branch:** `work/phase-5-0-a-rendering-feasibility-20261218`  
**Pull request:** #10 (draft)

## 1. Decision summary

Phase 5.0.A is a feasibility and evidence package. It does not authorize a production renderer rewrite, selection of Slivers, removal of the existing editing surface, or production virtualization. The current implementation has three distinct rendering workloads which must not be conflated:

1. **Widget / adapter construction:** the live editor eagerly creates the supported interactive Markdown widgets and places them before the main text field.
2. **Editable text layout:** one `TextField` / `EditableText` represents the full projected document. Its controller builds one styled `TextSpan` for the whole displayed value.
3. **Parser and derived document state:** each accepted edit updates the canonical source and derives AST, decorations, and source/display mapping. This work is not a rendering-only cost.

The repository already has repeatable test-VM timings and structural baselines. This package adds a dedicated observational probe for the current editor subtree layout, full projected `TextSpan` construction, and a separate `TextPainter` layout of that same projection. It also records isolated structural footprints for Table, Callout, Math, Mermaid, and Code adapters.

The test VM can show where work exists and provide reproducible comparisons, but it cannot establish Android frame pacing, raster behavior, device memory, real typing-to-visible-frame latency, or actual scroll/jump performance. A Profile capture on the designated Android device is therefore still required before this package can be marked fully complete.

## 2. Scope and change boundary

The change is limited to two new test-only benchmark/prototype files and this report. No production Dart behavior, persisted schema, note content, autosave, input handling, or Phase 3 behavior is changed.

The new benchmark is observational: it has no performance thresholds and must not become a flaky CI gate. The original 5.6.A fixtures and historical measurements remain unchanged. The long-viewport case reuses the same generated 600-paragraph source and interactive tail as `test/performance/note_markdown_viewport_baseline_test.dart`.

## 3. Current rendering path

### 3.1 Open and first render

```text
SQLite note_pages.content_md
        │
        ▼
NotesRepository.getPageById
        │
        ▼
NoteMarkdownEditorScreen._load()
        │  _document.reset(savedBody)
        ▼
NoteMarkdownDocumentController
        │
        ├── NoteMarkdownEngine.parse(source)
        ├── NoteMarkdownDecorations.fromDocument(AST)
        └── NoteMarkdownPositionMap.fromDocument(AST, decorations)
        │
        ▼
NoteMarkdownLiveEditor
        │
        ├── interactive Callout widgets (eager)
        ├── interactive Table widgets (eager)
        ├── interactive Math widgets (eager)
        ├── interactive Mermaid widgets (eager)
        ├── interactive Code widgets (eager)
        │
        └── one unified TextField / EditableText for the projected document
                │
                ├── NoteMarkdownLivePreviewProjection
                └── _LivePreviewTextEditingController.buildTextSpan()
                        │
                        ▼
                 TextSpan → EditableText / RenderEditable / text layout
```

The screen persists snapshots from `_document.state.source`; the projection is a display/editing view, not an alternate persistent document. `NoteMarkdownDocumentController` remains the canonical in-memory source owner.

### 3.2 Edit transaction

```text
IME / keyboard TextEditingValue (display coordinates)
        │
        ▼
_LivePreviewTextEditingController / _editingValueChanged()
        │
        ▼
NoteMarkdownLivePreviewProjection.toSourceValue()
        │
        ▼
NoteMarkdownEditorScreen._applyBodyValue()
        │
        ▼
NoteMarkdownDocumentController.applyTextEditingValue()
        │
        ├── grapheme-aware source range / transaction validation
        ├── incremental parse when the reparse window is safe
        ├── full parse fallback for ambiguous/global constructs
        ├── new AST + decorations + PositionMap
        └── state revision + selection/composition + history
        │
        ▼
notifyListeners → editor rebuild / TextSpan regeneration
        │
        ▼
autosave snapshot from canonical source
```

Interactive edits are expected to validate their session/revision and commit through the central document controller. Temporary editor drafts inside some adapters do not constitute a second persisted document.

## 4. Ownership and lifecycle inventory

| Resource | Current owner / lifecycle | Feasibility consequence |
|---|---|---|
| Canonical Markdown source, AST, decorations, PositionMap, revision, selection, composing range, undo/redo | `NoteMarkdownDocumentController`, owned by `NoteMarkdownEditorScreen`; disposed with the screen | A virtual renderer must consume this state rather than create competing document copies. |
| Main text input controller | `_LivePreviewTextEditingController` inside `NoteMarkdownLiveEditor` state; listener removed and controller disposed by the editor | The visible projection controller is local to the live editor; the screen supplies the focus node. |
| Main `FocusNode` | Created/owned by `NoteMarkdownEditorScreen`, passed into `NoteMarkdownLiveEditor` | A new renderer must preserve the same IME/focus owner or prove an equivalent hand-off. |
| Table editing | Table adapter/controller routes selected-cell updates through the canonical document editing path; table-cell widget is not an independent persistent `TextField` | Table virtualization must preserve source-coordinate cell selection and table navigation. |
| Callout drafts | Callout widget owns temporary title/body controllers while its edit UI is active; commit is routed through the callout controller / central document controller | Draft state must survive viewport exit or be committed before disposal. |
| Math drafts | Math widget owns a temporary TeX controller while editing; commit is a document transaction | Lazy mount/unmount must not silently discard an active math draft. |
| Mermaid drafts | Mermaid widget owns temporary diagram-source draft state while editing; commit is revision/source-validated through the central controller | Rendering and editing lifecycle should be separated; cancellation/revision behavior needs a scheduler contract. |
| Code preview | Current code block preview is read-only; language changes use the adapter/controller | Offscreen preview work is a candidate for deferred rendering, not a second source editor. |
| Scroll | `NoteMarkdownLiveEditor` currently wraps its grouped children in `SingleChildScrollView`; no source-indexed anchor/scroll correction is integrated | A viewport index alone does not provide production scroll anchoring or distant-jump behavior. |
| Viewport models | `NoteMarkdownViewportLayoutIndex` and `NoteMarkdownViewportCompositionPlan` exist as independent models/prototype | They do not currently own or mount the production editor's render tree. |

## 5. Existing evidence reused (not repeated)

The following measurements are retained from `docs/architecture/markdown-editor-phase-5-6-a-baseline-revalidation.md`. They are observations from Flutter 3.47.5 on a GitHub-hosted `ubuntu-latest` Flutter test VM, not Android device timings.

### 5.1 Existing workloads

| Workload | Source UTF-16 units | AST top-level blocks/nodes | Purpose |
|---|---:|---:|---|
| Small | 2,558 | 24 | Short plain Markdown |
| Medium | 15,010 | 140 | Medium plain Markdown |
| Large | 60,046 | 557 | Long plain Markdown |
| Dense | 15,120 | 206 | Dense emphasis, links and lists; 2,163 decorations and 1,339 hidden syntax ranges |
| Interactive | 22,084 | 25 | Mixed Arabic/English, 3 tables, 3 callouts, 6 Math, 3 Mermaid diagrams and 3 Code blocks |
| Long viewport | 34,343 | 608 | 600 ordinary paragraphs followed by a Table, Callout, inline/block Math, Mermaid and Code |

### 5.2 Existing CI timing evidence

The current 5.6.A revalidation run reported the following P50/P95 values (ms):

| Workload | Parse | Controller update (parse + derived state) | BuildTextSpan | Unchanged widget update |
|---|---:|---:|---:|---:|
| Small | 10.282 / 24.467 | 10.697 / 12.618 | 0.003 / 0.004 | 12.607 / 57.990 |
| Medium | 28.318 / 33.030 | 31.643 / 42.457 | 0.003 / 0.004 | 11.927 / 14.652 |
| Large | 89.777 / 103.516 | 117.230 / 135.778 | Not measured | Not measured |
| Dense | 90.024 / 107.106 | 165.896 / 226.274 | 3.372 / 3.491 | 23.270 / 24.784 |

The interactive workload reported Parse P50/P95 of 81.482/85.341 ms and combined initial Live Editor build plus first pump of 472.980/501.635 ms. These are test-VM wall-clock observations. The latter is not isolated Build, Layout, raster, or frame time.

### 5.3 Existing structural baseline

For the 34,343-unit / 608-block long-viewport test tree, the existing baseline recorded:

| Metric | Value |
|---|---:|
| TextField | 1 |
| EditableText | 2 |
| EditableText UTF-16 lengths by surface | [15, 31,941] |
| RenderObjects | 1,387 |
| RenderEditable | 2 |
| RenderParagraph | 60 |
| Interactive widgets mounted | 6 |
| Table / Callout / Math / Mermaid / Code | 1 / 1 / 2 / 1 / 1 |
| SingleChildScrollViews | 4 |

One EditableText is the canonical note input; another belongs to a separate read-only Code preview surface. These counts do not equal one object per Markdown block and are not measurements of GPU memory or actual raster work.

### 5.4 Existing correctness evidence

- Arabic composition and mixed Arabic/English/emoji projection have focused IME tests in `note_markdown_live_editor_ime_test.dart`.
- Incremental parsing has equivalence and fallback tests against full parsing.
- Interactive editor adapters have integration coverage and central-controller commit paths.
- Save/reopen and autosave tests operate on canonical Markdown source.
- The user-confirmed Phase 3 physical-device test remains accepted. It is not being reclassified as missing and is not being repeated for this package.

## 6. New 5.0.A measurement protocol

New measurement test: `test/performance/markdown_editor_5_0_a_rendering_feasibility_test.dart`. New test-only architecture probes: `test/performance/markdown_editor_5_0_a_rendering_prototype_test.dart`.

The test records three deterministic workloads:

1. **Long viewport:** same 600-paragraph fixture used by 5.6.A, with the same interactive tail.
2. **Arabic RTL / mixed direction:** 120 Arabic paragraphs containing English, emphasis, links and emoji.
3. **Interactive dense:** repeated Table, Callout, inline/block Math, Mermaid and Code content with Arabic/English text.

For each current-editor workload, the probe records:

- initial `pumpWidget` wall time (combined build/layout/pump work; not an isolated frame metric);
- a `RenderProxyBox.performLayout` stopwatch around the current editor subtree's layout pass;
- `buildTextSpan()` construction duration;
- a separate `TextPainter.layout()` duration using the actual full projected TextSpan and the test editor width;
- line count, span-child count, source/display UTF-16 lengths;
- total Widgets, RenderObjects, RenderEditable and RenderParagraph counts;
- all eager interactive adapter counts and SingleChildScrollView count.

A second measurement test mounts Table, Callout, Math, Mermaid and Code individually and records their structural render-tree footprints. These are test-VM observations, not device latency rankings.

### 6.1 Architecture feasibility prototypes

The separate prototype test compares two deliberately small, non-production alternatives on the same set of 608 synthetic text segments:

- **Eager host:** `SingleChildScrollView + Column`, which mounts every child.
- **Lazy host:** `CustomScrollView + SliverList`, which should mount viewport/cache children only and replace them as the viewport moves.

It records initial and post-scroll mounted segment counts, RenderObject counts, and initial pump wall time. This answers a narrow feasibility question — whether the scrolling host can bound mounted child count — without implying that the existing Markdown renderer can be swapped to a Sliver in place. The segments are synthetic text widgets, not AST-backed blocks or actual Math/Mermaid adapters.

The same test compares one whole-document `TextPainter` with a set of paragraph-window `TextPainter`s for 608 paragraphs at the same width. It records layout duration and line counts. This measures the cost trade-off of constructing multiple independent text layouts, but it does not implement a logical editor across segments: no cross-window selection, caret geometry, bidi-run continuity, composition, autocorrect or native IME hand-off is provided. It is not a proposal for one TextField per paragraph.

These two micro-prototypes explore the feasible rendering axes separately: viewport child mounting and text layout partitioning. They do not select a production architecture.

### 6.2 Interpretation limits

- `pumpWidget` timing combines multiple Flutter test-binding stages; it is not reported as pure Build duration.
- The layout proxy times one `performLayout` boundary around the existing editor subtree. It is not FrameTiming and excludes raster/GPU work.
- The direct `TextPainter` measurement builds a paragraph from the actual projected TextSpan at the current test width. It is deliberately separate from `buildTextSpan`; it is not an internal RenderEditable/TextPainter trace from the live frame.
- The widget-test VM does not provide representative CPU/GPU memory or physical scroll/jump traces.
- No timing thresholds are added. Results are tied to the exact commit, Flutter version, test runner and fixture.

### 6.3 CI results

**Initial validation:** `50382176005` — Phase 1 Markdown editor validation, job `155437648194`, passed the original 5.0.A measurement harness with changed-Dart formatting, full `flutter analyze`, recorder tests and the complete Flutter suite.

**Prototype validation and correction trail:** `50383326331` — Build Observant APK, job `155441665970`, ran the initial prototype tests and emitted all four structured records (current-editor baseline, isolated adapter footprint, viewport-host prototype and text-layout prototype). The full Flutter test step passed; the quality gate then exposed the deprecated `cacheExtent` API. Commit `325b400fe68dc00c3bdc40bb2c314836c856aede` migrated the prototype to `scrollCacheExtent`; the next analyzer run (`50384526633`) correctly caught that the new API requires a `ScrollCacheExtent`, not a raw `int`. Commit `194c1bda8722421445bdcedac4a5ae22a9a87fda` fixed this with `const ScrollCacheExtent.pixels(0)` and the explicit rendering import. Final code-head Phase 1 validation run `50385181066` / job `155448247553` passed changed-Dart formatting, full `flutter analyze`, the performance-recorder test, and the complete Flutter suite. After the report-only update, current PR-head validation run `50386300092` / job `155452297115` also passed all those checks. Markdown Links runs `50385181083` and `50386170527` passed formatting, link analysis and live interaction tests. Release APK workflow `50385180952` completed successfully, including static analysis, the complete Flutter suite, the quality gate and 32-bit ARM Release APK build. Following the PR-description update, current PR-head Build run `50386170516` repeated static analysis, tests and the quality gate, built the 32-bit ARM Release APK and uploaded its artifact successfully. PR event rules skipped Profile APK build, signature verification and Profile artifact upload; a Profile APK from the unchanged base production commit is supplied separately.

The logs emitted both structured records: `MARKDOWN_RENDERING_FEASIBILITY_5_0_A` and `MARKDOWN_HEAVY_ELEMENT_FOOTPRINT_5_0_A`. The observations below are **test-VM measurements only**. All duration values are milliseconds unless marked `µs`; each primary workload used 2 warmups and 6 measured samples. The `P95` calculation in this test selects the maximum sample for six samples, so it is a coarse upper observation rather than a reliable tail estimate.

| Workload | Source / display UTF-16 | AST blocks | Initial pump combined (ms) | Subtree layout proxy P50/P95 (µs) | `buildTextSpan` P50/P95 (ms) | Full projected `TextPainter.layout` P50/P95 (ms) | Lines | Widgets / RenderObjects |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Long viewport (600 paragraphs) | 34,343 / 31,941 | 608 | 772.230 | 74 / 523 | 5.262 / 5.567 | 5.443 / 8.544 | 2,429 | 1,388 / 1,388 |
| Arabic RTL + mixed | 13,606 / 9,994 | 121 | 55.498 | 33 / 44 | 1.529 / 3.344 | 1.657 / 1.798 | 712 | 253 / 253 |
| Interactive dense | 6,052 / 5,960 | 25 | 257.334 | 35 / 57 | 0.059 / 0.063 | 3.415 / 4.417 | 392 | 4,033 / 4,033 |

For the long-viewport case, the two EditableText surfaces held `[15, 31,941]` UTF-16 units; there were 2 RenderEditable, 60 RenderParagraph, 1,205 TextSpan children, and 6 interactive widgets (Table 1, Callout 1, Math 2, Mermaid 1, Code 1). The extra RenderObject relative to the 5.6.A baseline is the measurement-only layout probe wrapper.

The Arabic workload had one EditableText / RenderEditable and 482 TextSpan children. The interactive-dense workload mounted 3 Tables, 3 Callouts, 6 Math, 3 Mermaid and 3 Code adapters; it had 4 EditableText widgets, 4 RenderEditable, 234 RenderParagraph, 20 TextSpan children and 10 SingleChildScrollViews.

#### Isolated adapter footprint (one structural observation per element)

| Adapter | Initial pump including editor shell (µs) | Widget count | RenderObjects | RenderParagraph | RenderEditable |
|---|---:|---:|---:|---:|---:|
| Table | 21,964 | 335 | 335 | 5 | 1 |
| Callout | 20,130 | 336 | 336 | 8 | 1 |
| Math (inline + block) | 28,571 | 530 | 530 | 27 | 1 |
| Mermaid | 38,558 | 734 | 734 | 17 | 1 |
| Code | 32,223 | 497 | 497 | 10 | 2 |

These per-adapter pump times include the shared editor shell and are not directly comparable production latency or isolated cost attribution. Structural counts are reproducible for this fixture/runtime but are not memory measurements.

#### Viewport-host prototype result

Run `50383326331` compared 608 synthetic text segments in the same 400 × 900 logical-pixel viewport:

| Host | Initial mounted segments | Mounted after long scroll | Initial RenderObjects | RenderObjects after scroll |
|---|---:|---:|---:|---:|
| `SingleChildScrollView + Column` | 608 | 608 | 2,629 | 2,629 |
| `CustomScrollView + SliverList` | 7 | 8 | 246 | 253 |

This confirms the expected child-mounting behavior of a lazy viewport host for a synthetic block list. It does **not** show that SliverList can safely host the current live Markdown editor: actual AST ownership, text editing, stable identity, variable heights, active drafts, caret/selection/composition pinning and scroll anchoring are not represented. The lazy-host initial pump timing from this first probe is intentionally not used as a comparative number because the subsequent test revision removed eager construction of unused segment-widget objects from the lazy branch.

#### Paragraph-window text-layout prototype result

Run `50383326331` compared a single full-document TextPainter against 608 independent paragraph TextPainters (fresh painters for each measured sample), 81,968 UTF-16 units at 364 logical pixels:

| Prototype | P50 layout time | P95 / max layout time | Lines observed |
|---|---:|---:|---:|
| One full-document TextPainter | 6.180 ms | 6.240 ms | 4,863 |
| 608 paragraph-window TextPainters | 33.648 ms | 43.937 ms | 4,256 (sum of paragraph-local lines; inter-paragraph blank lines omitted) |

On this deliberately simple fixture, naive fragmentation into hundreds of separate text layouts is materially more expensive than one layout. This argues against assuming that smaller layout windows are automatically faster; a practical windowing design would need bounded, cached windows and a much more careful shared paragraph/line/geometry contract. The two line counts are not directly equivalent because paragraph-local layout omits blank-line spacing. This is a micro-prototype, not a fully styled Markdown rendering comparison.

#### Interpretation of this run

- The long-document path demonstrably carries the full 31,941-unit projected content through one primary EditableText surface. The separate TextPainter probe lays out the full projection to 2,429 lines at 364 logical pixels. This confirms a whole-document text-layout scope exists; it does not prove that the internal RenderEditable layout is the dominant device bottleneck.
- The interactive-dense case creates a much larger mounted Widget/RenderObject tree (4,033 each) than the long-viewport case (1,388 each), despite having only 6,052 source units. This is strong structural evidence that heavy adapter and child-tree construction is a separate target for future work. It is not proof of equivalent frame or memory cost on Android.
- The layout proxy P50 values are small in the test VM, while P95/max values are noisy. The measurement boundary excludes raster and asynchronous heavy-rendering work; it should not be used to dismiss device layout or rendering costs.
- Initial pump combined time for the 600-paragraph case is about 1.05 s in this run. This combines test pump/build/layout/paint scheduling and is **not** a frame time. It must not be interpreted as the user-visible first-frame latency on a physical device.
- This new test-VM result is not compared numerically against another run as a performance regression/improvement: runner noise and host conditions are not controlled.

The Profile APK run is tracked separately in Actions. Even after an APK is built successfully, the on-device trace is still required; an Actions build is not a device performance result.

## 7. Feasibility by rendering layer

| Layer | What the current implementation does | What virtualization can reduce | What it cannot solve by itself | Evidence / confidence |
|---|---|---|---|---|
| Widget tree | Main editor mounts interactive widgets eagerly and groups them by type before the unified editor field | Offscreen interactive widget creation, stateful adapter count, widget rebuild work | The complete text value and its text-layout work inside the single EditableText | Structural baseline + new workload counts; high confidence about current topology |
| RenderObject tree | Current editor subtree contains the text editor plus adapter/preview render objects | Offscreen heavy child layout/paint and retained render objects when adapters are truly unmounted | RenderEditable's full-document text layout if the single full-document field remains | Structural counters; device frame/raster impact still unmeasured |
| Text layout | One projected display string is supplied to one TextField; `buildTextSpan` walks the decorations and builds spans for the displayed text | Layout of a truly windowed text segment, if source/display mapping and selection geometry support it | Parser cost, canonical source transactions, and heavy widget construction | Existing span benchmark + new direct TextPainter proxy; internal device TextPainter cost remains unproven |
| Heavy rendering | Table, Callout, Math, Mermaid and Code adapters are built in the same live-editor tree; Mermaid/Math/code may have expensive child renderers | Deferred construction, offscreen placeholders, cancellation and bounded render work | Markdown parsing and full text-field layout | Existing interactive build benchmark + new isolated structural footprints; per-frame device cost still unmeasured |
| Parser / derived state | Controller updates AST, decorations and PositionMap, using safe incremental parsing and full-parse fallback | Not a direct benefit of widget virtualization; a separate incremental parser/cache problem | Widget, raster and text layout costs | Existing parse/controller pipeline timings; test-VM only |
| Scroll / anchors | One scroll view wraps grouped content; no integrated source-to-vertical-geometry map or anchor correction | Viewport-indexed mounting and bounded visible-child work | Correct scroll anchoring through variable-height changes without an anchor model | Not yet measured or integrated |

### 7.1 Core finding

**Widget virtualization and text-layout virtualization are separate decisions.** Lazily mounting a Mermaid or Math widget can reduce widget and render-object work. It does not shorten the full projected text passed to the single TextField. Conversely, splitting text layout into windows could reduce text-layout scope, but it is a higher-risk change because selection, caret geometry, bidi layout, hidden Markdown syntax, composing ranges and IME updates must remain consistent in source coordinates.

The current evidence establishes that the editor is structurally eager for heavy adapters and that its primary text input remains a single whole-document surface. It does not yet establish which of widget construction, RenderObject layout, TextPainter work, parser/derived-state updates or rasterization dominates on the target phone.

## 8. Feasible architecture directions (not selected)

### Option A — Keep one editable text surface; lazily mount heavy adapters

- Preserve the canonical document controller and the one IME-facing TextField.
- Introduce source-ordered block metadata and viewport-aware adapter placeholders for Table/Callout/Math/Mermaid/Code.
- Keep active edits, selection/composition and pending drafts pinned while moving offscreen.
- Expected benefit: reduce offscreen adapter Widget/RenderObject construction and heavy child work.
- Limit: full-document EditableText/TextPainter scope remains. This option is not a complete text-layout virtualization strategy.

### Option B — Source-ordered segment renderer with a single logical document owner

- Produce a stable segment sequence from AST/source ranges.
- Virtualize block widgets using the viewport layout index while every segment declares source ownership and identity.
- Keep one central document controller and explicit source-to-display and source-to-geometry mapping.
- Expected benefit: reduce offscreen block mounts and provide a coherent basis for scroll anchors and distant navigation.
- Risk: correct mapping, identity, variable heights, selection/composition pinning and rebuild isolation must be proven first.

### Option C — Segmented / windowed text layout

- Divide long ordinary text into source-ordered layout segments instead of passing the complete display value through one RenderEditable layout.
- Requires a continuous logical editing contract across segments: grapheme-safe source ranges, bidi runs, line wrapping, caret/selection geometry, composition ranges, autocorrect, accessibility and native IME hand-off.
- Potentially targets the whole-document text-layout scope left untouched by Option A.
- Highest correctness and integration risk. It must not be prototyped as production until mapping/identity foundation is approved and validated.

### Not an approved option: one TextField per Markdown block

Splitting the document into independent block TextFields would introduce multiple focus/IME owners, complicate selection across block boundaries, and risk breaking whole-document composition and history. No evidence currently justifies this direction.

### Slivers are not preselected

A Sliver-based scrolling host may be one implementation option for a future source-ordered segment renderer, but the existence of a long document does not prove that Slivers are the correct solution. Compare it with other hosts under the same workload and state-retention/scroll-anchor contract after the ADR gate.

## 9. Risks and required guardrails

| Risk | Why it matters | Required mitigation before production |
|---|---|---|
| Source/display offset drift | Markdown syntax is hidden/styled in the projection | One authoritative source map with explicit bias, grapheme and revision semantics |
| Caret/selection/composition loss | IME and selection are part of the central editing contract | Pin active/composing segments; prove detach/reattach and selection movement with real IMEs |
| Bidi and Unicode geometry | Arabic/English mixtures, joined emoji and grapheme clusters complicate layout | Source-ordered bidi test matrix and device traces |
| Height changes / scroll jumps | Math, Mermaid and Code can change height after layout or deferred rendering | Stable anchor identity and correction strategy with stale-measurement rejection |
| Stale async work | Mermaid/Math/layout jobs can finish after source revisions or viewport exit | Cancellation plus revision/segment-identity validation |
| Draft loss | Some interactive editors keep local drafts while editing | Draft retention/commit policy across viewport eviction |
| Unbounded caches | AST reuse is not a render/layout cache lifecycle | Explicit cache contracts, size bounds and invalidation before cache implementation |
| False performance conclusions | Test VM wall-clock values vary by runner and are not device frame times | Matched Profile device, repeated traces, same fixture and build mode |

## 10. Required experiments and evidence still outstanding

| Experiment | Existing / new evidence | Remaining work |
|---|---|---|
| Short / medium / large / dense documents | Existing 5.6.A parser/controller/render pipeline test | Reuse existing CI outputs; do not rerun without a reason |
| Long 600-paragraph viewport | Existing structural baseline and new per-layer probe | Collect the new run output; collect Profile device trace |
| Arabic RTL and mixed-direction text | Existing IME correctness tests + new layout workload | Capture real-device text entry, selection and scroll behavior |
| Interactive-heavy document | Existing Phase 4 interactive build benchmark + new dense/isolated probes | Profile heavy adapter open/close and frame/raster behavior on device |
| Edit at beginning / middle / end | Existing controller transaction and editor tests | Add/collect location-specific latency data; correlate transaction duration with visible frame on device |
| Multiline selection / IME composition | Existing regression tests | Keep these as correctness gates; do not replace them with a timing-only probe |
| Slow / fast scroll | Device runbook scenario | No physical trace supplied yet |
| Distant jump / source anchor | No viewport-aware production jump integration | Must be addressed after a segment geometry/anchor contract exists |
| Build / layout / frame / raster | Existing on-device `FrameTiming` recorder is implemented | Actual Profile device JSON trace required; test VM proxy is not a substitute |
| Memory / retained resources | No process/native/GPU memory evidence in current baseline | Add device-level memory observation to a later stress package if required |

## 11. Reproduction

Run with the Flutter version pinned by CI (3.47.5):

```bash
flutter test --no-pub --reporter expanded \
  test/performance/markdown_editor_5_0_a_rendering_feasibility_test.dart

flutter test --no-pub --reporter expanded \
  test/performance/note_markdown_render_pipeline_benchmark_test.dart

flutter test --no-pub --reporter expanded \
  test/performance/note_markdown_viewport_baseline_test.dart

flutter test --no-pub --reporter expanded \
  test/performance/phase4_interactive_release_benchmark_test.dart
```

The full Flutter validation workflow also runs `flutter analyze --no-pub`, the performance-recorder test and the complete test suite. New timing output is observational only.

## 12. Acceptance and handoff

| 5.0.A deliverable | Status |
|---|---|
| Current source → controller → AST/projection → Widget/RenderObject path | Documented from current branch |
| Ownership and disposal map for primary input and interactive drafts | Documented; active editor drafts remain adapter-local |
| Deterministic short/long/RTL/interactive workload references | Existing workloads reused; new long/RTL/interactive probe added |
| Widget / RenderObject structural inventory | Existing 5.6.A values plus new per-workload probe |
| Separate TextSpan and TextPainter observations | **Passed in CI** — run 50382176005; results recorded in §6.3 |
| Heavy element structural footprint | **Passed in CI** — run 50383326331; results recorded in §6.3 |
| Eager Column vs lazy SliverList host prototype | **Test passed** — measurement run 50383326331 and final corrected-API suite runs 50385181066 / 50386300092; 608 mounted vs 7 initially / 8 after scroll; synthetic segments only |
| Whole TextPainter vs paragraph-window prototype | **Test passed** — measurement run 50383326331 and final corrected-API suite runs 50385181066 / 50386300092; naive 608-window layout slower in the measured test VM; not an editor implementation |
| Physical Profile device Build/Layout/Frame/Raster/scroll/edit trace | **Pending** — no Phase 5 physical trace is attached |
| Matched before/after renderer prototypes | **Deferred** — do not choose a production renderer before 5.0.B-I and the 5.1 mapping foundation |
| Final statement of dominant device bottleneck | **Pending** — cannot infer from test-VM data alone |

### 12.1 Profile APK availability for the device run

The PR build workflow skips the Profile-APK creation/upload step for pull-request events, so the available device binary is the Profile artifact from base-branch CI run `50354309906`, built from `29ba3c3a3fee8e7d143376c17f8b4ee23f7f774c`. No production app source files have been modified in this 5.0.A branch, so the app binary is identical for purposes of this baseline capture.

- GitHub artifact: `Observant-Profile-32bit`, artifact ID `17252933053` (available until 25 Dec 2026).
- Extracted file: `app-profile.apk`; SHA-256 `d5dae94fea80ccc808d0db725c6af2cfd4e4625c4105e2a691ecf430d0944676`.
- Use this Profile APK with the existing runbook and the 34,343-unit synthetic fixture; capture only synthetic content and the required recorder trace.

**Package disposition:** 5.0.A is **Partially Completed**. The report, workload harness, isolated adapter inventory, TextSpan/TextPainter probes, controlled eager-vs-Sliver host comparison, paragraph-window text-layout micro-prototype, and full test-VM validation are now complete. The physical Profile trace remains a blocking acceptance item: until it is reviewed, we cannot classify real-device Build/Layout/Frame/Raster, scroll/edit latency, or distinguish the dominant device bottleneck. CI results do not replace that evidence.

The designated device and runbook remain those already recorded in 5.6.A: realme C11 2021, model/build `RMX3231_11.A.125`, Android 11. Use the exact 34,343 UTF-16 synthetic fixture and Profile APK procedure in `docs/testing/markdown-editor-phase-5-device-baseline-guide.md`. Do not use personal note content.

The accepted Phase 3 physical-device milestone is unchanged and is not reopened by this package.

**Next package after 5.0.A closure:** 5.0.B-I — Initial Contract Approval. It must decide the invariants and evaluation criteria, not prematurely select a production renderer. Subsequent 5.1.A and 5.1.C foundation work must gate any production virtualization.