# Markdown Editor — Phase 4.7.2 Performance, Accessibility & Release Validation

Target branch: work/phase-1-markdown-editor-foundation-20261212  
Prerequisite: Phase 4.7.1 merged and CI green at de4d5a90fb1cfdf5ae13c41bb0f21169316c5545.  
Scope: performance evidence, accessibility behavior, Android IME validation, and release approval. No speculative virtualization/cache optimization is included.

## 1. Baseline evidence before 7.2 changes

Captured from GitHub Actions run 50141439464 (Phase 1 validation, commit de4d5a90fb1cfdf5ae13c41bb0f21169316c5545), job 154614624450, using the existing note_markdown_render_pipeline_benchmark_test.dart.

These are Flutter test-VM observations on a GitHub-hosted runner, not Android device frame times:

| Workload | Source UTF-16 units | Parse P50 / P95 ms | Controller update P50 / P95 ms | BuildTextSpan P50 / P95 ms | Unchanged widget update P50 / P95 ms |
|---|---:|---:|---:|---:|---:|
| Small | 2,558 | 10.959 / 14.142 | 8.480 / 9.485 | 0.003 / 0.007 | 14.888 / 49.357 |
| Medium | 15,010 | 26.396 / 27.662 | 27.290 / 30.471 | 0.003 / 0.004 | 12.054 / 12.700 |
| Large | 60,046 | 72.071 / 83.133 | 103.534 / 120.859 | Not measured | Not measured |
| Dense formatting | 15,120 | 73.114 / 116.499 | 172.729 / 200.393 | 2.061 / 3.002 | 22.138 / 25.710 |

Interpretation: the dense formatting case is materially more expensive than the plain-text workloads. The existing benchmark rebuilds 2,163 decoration instances for 15,120 UTF-16 units and does not reuse decorations across revisions. This is recorded as a measured performance risk, not hidden by a guessed optimization. Device profiling and Phase 5 viewport/cache work remain separate gates.

## 2. 7.2 performance workload and evidence

The new test/performance/phase4_interactive_release_benchmark_test.dart exercises the real unified live editor with multiple tables, Arabic callouts, inline/block TeX, Mermaid diagrams, long code blocks, and mixed-direction links.

It records:
- parse P50/P95;
- initial unified-editor build plus first-frame P50/P95;
- source UTF-16 length and AST block count;
- counts of each interactive widget class;
- any framework exception during layout/build.

The benchmark intentionally has no wall-clock CI threshold: VM timing is runner-specific. A release performance budget must be set from profile/release APK measurements on representative physical devices. No optimization should be accepted without a before/after comparison and source-equivalence regression.

### Baseline-to-candidate comparison

| Measurement | 7.1 baseline | 7.2 candidate |
|---|---|---|
| Existing plain/dense render pipeline | Captured in run 50141439464; values above | Re-run unchanged on 7.2 commit; compare same runner class |
| Interactive-element composite workload | Not measured by prior benchmark | Pending 7.2 Actions log |
| Physical-device frame/build/scroll profile | Not measured | Required before final release approval |

## 3. Accessibility changes and acceptance

Implemented:
- the unified Markdown source field exposes the accessible name Markdown note content;
- table cells expose row/column coordinates, header identity, button action, and selected state to assistive technology;
- Math and Mermaid validation states are live regions;
- Callout edit errors are announced as live-region content;
- existing table keyboard navigation remains Tab/Shift+Tab, with focus returning to the single canonical editor field;
- existing link spans expose link semantics and labels; existing controls retain button text/tooltips.

Automated coverage: test/features/notes/markdown/phase4_accessibility_release_test.dart.

Manual release gate still required: TalkBack traversal and action verification on an Android device, including contrast review in light/dark themes. Automated semantics tests do not certify color contrast or TalkBack behavior on a physical phone.

## 4. Android physical-device IME gate

Run docs/testing/markdown-editor-phase-4-android-ime-device-checklist.md and the existing Phase 3 checklist:
docs/testing/markdown-editor-android-ime-device-checklist.md.

Required real-device cases cover Arabic table cells, callout editing, links in RTL paragraphs, math, code, Mermaid, composition/autocorrect, mixed-direction selection, focus/keyboard lifecycle, and save/reopen.

Status: NOT RUN. The current execution environment has GitHub repository/Actions access but no attached physical Android device or live hardware keyboard. Widget tests and CI are explicitly not substitutes. Do not mark this gate passed without the device/keyboard/build details and evidence.

## 5. Release build and signing gate

The repository workflow .github/workflows/build_apk.yml supports persistent release signing through repository secrets:
- ANDROID_KEYSTORE_BASE64
- ANDROID_KEYSTORE_PASSWORD
- ANDROID_KEY_ALIAS
- ANDROID_KEY_PASSWORD

The 7.2 change enables a signed release APK validation run on the requested foundation branch, while suppressing Telegram distribution for this branch. The workflow must verify APK signature and certificate fingerprint, then upload the candidate artifact. A PR/debug-signed APK is not a distributable release candidate.

If signing secrets are absent or signature verification fails, the release build must fail closed. No secret values belong in logs or source control.

## 6. Acceptance matrix

| ID | Acceptance scenario | Automated evidence | Status before candidate CI | Final gate |
|---|---|---|---|---|
| PERF-01 | Plain, medium, large and dense baseline retained | Existing render-pipeline benchmark | PASS — baseline captured | Re-run and compare |
| PERF-02 | Multiple large interactive elements build together | New Phase 4 interactive benchmark | IMPLEMENTED / NOT RUN | CI pass and metrics reviewed |
| PERF-03 | P50/P95 recorded without flaky VM threshold | Benchmark JSON log | IMPLEMENTED / NOT RUN | CI log inspected |
| PERF-04 | Device frame/scroll/memory profile | Physical-device profile | NOT VERIFIED | Device profile required |
| A11Y-01 | Unified editor has accessible name | New semantics test | IMPLEMENTED / NOT RUN | CI pass |
| A11Y-02 | Table cells announce coordinates and selected state | New semantics test | IMPLEMENTED / NOT RUN | CI pass + TalkBack |
| A11Y-03 | Keyboard cell navigation and editor focus | Existing keyboard actions + new test | IMPLEMENTED / NOT RUN | CI pass + device check |
| A11Y-04 | Validation/error changes announced | Live-region semantics in Math/Mermaid/Callout | IMPLEMENTED / NOT RUN | CI pass + TalkBack |
| A11Y-05 | Contrast in light/dark and screen-reader traversal | Manual audit | NOT VERIFIED | Physical-device sign-off |
| IME-01 | Real Android keyboard composition across six interactive contexts | Physical checklist | NOT RUN | Required physical device |
| IME-02 | Arabic/English switching, Unicode, cursor and selection | Physical checklist + existing widget tests | NOT RUN | Required physical device |
| IME-03 | Save/reopen exact source after IME use | Physical checklist | NOT RUN | Required physical device |
| REL-01 | Formatting, static analysis, complete test suite | GitHub Actions | PENDING | All pass |
| REL-02 | Release APK built with persistent signing key | Build Observant APK workflow | PENDING | Signed build and certificate verified |
| REL-03 | Candidate artifact retained and hash recorded | Actions artifact + build log | PENDING | Artifact verified |
| REL-04 | No critical known issues and documentation complete | Final review | PENDING | Human release decision after all gates |

## 7. Release decision

NOT APPROVED YET. Approval is blocked until:
1. all candidate GitHub Actions workflows pass;
2. signed release APK build and certificate verification pass;
3. the artifact hash is recorded;
4. Android physical-device IME cases pass with evidence;
5. TalkBack and contrast checks pass on the target device.

Phase 5 viewport-aware/lazy rendering, caching, memory profiling, and scroll virtualization are not silently declared complete by this release-validation package.
