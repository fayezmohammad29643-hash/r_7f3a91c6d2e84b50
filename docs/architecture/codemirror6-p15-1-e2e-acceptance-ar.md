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
