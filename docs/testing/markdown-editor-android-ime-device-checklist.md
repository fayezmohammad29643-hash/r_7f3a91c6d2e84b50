# Android physical-device IME validation — Phase 3, Package 4

## Purpose and acceptance boundary

This checklist validates the production Markdown Live Preview editor through Android's real text-input connection and a physical software keyboard. Flutter unit/widget tests and CI are supporting evidence only; they do **not** satisfy this device gate.

Test the exact APK built from the commit recorded below. Do not mark a scenario as passed unless it was exercised on a physical Android device with the named keyboard.

## Build and install

From the repository root, on the commit under test:

```sh
flutter pub get
flutter build apk --debug
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

Open Observant on the phone and navigate to a note with the unified Markdown editor. Use a disposable test note; do not overwrite user content.

Capture environment details:

```sh
git rev-parse HEAD
adb shell getprop ro.product.manufacturer
adb shell getprop ro.product.model
adb shell getprop ro.build.version.release
adb shell getprop ro.build.version.sdk
adb shell settings get secure default_input_method
```

Record the keyboard app version from Android Settings → Apps → the active keyboard app.

## Test fixture

Use this source in a disposable note:

```markdown
قبل **مرحبا** وبعد English

مرحبا English Observant

*نص مائل* ثم نص عادي
```

Enable Arabic and English in the active keyboard. Keep autocorrect and suggestions enabled for the correction scenario.

## Required physical-device scenarios

For every scenario, inspect both the visible editor and the saved/reopened Markdown source.

1. **Arabic inside Bold**
   - Place the caret inside `مرحبا` in the bold span.
   - Type several Arabic words continuously, including spaces and punctuation.
   - Keep typing while the keyboard displays its composing/suggestion underline.
   - Move the caret outside the bold span.
   - Confirm the formatted preview returns and the text appears exactly once.

2. **Mixed Arabic/English and direction changes**
   - Type Arabic, switch to English, then switch back to Arabic in the same paragraph.
   - Move the caret across the language boundary.
   - Select a mixed-direction phrase, replace it, and delete part of it.
   - Confirm selection handles and caret placement remain at the intended characters.

3. **IME composition lifecycle**
   - Start a word and continue while the keyboard is still composing it.
   - Accept/commit the suggestion.
   - Continue typing another word before leaving the field.
   - Confirm no intermediate character disappears or duplicates and the final composing underline is cleared.

4. **Autocorrect in formatted text**
   - Deliberately type a misspelled Arabic word inside Bold and allow the keyboard to suggest a correction.
   - Accept the correction.
   - Repeat inside Italic.
   - Confirm Markdown delimiters remain valid and the caret does not jump to another location.

5. **Unicode and clipboard**
   - Insert an emoji, a combining-mark/diacritic sequence, and Arabic text with tashkeel.
   - Paste multiple lines.
   - Confirm no split surrogate pair, missing diacritic, duplicate line, or lost selection.

6. **Keyboard/focus lifecycle and history**
   - Hide and reopen the keyboard.
   - Switch Arabic ↔ English.
   - Move focus away and back to the editor.
   - Exercise Undo/Redo using the available device input method or the app controls.
   - Confirm the source and caret remain coherent.

## Failure triage

If a failure occurs, record the exact scenario and reproduce it twice. Capture a screen recording if possible and collect logs immediately:

```sh
adb logcat -d -t 3000 > markdown-ime-logcat.txt
```

Classify the likely boundary only after evidence is captured:

- `NoteMarkdownLivePreviewProjection`: display/source text, selection, or composing-range mapping.
- `TextEditingController` / `didUpdateWidget`: controller value reset or stale projection during composition.
- `NoteMarkdownDocumentController`: source transaction, revision, selection, or history mismatch.
- Flutter/Android text-input connection or the keyboard app: platform update not delivered as expected.

Do not work around a reproduced issue by changing the canonical Markdown source or adding a second editor/controller.

## Result record

| Field | Value |
|---|---|
| Commit SHA | |
| Device manufacturer/model | |
| Android version / API level | |
| Keyboard name and version | |
| Enabled input languages | |
| Test date | |
| Build variant | |

| Scenario | Pass / Fail / Not run | Evidence / notes |
|---|---|---|
| Arabic inside Bold | | |
| Mixed Arabic/English and direction changes | | |
| IME composition lifecycle | | |
| Autocorrect in Bold and Italic | | |
| Emoji, diacritics, and multiline paste | | |
| Keyboard/focus lifecycle and Undo/Redo | | |

## Gate decision

Package 4 passes only when every required scenario above is marked **Pass** on a physical Android device, with the tested commit and device/keyboard details recorded. Widget tests, emulators, and CI cannot replace this gate.
