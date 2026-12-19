# Phase 5.6.A — Workloads and Baseline Revalidation

**Status:** Revalidated for CI/Flutter-test structural and timing evidence; device-level performance baseline remains incomplete.  
**Target branch:** `work/phase-1-markdown-editor-foundation-20261212`  
**Base revision inspected:** `c19eac8ceaaaeb22d78bc683d98903dff5691eed`  
**Instrumentation revision used for the captured CI sample:** `87fa6c49a254c9b408b358e120814e31cdd00fbd` (the measured instrumentation was first run from an isolated comparison branch based on the exact base commit; identical test changes are now committed to the target branch).  
**Repository:** `fayezmohammad29643-hash/r_7f3a91c6d2e84b50`

## 1. Decision and scope

This package reuses existing deterministic workloads and historical benchmark results rather than replacing them or silently changing their fixtures. It adds structural render-tree inventory to the existing 600-paragraph viewport baseline test.

No production renderer, editor, persistence, scrolling, or virtualization behavior was changed. No timing threshold was introduced into CI. This is a baseline/revalidation package, not an optimization.

The evidence is deliberately split into:
- Flutter test-VM timings (runner-specific observations);
- deterministic widget/render-tree structure;
- measurements that require a physical Profile/Release run and remain unavailable here.

## 2. Source and workload inventory

| Workload | Source size (UTF-16) | AST top-level blocks/nodes | Content and purpose | Existing test |
|---|---:|---:|---|---|
| Small | 2,558 | 24 | Plain Markdown, short document | `note_markdown_render_pipeline_benchmark_test.dart` |
| Medium | 15,010 | 140 | Plain Markdown, medium document | Same |
| Large | 60,046 | 557 | Plain Markdown, long document | Same |
| Dense | 15,120 | 206 | Dense emphasis, links, lists; 2,163 decorations and 1,339 hidden syntax ranges | Same |
| Interactive | 22,084 | 25 | Arabic/mixed-direction text, 3 tables, 3 callouts, 6 math elements, 3 Mermaid diagrams, 3 code blocks | `phase4_interactive_release_benchmark_test.dart` |
| Long viewport | 34,343 | 608 | 600 ordinary paragraphs followed by a table, callout, inline/block math, Mermaid and code | `note_markdown_viewport_baseline_test.dart` |

The workload sources are generated deterministically by the test files; no external or user note data is used. The long-viewport fixture intentionally places all interactive examples after the long paragraph prefix to expose eager mounting.

## 3. Historical baseline retained unchanged

Historical source: Phase 4.7.2 validation, workflow run **50141439464**, job **154614624450**, commit `de4d5a90fb1cfdf5ae13c41bb0f21169316c5545` (17 Dec 2026). Runtime: Flutter test VM on a GitHub-hosted runner; 2 warmups and 6 measured samples.

| Workload | Parse P50/P95 ms | Controller update P50/P95 ms | BuildTextSpan P50/P95 ms | Unchanged widget update P50/P95 ms |
|---|---:|---:|---:|---:|
| Small | 10.959 / 14.142 | 8.480 / 9.485 | 0.003 / 0.007 | 14.888 / 49.357 |
| Medium | 26.396 / 27.662 | 27.290 / 30.471 | 0.003 / 0.004 | 12.054 / 12.700 |
| Large | 72.071 / 83.133 | 103.534 / 120.859 | Not measured | Not measured |
| Dense | 73.114 / 116.499 | 172.729 / 200.393 | 2.061 / 3.002 | 22.138 / 25.710 |

These values are preserved as historical evidence, not overwritten by the revalidation run.

## 4. Revalidation run

Current benchmark source was executed in workflow run **50315002329**, job **155202670884**, on commit `87fa6c49a254c9b408b358e120814e31cdd00fbd` (18 Dec 2026). The Phase 1 validation workflow completed successfully: formatting, full Flutter analysis, and the complete Flutter test suite all passed.

Runtime: Flutter 3.47.5, `ubuntu-latest`, Flutter widget/test VM. The render-pipeline benchmark uses 2 warmups and 6 measured samples. Percentiles use the benchmark's existing rounded-index calculation; P95 from six samples is therefore a coarse observational statistic, not a high-confidence tail estimate.

| Workload | Parse P50/P95 ms | Controller update P50/P95 ms | BuildTextSpan P50/P95 ms | Unchanged widget update P50/P95 ms |
|---|---:|---:|---:|---:|
| Small | 10.282 / 24.467 | 10.697 / 12.618 | 0.003 / 0.004 | 12.607 / 57.990 |
| Medium | 28.318 / 33.030 | 31.643 / 42.457 | 0.003 / 0.004 | 11.927 / 14.652 |
| Large | 89.777 / 103.516 | 117.230 / 135.778 | Not measured | Not measured |
| Dense | 90.024 / 107.106 | 165.896 / 226.274 | 3.372 / 3.491 | 23.270 / 24.784 |

### Interactive workload timing

The same run emitted `PHASE4_INTERACTIVE_RELEASE_BENCHMARK`:
- source: 22,084 UTF-16 units; 25 top-level nodes;
- parse: P50 81.482 ms / P95 85.341 ms;
- initial Live Editor build plus first pump: P50 472.980 ms / P95 501.635 ms;
- 1 warmup and 4 measured samples;
- counts: 3 tables, 3 callouts, 6 inline/block math widgets, 3 Mermaid widgets and 3 code-block widgets.

This combines initial widget construction and the first pump; it is not an isolated Build, Layout, raster, or frame-duration measurement.

### Long-viewport structural baseline

The updated `MARKDOWN_VIEWPORT_BASELINE` record from the same run reports:

| Metric | Observed value |
|---|---:|
| Source UTF-16 units | 34,343 |
| AST top-level blocks | 608 |
| Editable TextField widgets | 1 |
| EditableText widgets | 2 |
| EditableText UTF-16 input lengths by surface | [15, 31,941] |
| RenderObjects in the mounted test tree | 1,387 |
| RenderEditable objects | 2 |
| RenderParagraph objects | 60 |
| Interactive editor widgets mounted | 6 |
| Tables / Callouts / Math / Mermaid / Code | 1 / 1 / 2 / 1 / 1 |
| SingleChildScrollViews | 4 |

The two EditableText surfaces include the single canonical editor surface and a separate read-only code preview. The UTF-16 lengths describe the text supplied to those surfaces; they are not a measurement of TextPainter CPU time, shaped glyph count, or total layout work.

RenderObject counters are structural counts from the Flutter test tree. They do not measure raster work, retained GPU resources, or device memory.

## 5. Historical/current comparison policy

The current observations are not used to claim a performance regression or improvement against the historical run. Although the workloads and benchmark code are retained, the GitHub-hosted runner's exact CPU allocation, contention, thermal state, and other host details are not controlled or recorded as a matched device environment. Several current P95 observations are higher while others are similar; attributing those differences to source changes would be unsound.

The historical baseline remains valid as a record of what was measured in run 50141439464. The new run is a fresh observation tied to its own commit and CI environment. A fair before/after performance conclusion belongs in 5.6.B, using matched Profile/Release devices and the exact same workload protocol.

## 6. Measurement coverage and gaps

| Dimension | Evidence now available | Status / limitation |
|---|---|---|
| Parse and controller update | P50/P95 in four deterministic workloads | Measured on Flutter test VM only |
| AST reuse, decorations, PositionMap, projection | Existing benchmark emits stage timings | Measured on Flutter test VM only |
| TextSpan construction | Small/medium/dense measured; large omitted | Partial workload coverage |
| Widget update / first interactive build | Existing benchmark and interactive workload | Test-VM wall-clock; not isolated frame timing |
| Widget counts | One canonical TextField and interactive widget counts | Structural only |
| RenderObject counts | Total RenderObjects, RenderEditable and RenderParagraph now emitted by viewport baseline test | Structural only |
| Text layout input volume | UTF-16 lengths of EditableText surfaces | Proxy only; no TextPainter/layout duration, line count or shaped-glyph metric |
| Build/Layout/Frame timing | Initial build+first pump combined | No separate Build, Layout, FrameTiming, Frame Interval or Jank series |
| Scroll and distant jump | No repeatable timing capture | Not measured |
| Visible edit latency / IME | Existing correctness tests; no latency trace | Not measured as performance |
| Memory / retained resources | No heap or native/GPU memory trace | Not measured |
| Cold/warm device behavior | No physical Profile/Release capture | Not measured |
| Device and OS matrix | No Phase 5 device run attached | Not measured |

The owner-confirmed Phase 3 physical-device validation remains accepted as a prior Phase 3 milestone. It is not relabeled as Phase 5 virtualization performance evidence, and this package does not request that Phase 3 be repeated.

## 7. Reproduction commands

Run from the repository root with the Flutter version pinned by CI (3.47.5):

```bash
flutter test --no-pub --reporter expanded test/performance/note_markdown_render_pipeline_benchmark_test.dart
flutter test --no-pub --reporter expanded test/performance/phase4_interactive_release_benchmark_test.dart
flutter test --no-pub --reporter expanded test/performance/note_markdown_viewport_baseline_test.dart
```

The CI validation workflow also runs `flutter analyze --no-pub` and the complete `flutter test --no-pub --reporter expanded` suite. Raw JSON observations are preserved in the GitHub Actions job logs for run 50315002329.

## 8. Package result and handoff

**5.6.A result: baseline inventory and CI/VM revalidation completed; comprehensive performance baseline remains partial.**

What is now reproducible:
- four parser/controller pipeline workloads;
- an interactive mixed-direction heavy-element workload;
- a 600-paragraph structural viewport workload;
- Widget/RenderObject counts and editable-text input lengths;
- commit-bound CI logs and reproduction commands.

What must not be claimed yet:
- actual Android frame time or jank;
- physical-device visible-edit latency;
- isolated text-layout cost;
- memory/retained-resource behavior;
- scroll/jump performance.

No performance target is approved by this package. The 50 ms visible-edit and 16.7 ms frame-time figures remain hypotheses from the plan, not CI gates.

**Next package in the prescribed order: 5.0.A — Rendering Feasibility.** It should use this inventory as input, investigate the missing rendering layers separately, and must not repeat the already captured parser/VM workloads without a specific reason.


## 9. Build and CI execution record

| Workflow | Run | Result | Relevant evidence |
|---|---:|---|---|
| Markdown editor Phase 1 validation | 50315002329 | SUCCESS | Changed-Dart formatting, full Flutter analysis, complete Flutter test suite |
| Markdown Links Phase 4.2 | 50315002228 | SUCCESS | Link resolution and live-interaction validation |
| Build Observant APK | 50315002692 | SUCCESS | Static analysis, Flutter tests, 32-bit ARM APK build, artifact upload |

The first Phase 1 validation attempt (run 50314804703) stopped at changed-Dart formatting only: two long RenderObject counter expressions needed formatter line breaks. No analyzer or test step ran in that attempt. The formatting was corrected in commit `87fa6c49a254c9b408b358e120814e31cdd00fbd`; the subsequent complete Phase 1 validation run 50315002329 passed.

The APK workflow was triggered by a pull request. As designed, the persistent release-keystore preparation and release-certificate verification steps were skipped for this PR run; therefore the uploaded APK is a CI/debug-signed validation artifact, not a verified distributable release APK.

- Artifact: `Observant-Release-32bit`
- Size: 24,594,566 bytes
- SHA-256: `0b6b0ae328c8f1126a4a03194aaef57091684babc2f502a5e70da28d7e949240`
- Workflow run: 50315002692

This validates the code/test change and an Android ARM build. It does not replace physical-device Profile/Release performance capture or release-signing verification.


## 9. Device baseline target

The physical device designated for the Phase 5 revalidation is:

| Field | Value |
|---|---|
| Device | realme C11 2021 |
| Model/build | RMX3231_11.A.125 |
| Android | 11 |
| Phase 5 device run | PENDING — no physical trace has been supplied or measured yet |

This device is the reference device for the first physical Profile capture. CPU ABI, resolution, density, available RAM, and actual display refresh rate must be collected from the connected device; they are not inferred from the model name.

The exact reproducible Markdown workload is now committed at:
`docs/testing/fixtures/markdown-editor-phase-5-baseline.md`

The user-facing runbook is:
`docs/testing/markdown-editor-phase-5-device-baseline-guide.md`

The runbook specifies USB/ADB checks, Profile-mode launch, import of the exact 34,343 UTF-16 workload, a fixed scroll/edit/interactive-element scenario, DevTools Trace export, and the evidence to return for review. GitHub-hosted CI cannot operate the realme device; the package remains partially complete until that trace and device facts are reviewed.

## 10. Repository branch correction

The instrumentation test, workload fixture, and documentation are now copied/committed directly to the requested existing branch `work/phase-1-markdown-editor-foundation-20261212`. The temporary PR/branch created during the initial implementation is being closed as superseded. No production code was changed.


## 11. TextPainter layout proxy added after the initial revalidation

A dedicated test, `test/performance/note_markdown_text_layout_baseline_test.dart`, now measures `TextPainter.layout` for the canonical fixture after parsing it through `NoteMarkdownDocumentController` and using the syntax-hidden `positionMap.displayText`. This adds a missing, explicitly isolated text-layout proxy without changing the existing workloads or overwriting their historical results.

Captured CI evidence:
- Workflow: Markdown editor Phase 1 validation, run **50446688640**, job **155655252750**.
- Commit: `d1cbe428b1d3172c529c0bccb6dd637bf5f1568d`.
- Runtime: Flutter 3.47.5 on GitHub-hosted Ubuntu 26.04, Flutter test VM.
- Fixture source / projected display: **34,343 / 31,902 UTF-16 units**.
- Layout width / font / line height: **324 logical px / 16 px / 1.65**.
- Laid-out line count / height: **2,428 / 63,128 logical px**.
- Warmups / samples: **2 / 6**.
- TextPainter.layout duration: **min 1,894 µs, P50 2,085 µs, P95 2,643 µs, max 2,643 µs, mean 2,240 µs**.
- Raw samples: **2,643; 2,085; 2,618; 2,281; 1,921; 1,894 µs**.

This isolates only the TextPainter layout call for one complete projected text string. It is not the RenderEditable's full layout path, not physical-device typing latency, not a frame-time series and not memory evidence. The test-VM result must not be compared numerically with Android Profile results.

**5.6.A remains partially complete:** deterministic VM/text-layout and structural evidence are now broader, but the realme C11 2021 Profile capture, physical scroll/edit observations and device memory evidence still require a handset run. Phase 3 remains accepted and is not reopened.


## 12. Repeat capture on the final documentation commit

The final PR validation repeated the TextPainter test on commit `65a157a60b9d3c2f95f6685bbadf5e3ad255af98`, workflow **50447042819**, job **155656375849**. It used the same fixture, projection, width, font, line height, two warmups and six samples.

| Metric | First capture (run 50446688640) | Final validation (run 50447042819) |
|---|---:|---:|
| Source / projected UTF-16 | 34,343 / 31,902 | 34,343 / 31,902 |
| Line count / height | 2,428 / 63,128 | 2,428 / 63,128 |
| TextPainter.layout min | 1,894 µs | 2,686 µs |
| P50 | 2,085 µs | 2,771 µs |
| P95 / max | 2,643 µs | 3,514 µs |
| Mean | 2,240 µs | 3,034 µs |
| Raw samples | 2,643; 2,085; 2,618; 2,281; 1,921; 1,894 | 3,100; 2,710; 2,686; 3,425; 3,514; 2,771 |

The repeated run preserves the same geometry but has different wall-clock timings. This is expected for a shared CI runner and is not evidence of a source regression. Keep both captures as separate observations; do not average them into a device baseline or establish a performance gate from them.
