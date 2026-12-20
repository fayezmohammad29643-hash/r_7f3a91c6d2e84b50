# CodeMirror 6 WebView spike

This is an isolated developer proof scaffold. It is not connected to production Notes routes or persistence.

## Build the local CodeMirror bundle

From this directory:

```sh
npm install
npm run build
```

The Vite build writes a single JavaScript bundle and CSS file to:

`assets/codemirror6_spike/generated/`

The Flutter screen loads `assets/codemirror6_spike/index.html` through `WebViewController.loadFlutterAsset`. The app's root `pubspec.yaml` registers this asset directory and pins `webview_flutter: 4.10.0` with `webview_flutter_android: 4.10.1`. This keeps the spike aligned with the Android CI `minSdk = 21`; do not casually upgrade the Android implementation to 4.10.2+ because that line requires API 24.

## Open the P01 device-test screen

The APK workflow for the CodeMirror integration PR builds the local JS bundle and
passes this compile-time flag:

`OBSERVANT_ENABLE_CODEMIRROR_P01=true`

Install the **CodeMirror P01 test APK**, open Observant, enter the Notes library,
then tap the science-flask icon. The action is compiled out of normal builds
without that explicit flag; it is not part of the production note-editor route.

The screen opens `CodeMirror6WebViewSpike` from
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

## What to verify

1. Build the JS bundle before running Flutter.
2. Confirm the page loads without network access.
3. Type Arabic, English, emoji, and Markdown.
   Arabic-first lines should use RTL/right alignment; English-first lines should use LTR/left alignment. CodeMirror detects direction per rendered line, while mixed Arabic/English text within one line follows the Unicode bidirectional algorithm.
4. Confirm the read-only Dart mirror updates after each CodeMirror document transaction.
5. Force a snapshot request and verify the mirror matches the editor.
6. Run `flutter test test/features/notes/editor/codemirror6_bridge_protocol_test.dart`.
7. Repeat on physical Android and iOS devices; a widget/unit test is not a substitute for IME/device validation.

The scaffold intentionally does not write to NotesRepository and does not prove production autosave, selection, IME, or lifecycle behavior.
