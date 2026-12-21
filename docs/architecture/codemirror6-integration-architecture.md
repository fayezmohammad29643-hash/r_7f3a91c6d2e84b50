# CodeMirror 6 Integration Architecture for Observant Markdown Editor

**Status:** Architecture study + isolated proof-of-concept scaffold  
**Date:** 2026-12-19  
**Baseline branch:** `main`  
**Baseline commit:** `ad848444acbb08ee13a7e813a054109f93231070`  
**Research branch:** `research/codemirror6-integration-architecture-20261219`  
**Scope:** Evaluate CodeMirror 6 in the existing Flutter Notes application without replacing or modifying the production Markdown editor.

## 1. Executive decision

**Recommendation: proceed only with a gated, isolated WebView experiment. Do not replace the production editor yet.**

The official CodeMirror 6 editor view is a JavaScript/DOM component. Its state and view are provided by modular JavaScript packages; the official reference explicitly describes `EditorView` as a DOM view and recommends a bundler/loader for its modules. The supported integration route for a native Flutter application is therefore a browser runtime embedded by a platform WebView, not a direct Dart VM import of the official JavaScript editor.

The repository already has a Markdown-first application architecture. On the inspected `main` baseline:

- `NoteMarkdownEditorScreen` owns a Dart `TextEditingController` for the body.
- The body persisted by the notes repository is `note_pages.content_md`; the screen loads that source and saves it through the repository.
- `NoteMarkdownEngine` parses the source into an ephemeral Observant AST, including Observant-specific preprocessing and reference extraction.
- `NoteMarkdownAutosaveCoordinator` serializes debounced in-memory snapshots; the repository uses content versions and can reject stale writes with `NoteContentConflictException`.
- The baseline Flutter dependency list did not contain `webview_flutter`. The checked-in Android CI workflow generates `android/app/build.gradle.kts` with `minSdk = 21`; the repository does not check in a complete Android Gradle project or an iOS Podfile, so iOS deployment-target compatibility cannot be established from the checked-in platform files. The app has an Android manifest and an iOS Runner Info.plist, but that alone does not prove a supported/buildable iOS target.

The experiment in this branch is deliberately isolated. It adds a developer-only spike screen and local CodeMirror assets, not a production route or a replacement editor. It does not change the Markdown parser, renderer, repository schema, autosave behavior, or the user's existing editor entry points.

## 2. Verified baseline and boundaries

The following source files were inspected on the baseline commit listed above:

| Concern | Current source | Consequence for CodeMirror |
|---|---|---|
| Editor lifecycle and body controller | `lib/features/notes/screens/note_markdown_editor_screen.dart` | Replace only after lifecycle, focus, selection, and save semantics are reproduced. |
| Markdown parse and Observant extensions | `lib/features/notes/markdown/note_markdown_engine.dart` | Keep this engine initially. CodeMirror's Markdown language package is an editor-language service, not a drop-in replacement for the app's semantic AST. |
| AST/source ranges | `lib/features/notes/markdown/note_markdown_ast.dart` | Any decoration or click mapping must preserve source offsets and the app's source contract. |
| Autosave | `lib/features/notes/data/note_markdown_autosave_coordinator.dart` | Bridge updates must feed a single serialized snapshot path, not create a second durable draft. |
| Persistence and conflict detection | `lib/features/notes/data/notes_repository.dart` | Preserve content-version checks and conflict behavior. |
| Normative Markdown contract | `docs/notes-markdown-specification.md` | The exact Markdown source remains the durable body; Metadata stays separate. |
| Phase 4 editor contract | `docs/notes-phase-4-markdown-editor.md` | Current editor/preview behavior remains the regression baseline. |

The old Quill dependency is still listed in `pubspec.yaml` on this baseline. Its presence does not mean the Markdown screen uses Quill as its current body buffer; it is a separate legacy dependency-removal concern and is outside this spike.

## 3. Integration options considered

### Option A — Official CodeMirror 6 inside a local bundled WebView (recommended experiment)

**Shape**

`Flutter screen → WebViewWidget → local HTML/CSS/JS bundle → CodeMirror 6 EditorView`

- Bundle official `codemirror` and `@codemirror/lang-markdown` modules using a JavaScript bundler.
- Package the generated bundle as Flutter assets. Do not fetch runtime scripts, styles, language packages, or fonts from a CDN.
- Use `webview_flutter` to host the local page. The root project currently generates Android `minSdk = 21` in `.github/workflows/build_apk.yml`. The latest `webview_flutter` 4.14.1 requires `webview_flutter_android: ^4.12.0`, while the Android implementation removed support for API levels below 24 in 4.10.2. To avoid silently raising the app's minimum Android version, this spike pins `webview_flutter: 4.10.0` and overrides `webview_flutter_android: 4.10.1` (the release immediately before the API-24 minimum change). This is a deliberate compatibility pin that must be validated by dependency resolution and the Android CI build. The official plugin maps to Android WebView and iOS WKWebView; the actual iOS deployment target remains unverified in this repository.
- Use a narrowly-scoped JavaScript channel for JS → Dart messages and `runJavaScript` for Dart → JS commands.
- Restrict navigation to the local editor page and do not load user-authored HTML as an executable page.

**Benefits:** official CodeMirror implementation and extensions; CodeMirror transactions, history, Markdown language support, and viewport rendering; Flutter can retain the surrounding application UI and repository services.

**Costs and risks:** WebView memory/startup cost; platform-view composition; keyboard/focus/IME/selection/clipboard/accessibility differences; asynchronous bridge; platform-specific WebView versions; packaging and debugging of a JS build.

**Important boundary:** CodeMirror's viewport limits the editor DOM it draws. It does not automatically virtualize Observant's external Flutter widgets or implement Observant's table/callout/math/Mermaid interactions. Those need explicit CodeMirror decorations/widgets or a deliberately separate Flutter composition layer.

### Option B — Native Flutter/Dart port inspired by CodeMirror

The package `codemirror_flutter` advertises a Dart/Flutter editor with an immutable text layer, transaction-based state, and an `EditableText`-based view. This is a different implementation from the official JavaScript CodeMirror 6 packages. Its documentation describes it as a native Dart/Flutter port based on CodeMirror 6; it must not be described as the official CM6 runtime.

This option avoids a WebView, but compatibility must be established feature-by-feature: parser behavior, extension API, Markdown language package, decorations, selection/IME, RTL, and maintenance. Treat it as an alternative product evaluation, not a drop-in package swap.

### Option C — Flutter Web target with CodeMirror in the browser DOM

If the application is built for Flutter Web, CodeMirror can be mounted in the browser DOM and coordinated with Flutter using web interop. This avoids embedding a WebView inside a native app, but it is a different deployment target and does not solve Android/iOS native integration.

### Option D — Split editor and rich widgets between CodeMirror and Flutter

CodeMirror edits the canonical Markdown text while Flutter hosts surrounding toolbars, Metadata, dialogs, and perhaps selected rich controls. This is a viable UI composition strategy, but the boundary must be explicit. A rich widget must not silently mutate a second copy of the note body. Any block interaction that edits Markdown must be translated into a source-range transaction against the same editor state.

### Option E — Custom native plugin around Android WebView / iOS WKWebView

A custom plugin can expose lower-level lifecycle, platform-view, WebKit, Android WebView, keyboard, and message-channel behavior. It increases native maintenance and should be considered only if the official Flutter plugin cannot meet a demonstrated requirement. There is no evidence yet that a custom plugin is needed.

## 4. Recommended ownership model

The key risk is not the WebView itself; it is accidentally creating two competing mutable copies of the Markdown body.

For a production integration, use this ownership rule:

1. **While the CodeMirror editor is mounted, CodeMirror `EditorState` is the active editing state.** Keyboard, IME, selection, undo/redo, and editor commands are applied there.
2. **Dart maintains an ordered mirror of source changes**, identified by an editor instance ID and monotonically increasing sequence/revision. The mirror is used to feed existing Flutter save, preview, and application services.
3. **SQLite remains the durable source of truth** through `NotesRepository` and its content-version conflict contract. The JS state is not a second persisted document format.
4. **Before save, route change, backgrounding, or disposal**, request a full source snapshot from the active editor and reconcile it with the Dart mirror. Do not assume that a debounced Dart event queue has already drained.
5. If a sequence gap, invalid range, malformed message, or editor restart is detected, do not apply a partial change batch. Request a full snapshot and re-establish synchronization.
6. On a repository version conflict, keep the current editor source intact and surface the existing conflict/recovery behavior. Never silently replace the user's live source with a newer database value.

This is a recommended protocol, not a claim that the prototype has already proved all lifecycle guarantees.

### 4.1 Why not require a Dart acknowledgement for every keystroke?

The bridge is asynchronous. Making each CodeMirror dispatch wait for a Dart round trip would put platform communication in the input critical path and risks typing latency or re-entrancy. The proposed design lets CodeMirror update immediately, streams ordered deltas to Dart, and uses sequence checks plus a full-snapshot recovery path. Save/lifecycle boundaries explicitly request a final snapshot.

A production design must still measure bridge throughput and prove that the snapshot request cannot race with an unprocessed message. If those guarantees cannot be established on both platforms, use a different batching/acknowledgement protocol or do not ship the WebView editor.

## 5. Bridge protocol

The spike uses a deliberately small versioned JSON protocol:

### JS → Dart

- `ready`: protocol version and editor readiness.
- `change`: editor ID, sequence, base revision, and an array of source edits.
- `snapshot`: request ID, sequence, complete source text, and selection offsets.
- `error`: safe diagnostic code; no note content in logs.

### Dart → JS

- `initialize`: editor ID, initial source, and initial revision.
- `requestSnapshot`: request ID.
- `replaceDocument`: reserved for explicit external replacement only; not used as a routine keystroke echo.

Every message is schema-validated. The production protocol should add message-size limits, a strict type allowlist, editor-instance validation, stale-revision rejection, and content-free diagnostics. The JavaScript channel is a capability boundary: expose no filesystem, SQL, arbitrary URL, authentication, or general-purpose native method to page JavaScript.

### 5.1 Offset contract

CodeMirror positions are JavaScript string/document offsets. Dart `String.length` and `replaceRange` use UTF-16 code-unit offsets as well. This gives a compatible offset unit for source edits, but it does **not** prove equivalent grapheme navigation or IME behavior. The spike includes an emoji-offset unit test; Arabic/RTL composition, combining marks, selection, autocorrect, and hardware keyboards still require real-device tests.

Use LF line endings in the editor source and do not normalize or rewrite Markdown while mirroring. Validate every range against the pre-change source length. For a batch whose edits use pre-transaction coordinates, apply edits in descending `from` order.

## 6. Markdown parsing and rendering strategy

Do not replace `NoteMarkdownEngine` with `@codemirror/lang-markdown` as part of the editor migration.

They have different responsibilities:

- CodeMirror's Markdown package supplies editor language support and syntax-aware editing services for Markdown.
- Observant's `NoteMarkdownEngine` implements the app's actual Markdown contract, custom syntax preprocessing, Observant references, diagnostics, and the AST consumed by the renderer/navigation/indexing layers.

Initially run both only for their separate roles: CodeMirror for editing syntax support; Observant's engine for preview, references, validation, and app semantics. Avoid treating the two parse trees as interchangeable. If later consolidating parsers, first prove syntax coverage, source-range mapping, unknown-syntax preservation, and renderer/reference parity with a formal compatibility suite.

## 7. Local asset/build design

The spike uses a small Vite build to turn the official ESM packages into a single local IIFE bundle and stylesheet. The WebView page references only generated local assets. The intended developer flow is:

1. From `tool/codemirror6_spike`, run `npm ci` against the committed lockfile.
2. Run `npm run build`; Vite writes the JavaScript/CSS bundle and deterministic `manifest.json` into `assets/notes_editor/codemirror6/`.
3. Run `npm run verify:assets`; this verifies package identity/version, protocol version, the exact asset allowlist, byte lengths, SHA-256 digests, local HTML references, and restrictive CSP.
4. Build and verify the package before Flutter packages or builds the app. `pubspec.yaml` registers only the neutral runtime asset directory.
5. The WebView Host repeats manifest/hash verification from Flutter Assets before configuring or loading WebView. The bridge handshake then enforces protocol version 1 before document initialization.

The generated bundle and manifest are build outputs and are intentionally not committed. The tracked HTML entry point remains CSP-restricted and references only local package files. The JavaScript source workspace remains `tool/codemirror6_spike/`; the runtime asset identity is no longer named or located as a Spike.

## 8. Proof-of-concept scope and non-goals

The spike demonstrates only these narrow mechanics:

- local HTML/JS/CSS Flutter assets loaded by `webview_flutter`;
- CodeMirror 6 initialization with Markdown language support;
- JavaScript → Dart transaction-change messages;
- Dart → JavaScript snapshot requests;
- a Dart mirror applying UTF-16 source edits in descending order;
- visible source-mirror status in the developer-only screen.

It does **not** demonstrate production readiness, reliable mobile IME behavior, selection synchronization, save/recovery, conflict handling, offline operation on a physical device, performance superiority, memory acceptability, accessibility parity, or a full replacement for the current editor. It does not alter production editor routes.

## 9. Required validation before any production decision

Run on the actual minimum supported Android and iOS versions and at least one current device for each platform:

| Area | Required cases | Pass condition |
|---|---|---|
| Bridge correctness | Single edit, multi-range edit, rapid edits, out-of-order/gap simulation, malformed JSON, editor restart | Mirror equals CodeMirror source or explicitly requests/reconciles a full snapshot; no partial silent corruption. |
| Unicode | Arabic, English, emoji, combining marks, mixed RTL/LTR, punctuation at line boundaries | Source, caret, selection, and persisted content remain correct. |
| IME | Arabic keyboard composition, Gboard autocorrect, suggestions, paste, dictation where available, hardware keyboard | No lost composing text, duplicate insertion, unexpected selection jump, or broken undo group. |
| Editing | Undo/redo, select-all, long press, context menu, clipboard, multiline paste, indentation, find | Behavior is usable and equivalent to the accepted product contract. |
| Lifecycle | Save during rapid typing, app background/foreground, route pop, WebView reload, low-memory recreation | Final snapshot is captured; dirty content is not silently discarded. |
| Navigation/security | Link taps, external URLs, unexpected page navigation, malformed bridge payloads | No unapproved navigation or native capability exposure. |
| Markdown | GFM, Observant callouts/toggles/math/Mermaid/tables/wiki references/attachments/unknown syntax | Existing engine remains semantically authoritative and source is preserved. |
| Performance | Cold start, editor ready time, typing latency, frame timing, bridge payload size, memory, long notes | Measured on physical devices against the current Flutter editor; no claims from emulator-only or parser-only tests. |
| Accessibility | TalkBack, VoiceOver, focus order, semantics, text scaling | Critical editing actions remain accessible. |
| Offline | Fresh install, airplane mode, app restart | All editor JS/CSS/language assets load locally without network access. |

Collect device model, OS/WebView version, Flutter version, build mode, note length, and repeated p50/p95 measurements. Compare the same fixtures and actions against the existing editor. Do not set performance thresholds until the baseline is measured.

## 10. Go / no-go gates

**Gate 0 — Build and bridge smoke test:** generated JS bundle loads from Flutter assets; ready/change/snapshot messages round-trip; unit tests pass.

**Gate 1 — Device input correctness:** Android and iOS Arabic/RTL/emoji/IME/selection/clipboard tests pass.

**Gate 2 — Persistence integration:** final snapshots, autosave, lifecycle flush, and repository version conflicts preserve the existing Markdown contract.

**Gate 3 — Product parity and performance:** preview, formatting, attachments, links, accessibility, offline operation, and long-document performance meet agreed thresholds.

Only after all gates pass should a separate migration proposal modify the production editor. A failure at any gate means keep the current editor and either fix the measured issue or reject the WebView route.

## 11. Current result

The repository now contains an isolated spike scaffold, bridge protocol tests, and a dedicated GitHub Actions workflow. On commit `4e966e8162258369c2eae5bdddbbd690c963c413`, CodeMirror spike workflow run `50473504384` completed successfully:

- npm dependency installation and Vite bundle generation passed.
- Both generated local assets (`editor.bundle.js` and `editor.css`) were verified non-empty.
- `flutter pub get` resolved the WebView dependencies with the Android API-21 compatibility pin.
- Dart format verification passed.
- Targeted Flutter analysis of the two spike libraries and bridge test reported **No issues found**.
- All five bridge protocol unit tests passed.

The separate repository-wide Notes validation run `50473504328` failed before analysis/tests in its existing formatting step because `lib/features/notes/data/note_transfer_service.dart` has syntax errors around lines 553–556 (and related parser errors around line 395). That file is outside this change and was not modified. This pre-existing repository issue does not invalidate the passing, scoped CodeMirror spike checks, but it does prevent claiming that the full Notes suite is green.

**Device update — 2026-12-20:** A 32-bit ARM release APK containing the generated local CodeMirror bundle was built successfully in GitHub Actions (run `50615382563`). The owner then reported that the isolated editor loaded and that the available P01.2 Arabic/RTL/IME scenarios behaved normally on the physical `realme C11 2021 / RMX3231 / Android 11` using `Microsoft Keyboard 9.12.19.14`, with no notable anomaly observed.

Record P01.2 as **owner-reported field pass with single-device/single-IME limitations**. A second keyboard run (for example Gboard or a distinct OEM keyboard) was not performed, no raw before/after source capture was supplied for independent character-level comparison, and no second OEM device was available. This is not a cross-device compatibility claim or a Go decision.

P01.3 (selection, clipboard, and mobile interaction), P01.4 (WebView lifecycle), and P01.5 (evidence review and Go/conditional-Go/No-Go) remain pending. No iOS test/build is claimed; iOS remains outside this release's target scope. The production Notes editor remains the existing Flutter TextField and has not been replaced.

## 12. Sources

Primary/official references:

1. CodeMirror Reference Manual — package modules, DOM-based `EditorView`, and viewport: https://codemirror.net/docs/ref/
2. CodeMirror System Guide — modular architecture, state, transactions, extensions, and bundling: https://codemirror.net/docs/guide/
3. CodeMirror Markdown language package: https://www.npmjs.com/package/@codemirror/lang-markdown
4. Flutter `webview_flutter` package and supported platforms: https://pub.dev/packages/webview_flutter
5. `webview_flutter` 4.14.1 dependency metadata (requires Android implementation `^4.12.0`): https://github.com/flutter/packages/blob/main/packages/webview_flutter/webview_flutter/pubspec.yaml
6. Android implementation changelog (4.10.2 removes support for SDK below 24; 4.10.1 is the preceding release): https://pub.dev/packages/webview_flutter_android/changelog
7. `WebViewController` API — `loadFlutterAsset`, `addJavaScriptChannel`, `runJavaScript`: https://pub.dev/documentation/webview_flutter/latest/webview_flutter/WebViewController-class.html
8. Flutter WebView codelab — local HTML assets and JavaScript channels: https://codelabs.developers.google.com/codelabs/flutter-webview
9. `codemirror_flutter` package documentation (alternative native Dart implementation; not the official JS runtime): https://pub.dev/packages/codemirror_flutter

Repository evidence is linked by path in Section 2 and is pinned to the baseline commit above.
