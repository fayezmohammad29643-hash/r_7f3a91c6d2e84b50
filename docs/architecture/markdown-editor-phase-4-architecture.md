# Markdown Editor — Phase 4 Architecture Audit and Contracts

- **Status:** Package 0.1 architecture audit; implementation contract for Phase 4.
- **Audited branch:** `work/phase-1-markdown-editor-foundation-20261212`
- **Audited code revision:** `cb69d152b81ee168bd6c5f1ea93813c610ab8497` (the branch head inspected for this Package 0.1 completion; the two documentation commits in this update are descendants of that code baseline).
- **Historical Phase 1 audit revision:** `1045f43a9c00964ef057931d6b7481eb07f48bc1` (retained here as the reference used by the Phase 1 implementation-audit document; it is not presented as the current Phase 4 code baseline).
- **Scope:** Read-only inspection of the existing Markdown editor architecture and definition of contracts required before interactive Markdown feature work.
- **Related records:** `markdown-editor-phase-1-baseline.md`, `markdown-editor-phase-1-implementation-audit.md`, `markdown-editor-phase-2-adr.md`, `markdown-editor-phase-3-adr.md`, `markdown-editor-android-ime-device-checklist.md`, and `markdown-editor-phase-4-code-block-audit.md`.
- **Change boundary:** This package documents the current system and future contracts. It does not change application behavior, create an editor, or implement Package 0.2.

> This document distinguishes **implemented and inspected behavior**, **documented decisions**, and **not-yet-established behavior**. A widget that renders a Markdown construct is not evidence that the construct has an interactive source-editing implementation.

## 1. Architecture Overview

### 1.1 Canonical source and ownership

The editor has one canonical in-memory Markdown source and one durable Markdown body:

- In memory, `NoteMarkdownDocumentController` owns the current source through `state.source` / `state.document.source`.
- The same state owns the document revision, source-space selection, IME composing range, AST, decorations, position map, invalidated ranges, parse status, dirty state, transaction metadata, and bounded undo/redo history.
- `NoteMarkdownEngine` parses the source into an ephemeral `NoteMarkdownDocument`. The AST and its references/diagnostics are derived state, not another editable or persisted representation.
- `NoteMarkdownLiveEditor` is the current document-wide Flutter editing surface. Its TextEditingController is an input/display adapter; it is not the owner of the Markdown body.
- `NoteMarkdownRenderer` is a read-only renderer for non-editing views and embedded rich content.
- Durable body content remains `note_pages.content_md`, written through `NotesRepository.saveMarkdownContent`. There is no durable AST, display projection, decoration map, selection, composing range, or editor history.

No Phase 4 feature may introduce a second source of truth, persist an AST or rendered copy, or bypass the document controller's edit/transaction boundary.

### 1.2 Main components and responsibilities

| Component | Current responsibility | Phase 4 constraint |
|---|---|---|
| `NoteMarkdownEngine` | CommonMark/GFM and Observant syntax parsing, source ranges, references, diagnostics, Mermaid diagnostics, and conservative incremental orchestration | Keep semantic parsing authoritative. Do not let feature widgets parse or rewrite Markdown independently. |
| `NoteMarkdownDocument` / `NoteMarkdownNode` | Immutable parse result with typed nodes, source ranges, syntax ranges, transient IDs, attributes, and children | Treat node IDs as revision-local/transient identities with bounded reuse guarantees, not durable identifiers. |
| `NoteMarkdownDocumentController` | Canonical source, revision, selection/composition, transactions, AST/derived state, dirty state, undo/redo | Remains the only in-memory mutation authority. |
| `NoteEditTransaction` | Source-space replacement with mandatory expected revision, origin, selection/composition result, invalidation metadata, and history policy | All interactive edits must be representable as a validated source replacement and must share document history. |
| `NoteMarkdownDecorations` | Derived syntax and preview-style ranges | Decorations are revision-derived presentation metadata, not edit operations. |
| `NoteMarkdownPositionMap` | Immutable source/display UTF-16 mapping with boundary bias and grapheme-safe public boundaries | Never use display offsets as source offsets without the matching map. |
| `NoteMarkdownLivePreviewProjection` | Transient hidden-syntax/display projection, active-node detection, and display-to-source edit conversion | Projection is presentation-only and must match the exact source/document revision. |
| `NoteMarkdownLiveEditor` | One long-lived document-wide TextField, display styling, selection/composition translation, and complete-source callback | Do not add per-element/per-block editing TextFields or replace the live controller/focus node during updates. |
| `NoteMarkdownRenderer` | Read-only rich rendering, including callbacks for navigable references | Do not repurpose the renderer as an editable surface. |
| `NoteMarkdownEditorScreen` | Controller lifecycle, formatting actions, save lifecycle, attachment staging, screen-level navigation and focus | Widgets emit intent/source values; the screen/controller owns mutation and persistence. |
| `NotesRepository` | Durable Markdown persistence, content-version conflict detection, revisions, attachment ownership, search/reference index maintenance | Keep persistence schema and concurrency rules unchanged unless a separately reviewed migration is required. |
| `NoteMarkdownSafety` | Conservative Mermaid source screening for preview | Treat as one defense layer, not a general sanitizer or permission to execute arbitrary diagram content. |

### 1.3 Current end-to-end data flow

```text
Load / Import / Restore
        |
        v
NoteMarkdownEditorScreen
        |
        | reset(source) / applyTextEditingValue(...)
        v
NoteMarkdownDocumentController
        |
        | NoteEditTransaction (expectedRevision required)
        v
NoteMarkdownEngine.parse(...)
        |
        +--> NoteMarkdownDocument / AST
        +--> references and diagnostics
        +--> NoteMarkdownDecorations
        +--> NoteMarkdownPositionMap
        |
        v
NoteMarkdownDocumentState (new revision)
        |
        +--> NoteMarkdownLiveEditor
        |       |
        |       +--> transient Live Preview projection
        |       +--> one TextField / one focus node
        |       +--> display edit -> source TextEditingValue callback
        |                              |
        |                              v
        |                     Screen -> controller transaction
        |
        +--> autosave snapshot from state.source
                        |
                        v
             NotesRepository.saveMarkdownContent
                        |
                        v
                note_pages.content_md
```

The parser and derived state are rebuilt before the controller publishes a new state. The Phase 2 engine may take a verified incremental path for eligible edits, but retains full parsing as its authoritative fallback. Do not describe every edit as incremental: the planner, structural checks, global derived work, and full fallback remain part of the actual implementation.

## 2. Existing Components — Verified Findings

### 2.1 Source, AST, source ranges, and node identity

The AST model defines explicit node types for tables, rows/cells, callouts, links, images, code blocks, math, Mermaid, headings, explicit anchors, and other Markdown/Observant constructs. Nodes carry source ranges and may carry syntax ranges and attributes. A document retains the exact source string.

The engine uses the application Markdown parser for semantic behavior and a source-span parser to map semantic nodes to original source offsets. Source mapping is deliberately fail-closed: a semantic node that cannot be aligned to a verified source span produces a `markdown-source-range-unmapped` diagnostic and retains an enclosing range rather than receiving a guessed token or line range.

Node `stableId` values are transient. The Phase 1 audit records bounded edit-aware reuse: nodes whose complete source span survives outside the transaction range may retain identity; nodes overlapping edited source receive new identity. Standalone parses remain deterministic within that parse. Arbitrary multi-region transformations, imports, and whole-document replacement do not promise structural identity continuity. Consumers must re-resolve the current node after a revision; they must not store an old node reference or ID and assume it still denotes the same editable element.

### 2.2 Document controller and transaction behavior

`NoteEditTransaction` currently contains:

- `from` and `to`: UTF-16 source offsets in the pre-edit source.
- `insert`: replacement Markdown source.
- `expectedRevision`: mandatory non-null document revision precondition.
- Optional post-edit selection and composing range.
- `NoteEditOrigin`, invalidated ranges, history policy, and a label.

The controller rejects a stale expected revision before mutating source. It validates source bounds, expands a range to extended-grapheme boundaries, constructs the next source, parses/builds the next derived state, verifies that the state being replaced has not changed during that work, and then publishes the new state. A source change advances revision. Selection/composition-only updates do not advance the source revision.

An empty transaction invalidation list currently means full-document invalidation in the Phase 1 contract. Do not interpret an arbitrary feature-provided subrange as permission to partially parse or render without preserving the engine's own safety checks.

`applyTextEditingValue` converts a complete Flutter editing value into one minimal grapheme-safe source replacement. Intermediate IME composition is grouped against a composition baseline rather than creating one undo entry for every intermediate platform update. Undo/redo restore source, selection, and composition through the controller's transaction path; there is no separate per-widget history stack for the Markdown body.

`reset` is a lifecycle operation for loading/restoring a canonical source. It advances the revision and clears transient undo/redo history; it does not write persistent storage. `markSaved` updates the in-memory save baseline only after persistence succeeds.

### 2.3 Live Preview and position mapping

The current live editor uses one document-wide TextField and one long-lived editing controller/focus node. It receives the canonical source, current document, decorations, selection, and composing range. A projection is only built when the supplied document source equals the widget source and the required derived values exist; otherwise it safely uses the source value.

The projection:

- Determines active formatted nodes from the current source-space selection.
- Keeps syntax visible for the active node and hides eligible syntax for inactive nodes.
- May replace structural list/blockquote markers with same-length display replacements.
- Maps source/display selection and composing ranges.
- Converts a display edit to a source-space editing value, expanding through hidden syntax as needed to avoid orphaning formatting delimiters.

The position map uses UTF-16 code-unit offsets at the Flutter boundary and extended-grapheme snapping for public mapping boundaries. It uses explicit backward/forward boundary bias. Its source, display text, hidden ranges, and replacements form one immutable mapping; a map from another source revision is not interchangeable.

The widget emits a complete source-space `TextEditingValue`; it does not apply a transaction or persist. The owning screen calls `applyTextEditingValue`, which creates the controller transaction.

### 2.4 Renderer behavior is not editability

The read-only renderer currently presents:

- Tables using Flutter `Table` and horizontal scrolling. It calculates a display column count from the widest parsed row and fills missing display cells for layout; this does not normalize or rewrite Markdown source.
- Callouts using styled containers and, for collapsible variants, `ExpansionTile`.
- Code blocks using selectable source text in a styled container.
- Math using `flutter_math_fork`, with source-text fallback on rendering errors.
- Mermaid using `mermaid_flutter` only when `NoteMarkdownSafety.isSafeMermaidSource` accepts the source; rejected source is shown as selectable code text.
- Links through an optional `onOpenReference` callback in `NoteMarkdownView`; callback presence is required for a link to be interactive in that renderer.

These renderer behaviors are read-only. They do not provide table cell editing, callout source editing, math source editing, Mermaid source editing, or code editing. The live editor remains a text field over the source projection.

### 2.5 Links, references, anchors, and navigation

The engine extracts typed references from parsed links/images and explicit Observant constructs. The destination validator recognizes a constrained set of URI forms, including `http`, `https`, `mailto`, `observant-attachment`, and supported `observant:` internal references; malformed percent escapes, invalid authorities, malformed internal identifiers, and unsupported/unsafe destinations are not treated as ordinary openable external links. The exact accepted internal reference types and their validation rules remain owned by `NoteMarkdownEngine._validateDestination` and the reference codec, not by UI widgets.

Explicit block anchors use the Observant source marker grammar `^AnchorId` and the current validator constrains IDs to an ASCII letter followed by letters, digits, or hyphens (up to 64 characters). Duplicate explicit anchors are diagnosed as ambiguous. Local links to explicit anchors use the `#^AnchorId` form; note links may also carry an explicit anchor fragment.

**Not established by the inspected code:** automatic GitHub-style heading slug generation/resolution for ordinary `#heading` fragments. The presence of heading AST nodes does not prove that heading slugs are created, indexed, or navigable. Package 0.1 therefore records explicit anchors as the verified contract and leaves automatic heading-slug behavior as an open product/architecture decision to resolve before implementing link navigation.

The renderer supports `onOpenReference`, but `NoteMarkdownEditorScreen._bodyView` currently creates `NoteMarkdownLiveEditor` and does not pass a navigation callback. The live editor constructor also has no reference-action callback. Consequently, the current rich renderer callback is not evidence that link navigation is wired into the live editing surface. Link integration must define the gesture/selection behavior for the live surface without introducing a second renderer/editor or bypassing the controller.

### 2.6 Persistence, autosave, revisions, and navigation boundaries

The screen captures save snapshots from `_document.state.source`, not from a rendered widget. Autosave persists through `NotesRepository.saveMarkdownContent`. The repository checks the expected `contentVersion` when source changes and writes the new body/version atomically. It captures retained Markdown revisions, validates page-owned managed attachment references/paths, and rebuilds the reference index after saving. Search indexing and reference indexing are derived data, not alternate Markdown body stores.

The screen's `_flush` waits for the autosave coordinator and reports success only when the editor is no longer dirty. Closing the screen keeps it open if the latest changes cannot be saved. Revision restore reloads the repository's canonical source and calls controller `reset`, clearing the in-memory edit history for the restored document.

This is the persistence boundary that Phase 4 interactive edits must preserve. A feature must not write directly to SQLite, mark the document saved before repository success, silently discard a content-version conflict, or save a rendered/normalized representation instead of the canonical Markdown string.

## 3. Missing Components and Phase 4 Gaps

The following are gaps between the current foundation and the Phase 4 goal; they are not claims that the underlying Markdown syntax cannot currently be parsed or displayed.

| Area | Existing foundation | Missing capability / contract to implement |
|---|---|---|
| Shared interactive core | Controller, transaction, revision, AST ranges, and position map exist | One shared revision-bound interactive element/session/result/error abstraction; current-node re-resolution; source-range/type validation; common transaction application and selection restoration |
| Tables | Table/row/cell AST and read-only table renderer exist | Editable cell interaction, source-cell mapping, row/column operations, safe serialization, malformed-row policy, selection and undo/redo integration |
| Links | Link AST, typed reference extraction, destination validation, renderer callback exist | Live-editor reference activation/navigation wiring, explicit policy for external/internal/attachment links, stale-reference handling, and source editing affordances if link properties are editable |
| Callouts | Callout AST and read-only styled/collapsible renderer exist | Source-backed editing of callout type/title/body and structural delimiters; safe handling of malformed/unknown callout forms |
| Math / LaTeX | Math block/inline AST and read-only rendering with fallback exist | Source-range-backed math editing, delimiter preservation, parse/render error handling, and source-based history |
| Mermaid | Mermaid AST, conservative safety predicate, diagnostic, and safe-preview fallback exist | Dedicated source editor and explicit policy for preview/renderer lifecycle, unsafe input, parse failures, and dependency/renderer isolation |
| Code blocks | Code-block AST and selectable read-only rendering exist | Language/fence/source mapping, editable code interaction, fence-preserving serialization, and selection behavior. See the focused [Code Block architecture audit](markdown-editor-phase-4-code-block-audit.md). |
| Cross-element behavior | One document and one transaction/history path exist | Integration tests for overlapping selections, nested structures, adjacent elements, multi-element edits, stale sessions, undo/redo, and save/reopen fidelity |

## 4. Data Flow Contract

### 4.1 Read path

1. The screen loads the page's canonical `contentMd` from the repository.
2. The screen calls `NoteMarkdownDocumentController.reset` with that exact source and an initial source-space selection.
3. The controller builds the AST through `NoteMarkdownEngine`, then derives decorations and the position map for the same source.
4. The screen passes the state source/document/decorations/selection/composition to the live editor.
5. The live editor builds a transient projection only if its document and source match.
6. Read-only renderers may consume the AST for previews outside the editable surface. No renderer output becomes save input.

### 4.2 User edit path

1. A user gesture is resolved against the current interactive element/session, not an AST node captured from an earlier revision.
2. The shared core verifies the session revision against the controller's current revision.
3. It re-resolves the current AST node and verifies its type, source range, and any required source fingerprint/identity preconditions.
4. The feature-specific serializer creates a Markdown replacement for a validated source range. It must not mutate source directly.
5. The core creates one `NoteEditTransaction` with the current `expectedRevision`, correct source range, origin, post-edit selection/composition, invalidation metadata, and history policy.
6. The controller applies the transaction. Stale revision or invalid source range fails before source mutation.
7. The controller publishes the new revision, AST, decorations, position map, and selection state.
8. The live editor receives the new state and synchronizes its existing editing controller; it does not create a replacement editing surface.
9. The screen schedules autosave from the canonical source. Persistence success updates the saved baseline; a repository conflict/failure remains visible and must not be hidden by the interactive widget.

### 4.3 No direct widget source mutation

Feature widgets may collect values and report user intent. They must not call `String.replaceRange` on a shared source buffer and treat that as a committed edit; they must not call repository save methods; and they must not maintain independent Markdown undo stacks. All committed source mutations converge on the shared transaction/controller path.

## 5. Editing Flow Contract

### 5.1 Revision-bound interactive target

Any interactive target/session must capture at least:

- The document revision at the time the target was resolved.
- The target node's transient stable ID (as a hint, not a durable identity).
- The target node type.
- Its source range in the captured revision.
- A source fingerprint or equivalent exact precondition sufficient to detect that the source slice is no longer the same target.
- Any feature-specific addressing information (for example table row/cell coordinates) that can be revalidated against the newly resolved node.

At commit time, revision equality is mandatory. If the revision changed, the implementation must not apply the old range against the new source. It may ask the caller to re-resolve/retry against the latest document when that behavior is safe; it must not silently retarget to another node that happens to share a title, label, or transient ID.

### 5.2 Source range and serialization

- All ranges are half-open UTF-16 source offsets `[start, end)`.
- Bounds must satisfy `0 <= start <= end <= source.length`.
- Any edit boundary that could split an extended grapheme cluster must be snapped/expanded using the established grapheme-safe mapping utilities.
- A feature serializer must preserve all source outside the replacement range exactly.
- The serializer must state whether it replaces the complete element, a cell/body subrange, or only a syntax token; the range must correspond to the same current revision.
- If exact source mapping is unavailable or ambiguous, the operation must fail closed and leave the source unchanged. It must not guess a range from rendered text.
- Markdown escaping, delimiter selection, line endings, whitespace, and malformed-input behavior must be feature-specific and covered by tests. They must not be silently normalized by the shared core.

### 5.3 Transaction application and history

- One user commit produces one document transaction unless a clearly documented composition/grouping rule applies.
- The transaction carries the mandatory current `expectedRevision`.
- Undo/redo uses the controller's existing bounded history; no per-element history or second TextField undo stack.
- A failed/stale transaction must not partially update source, selection, AST, or history.
- A successful transaction must leave the canonical source, AST, decorations, and position map describing the same new revision.
- A feature must not independently increment revision or update the saved-source baseline.

## 6. Transaction Contract

The shared interactive core is an adapter over the existing controller, not a replacement controller.

A successful interactive commit must be equivalent to creating and applying a `NoteEditTransaction` with:

| Field | Required meaning |
|---|---|
| `from`, `to` | Validated half-open source range in the current revision, before replacement |
| `insert` | Exact Markdown source replacement emitted by the feature serializer |
| `expectedRevision` | The current controller revision observed after target re-resolution; never nullable or omitted |
| `origin` | `NoteEditOrigin.interactive` for interactive element edits, unless a more specific existing origin is semantically correct and documented |
| `selectionAfter` | Source-space selection after the replacement; deterministic and grapheme-safe |
| `composingRangeAfter` | Valid source-space composition range or `TextRange.empty`; do not restore stale display-space composition |
| `invalidatedRanges` | Explicit post-edit invalidation ranges only when they are correct for the new source; otherwise leave empty and retain controller's full-document invalidation behavior |
| `addToHistory` | True for a committed user edit; composition grouping remains controlled by the document controller |
| `label` | Optional diagnostic/history description; must not contain note content or secrets |

The core must distinguish at least these outcomes: applied, stale revision, target no longer found/ambiguous, invalid range, unsupported/malformed source, and transaction/application failure. Error results must not expose the note's source text in logs.

## 7. Selection Contract

- Canonical selection and composing ranges are always source-space UTF-16 offsets.
- Display-space offsets are valid only with the exact `NoteMarkdownPositionMap` built for the same document source.
- Selection direction/affinity should be preserved where the feature's replacement semantics allow it.
- After a replacement, selection must point to a meaningful source location in the new revision and be clamped/snapped to valid grapheme boundaries.
- A feature must not restore a saved selection from an earlier revision without mapping or re-resolving it.
- For a collapsed caret, restore to the intended insertion point; for a range selection, document whether the replacement selects inserted content or collapses after it.
- During IME composition, avoid replacing the editing controller or invalidating the active composing region. If an interaction cannot safely coexist with composition, defer it or commit/cancel composition through an explicit, tested policy.
- Tests must include Arabic and mixed RTL/LTR text, combining marks/tashkeel, surrogate pairs, emoji modifiers and ZWJ sequences, reversed selections, and composition ranges around hidden syntax.

## 8. Error Handling Contract

| Condition | Required behavior |
|---|---|
| Revision mismatch | Reject without mutation; report a typed stale-revision result. Never apply the captured source range to the newer source. |
| Node ID no longer present | Re-resolve by validated range/type/fingerprint if and only if revision still matches; otherwise report stale/not found. |
| Source range out of bounds | Reject before creating/applying a transaction. |
| Source slice does not match expected target | Reject as target-changed/ambiguous; do not guess. |
| Parser diagnostic or malformed element | Preserve canonical source; permit only explicitly supported safe operations; show source/fallback rather than destructive normalization. |
| Serializer cannot represent requested change | Return unsupported/validation error; do not partially rewrite. |
| Transaction throws | Keep source and history unchanged; surface a controlled error to the caller. |
| Renderer/parser failure | Keep source; show the established safe source fallback where available. |
| Autosave/content-version conflict | Keep local edits and conflict state visible; do not mark saved or overwrite newer persisted content. |
| Attachment/reference resolution failure | Keep source reference intact; show unresolved/error state; do not open arbitrary paths. |

Diagnostics/logs should use stable error codes and content-free messages. Avoid logging note bodies, link query strings, attachment paths, or arbitrary user-provided diagram/code text.

## 9. Security Requirements

### 9.1 Links and references

- Navigation must use the parsed, validated `NoteMarkdownReference`, not an untrusted string copied from a widget callback.
- External navigation policy must be explicit. The currently inspected parser accepts `http`, `https`, and `mailto` as external reference schemes when their authority/path constraints pass; that does not automatically authorize every action in every surface.
- Reject unsupported schemes, malformed percent escapes, user-info/credential-bearing HTTP(S) URIs, and invalid internal identifiers. Do not broaden allowed schemes without a security review and tests.
- Internal note/attachment references must resolve through repository-owned identifiers and page ownership checks; never interpret an arbitrary URI as a local filesystem path.
- Attachment resolution must continue to use managed-path and page-ownership validation. SVG is not treated as a raster image in the current screen attachment preview path.
- Navigation should not mutate the source. Editing a link destination is a separate transaction with a validated source range.
- Heading slug behavior remains an explicit open decision; do not infer a target from rendered heading text without a deterministic, tested algorithm and collision policy.

### 9.2 Mermaid

- The current safety predicate is a conservative deny-pattern check for interaction/callback/href keywords, URI schemes, src/url forms, include directives, configuration-like syntax, and angle-bracket/HTML-like content.
- Unsafe or ambiguous source is diagnosed and displayed as source text rather than previewed.
- This predicate is not a full Mermaid grammar, a formal sanitizer, or proof that all future Mermaid versions are safe. Keep renderer dependencies constrained and update security tests when dependency behavior changes.
- Interactive editing must never execute user-authored callbacks, fetch remote resources, load external files, or turn Mermaid text into an unrestricted navigation surface.
- Preserve unsafe source exactly; a failed preview must not destroy or auto-correct the Markdown.

### 9.3 Math, code, HTML, and attachments

- Math and code are user-authored source. Rendering/parsing errors must fall back to source and must not trigger evaluation of arbitrary application code.
- Do not broaden raw HTML rendering or permit arbitrary HTML attributes/embedded resources as a side effect of Phase 4.
- Attachment previews must use existing resolver and managed storage boundaries. Do not trust a Markdown URL as a local path.
- Keep error messages and telemetry free of source content and sensitive link parameters.

## 10. Testing Requirements

### 10.1 Shared core tests (Package 0.2)

- Resolve a current target and apply a valid replacement.
- Reject stale revision after a normal edit and after `reset`.
- Reject out-of-range, reversed, stale, and source-fingerprint-mismatched ranges.
- Reject a target whose node type changed or whose identity is ambiguous.
- Verify failure leaves source, revision, selection, AST, and undo/redo depths unchanged.
- Verify successful edits create one history entry and controller undo/redo restores exact source.
- Verify post-edit selection and composing ranges are valid source-space UTF-16/grapheme boundaries.
- Verify no widget or helper mutates source outside the controller transaction path.
- Verify content-free diagnostics/logging.

### 10.2 Feature tests

**Tables**
- Header/body cells, alignments, empty cells, uneven rows, escaped pipes, inline formatting, multiline/unsupported constructs, and malformed table source.
- Edit cell text, add/remove row/column where supported, serialize and parse back.
- Preserve untouched source exactly; undo/redo and save/reopen fidelity.
- Horizontal scrolling and narrow viewport layout must not change source semantics.

**Links**
- Allowed and rejected URI schemes, malformed URI/percent escapes, credential-bearing URLs, internal note links, explicit anchors, attachments, unresolved targets, and duplicate/ambiguous targets.
- Live-editor activation callback wiring, navigation lifecycle, and prevention of accidental navigation during text selection/editing.
- Explicit tests for the chosen heading slug behavior (or tests asserting it is unsupported until implemented).

**Callouts**
- Supported callout types, optional title, body, collapsible state, nested Markdown, malformed opener/closer, unknown type, and source-preserving round trips.
- Editing type/title/body and undo/redo.

**Math**
- Inline and block delimiters, multiline equations, escaped delimiters, empty/malformed source, renderer error fallback, and source-preserving edits.
- Ensure editing a formula does not accidentally consume neighboring text or syntax.

**Mermaid**
- Safe diagrams, each currently blocked pattern family, malformed syntax, empty source, and renderer errors.
- Assert unsafe source remains visible and is never sent to the preview renderer.
- Re-test security behavior when the Mermaid package version changes.

**Code blocks**
- Backtick and tilde fences, fence lengths, language info strings, embedded fence-like content, empty blocks, multiline content, and malformed/unclosed fences.
- Preserve code bytes/source and avoid Markdown auto-indent/formatting changes inside code where inappropriate.

### 10.3 Cross-element and regression tests

- Nested and adjacent interactive elements; edits at boundaries and in repeated/identical siblings.
- Stale session after any document edit, undo, redo, import, restore, or replacement.
- Multi-element selection and edits spanning multiple source ranges.
- Arabic, mixed direction, diacritics, combining sequences, emoji/ZWJ, paste, and IME composition.
- Parent echo does not replay a local edit or replace the long-lived controller/focus node.
- Source/AST/decorations/position map all correspond to one revision.
- Autosave success, retry, failure, content-version conflict, attachment cleanup, and saved/reopened exact Markdown.
- Full parser versus incremental parser differential behavior remains green for every edit shape introduced by Phase 4.

### 10.4 Existing test locations verified during this audit

- `test/features/notes/markdown/note_markdown_engine_test.dart`
- `test/features/notes/markdown/editor/note_markdown_document_controller_test.dart`
- `test/features/notes/markdown/editor/note_markdown_live_editor_test.dart`
- `test/features/notes/markdown/editor/note_markdown_live_editor_ime_test.dart`
- `test/features/notes/markdown/editor/note_markdown_live_preview_projection_test.dart`
- `test/features/notes/markdown/note_markdown_view_test.dart`
- `test/features/notes/note_markdown_editor_screen_test.dart`
- `test/features/notes/note_markdown_live_editor_integration_test.dart`
- `test/features/notes/markdown_first_end_to_end_test.dart`

The Phase 1 audit also records focused coverage for live-editor parent echoes, external source replacement, selection movement between blocks, IME composition offset translation, autosave/conflicts, and Arabic direction. The paths above were confirmed from the branch's change inventory; inspect the exact test bodies before extending a particular scenario.

## 11. Expected Files to Change by Phase 4 Responsibility

These are **planning paths**, not a claim that the files already exist. Before each implementation package, inspect the branch and reuse or extend an existing abstraction where appropriate. Avoid creating parallel APIs merely to match these suggested names.

### 11.1 Shared infrastructure (Package 0.2)

Likely new area, only if no equivalent is found:

```text
lib/features/notes/markdown/interactive/
  core/
    note_markdown_interactive_element.dart
    note_markdown_interactive_session.dart
    note_markdown_interactive_edit_result.dart
    note_markdown_interactive_error.dart
    note_markdown_interactive_helpers.dart
```

Expected existing files to inspect/possibly extend:

- `lib/features/notes/markdown/editor/note_markdown_document_controller.dart`
- `lib/features/notes/markdown/note_markdown_ast.dart`
- `lib/features/notes/markdown/editor/note_markdown_position_map.dart`
- `lib/features/notes/markdown/editor/note_markdown_decorations.dart`
- `lib/features/notes/widgets/note_markdown_live_editor.dart`
- Tests under `test/features/notes/markdown/` and the owning widget/screen test locations.

Do not modify controller transaction semantics without adding focused stale-revision, history, selection, and failure-atomicity tests.

### 11.2 Tables (Packages 1.1–1.3)

Likely areas:

- AST/source mapping and table-specific helpers in `lib/features/notes/markdown/note_markdown_engine.dart` and `note_markdown_ast.dart`.
- Table interaction widget(s) under `lib/features/notes/markdown/interactive/table/` or the existing notes widget structure, after inspecting conventions.
- Renderer integration in `lib/features/notes/markdown/note_markdown_renderer.dart` only where read-only rendering needs a deliberate interaction affordance; do not turn it into the editing model.
- Shared transaction/selection handling through Package 0.2.
- Parser, serializer, widget, transaction/history, and screen integration tests.

### 11.3 Links and navigation (Packages 2.1–2.2)

Likely areas:

- Destination/reference parsing and validation in `lib/features/notes/markdown/note_markdown_engine.dart`.
- Existing codec `lib/features/notes/services/note_link_reference_codec.dart`.
- Reference/navigation adapter in the notes presentation layer, with integration into `lib/features/notes/screens/note_markdown_editor_screen.dart` and/or `lib/features/notes/widgets/note_markdown_live_editor.dart`.
- Renderer callback contract in `lib/features/notes/markdown/note_markdown_renderer.dart`, if shared behavior is appropriate.
- Tests for parser policy, live editor gestures, navigation, unresolved references, and security.

The current screen's `_bodyView` does not pass `onOpenReference` to the live editor; the current live editor has no such parameter. Resolve this integration gap deliberately rather than assuming it is already wired.

### 11.4 Callouts (Packages 3.1–3.2)

Likely areas:

- Callout parsing/source spans in `lib/features/notes/markdown/note_markdown_engine.dart` and `note_markdown_ast.dart`.
- Source-backed editor UI under the interactive feature area.
- Read-only callout presentation in `lib/features/notes/markdown/note_markdown_renderer.dart` remains distinct.
- Shared transaction/selection path and tests for nested/malformed callouts and exact serialization.

### 11.5 Math / LaTeX (Packages 4.1–4.2)

Likely areas:

- Math source ranges and parsing in `lib/features/notes/markdown/note_markdown_engine.dart` / `note_markdown_ast.dart`.
- Dedicated math source-editing UI under the interactive feature area.
- Renderer fallback in `lib/features/notes/markdown/note_markdown_renderer.dart`.
- Shared transaction path and parser/serializer/selection tests.

### 11.6 Mermaid (Packages 5.1–5.3)

Likely areas:

- `lib/features/notes/markdown/note_markdown_safety.dart`
- Mermaid diagnostics and parsing in `lib/features/notes/markdown/note_markdown_engine.dart`
- Mermaid preview in `lib/features/notes/markdown/note_markdown_renderer.dart`
- Dedicated source editor under the interactive feature area.
- Security tests covering every denied syntax family and renderer fallback.

Any change to the safety predicate or Mermaid dependency requires explicit security regression coverage; do not weaken the current fail-closed behavior for convenience.

### 11.7 Code blocks (Packages 6.1–6.2)

Likely areas:

- Fence/source mapping in `lib/features/notes/markdown/note_markdown_engine.dart` and `note_markdown_ast.dart`.
- Code editing UI under the interactive feature area.
- Existing selectable code presentation in `lib/features/notes/markdown/note_markdown_renderer.dart`.
- Shared transaction path and tests for fence preservation, language metadata, and multiline content.

### 11.8 Cross-element integration and release validation (Packages 7.1–7.2)

Likely areas:

- Integration at `lib/features/notes/widgets/note_markdown_live_editor.dart` and `lib/features/notes/screens/note_markdown_editor_screen.dart`.
- Existing document/controller, engine, persistence, and reference-index paths only where a demonstrated integration requirement exists.
- End-to-end tests for all elements sharing one source, revision, selection, history, autosave, and save/reopen contract.
- Existing CI workflow and device checklist; do not claim physical-device IME acceptance from widget tests or CI.

## 12. Implementation Order and Dependency Gates

The order below is the intended dependency graph, not permission to start all packages concurrently:

| Package | Deliverable | Must depend on |
|---|---|---|
| 0.1 | This architecture audit and contracts | Existing branch inspection |
| 0.2 | Shared revision-bound interactive infrastructure | 0.1 accepted |
| 1.1 | Table AST/source mapping | 0.1 |
| 1.2 | Editable table UI | 0.2 and 1.1 |
| 1.3 | Table serialization and undo/redo | 1.1 and 1.2 |
| 2.1 | Link resolution/navigation contract | 0.1 |
| 2.2 | Link integration | 0.2 and 2.1 |
| 3.1 | Callout source editing | 0.1 and 0.2 |
| 3.2 | Callout UI | 3.1 |
| 4.1 | Math source editing | 0.1 and 0.2 |
| 4.2 | Math UI | 4.1 |
| 5.1 | Mermaid security contract | 0.1 |
| 5.2 | Mermaid editor | 0.2 and 5.1 |
| 5.3 | Mermaid integration | 5.2 |
| 6.1 | Code source mapping | 0.1 and 0.2 |
| 6.2 | Code editing UI | 6.1 |
| 7.1 | Cross-element integration | All feature responsibilities |
| 7.2 | Release validation | 7.1 |

Parser/engine/controller changes are shared critical paths. Parallel work must not create competing modifications to those files without an explicit integration plan and a single owner for reconciliation.

## 13. Out of Scope and Preserved Decisions

- No new Document Controller or alternate canonical source.
- No second Markdown body, schema migration, serialized AST, serialized position map, or persisted editor history.
- No feature-specific undo/redo stacks.
- No direct source mutation from widgets and no direct persistence calls from feature widgets.
- No per-block/per-element TextFields that compete with the unified editor's focus/IME lifecycle.
- No use of the read-only renderer as the editable surface.
- No broadening of external URI schemes or Mermaid execution capabilities without security review.
- No automatic heading-slug behavior assumed until explicitly specified and tested.
- No viewport virtualization, lazy rendering, cache redesign, or performance architecture from Phase 5 unless a measured Phase 4 blocker makes it a prerequisite.
- The Phase 3 ADR's statement that physical-device verification was pending is historical and is superseded by the user's confirmation that Phase 3 was tested on a physical phone. This is user-reported verification, not a claim derived from CI. Do not reopen Phase 3 solely because the ADR has not yet been updated. Keep the device checklist as repeatable regression guidance; record device/OS details only when supplied.

## 14. Package 0.1 Acceptance Checklist

Package 0.1 is complete when all of the following are true:

- [x] Existing source/AST/controller/transaction/position-map/live-editor/renderer/persistence paths have been inspected.
- [x] Existing behavior is separated from missing interactive behavior.
- [x] The canonical source and persistence boundary are explicit.
- [x] Data flow and user-edit flow are documented.
- [x] Transaction, selection, revision, and error contracts are defined.
- [x] Link/navigation and Mermaid security constraints are documented, including known gaps.
- [x] Testing requirements are defined for the shared core, each feature, and cross-element integration.
- [x] Expected change areas are listed without claiming proposed paths already exist.
- [x] Code Block AST/parser/renderer/live-editor/test coverage has a focused audit and 6.1/6.2 source-preserving contracts.
- [x] Package dependencies and implementation order are recorded.
- [x] No application behavior or implementation code is changed by Package 0.1.

**Gate to Package 0.2:** review and accept this contract first. Package 0.2 must implement only the shared interactive infrastructure, then prove revision rejection, range validation, transaction failure atomicity, source-space selection restoration, and shared undo/redo before any feature-specific editing UI is built.


## 15. Package 0.2 — Shared Interactive Editing Infrastructure

- **Status:** Implemented on the audited branch; automated validation is tracked by the GitHub Actions run for the implementation commit.
- **Scope:** Shared, revision-bound target/session/result/error/helper primitives. No feature-specific table, link, callout, math, Mermaid, or code editor is included.
- **Canonical mutation path:** `NoteMarkdownInteractiveHelpers.commit` → `NoteMarkdownDocumentController.apply` → `NoteEditTransaction`.

### 15.1 Implemented files

```text
lib/features/notes/markdown/interactive/core/
  note_markdown_interactive_element.dart
  note_markdown_interactive_session.dart
  note_markdown_interactive_edit_result.dart
  note_markdown_interactive_error.dart
  note_markdown_interactive_helpers.dart

test/features/notes/markdown/interactive/core/
  note_markdown_interactive_helpers_test.dart
```

The existing document controller, AST model, live editor, renderer, repository, and persistence schema are reused unchanged.

### 15.2 Shared API and lifecycle

1. A feature resolves its current `NoteMarkdownNode` from the current `NoteMarkdownDocumentState`.
2. `NoteMarkdownInteractiveHelpers.beginSession(state: node:)` verifies that the exact node object belongs to the current AST, validates its source bounds, and captures a revision-bound `NoteMarkdownInteractiveElement`.
3. The element captures node type, transient stable ID, the AST semantic range, an editing range expanded to include the node's own syntax spans, revision, and the exact source slice for that expanded range. The source slice is an in-memory precondition only and must not be logged or persisted. Keeping the semantic node range separate from the expanded edit range prevents delimiter duplication when an AST node's semantic range excludes its Markdown markers.
4. `NoteMarkdownInteractiveSession` captures the element and the opening selection/composition state. It is intentionally short-lived.
5. The feature serializes its requested value to Markdown and calls `NoteMarkdownInteractiveHelpers.commit`.
6. The helper requires the session revision to equal the controller revision, rejects active IME composition, resolves exactly one matching current AST node, validates the captured source slice and requested subrange, and expands the edit range to extended-grapheme boundaries.
7. It validates/restores a source-space post-edit selection, then creates one `NoteEditTransaction` with `NoteEditOrigin.interactive`, the captured expected revision, history enabled, and an empty composing range.
8. The controller remains responsible for parsing, deriving AST/decorations/position map, revision advancement, and shared undo/redo. The helper does not persist; the existing screen autosave path observes the resulting canonical source.

### 15.3 Result and error behavior

`NoteMarkdownInteractiveEditResult` distinguishes applied and rejected operations. Rejections carry a content-free `NoteMarkdownInteractiveError` with a stable code:

- `staleRevision`
- `targetNotFound`
- `ambiguousTarget`
- `invalidRange`
- `sourceMismatch`
- `compositionActive`
- `unsupported` (reserved for feature serializers that cannot represent an operation)
- `transactionFailed`

Error values do not contain source text, replacement text, destinations, or attachment paths. Revision values may be included for stale-session diagnostics.

The helper does not retarget an old session after a document edit or reset. A feature must obtain a fresh node from the new AST and start a new session. While a non-empty IME composing range is active, interactive commit is rejected without calling the controller; the caller must wait for composition to finish and re-resolve the element.

### 15.4 Range and selection behavior

- All ranges are half-open UTF-16 offsets in canonical source.
- A feature may replace the expanded source range (including syntax spans owned by that AST node) or a subrange contained by it.
- Optional `expectedSource` is compared against the exact current source slice before mutation.
- Requested ranges are snapped to extended-grapheme boundaries using the existing position-map utility. The snapped range must remain inside the target element.
- The default post-edit selection is a collapsed caret immediately after inserted Markdown. A caller-supplied selection is validated against the resulting source and snapped while preserving direction and affinity.
- The helper always clears the composing range for the committed transaction; it never restores an old display-space composing range.
- Empty transaction invalidation ranges intentionally retain the controller's existing full-document invalidation behavior.

### 15.5 Failure atomicity and history

Precondition failures return a rejected result before invoking the controller. Controller failures are converted to content-free typed results. The helper itself does not mutate source, selection, AST, history, dirty state, or persistence. A successful operation creates one normal controller history entry; undo/redo remain shared across all interactive element types.

### 15.6 Package 0.2 tests

The focused test file covers:

- Successful element replacement through one interactive transaction.
- Shared controller undo/redo.
- Stale revision rejection after an intervening edit.
- Stale session rejection after document reset.
- Out-of-target range rejection.
- Exact subrange source-precondition mismatch.
- Active IME composition rejection.
- Parser/transaction failure leaves the controller state and history unchanged.
- Grapheme expansion for a partial emoji range.
- Preservation of reversed, directional selection and affinity.

### 15.7 Implementation boundary and remaining gates

Package 0.2 supplies the shared transaction adapter and revision-bound session primitives. It does not claim that feature-specific serializers, feature widgets, reference navigation, or persistence behavior are implemented. Each later feature must add its own parser/source-mapping/serialization and UI tests, and must call this shared core rather than mutate Markdown directly.

Before a feature commits, it must re-resolve its target from the current state and open a fresh session. The shared core deliberately treats sessions as single-revision capabilities, not durable references to AST nodes.


## 16. Responsibility 1.1 — Table AST and Source Mapping

- **Status:** Implemented on the audited branch; formatting, static analysis, and the complete Flutter test suite are tracked by the GitHub Actions validation for the implementation commits.
- **Scope:** Read-only projection of the existing table AST into a validated table model and immutable source map. This package does not add table editing UI, serialization, transactions, or a second source of truth.
- **Canonical source:** The NoteMarkdownDocument.source supplied to the parser remains authoritative. Parsing and mapping never mutate or normalize it.

### 16.1 Implemented files

```text
lib/features/notes/markdown/interactive/tables/
  note_markdown_table_model.dart
  note_markdown_table_parser.dart
  note_markdown_table_source_map.dart

test/features/notes/markdown/interactive/tables/
  note_markdown_table_parser_test.dart
```

The implementation reuses NoteMarkdownNode, NoteMarkdownNodeType.table, tableRow, tableCell, and NoteMarkdownSourceRange. It does not create another Markdown AST or persist a table model.

### 16.2 Structural and source-mapping contract

1. The parser accepts only a table node and verifies that its table range is within the supplied document source. When the AST node carries rawSource, that slice must match the current document exactly; this rejects a table node carried over from a different source snapshot.
2. Table rows and cells are collected from the existing AST, including the parser's structural wrapper nodes. AST row/cell structure remains the semantic authority for the number and order of elements.
3. For pipe tables, physical source rows are aligned with AST rows after locating the separator row. Cell source spans are tokenized from the original row text rather than inferred only from inline AST ranges. The tokenizer recognizes escaped pipes and matching backtick code spans, so a pipe inside an escaped pipe sequence or inline code span does not become a cell boundary.
4. The Markdown separator row is retained as its own source range and provides each column's left, center, right, or default alignment. The separator is not represented as an editable content row.
5. For HTML tables, the parser reuses HTML table/row/cell AST nodes and their syntax ranges to exclude enclosing cell tags when those tag spans are available. Explicit cell alignment is projected from the AST.
6. Each model row and cell retains its AST node and a half-open source range. Offsets are Dart String UTF-16 code-unit offsets, consistent with the document controller and position-map contracts. Cell source text is sliced directly from the canonical document using that range.
7. The source map is immutable and provides indexed row/cell lookup plus a containment check against the table/document bounds.

### 16.3 Fail-closed behavior

The parser returns a typed failure instead of guessing when it encounters a wrong node type, an invalid/stale table range, an invalid row/cell structure, an inconsistent number of cells, an unsupported multi-line pipe-table row, or an invalid/missing separator row. The original Markdown source remains untouched in every success and failure path. Unsupported input is therefore retained by the document rather than being rewritten into a guessed table.

### 16.4 Verified cases

The focused tests cover:

- Header and body row mapping, separator range, and left/center/right alignment.
- Escaped pipe characters and pipes inside inline code spans.
- Empty cells, inline emphasis, and links.
- One-column tables, long cell content, and inconsistent AST cell counts.
- Arabic and mixed Arabic/English content, emoji, and CRLF source offsets.
- HTML table cell content and explicit alignment.
- Malformed AST rejection without source mutation.
- Rejection of a table node from a different source snapshot.

### 16.5 Boundary to Responsibility 1.2

This package establishes the read-side table model and source map. Responsibility 1.2 now builds the editable table surface and operations on this mapping, opens fresh revision-bound sessions through NoteMarkdownInteractiveHelpers, and applies structural changes through the document controller's NoteEditTransaction path. Responsibility 1.3 remains responsible for comprehensive source-serialization fidelity, undo/redo regression, and save/reopen verification.


## 17. Responsibility 1.2 — Editable Table UI and Operations

- **Status:** Implemented; formatting, full-app analysis, and the complete Flutter test suite pass in the branch validation workflow.
- **Integration contract:** The table surface is part of NoteMarkdownLiveEditor. It does not create a second Markdown editor or a TextField per cell. The document-wide source TextField remains the only keyboard, selection, IME, and text-entry surface.
- **Visibility:** Each mapped table initially shows a compact, collapsed "Edit table" control. Expanding it reveals source-backed cells and table operations. This preserves existing editor/preview behavior until the user explicitly enters table editing.

### 17.1 Implemented files

```text
lib/features/notes/markdown/interactive/tables/
  note_markdown_table_controller.dart
  note_markdown_table_operations.dart
  note_markdown_editable_table.dart
  note_markdown_table_cell_editor.dart

lib/features/notes/markdown/editor/
  note_markdown_document_controller.dart

lib/features/notes/widgets/
  note_markdown_live_editor.dart

lib/features/notes/screens/
  note_markdown_editor_screen.dart

test/features/notes/markdown/interactive/tables/
  note_markdown_table_controller_test.dart
```

### 17.2 Cell editing and selection

1. A cell tap resolves its current source-backed range and moves the selection in the shared document TextField. The existing editor FocusNode is focused; the cell widget itself has no TextField.
2. Typing edits the canonical document through the existing document controller and transaction pipeline. Tab and Shift+Tab move selection to the next or previous mapped cell while the caret/selection is inside a table.
3. The cell surface retains Arabic/RTL text direction and long-cell clipping. It displays the original Markdown cell source rather than inventing a separate persisted representation.
4. A cell edit session captures a document checkpoint. Cancel restores the original source, selection, and the exact pre-session undo/redo stacks; this remains correct even if the bounded undo history fills or the source is manually reverted during the session. Finish keeps the edits.
5. HTML cells are editable only when the AST provides a content-only source range. If the only available range includes the cell element itself, selection/editing is rejected rather than risking replacement of the opening/closing tags.

### 17.3 Structural operations

- Add a row above or below the active body row. The header row is protected; requesting a row above the header inserts the first body row after the header.
- Delete a body row while retaining the required header/separator structure.
- Add a column after the active column and delete a column while retaining at least one column.
- Change a selected column's alignment to default, left, center, or right. Existing cell Markdown and column alignment values are carried into the replacement.
- Structural operations are enabled for pipe tables. HTML table structural rewrites are intentionally disabled because they require HTML-specific serialization rules.
- Each structural operation opens a fresh interactive session, verifies the current source-backed target, and commits one replacement through NoteMarkdownInteractiveHelpers and the shared document controller. Source outside the table range is not included in the replacement.

### 17.4 Cancellation, autosave, and history

- The live editor notifies the screen after a successful structural operation or a source-changing cancellation, so the existing autosave scheduler observes the new canonical source.
- Cell typing remains ordinary document editing and therefore shares global Undo/Redo. Structural operations create one transaction each.
- Document checkpoints are scoped to a controller instance and restore the exact undo/redo snapshots without resetting unrelated history.

### 17.5 Validation and boundary to Responsibility 1.3

Focused tests cover cell replacement, row insertion above/below, row/column operations, alignment, last-column protection, Tab/Shift+Tab mapping, stale models, shared undo/redo, and cancellation checkpoint restoration. The complete Flutter test suite also verifies that the table surface remains collapsed by default and does not regress the existing unified-editor/toolbar tests.

The structural-operation helper currently emits valid pipe-table Markdown from the source-backed cell model and carries cell Markdown and alignment forward. Responsibility 1.3 must now harden serialization fidelity for original spacing and line endings, verify all edit-operation Undo/Redo paths, and prove save/close/reopen equality. Therefore 1.2 is complete, but the overall Interactive Tables responsibility is not complete until 1.3 passes.


## 18. Responsibility 1.3 — Table Serialization, Undo/Redo & Regression

- **Status:** Implemented; final CI validation is associated with the commit that adds this section and the focused regression tests.
- **Scope:** Serialize pipe-table edits into canonical Markdown source, route cell and structural replacements through the shared transaction path, and prove source fidelity across history and persistence.
- **Canonical source:** The document controller's Markdown string remains authoritative. The serializer is a stateless source formatter; it does not own table state or persist a second representation.

### 18.1 Serializer contract

```text
lib/features/notes/markdown/interactive/tables/
  note_markdown_table_serializer.dart

test/features/notes/markdown/interactive/tables/
  note_markdown_table_serializer_test.dart
```

- The serializer accepts the existing table model and source fragments from its cells. It does not construct a new AST or normalize content through rendered text.
- It emits one header row, one separator row, and a consistent number of cells in every body row. Column alignment is transferred explicitly to the regenerated separator.
- Unescaped pipe characters outside matched backtick code spans are escaped. Already-escaped pipes and pipes within code spans are preserved.
- Newlines entered in a cell are represented by the Markdown engine's supported, attribute-free `<br>` extension. Newlines inside a code span are normalized to spaces, consistent with inline code-span parsing.
- The serializer also returns a source-to-serialized UTF-16 boundary map. The unified TextField uses it to keep the caret and directional selection accurate when a pipe gains an escape or a newline expands to `<br>`.
- Structural replacements preserve the table's existing LF or CRLF line-ending convention. Source before and after the table range is outside the replacement.
- HTML table structural serialization remains unsupported; the implementation fails closed instead of applying pipe-table rules to HTML.
- Invalid row widths, missing header structure, and invalid line-ending arguments are rejected before a transaction is created.

### 18.2 Transaction integration

- Cell replacement serializes the entered Markdown fragment before it is committed. The expected current cell source and the table session revision remain preconditions.
- Typing and paste through the one document-wide TextField is also normalized when the minimal source edit is wholly contained by the selected pipe-table cell. The adapter serializes the complete updated cell (so pipes inside an existing code span remain literal), maps the caret back to source offsets, and then lets the normal document-controller text-edit path create the history entry. Text composition is left to the IME until it finishes; edits outside a table cell are untouched.
- Row/column insertion, row/column deletion, and alignment changes all use the same serializer to produce a complete table-range replacement.
- Every successful cell or structural edit is one `NoteEditTransaction` through `NoteMarkdownInteractiveHelpers`. Selection is placed after the serialized replacement in source-space UTF-16 offsets.
- Undo and redo remain the document controller's shared history; the table feature adds no history stack.
- HTML table cells are only source-editable when the AST supplies a content-only range. Pipe-table serialization is not applied to HTML cell content.

### 18.3 Regression coverage

Focused coverage includes:

- Source round-trip for cells, header, column count, and left/center/right alignment.
- Safe handling of escaped pipes, unescaped pipes, pipes in inline code, unmatched backticks, and backslash parity.
- LF/CRLF normalization and multiline cell input using `<br>`, including hard-break AST verification.
- Undo and redo for cell replacement, row insertion above/below, row deletion, column insertion/deletion, and alignment changes.
- Repeated edits to the same cell with ordered multi-step undo/redo.
- Long documents with a table between unrelated content, verifying the source outside the table range remains byte-for-byte unchanged, including callout, attachment reference, and HTML Toggle source.
- Controller coverage for the unified TextField adapter, including literal pipes, newlines, pipes inside a code span, caret offset mapping, IME composition deferral, and edits outside a cell.
- Editor-level acceptance covering cell entry containing a literal pipe and newline, row insertion/deletion, column insertion, alignment, multiple undo/redo steps, autosave, and reopening the saved Markdown source.

Responsibility 1.3 completes the table serialization and regression layer only. It does not close the remaining Phase 4 responsibilities (links, callouts, math, Mermaid, code blocks, cross-element integration, or release validation).
