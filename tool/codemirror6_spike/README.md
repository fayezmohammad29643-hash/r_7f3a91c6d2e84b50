# CodeMirror 6 WebView spike

This directory is the JavaScript source/build workspace for Observant's local CodeMirror 6 asset package. The Flutter runtime asset identity is `assets/notes_editor/codemirror6/`; generated files are built locally and are not committed. The developer Spike screen remains isolated from NotesRepository and persistent note storage.

## Build the local CodeMirror bundle

From this directory:

```sh
npm ci
npm run build
```

The build writes the local runtime package to `assets/notes_editor/codemirror6/`:

- `index.html` — tracked, CSP-restricted Flutter WebView entry point.
- `generated/editor.bundle.js` and `generated/editor.css` — generated CodeMirror runtime.
- `generated/mermaid.runtime.js` — self-contained Mermaid classic-script bundle, requested lazily.
- `generated/mermaid.LICENSE.txt` — the bundled Mermaid MIT license notice.
- `manifest.json` — generated package/protocol version plus SHA-256 and byte length for every runtime file.

Run `npm run verify:assets` after `npm run build`; it rejects missing, stale, modified, oversized, unexpected, or remotely referenced assets. `npm test` checks manifest integrity, local bundle constraints, Mermaid lazy loading, Lezer fence recognition, and tamper detection.

The Flutter screen loads `assets/notes_editor/codemirror6/index.html` through `WebViewController.loadFlutterAsset`. The app's root `pubspec.yaml` registers this asset directory and pins `webview_flutter: 4.10.0` with `webview_flutter_android: 4.10.1`. This keeps the spike aligned with the Android CI `minSdk = 21`; do not casually upgrade the Android implementation to 4.10.2+ because that line requires API 24.

## Open the P01 device-test screen

The APK workflow for the CodeMirror integration PR builds the local JS bundle and
passes this compile-time flag:

`OBSERVANT_ENABLE_CODEMIRROR_P01=true`

Install the **CodeMirror P01 test APK**, open Observant, enter the Notes library,
then tap the science-flask icon. The action is compiled out of normal builds
without that explicit flag; it is not part of the production note-editor route.

Both the optional `WebViewNoteEditorHost` and the isolated developer screen load the same versioned local asset package. The screen opens `CodeMirror6WebViewSpike` from
`lib/features/notes/dev/codemirror6_webview_spike.dart`. It is isolated from
`NotesRepository` and does not change note persistence. The production Notes
editor remains the existing TextField fallback throughout P01.


## P01.3 mobile interaction controls

The isolated test screen includes controls for:

- Select all: checks whole-document selection and reports the UTF-16 anchor/head.
- Focus / hide keyboard: checks whether editor focus and the Android IME return after a Flutter toolbar action.
- A− / A+: changes the WebView editor font size from 14px to 32px to check wrapping and readability.
- A live interaction line reports selection offsets, focus state, and Android keyboard visibility to Flutter.

Use the WebView's native long-press/context menu for word/paragraph selection, selection handles, Copy, Cut, and Paste. These OS/WebView interactions must be exercised on the physical phone; the Dart bridge unit tests cannot prove them.

## Automatic RTL/LTR paragraph direction

Each rendered CodeMirror line receives the HTML `dir="auto"` attribute through
a CodeMirror `ViewPlugin` and `Decoration.line`. The browser determines the
paragraph base direction from the first strongly directional character, while
the Unicode bidirectional algorithm lays out mixed-script runs within that
paragraph. This is directionality detection, not language detection.

The plugin only decorates lines intersecting CodeMirror's visible ranges and
rebuilds its decorations after document or viewport changes. It does not mutate
CodeMirror-managed DOM directly. `EditorView.perLineTextDirection` then reads
the computed direction for CodeMirror's bidi-aware cursor and selection logic.
Blank or number/punctuation-only lines inherit the editor's explicit `dir="ltr"` fallback on `.cm-content`.

Run `npm test` from this directory to verify line coverage, visible-range
handling, updates after edits, and viewport refresh behavior.


## P01.4 lifecycle diagnostics

The isolated screen now exposes a lifecycle smoke harness:

- **Recreate WebView** requests a snapshot, replaces the keyed
  `WebViewWidget` with a fresh controller/platform view, and initializes a new
  editor ID from the last document and revision. Messages captured by retired
  sessions are rejected by a generation fence and counted.
- Background/foreground transitions are counted. After resume, the harness
  requests a complete CodeMirror snapshot and records a pass, timeout, or
  recovery from a newer document revision.
- Window metric changes are counted with logical viewport dimensions and DPR.
- Startup timing records WebView page-ready and CodeMirror initialized latency
  for every session, including the first session.
- Memory records Flutter-host process RSS and, when exposed by Chromium,
  JavaScript heap used/total. Host RSS is not WebView renderer PSS; JS heap can
  be unavailable on some WebView builds.
- A one-second JavaScript heartbeat tracks the maximum gap and flags a
  suspected foreground stall after four seconds. Background timer throttling
  is excluded from stall classification.
- Android/system Back and the close button request a final snapshot before
  allowing the test route to close. The report distinguishes an already-synced
  Dart mirror from data recovered by that final snapshot.

On the physical Android device, repeat route open/close at least five times,
background/resume at least three times, rotate/resize where available, recreate
the WebView at least five times, then type rapidly and close through the final
snapshot dialog. The screen remains a non-persistent spike: it does not save to
NotesRepository or SQLite, and these counters do not substitute for production
autosave tests.

## What to verify

1. Run `npm ci`, `npm run build`, and `npm run verify:assets` before running Flutter. The build emits the manifest and every hashed package asset.
2. Confirm the page loads without network access.
3. Type Arabic, English, emoji, and Markdown.
   Arabic-first lines should use RTL/right alignment; English-first lines should use LTR/left alignment. CodeMirror detects direction per rendered line, while mixed Arabic/English text within one line follows the Unicode bidirectional algorithm.
4. Confirm the read-only Dart mirror updates after each CodeMirror document transaction.
5. Force a snapshot request and verify the mirror matches the editor.
6. Run `flutter test test/features/notes/editor/codemirror6_bridge_protocol_test.dart`.
7. Repeat on physical Android and iOS devices; a widget/unit test is not a substitute for IME/device validation.

The scaffold intentionally does not write to NotesRepository and does not prove production autosave, selection, IME, or lifecycle behavior.


Dependency maintenance: use `npm install` only when intentionally changing the dependency graph, review the resulting `package-lock.json`, run the spike tests/build, and commit both the manifest and lockfile. CI always uses `npm ci`.


## P05.2 — Core editing profile

The production-facing JavaScript runtime now uses a notes-oriented CodeMirror profile rather than the broad `basicSetup` bundle:

- Default editing key bindings cover Enter, Backspace/Delete, cursor movement and selection.
- The History extension and history keymap provide Undo/Redo (Mod-Z / platform redo bindings).
- Browser-native selection is retained; `drawSelection` is intentionally omitted so WebView touch selection and the platform context menu remain available.
- Copy, Cut and Paste use the WebView/browser clipboard integration and become normal CodeMirror document transactions. No raw clipboard payload or new bridge message type is introduced.
- `EditorView.lineWrapping` and the content CSS wrap long paragraphs and unbroken tokens within the available width.
- The presentation compartment continues to apply locale, direction, font, line height, surface, foreground, selection and focus styling without replacing the document state.
- Typed ReadOnly mode blocks user-originated edits while keeping the content surface focusable/selectable for copying. Explicit host replacement transactions remain possible, and the mode is restored if the WebView page is recovered.

Automated Node and Dart tests cover editing transactions, Unicode/UTF-16 ranges, history, keymaps, wrapping configuration, ReadOnly transitions, host invocation and recovery. These tests do **not** substitute for physical Android WebView checks of touch selection handles, long-press Copy/Cut/Paste menus, IME composition or OEM keyboard behavior; those remain device QA/P06 gates.


## P05.3 — Transaction flow and revision integrity

The live editor now translates each CodeMirror document-changing update into a bounded v1 bridge delta against the immutable UTF-16 base document. A delta carries only `sequence`, `baseRevision`, and sorted non-overlapping `changes`; it never includes a full Markdown document. One CodeMirror update consumes one revision, including when its ChangeSet contains multiple disjoint ranges.

The runtime maintains a UTF-8 byte count incrementally from the replaced and inserted ranges. The shared 2 MiB document limit is checked before a user transaction is admitted to `EditorState`. UTF-16 validity, surrogate-pair boundaries, range order, resulting length, and safe revision bounds are checked before a delta is enqueued. A transaction that cannot be represented safely is rejected; an unexpected post-dispatch invariant failure blocks the outbox and enters the existing snapshot-fence recovery path rather than silently dropping a change.

Flutter-originated replacements now include the expected document ID, session ID, and `expectedRevision`. The Host checks those values before calling JavaScript; the JavaScript runtime additionally compare-and-swaps the active editor/document/session identity and revision, protecting against a command that arrives after a page or document switch. A successful replacement uses one CodeMirror transaction. The Host completes the command only after its in-memory mirror accepts the resulting revision (or an authoritative snapshot proves the result); a stale command is rejected and reconciled, never replayed over newer editor input. Selection-only changes do not consume a document revision.

The bridge remains protocol v1. This package does not introduce protocol v2, change SQLite/Repository persistence, or switch the production screen away from its existing TextField fallback. Automated coverage includes multi-range transactions, Arabic/combining marks/emoji, UTF-16 and UTF-8 bounds, oversized edits, sequence exhaustion, stale compare-and-swap replacements, selection-only updates, and Host resynchronization.


## P10.4 — fenced code language highlighting

- Markdown fences remain source text in the single CodeMirror EditorState; there is no nested EditorView, HTML rendering, or execution of code contents.
- The language registry contains only **Dart**, the language explicitly used by the Observant Markdown regression fixtures. Unknown tags stay plain text.
- Dart uses CodeMirror's maintained `@codemirror/legacy-modes` Dart stream mode through `LanguageDescription` and `legacy()`. This is syntax highlighting compatibility, not a second semantic parser or a promise of Dart analyzer diagnostics.
- The Dart mode is a separate local ES-module chunk. It is fetched only when a matching `dart` fence is parsed; the initial editor bundle does not embed it. The Flutter manifest and Android WebView resource allowlist include that exact path and SHA-256.
- `latex` and `mermaid` are deliberately not aliases for Dart or generic source highlighting; their rendering remains in the separate Math and Mermaid phases.
- The runtime uses a local-only module script and retains `script-src 'self'`, `connect-src 'none'`, and the exact Android subresource allowlist. No CDN or network import is introduced.


## P10.5 — Viewport-bounded Markdown rendering

The Markdown live-preview and automatic line-direction plugins consume
`EditorView.visibleRanges`, not the complete document and not merely the
viewport's outer bounding range. This is the CodeMirror-provided set of
half-open text ranges that excludes content not currently visible (including
folded gaps). Lezer traversal is invoked separately with each exact
`{from, to}` range; no Markdown tree walk starts at the document root for a
whole-document scan during a view update.

Inline Mark decorations are clipped to each visible range. Source-hiding
Replace decorations are clipped as well, so a syntax marker crossing a range
boundary cannot leak decoration outside the visible slice. Line-direction
decorations visit only lines intersecting non-empty half-open visible ranges;
the end offset does not accidentally include the next line.

Stress tests use a 6,000-line dense Markdown document and a 6,000-line
Arabic/English directionality fixture, plus repeated viewport moves across a
1,200-line document. A local text insertion in the middle of that long
document additionally proves the rebuild callback receives only the current
visible range and that the number of decorations remains bounded after the
transaction. The Markdown test compares decoration counts for the same visible
slices in a compact document and a 6,000-line dense document. The assertion is
structural rather than a wall-clock threshold, avoiding flaky runner-dependent
timing while proving decoration storage remains proportional to the rendered
ranges.

No Flutter TextPainter virtualization, parallel viewport layout index,
duplicate text tree, or custom scrolling container is introduced. CodeMirror
continues to own the editor viewport and its rendering lifecycle.


## P11 — Callout (P11.1–P11.4)

The four P11 units cover Lezer-backed Callout source recognition, source-only card Decorations, title/body/type editing, Enter continuation, fold controls, two-stage Backspace deletion, explicit long-press delete action, safe fallback, independent feature flag, and SQLite round-trip coverage.

### Deletion behavior

- Backspace at the Callout source start selects the exact card range; a second Backspace deletes it only while that range remains selected.
- Touch-and-hold on a Callout uses a stationary pointer gesture. Scrolling, moving the pointer, moving the caret, or changing the Callout cancels the gesture.
- The floating action is explicit; long-press never deletes directly. Undo/Redo operate on the single CodeMirror document transaction.
- Outside Callout, default CodeMirror Backspace and browser context-menu behavior remain available.

### Independent Callout feature flag

OBSERVANT_ENABLE_CALLOUTS is a Vite build-time switch, separate from Flutter's OBSERVANT_ENABLE_CODEMIRROR_EDITOR.

- Default bundle: OBSERVANT_ENABLE_CALLOUTS=true.
- Source-only fallback bundle: OBSERVANT_ENABLE_CALLOUTS=false npm run build.
- With Callouts disabled, CodeMirror and ordinary Markdown editing remain active; Callout markers remain visible and the source is unchanged.

### Persistence and QA boundary

The Flutter screen persists only the Host's accepted Markdown mirror through the existing autosave snapshot adapter and NotesRepository. A widget integration test sends a complete Callout source through the Host event stream, verifies a real SQLite write, disposes the screen, and reads the exact source back from SQLite.

This verifies the Host-to-SQLite persistence boundary, not the physical Android WebView touch path. Device QA must still verify long-press/contextmenu, movement/scroll cancellation, two-stage Backspace, Gboard/Arabic IME, clipboard, RTL, and close/reopen on a real Android device. The build flag remains opt-in; TextField is still the default fallback.

## P14.2 — Local Mermaid runtime

The spike pins **Mermaid 12.4.1** (MIT) in `package.json` and `package-lock.json`. The build emits `generated/mermaid.runtime.js` as one self-contained classic-script IIFE; it contains no ESM imports or secondary dynamic chunks and introduces no CDN, remote font, or network dependency. The MIT license notice is copied into `generated/mermaid.LICENSE.txt` and both files are covered by the versioned SHA-256 manifest.

The measured runtime is **5,513,607 bytes raw / 1,584,333 bytes gzip**. The build enforces an 8 MiB raw and 2 MiB gzip budget. The CodeMirror main bundle contains only the small loader and Lezer-backed fence detector.

The runtime is requested only when a canonical `mermaid` fenced block is inside CodeMirror's visible ranges. Detection reads Lezer's existing `FencedCode` and `CodeInfo` nodes; it does not introduce a Markdown parser, AST, or document transaction. The loader shares one in-flight request, verifies the exposed runtime version/API, and records loading/ready/unavailable state without changing the Markdown source or blocking editor initialization. `startOnLoad: false` prevents Mermaid from scanning the page automatically.

The Flutter asset verifier checks the manifest and the small eager editor assets at WebView startup; it does **not** read the 5.5 MiB Mermaid file then. Android's exact local-resource interceptor verifies the package identity, exact manifest asset set, runtime byte length, and SHA-256 before returning the runtime only when WebView requests it. A mismatch fails closed and the editor source remains available.

P14.2 only packages and loads the runtime; it does not render diagrams yet. The Flutter Reader and `mermaid_flutter` remain unchanged. Bridge protocol, NotesRepository, SQLite/`content_md`, and the TextField production fallback are untouched. Rendering/sanitization, stale-result/cache guards, and diagnostics/source fallback remain in P14.3–P14.5. Physical-device WebView runtime execution is still a separate acceptance check; CI build success is not claimed as device verification.


## P14.3 — Mermaid rendering and SVG security

The canonical `mermaid` fence is rendered as a source-backed CodeMirror block widget only while the caret/selection is outside the fence and the complete block is visible. Entering the block reveals the original Markdown source in the same EditorView. Activating the preview returns the caret to the source; copying the preview copies the original fenced block.

The accepted diagram grammar is intentionally limited to the evidence-backed `flowchart TD` form. Source preflight bounds the source to 16,384 UTF-16 code units, 300 lines, 1,000 code units per line, and 200 edges. SVG output is capped at 1,000,000 code units, 8,000 elements, and 48 levels of nesting.

Mermaid runs with `securityLevel: 'strict'`, `htmlLabels: false`, and `startOnLoad: false`. Input containing HTML, encoded entities, init directives, links, or interactive callbacks is rejected before rendering. Generated SVG is parsed as XML and rebuilt through a strict SVG element/attribute allowlist; active elements, event attributes, links, images, external references, and unsafe CSS are removed. Renderer output is never assigned to `innerHTML`. Any failure falls back to the untouched Markdown source.

P14.4 still owns the full document/session/revision/block identity cache guard; P14.5 owns consolidated diagnostics/fallback. Physical Android WebView smoke testing remains a separate acceptance gate.


## P14.3 physical-device QA APK

The PR workflow also builds a separate **Observant-P14.3-Mermaid-WebView-QA-32bit.apk**:

- Its application ID is unique per workflow run, so it can be installed alongside P12 and the production app.
- It uses the standalone P14.3 entrypoint and an in-memory Markdown fixture; it does not initialize NotesRepository or SQLite.
- The P14.3-only Mermaid failure hook is compiled into this APK's local editor bundle. P12, release, and other QA bundles are built before the QA bundle and do not enable that hook.
- On the phone, confirm the Arabic `flowchart TD` preview, tap it to reveal/edit source, long-press and copy the preview source, then use **فحص الرسم وRTL وعزل SVG**. Use **محاكاة فشل Runtime** to recreate WebView with a deliberately rejected local Mermaid request, then run the inspection again to confirm the Markdown source fallback remains intact.
- Manual Android clipboard behavior and visual RTL layout still require the owner to operate the physical device; CI cannot simulate touch/context-menu behavior.

See `docs/architecture/codemirror6-p14-3-device-acceptance-ar.md` for the step-by-step device matrix.
