# Observant TextField performance baseline (P02.3)

This tool measures the existing `NoteMarkdownEditorScreen` TextField on a
physical Android device in Flutter **profile** mode. It is the comparison
harness for the same fixed Markdown inputs when CodeMirror is introduced.
It does not change the production editor or notes persistence.

The runner expects the same pinned toolchain used by Notes CI: Flutter 3.47.5
stable, Dart 3.13.4, Node.js 22, npm, JDK 17, Android SDK command-line tools,
and an accepted Android SDK license set. In its disposable Git worktree it
runs `npm ci` and builds the committed local CodeMirror assets before Flutter
asset resolution. It installs/validates Android 36 platform, Build Tools
36.0.0, and NDK 28.2.13676358 in the local SDK before building.

## What it measures

- Editor-ready latency: direct mounting of the existing screen until the keyed
  TextField and EditableText contain the exact fixture and the exposing frame
  has completed rasterization. The measurement includes the real NotesSchema /
  SQLite page lookup and NotesRepository initialization.
- Warm open p50/p95: 20 measured reopens per fixture after 3 warm-ups. A
  separate first-open sample is recorded as `cold_open_ms`.
- Edit response: 20 controller-change-to-raster samples at the start, middle,
  and end of each fixture. This exercises the real TextField,
  TextEditingController listener, screen rebuild, layout, and raster path.
- Frame timing: Flutter `FrameTiming.buildDuration` and
  `FrameTiming.rasterDuration` for the ready and edit frames.
- Memory: `ProcessInfo.currentRss` before and after each open, plus the
  signed delta. This is process RSS, not Android PSS or JavaScript renderer
  memory.

The edit probes are deterministic controller mutations. They are **not**
physical keypress-to-frame or Android IME latency measurements. Do not label
them as Gboard/Microsoft Keyboard typing latency. Real keyboard composition,
autocorrect, and physical key cadence remain a separate manual device check.
The probe repository performs real SQLite initialization and page reads but
keeps edit writes in memory so repository write latency does not contaminate
the UI samples; the existing database benchmark remains the persistence
baseline.

Widget/RenderObject counts are not collected because the harness has no
validated low-overhead counter for them. The test never emits Markdown body
text, titles, file paths, or database identifiers in its report.

## Device and run conditions

The recorded P01 reference device is realme C11 2021 / RMX3231 / Android 11.
The default runner guard requires that model and Android release to prevent
accidentally mixing results from another device. Deliberately changing the
reference device requires setting the corresponding environment variables
and recording the new identity in the report.

Use the same physical phone, display size, display density, system font scale,
power mode, and build mode for the later CodeMirror comparison. Keep the
keyboard and its version recorded even though the automated edit probes do not
measure the physical keyboard. Run with the device cool, unplugged, screen
awake, and without unrelated foreground workloads. Do not change global
animation, accessibility, font-scale, or battery settings merely for the test;
record the state instead.

## Run on the physical Android device

Connect the phone with USB debugging enabled and verify its ID with
`adb devices -l`. From the repository root:

```bash
DEVICE_ID='<adb-device-id>' tool/notes_editor_benchmark/run_android_baseline.sh
```

The runner requires a clean checkout and a real RMX3231 / Android 11 device by
default. It creates a disposable Git worktree at the exact committed SHA,
generates the Android project there (the repository intentionally creates
Android Gradle files in CI), and uses minSdk 21 / compileSdk 36 / targetSdk 34.
No generated platform files are written back to the working checkout.

The script records build fingerprint, keyboard package/version, font scale,
display size/density, power-save state, Flutter/Dart versions, battery and
thermal diagnostics. It resolves the committed dependency graph with
`flutter pub get --enforce-lockfile`, then runs the integration test in
profile mode. Output is written under
`/tmp/observant-textfield-baseline/` (or `OUTPUT_ROOT` when supplied).

Run the script three times as separate app processes on the same device. Keep
each `baseline.jsonl` and its matching `device-profile.txt`; do not combine
samples from different devices or debug/profile/release modes.

## Fixture contract

The stable fixture IDs are:

| ID | Shape |
|---|---|
| `small` | Short mixed Arabic/English note, links, list and code |
| `medium` | 32 sections with repeated mixed-language paragraphs and lists |
| `large` | 180 sections for long-document position effects |
| `dense` | Tables, links, code fences, lists, callouts, math and Mermaid |

The fixture source and SHA-256 are emitted in the report. Keep these fixtures
unchanged for the first CodeMirror comparison. Any intentional fixture update
must change the benchmark version or explicitly document a new baseline.

## Interpretation

Compare p50 and p95 per fixture and per position. Do not compare a TextField
warm-open sample with a CodeMirror cold-open sample. Use the same device,
profile build, database seed, fixture SHA, sample counts, font scale, and
measurement definition. Keep UI timing and Repository/SQLite timing separate.
CI runner timings are build validation only and must never be reported as
physical-device performance.
