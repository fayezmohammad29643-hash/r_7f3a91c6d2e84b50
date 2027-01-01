# Quran horizontal benchmark: Android Perfetto capture

This diagnostic build adds native Android trace markers to the existing JSONL benchmark. It does not change file loading, caching, page layout, typography, or rendering behavior.

Captured: native async slices for page preparation, canvas layout construction, local file read and open/length/read/decode/close stages; page/request IDs and matching marker cookies; Android device/build metadata, PID, API level and thermal status; Dart-to-Android BOOTTIME clock sync; existing operation spans, file sizes, overlap/wait ownership and FrameTiming; per-page FrameTiming summaries with callback batch size/index.

Native markers require Android 10/API 29+. Older devices still produce JSONL and explicitly report native tracing as unsupported.

## Install
Use the GitHub Actions artifact `Observant-Quran-Horizontal-Baseline-Profile` (package ID `com.example.observant.quranbaseline`). Do not substitute the ordinary release APK.

## Capture
Requirements: Android 10+, USB debugging, `adb`, and the benchmark APK installed.

1. Connect the phone and verify `adb devices`.
2. Start capture before starting the benchmark:
   ```bash
   chmod +x tool/quran_perfetto/capture_android.sh
   DURATION_MS=300000 ./tool/quran_perfetto/capture_android.sh
   ```
   Default is four minutes; valid duration is 1–15 minutes. Set `PACKAGE` if the app ID changes.
3. While capture runs, complete all three benchmark runs: 12 successful page changes per run (six forward/six backward), stop/save, then fully close and relaunch the app between runs. Do not clear app data.
4. The script pulls a `.pftrace` into the current directory. Share it together with `quran_horizontal_baseline.jsonl`.

Avoid screen recording, battery saver, downloads and other heavy workloads. Keep refresh rate and conditions consistent; note unavoidable background activity.

## Inspect
Open the trace in https://ui.perfetto.dev/. Query file markers:
```sql
SELECT ts / 1e6 AS start_ms, dur / 1e6 AS duration_ms, name, track_id
FROM slice
WHERE name GLOB 'quran.local_file_read*' OR name GLOB 'quran.file.*'
   OR name GLOB 'quran.page_change*'
ORDER BY ts;
```
Join slices to thread/process:
```sql
SELECT s.ts / 1e6 AS start_ms, s.dur / 1e6 AS duration_ms,
       s.name AS trace_marker, t.name AS thread_name, p.name AS process_name
FROM slice s
JOIN thread_track tt ON tt.id = s.track_id
JOIN thread t ON t.utid = tt.utid
JOIN process p ON p.upid = t.upid
WHERE s.name GLOB 'quran.file.*'
ORDER BY s.ts;
```
Use JSONL `perfetto.clock_sync_samples` to map Dart elapsed microseconds to Perfetto BOOTTIME nanoseconds. Uncertainty is half the MethodChannel round-trip; native marker timestamps are preferred for exact boundaries.

## Limits
An async marker is a wall interval, not proof of a blocked kernel syscall. Inspect scheduler/disk/page-cache tracks to see whether the thread was running, runnable or sleeping. Frame page labels are the visible-page snapshot when Flutter delivered the timing callback; batch size/index are included, but this is not exact compositor presentation-page identity. Marker channel round-trips are outside each measured file-stage stopwatch. Their overhead is subtracted from the whole-file duration and retained separately as `perfetto_marker_overhead_ms`.
