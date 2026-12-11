# Phase 10 — Final validation, quality and cleanup

**Repository:** `fayezmohammad29643-hash/r_7f3a91c6d2e84b50`  
**Validation branch:** `ci/phase-8-validation-20261211`  
**Architecture under test:** Markdown is the only current note-body source of truth.

## Scope and execution approach

Phase 10 verifies the completed Markdown-first implementation rather than adding another document model. The validation joins the real Flutter editor to a temporary SQLite database, the real notes repository, attachment storage, derived indexes, revisions and the Observant bundle transfer service. Existing focused tests remain in place; the new end-to-end journey supplements them rather than replacing them.

The Phase 9 pull request already exists on the requested validation branch. The branch name prescribed in the original plan (`feature/observant-phase-0-diagnostics-copy`) is not present in the repository, so this work continues on the existing Phase 9 PR branch instead of creating a competing branch or PR.

## Phase 10 acceptance matrix

| Plan item | Validation evidence |
|---|---|
| **10.1 Database** | `notes_schema_migration_test.dart` covers the v14-to-Markdown migration and a fresh schema; `notes_schema_v15_migration_test.dart` covers the v15-to-v16 derived-index upgrade; repository tests cover create/read/save, optimistic version conflicts, Metadata-only writes, revision restore and attachment rows; the new end-to-end test checks final SQLite columns, foreign keys and deleted derived projections. |
| **10.2 Markdown engine** | `note_markdown_engine_test.dart` and `note_markdown_engine_regression_test.dart` cover CommonMark/GFM and Observant syntax, source preservation, malformed input, anchors, links, tags and safety handling. The editor journey includes Arabic/English mixed text, emoji, checklist, callout, table and typed references. |
| **10.3 Editor** | `note_markdown_editor_screen_test.dart` covers source editing, formatting, find/replace, Undo/Redo, preview, RTL, list continuation, media insertion, revision history, lifecycle flush and failed-save retention. The new test drives the actual Markdown editor widget against a real SQLite-backed repository and verifies the persisted row and preview surface. |
| **10.4 Data-loss and concurrency** | `note_markdown_autosave_coordinator_test.dart` covers debounce, maximum wait, edits during an in-flight write and retry; repository tests reject stale versions and keep failed writes from replacing newer content; the editor suite covers lifecycle flush and failed save; the new journey changes Metadata while the editor buffer is dirty and verifies that the eventual content save preserves it. |
| **10.5 Rebuildability** | FTS and reference-index suites cover stale versions and deterministic rebuild behavior. The new journey deletes the disposable FTS/reference/state rows, rebuilds all note indexes twice, and checks that Markdown and `content_version` remain unchanged and the resulting search/reference projections are equivalent. |
| **10.6 Attachments** | Resolver and cleanup suites cover wrong owners, invalid/missing files, unsafe paths, symlinks, current/revision retention, orphan cleanup and retry. Transfer tests cover archive validation, re-binding and rollback. The new journey stores a test PDF through the editor picker flow, resolves it from its stable URI, and round-trips its bytes through an Observant bundle. |
| **10.7 Performance** | `notes_performance_benchmark_test.dart` profiles a 64-note / 6,144-paragraph Markdown dataset, six incremental writes, FTS queries, batched previews, collection windows and process RSS. Runner measurements are reported as trend data, not as device performance guarantees. |
| **10.8 Flutter and platform build** | The notes validation workflow runs formatting checks, whole-app `flutter analyze` and the complete `flutter test` suite. The Android release workflow is extended to run on relevant pull requests and build the configured 32-bit ARM release APK. Telegram distribution is explicitly skipped for pull-request builds. |
| **10.9 SQLite source-of-truth audit** | Fresh-schema, migration and end-to-end checks assert `note_pages.content_md`, `note_revisions.content_md`, Markdown template content, no `note_blocks`, no `blocks_json`, no attachment `block_id`, and a clean `PRAGMA foreign_key_check`. |
| **10.10 Code and dependency cleanup** | `tool/audit_markdown_legacy_references.sh` classifies every remaining legacy identifier as migration-only, historical, test-only or CI guard and fails on unknown operational references. The validation workflow also checks that Quill packages are absent from the resolved dependency graph and runs whole-app static analysis. |

## Automated user journey added for Phase 10

`test/features/notes/markdown_first_end_to_end_test.dart` performs one connected journey using the production editor, repository and local services:

1. Creates a clean notes database and a target/source note.
2. Edits Markdown through the visible editor widget and waits for the exact source to reach SQLite.
3. Updates title/summary while the editor buffer is dirty and proves the content save does not overwrite Metadata.
4. Rebuilds and verifies the FTS/reference projections, search result and backlink.
5. Switches to preview and verifies the preview surface is present.
6. Restores a prior Markdown revision and verifies Metadata remains unchanged.
7. Reopens the editor, inserts a PDF through the injected picker, and resolves the stored URI through the page-owned attachment resolver.
8. Creates a Markdown template, exports/imports an Observant bundle and verifies the remapped attachment URI and binary bytes.
9. Deletes the linked target, confirms the original Markdown link remains in the source and is now reported as broken.
10. Deletes disposable indexes, rebuilds them twice, and verifies source content/version and index results.
11. Checks the final table/column contract and foreign-key integrity.

The test uses stable widget keys/tooltips already exposed by the editor and asserts persisted and user-visible outcomes. It complements the existing repository-level and editor-widget suites.

## Execution evidence

**Validated source commit:** `35dd4665e849ec9d4338c047a64e9fa538370d6e`  
**Branch:** `ci/phase-8-validation-20261211`

| Check | Result | Evidence |
|---|---|---|
| Formatting | **Passed** | Notes validation run #54 — `Verify changed Dart formatting`. |
| `flutter analyze` | **Passed** — no issues found | Notes validation run #54 — whole-application analyzer completed successfully. |
| Complete `flutter test` suite | **Passed — 294 tests, 0 failures** | Notes validation run #54 — `All tests passed!`; the Android workflow repeated the analyzer and full test suite successfully. |
| Markdown migration audit and Quill dependency guard | **Passed** | Notes validation run #54 — legacy-reference audit and resolved dependency graph check both succeeded. |
| Android 32-bit ARM release build | **Passed** | APK workflow run #31 — quality gate, Gradle release build and APK preparation succeeded. |
| APK artifact upload | **Passed** | Artifact `Observant-Release-32bit`, 24,332,649 bytes; SHA-256 `b2fa7aa2bcd8eb9f6f74f44c78871cfaced4959aafb147082962e283a5ea3a3a`. |
| Performance benchmark | **Passed** | Notes validation run #54 — benchmark completed and emitted the measurements below. |

Run links:
- [Notes validation #54](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/48891746591)
- [Android APK build #31](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/48891746750)
- [Download Observant-Release-32bit artifact](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/48891746750/artifacts/16578978002)

### Performance baseline from GitHub Actions

The benchmark used 64 notes with 96 paragraphs each (6,144 paragraphs total). These are CI-run measurements for trend tracking, not device-level service guarantees.

| Measurement | Result |
|---|---:|
| Dataset seed | 461.021 ms |
| Incremental Markdown write p50 / p95 | 34.470 ms / 1,510.874 ms |
| FTS search p50 / p95 | 116.207 ms / 134.304 ms |
| Batched preview | 97.169 ms |
| Collection window p50 / p95 | 36.489 ms / 39.329 ms |
| Process RSS before seed | 168,189,952 bytes |
| Process RSS after seed | 175,935,488 bytes |
| Process RSS after measurements | 200,675,328 bytes |
| RSS increase from pre-seed to end | 32,485,376 bytes |
| SQLite row changes for six incremental writes | 263 |

The write p95 is materially higher than its p50; keep it as an observed tail-latency baseline rather than hiding it in an average. No regression threshold was inferred from this single CI runner sample.

The APK workflow also completed its release build and uploaded the 32-bit ARM artifact. Telegram delivery was skipped as designed for a pull-request event.

## Verification boundary

GitHub Actions can execute Flutter widget tests, SQLite/FFI integration tests, static analysis and the Android APK build. It does not prove behavior on a physical Android device. The following remain a manual release check on a representative device: native Arabic/RTL IME behavior and cursor/selection handling, system clipboard and share-sheet behavior, background/termination under real OS pressure, hardware-keyboard interactions, TalkBack accessibility and visual layout at supported screen densities. No physical-device or emulator run is claimed by this report.

Supabase note synchronization remains out of scope and was not re-enabled or modified by Phase 10.
