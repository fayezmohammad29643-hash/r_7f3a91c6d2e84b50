# Quran horizontal reader — phone-only baseline

This dedicated Flutter profile APK measures real horizontal Mushaf page turns on an Android phone. No host computer, ADB, or Flutter installation on the phone is required.

## Build and install

1. Open the Build Observant APK workflow in GitHub Actions.
2. Select Run workflow and choose branch dev/quran-main-20261230.
3. Wait for the run to finish successfully.
4. Download the Observant-Quran-Horizontal-Baseline-Profile artifact and extract the APK from its ZIP.
5. Install the APK. Its application ID is com.example.observant.quranbaseline, so it can coexist with the production app.

## Run on the phone

1. Launch Observant Quran Baseline and wait for startup and Quran resources to finish loading.
2. Open the Quran tab, select horizontal Mushaf mode in the normal settings, and open a Mushaf page.
3. The measurement panel appears at the upper-left of the horizontal reader only (never over the app's section navigation). Expand it and enter the phone model.
4. Start measurement only after the horizontal page view is visible.
5. Turn six pages forward, then six pages backward. Keep the app in the foreground and do not open menus or switch apps during the measured turns.
6. Stop and save. A run is accepted only after at least 12 page-change events.
7. Perform three runs on the same phone. Fully close and relaunch the benchmark app between runs; do not clear its storage.
8. Share JSONL from the measurement panel and attach it to the conversation.

## Recorded data (schema version 2)

The JSONL record retains the summary fields from version 1 and adds correlated diagnostic detail:

- **Raw frame samples**: one record per Flutter `FrameTiming` sample, with frame index, last visible page observed by the callback, callback elapsed time, vsync overhead, UI build duration, raster duration, total span, engine phase timestamps (vsync/build/raster start and finish), and separate 60/120 Hz build/raster/total budget flags. The summary percentiles remain available.
- **Nested operation trace**: `trace_events` contains operation start/end records and phase spans. Each operation has an ID; child spans carry `operation_id`, and nested operations carry `parent_id`. This links the visible page preparation to SQLite, layout loading, and lower-level work.
- **Page/layout loading**: memory cache hit/miss, shared in-flight wait and source, database hash, manifest directory/existence/read/validation, local page read and hit/miss, JSON validation, spec materialization, ayah lookup, boundary validation, remote HTTP wait/status/body size, and atomic write sub-steps (parent directory, temp write+flush, target stat/delete, rename, cleanup).
- **SQLite internals**: page-cache hit/miss, riwayah activation check, bundled/installed database file preparation, SQLite open wall time, SQL page-query wall time and returned row count, row-to-`AyahItem` mapping elapsed time, and cache insertion.
- **Layout construction**: ayah word-index construction, line/token materialization, canvas-item assembly, plus line, token, ayah, spec, and canvas-item counts.
- **Widget preparation**: page canvas cache hit/miss/in-flight join, page structure indexing, and synchronous widget-list construction time.
- **Horizontal typography policy**: `horizontal_typography_policy` spans record the shared design font size, page-wide viewport scale, resulting effective font size, canvas dimensions, and line content width. There is deliberately no per-token `TextPainter.layout` sizing pass or page-specific font-size calculation anymore. The legacy `render_metrics_by_page` and text-measurement counters remain schema-compatible but are expected to be empty for the horizontal reader.
- **Operation outcome**: successful/error outcome and error type where the traced operation throws. Status codes and cache outcomes are recorded as events rather than inferred later.
- **Environment**: OS/runtime, display geometry, device-pixel ratio, refresh rate, user-entered phone model, build SHA, and elapsed duration.

### Horizontal typography contract

Every horizontal Mushaf page uses the same 12-unit design font size and the same 327-unit usable verse-line width. The 345x550 design canvas is uniformly scaled to the current viewport, so the rendered size adapts to the phone while remaining identical across pages during that session. Ordinary verse lines are distributed across the full usable line width. Historical centered exceptions are preserved: all verse lines on Mushaf pages 1 and 2, plus the final line (and the penultimate line when it also has at most seven words) on the end page of short surahs 78–114, provided the final line itself has at most seven words. Ayah markers retain their deliberate 1.16 emphasis scale.

The baseline report's sampled minimum (12.43 design units) informed the conservative 12-unit choice; it is not an exhaustive proof across all 604 pages and all riwayah fonts. Inspect long lines on the target device before accepting the typography visually.

### How to interpret durations

- `async_wall_wait` is wall-clock time across an asynchronous operation. It includes I/O/network wait and scheduler delay; it is **not CPU time**.
- `sync_ui_isolate_elapsed` is elapsed time spent in synchronous Dart/UI-isolate code. It is a useful approximation of work on that isolate, but is not a hardware CPU sample.
- `async_wait_for_shared_request` isolates time spent waiting for another in-flight page request.
- Nested spans overlap. Do not add a parent duration to its child durations; compare their intervals and use the child spans to explain the parent.
- Frame build and raster durations are engine timing signals. They do not by themselves identify a GPU driver, shader, garbage-collection, or OS scheduling cause.

The trace is bounded to 20,000 events per run to avoid unbounded diagnostic memory growth.

The report is stored in the benchmark app's private documents file quran_horizontal_baseline.jsonl. It does not read or write the production app's user data. The benchmark build uses the same Quran screen, bundled database, font, layout service, page cache, and horizontal scroll physics as the application.

Run all three measurements on the same phone, same display refresh setting, same font scale, same riwayah, and same power mode. Keep the phone cool and screen awake. Record the active riwayah in the message accompanying the report if it is not Hafs.

Preparation samples are emitted only when a page misses the in-memory canvas cache and must be prepared. The report therefore captures real UI frame timings plus naturally occurring cache-miss preparation timings; it is not a standalone cold-database benchmark.

The overlay is compiled only when OBSERVANT_ENABLE_QURAN_HORIZONTAL_BENCHMARK=true; ordinary builds do not show it.

For a useful comparison, keep the same riwayah, display refresh rate, font scale, power mode, and network conditions across all three runs. The first run after installation may include cold filesystem/cache work and package downloads; record it, but use the later runs to judge the warmed local path. Do not clear application data between runs.

The trace can show where measured wall time is spent and which work overlaps, but it cannot reliably attribute time to CPU scheduling, garbage collection, GPU driver internals, or kernel filesystem internals. Those require a platform profiler/Perfetto or a Flutter DevTools timeline capture.
