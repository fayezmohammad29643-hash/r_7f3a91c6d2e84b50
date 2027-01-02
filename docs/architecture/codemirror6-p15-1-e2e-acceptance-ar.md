# P15.1 — End-to-End Acceptance

**Status:** implementation in progress; device acceptance is not yet declared.
**Scope:** P15.1 only. Protocol/data-failure acceptance, performance,
rollout, rollback and legacy removal remain outside this change.

## Automated Android integration suite

File: integration_test/codemirror6_p15_1_acceptance_test.dart

The suite mounts the production NoteMarkdownEditorScreen with a real
WebViewNoteEditorHost, a temporary SQLite file, NotesSchema and
NotesRepository. It does not use FakeNoteEditorHost, a mock repository,
or the isolated P07 renderer-only QA screen.

Run on a connected Android device or emulator with WebView support:

    flutter pub get --enforce-lockfile
    flutter test integration_test/codemirror6_p15_1_acceptance_test.dart -d <android-device-id>

The test target is debug so the Android renderer test hook can request a
renderer termination. Do not run this suite against a release build.

Automated coverage:
- Open the persisted SQLite source in the real Android WebView.
- Apply Arabic/emoji Markdown through a CodeMirror transaction.
- Select a source range and invoke the screen's Bold toolbar.
- Exercise CodeMirror Undo and Redo.
- Use the screen Find/Replace dialog against the live Host.
- Insert Callout, Table, Math and Mermaid into one source document.
- Switch Preview/Edit without disposing the WebView surface.
- Verify autosave by reading the committed source back from SQLite.
- Restore a seeded revision through the actual screen and Repository.
- Exercise lifecycle flush/resume callbacks.
- Terminate and recreate the Android WebView renderer; compare the accepted
  Markdown after recovery.
- Close the route and reopen it through a fresh Host from SQLite.
- Verify a stale editor save cannot overwrite a newer SQLite content_version.

The edit operation uses the public Host transaction contract to deterministically
mutate the real CodeMirror document. It is not physical keyboard typing or IME
acceptance.

## User-reported device smoke check — 2027-01-01

| ID | Scenario | Result | Evidence / limitation |
|---|---|---|---|
| M01 | Install/run the CodeMirror feature-flag QA build and open the editor after the initialized-message contract fix | **PASS — user-reported** | The user confirmed in chat that the editor opened on the phone. This is evidence that the editor startup path now gets past the previously observed initialization handshake failure. The exact device model, Android/WebView versions, APK artifact ID/hash, note-content assertion and a fresh diagnostic log were not supplied here, so they are not claimed. |

M01 is a focused smoke check, not completion of P15.1. It does not establish IME/RTL editing, durable autosave, lifecycle recovery, renderer recovery, route reopen or the full automated Android integration suite. Keep those scenarios NOT RUN until their evidence is recorded.

## Required physical-device checks — separate evidence

Execute on the target Android device and record PASS, FAIL, WAIVED or NOT RUN.
An emulator or CI runner does not establish physical-device acceptance.

| ID | Scenario | Required evidence |
|---|---|---|
| D01 | Type Arabic, English, mixed-direction text and emoji using the actual IME | Screen recording and exact saved Markdown comparison |
| D02 | Arabic IME composition, cursor movement and mid-document insertion | No duplicated/missing characters; composition remains intact |
| D03 | Clipboard copy/paste with mixed RTL/LTR text | Clipboard round-trip and saved-source comparison |
| D04 | Hardware keyboard, selection handles and accessibility traversal | Device/IME/accessibility observations |
| D05 | Open a global search result and jump to a revision-checked source range | Search result, selected source and revision evidence |
| D06 | Resolve an existing page-owned attachment from the editor | Attachment row/file metadata and authorized resolver response |
| D07 | Background/resume with keyboard open and pending edits | Final Snapshot, SQLite content/version and recovery notice |
| D08 | Renderer termination after edits, then reload | Pre-failure accepted Snapshot and byte-for-byte recovered Snapshot |
| D09 | Run Callout, Table, Math and Mermaid separately and together | Source round-trip and readable preview/fallback |
| D10 | Malformed/failed extension renderer while editing ordinary Markdown | Raw Markdown remains editable and saveable |
| D11 | Close immediately after typing, then reopen | SQLite source equals the final accepted source |
| D12 | Restore a revision while another writer updates the page | Conflict is surfaced; newer content_version is never overwritten |

## Evidence rules

- acceptedSnapshot is an in-memory Host mirror, not proof of SQLite commit.
- A successful Repository read after save is the durable persistence assertion.
- Renderer recreation is not proof of process-death RPO.
- Simulated lifecycle callbacks are not a physical background/Force Stop test.
- Fake Host and Node tests are supporting layer tests, not E2E evidence.
- Never classify unexecuted device scenarios as PASS.
- Do not record Markdown body text in diagnostics or CI artifacts.

## Exit criteria

P15.1 remains open until the automated suite passes on Android and all required
physical-device scenarios have recorded outcomes. Any FAIL must be corrected
and rerun; WAIVED requires an explicit owner decision and rationale. P15.2 and
later P15 units must not be inferred complete from this report.


## Device diagnostic investigation — 2027-01-01

Source: owner-provided `notes-debug-20270101_152438.jsonl` (393 records,
Profile mode, Android, approximately 60 Hz). This is diagnostic evidence from
one device session, not a passing acceptance run.

### Findings

- 12 `editor_history_command_failed` warnings were recorded. Every stack
  begins in `WebViewNoteEditorHost._waitForImeEnd` and reports
  `StateError`; failures recur at approximately five-second intervals. This
  is consistent with the Dart-side composition fence remaining active until
  its five-second wait expires.
- The editor route's final `editor_exit_flush_succeeded` event completed in
  652 ms after an authoritative Host Snapshot completed in 173 ms. The log
  therefore proves that this exit flush succeeded; it does not prove that
  every earlier edit had been persisted at the exact moment the user first
  attempted to leave.
- 42 over-budget frame records were retained and reported 185 additional
  suppressed frames (at least 227 over-budget frames observed by the sampler).
  Among the 42 retained samples: mean total span 61.74 ms, median 28.33 ms,
  maximum 537.48 ms; mean Build 13.69 ms (maximum 86.33 ms), mean Raster
  11.79 ms (maximum 96.16 ms), and mean Vsync overhead 35.85 ms (maximum
  408.27 ms). These phase values must be read separately: Vsync overhead is
  not Flutter build or GPU raster work.
- The retained sample bottleneck classifications were 19 pipeline,
  13 Build, 7 Vsync, 2 Raster and 1 mixed. Phase-over-budget flags overlapped:
  14 Build, 3 Raster and 10 Vsync samples. The log does not justify attributing
  all long frame spans to CodeMirror or to Flutter widget rebuilds.
- WebView page-load request took 2,730 ms; total editor load took 3,235 ms.
  Asset verification took 416 ms. These are separate stages and should not be
  added as if they were independent critical-path durations.
- SQLite snapshot persistence events in this session were mostly 108–291 ms.
  No autosave failure event was present in the supplied session.

### Corrective implementation — 2027-01-01

The owner supplied a second device log, `notes-debug-20270101_185032.jsonl`.
It contained 3,135 valid JSONL records across two editor sessions. The editor
was in CodeMirror mode. Undo/Redo completed, but every history command requested
an IME blur even when no composition was active; the user independently
reported the keyboard visibly hiding and reopening for each command.

The corrective implementation on the PR branch now:

- Preserves the WebView/CodeMirror input focus for normal Undo/Redo. It no
  longer blurs the editor or hides Android's keyboard unless an IME composition
  is actually active.
- Keeps the composition-safe path fail-closed: when composition is active, it
  requests composition end, waits for the revision fence/snapshot to settle,
  executes history, and restores native focus only for that interrupted
  composition path.
- Prevents toolbar IconButtons from taking focus away from the editor, so a
  normal toolbar history tap does not trigger a native text-client transition.
- Keeps every history operation in the existing FIFO. It records queue wait
  in milliseconds and microseconds, queue depth at enqueue/start, command
  duration, and whether focus restoration was required. No history commands
  are coalesced or dropped.
- Separates repository/document data loading from actual CodeMirror readiness.
  WebView page-bridge readiness and the editor initialization handshake now
  have distinct events and timings, including total time from page start to
  the accepted initialized message.
- Adds a safe `surface_family` dimension to frame diagnostics. The route family
  remains available, but frames can now be attributed to the actual Markdown
  editor surface rather than only the parent category route.
- Extends the diagnostic metadata allowlist for the new high-resolution timings
  and adds regression tests for inactive-composition history and diagnostics
  privacy/attribution.

The fix is automated-testable, but the absence of keyboard hide/show must still
be confirmed on a physical Android device. The device log that motivated the
change remains the before-fix baseline; no post-fix device log is claimed yet.
P15.1 remains open until the rebuilt QA APK passes the physical IME/Undo/Redo
and route-exit checks plus the Android integration acceptance suite.


## Diagnostic follow-up — 2027-01-02

Source: owner-provided `notes-debug-20270102_082534.jsonl` (2,330 valid
JSONL records, Android Profile mode, approximately 60 Hz, two editor sessions).
This is a diagnostic sample, not a physical-device acceptance declaration.

### Findings from this capture

- JSONL integrity passed: no malformed records, sequence 1–2,330 was contiguous,
  and the monotonic clock did not regress.
- The primary editor session delivered 184 document changes and recorded 184
  matching ACK events for revisions 1–184. No Outbox overflow, ACK rejection,
  resync, or diagnostic error event was present.
- The capture predates the ACK metadata allowlist correction. ACK records
  contained only `revision`; the new queue/latency values were dropped by
  `NoteLogService`. Therefore the reconstructed change-to-ACK timing is not
  a substitute for `last_ack_latency_ms` or the JavaScript Outbox counters.
- All 46 Markdown snapshot persistence spans succeeded. Median duration was
  146 ms, P95 270 ms, and maximum 292 ms. The second editor session reopened
  the saved note with `has_page=true` and 196 source characters.
- Undo and Redo completed 81 of 81 started commands (40 Undo, 41 Redo).
  One Undo took 603 ms while composition was active. The composition remained
  active for 60.291 seconds; the explicit end-composition wait then settled in
  404 ms. This is a long-lived IME composition to reproduce on the target
  keyboard, not evidence by itself of a failed save or a failed history command.
- The frame sampler retained 142 slow-frame records and reported 631
  suppressed frames (at least 773 over-budget frames observed). Retained-frame
  P95 total span was 93.542 ms and maximum was 469.787 ms. The longest samples
  included both high VSync overhead and high Raster time; do not attribute
  VSync overhead to Flutter Build or GPU Raster work.

### Diagnostic implementation added on the PR branch

- The metadata allowlist now admits the exact numeric and boolean ACK/Outbox
  fields emitted by the Host, and `reason` accepts only enumerated Outbox
  reason values. Unknown metadata and arbitrary reason strings remain rejected.
- JSONL regression coverage verifies ACK/Overflow round-trip fields, rejected
  private strings, and continued exclusion of note body/Markdown payloads.
- Markdown save now emits correlated spans for initialization wait,
  attachment preflight, SQL transaction, reference-index rebuild, and
  attachment reconciliation. The parent save trace links each stage through
  `parent_trace_id`.
- Repository initialization reports whether maintenance ran. When it does,
  search-index rebuild, reference-index rebuild, and attachment-cleanup queue
  recovery each have their own child span. This permits comparison of saves
  whose initialization included maintenance against saves that did not.
- Slow-frame sampling retains maxima for total/Build/Raster/VSync durations
  and counts by bottleneck among suppressed frames. A final summary is flushed
  at session end so the last suppressed sample group is not silently lost.

### Required post-build device retest

1. Open a Markdown note and type continuously for at least 90 seconds using
   the actual Android IME. Mix Arabic, English, emoji, punctuation, cursor
   movement, and mid-document insertion. Export the log after the session ends.
2. Start a real IME pre-edit/composition, then invoke Undo once. Confirm the
   composition-end request, revision-fence settlement, command completion,
   and final saved source. Record the observed composition duration and
   whether the keyboard visibly hides or reopens.
3. Repeat Undo/Redo with composition inactive. The keyboard must remain
   visible and focused; normal history commands should not request IME blur.
4. During the same long session, observe frame jank and export diagnostics.
   Inspect `frame_over_budget` plus
   `frame_over_budget_suppressed_summary`: compare Build, Raster and VSync
   maxima and bottleneck counts separately.
5. Exit the note, wait for Saved, reopen it, and compare the final Markdown
   source exactly. Ensure the final exported log contains the save-stage spans
   and, when applicable, the nested maintenance spans.

A physical device is required for Gboard/OEM IME behavior and real frame
presentation. CI tests validate the deterministic Host and logging contracts;
they do not prove keyboard behavior, dropped visual frames, or device-specific
VSync/Raster causality.
