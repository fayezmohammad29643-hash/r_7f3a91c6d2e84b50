# Notes editor diagnostics — Phase 0

> **Historical phase record — superseded where it describes the retired Quill/NoteBlock implementation.** This document is retained for audit context, not as the current architecture or an active implementation requirement. The current contract is [Observant Markdown Specification](notes-markdown-specification.md); see [the Markdown-first architecture](architecture/observant-notes-markdown-first.md) for the final system.


## Purpose

This phase establishes an observable baseline before changing the editor's rendering or block-editing architecture. It records how an editing session starts, how the existing note and recovery journal are loaded, what logical editor operations occur, and how the session exits.

Diagnostics are local to the device. They are not uploaded or sent to a telemetry service.

## Enable detailed tracing

Open **Notes → Diagnostics**, then enable **Detailed interaction tracing**. The preference is persisted locally and survives an app restart. In debug builds it is enabled by default; in release builds, errors and warnings remain enabled while high-volume interaction events are opt-in.

Use the session filter to isolate the session before closing the note from the session after reopening it. Use the operation-trace chips to display correlated events in causal order (oldest first), including parent/child trace links. Export the JSONL file from the same screen when sharing a reproduction.

## Where the records live

- Events: application-support directory / `notes/logs/notes-debug.jsonl`
- Per-install pseudonym salt: `notes/logs/.notes-trace-salt`
- Detailed-tracing preference: `notes/logs/.notes-trace-settings.json`

The exported file contains sanitized event records only; the salt and preference file are not included.

## Event coverage

| Area | Recorded information |
| --- | --- |
| Session lifecycle | Session start/end, route family, prior session without a durable exit marker, session duration |
| Open and reload | Repository initialization, journal replay outcome, page lookup, block and attachment counts, attachment reconciliation, media-store warm-up |
| Editor input | Quill document transaction source and operation counts, document length, caret/selection offsets, focus changes, pointer down/up/cancel |
| Formatting and embeds | Toolbar action, rich-source edit start/change/focus loss, callout type/collapse changes, note-link open/create, file/image open, image transform outcome |
| Tables | Table hit testing, row/column/cell selection, focus transitions, keyboard handling, cell text length and caret, table structure actions and pending-edit flush |
| Clipboard | Plain/HTML byte counts, structured parse result, block count, parsing duration, insertion/delegation outcome |
| Saving | Snapshot capture duration and counts, dirty generation, journal write/removal outcome, SQLite persistence duration and outcome, exit checkpoint result |
| Recovery | Number of journals, recovered/discarded/failed pages, cleanup failures, recovery duration |
| Performance and faults | Frames over the timing threshold, framework/async errors, error type and sanitized stack trace |

Events are sequenced and timestamped. Editor transactions and related before/after events share trace identifiers where available. Monotonic time is included for reliable duration ordering within a process.

## Privacy boundary

The log deliberately does not store note body text, titles, summaries, raw Quill Delta, Markdown/LaTeX/Mermaid source, clipboard contents, URLs, filenames, attachment paths, cell values, passwords, tokens, or raw database identifiers. Caller-provided free-form event messages are never persisted; display labels are reconstructed from the controlled event identifier. Legacy JSONL messages are also discarded when read so export cannot reintroduce old free text.

Note and block references are transformed into stable, per-install pseudonyms. Technical metadata is filtered through explicit numeric, boolean, and enum allowlists. Exception messages are omitted because platform exception strings can contain user content or paths; the exception type and sanitized stack are retained.

The logger records semantic document changes rather than raw keyboard character values. Flutter input methods may combine a physical key sequence into one composition/Delta transaction, so the log describes the edit the editor received, not every hardware scan code. High-frequency pointer movement is not recorded point-by-point; gesture starts, outcomes, and relevant selection/hit-test results are recorded instead.

## Retention and performance

- In-memory ring: at most 5,000 entries.
- JSONL file: trimmed to 8 MB.
- Pending disk queue: bounded at 6,000 events; the exact number of dropped pending entries is reported by a later event.
- Disk writes are asynchronous and batched (up to 48 records per batch, on a 250 ms idle interval). UI listener notifications are coalesced with microtasks rather than timers.
- Events emitted before storage initialization remain in the bounded in-memory queue; persistence scheduling begins only after initialization succeeds or an explicit flush is requested.
- Normal typing does not synchronously flush the filesystem. Session boundaries and app lifecycle transitions explicitly flush the event queue.
- A storage failure remains visible in the Diagnostics screen; the in-memory ring remains exportable while the process is alive.

## Verification

The phase adds tests for JSONL persistence/reload, strict metadata filtering, free-text and legacy-message omission, pseudonymous references, session correlation and interrupted-session detection, pre-initialization buffering, persistent tracing preference, batched writes, and autosave journal/SQLite trace order. Repository recovery tests also assert the structured recovery report.

The required device pass is still important: reproduce a normal edit, a table-cell edit, a large paste, closing/reopening a note, and an interrupted/recovered journal while detailed tracing is enabled. Confirm the event sequence and timings on the target Android device before using the records to make performance or data-integrity claims.
