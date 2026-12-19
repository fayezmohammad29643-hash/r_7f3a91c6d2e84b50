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

## Open the screen

Temporarily add an explicit developer-only route/button to open:

`CodeMirror6WebViewSpike`

at:

`lib/features/notes/dev/codemirror6_webview_spike.dart`

Do not add this screen to normal note navigation. Remove the temporary route after physical-device validation or retain it behind a development-only gate.

## What to verify

1. Build the JS bundle before running Flutter.
2. Confirm the page loads without network access.
3. Type Arabic, English, emoji, and Markdown.
4. Confirm the read-only Dart mirror updates after each CodeMirror document transaction.
5. Force a snapshot request and verify the mirror matches the editor.
6. Run `flutter test test/features/notes/editor/codemirror6_bridge_protocol_test.dart`.
7. Repeat on physical Android and iOS devices; a widget/unit test is not a substitute for IME/device validation.

The scaffold intentionally does not write to NotesRepository and does not prove production autosave, selection, IME, or lifecycle behavior.
