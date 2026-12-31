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

## Recorded data

- Flutter FrameTiming build, raster, and total frame span; p50/p95/p99, min/max, and counts above 16.67 ms (60 Hz) and 8.33 ms (120 Hz).
- Actual horizontal Mushaf page-change sequence and elapsed timestamps.
- Per-page preparation timings for SQLite ayah retrieval, layout canvas preparation, and total preparation.
- OS/runtime, display geometry, device-pixel ratio, refresh rate, user-entered phone model, build SHA, and elapsed duration.

The report is stored in the benchmark app's private documents file quran_horizontal_baseline.jsonl. It does not read or write the production app's user data. The benchmark build uses the same Quran screen, bundled database, font, layout service, page cache, and horizontal scroll physics as the application.

Run all three measurements on the same phone, same display refresh setting, same font scale, same riwayah, and same power mode. Keep the phone cool and screen awake. Record the active riwayah in the message accompanying the report if it is not Hafs.

Preparation samples are emitted only when a page misses the in-memory canvas cache and must be prepared. The report therefore captures real UI frame timings plus naturally occurring cache-miss preparation timings; it is not a standalone cold-database benchmark.

The overlay is compiled only when OBSERVANT_ENABLE_QURAN_HORIZONTAL_BENCHMARK=true; ordinary builds do not show it.
