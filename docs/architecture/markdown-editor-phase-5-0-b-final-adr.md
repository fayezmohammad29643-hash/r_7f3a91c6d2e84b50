# Phase 5.0.B-F — Final Rendering Architecture Decision

**Status:** APPROVED — FINAL DECISION RECORDED  
**Decision class:** production-renderer go/no-go  
**Decision:** NO-GO for production viewport virtualization or replacement of the live editing surface at this time. GO for retaining the current single-document editing architecture and the bounded, derived viewport/identity foundations.

## 1. Decision summary

The Phase 5.1.B prototype passes its deliberately limited acceptance criteria: it demonstrates source-ordered composition, exact source reconstruction, explicit ownership of parser gaps, and activation of a caller-provided interactive slot. It does **not** demonstrate a safe production editing surface.

The prototype renders text intervals as read-only `Text` widgets and is intentionally isolated from `NoteMarkdownLiveEditor`. It does not preserve or exercise the live editor's caret, selection, IME composing, clipboard, accessibility, undo/redo, focus, bidi or lifecycle contracts. The existing production editor continues to use one document-wide `TextField` backed by the canonical document controller.

Accordingly, production virtualization is not approved. This is a deliberate safety decision, not an incomplete or implicit architecture choice.

## 2. Evidence reviewed

The decision is based on the implementation and tests on branch `work/phase-1-markdown-editor-foundation-20261212`, at the Phase 5.2 review baseline:

- `NoteMarkdownViewportLayoutIndex`: immutable, revision-scoped, source-backed top-level block records; UTF-16 half-open source ranges; bounded lower-bound viewport and source-range queries; stale-measurement rejection; selection/composition pinning; layout-key-gated geometry reuse.
- `NoteMarkdownViewportIdentityReconciliation`: conservative matching by stable ID, node type and SHA-256 source fingerprint; immutable preserved/invalidated/added/removed sets; forward-revision requirement; no positional guessing.
- `NoteMarkdownViewportCompositionPlan`: source-ordered ownership plan; all source code units covered exactly once; parser gaps remain text-owned; plan rejects stale/mismatched revisions and incomplete or overlapping coverage.
- `NoteMarkdownViewportCompositionPrototype`: isolated read-only composition harness; interactive slot supplied by caller; no connection to the live editor.
- Tests: viewport query/pinning/measurement tests, identity/layout-key tests, source ownership/reconstruction tests, and source-order/tap-activation widget test.
- Existing large-document baseline test: records current widget structure with 600 ordinary paragraphs and all supported interactive widget categories; it is structural evidence, not a frame-time, memory, or device-performance benchmark.

CI evidence available at review time:
- Full Flutter format/analyze/test validation associated with run `50450295747` passed.
- Push APK workflow `50451038665` completed successfully; release/profile build and signature verification passed; Telegram notification was skipped.
- PR validation `50451043630` and APK build `50451043632` completed successfully.
- These results establish code/build validation only. They are not physical-device IME or performance evidence.

## 3. Prototype evaluation

| Criterion | Result | Evidence / limitation |
|---|---|---|
| Markdown source order | PASS | Widget test places the interactive slot between preceding and following text. |
| Interactive slot activation | PASS | Tap reaches the caller-provided callback. |
| Exact source reconstruction | PASS | Composition plan reconstructs the original source byte-for-byte at the Dart string/code-unit level. |
| Complete source ownership | PASS | Plan enforces contiguous, non-empty UTF-16 ranges covering the full source exactly once. |
| Parser-gap preservation | PASS | Gaps and trailing source remain owned by the text field entry. |
| Revision consistency | PASS | Plan validates revision, source length, segment revision and AST range correspondence. |
| Identity/geometry separation | PASS | Matching semantic identity does not retain measured height across a changed layout key. |
| Live editing integration | NOT TESTED / NOT APPROVED | Harness is read-only and disconnected from `NoteMarkdownLiveEditor`. |
| Caret and cross-block selection | NOT PROVEN | No real mixed-tree selection contract is implemented. |
| IME composition and adjacent edits | NOT PROVEN | No physical keyboard/IME lifecycle evidence. |
| Clipboard, undo/redo, accessibility | NOT PROVEN | Not exercised by this harness. |
| RTL/bidi and Arabic input | NOT PROVEN | Source fixtures alone do not prove interactive text layout behavior. |
| Bounded widget mounting / virtualization | NOT PROVEN | Prototype eagerly composes its supplied entries; no lazy production adapter exists. |
| Device frame-time / memory | NOT PROVEN | Existing baseline is structural and CI is not a physical-device profile. |

**Prototype verdict:** accepted as a composition/ownership proof-of-concept only. It is not accepted as a production editor or virtualization proof.

## 4. Final architecture decision

The following decisions are binding for subsequent work:

1. `NoteMarkdownDocumentController.state.source` remains the only canonical Markdown source.
2. The current single document-wide editable `TextField`, its `FocusNode`, source-space selection/composing ranges, PositionMap, transaction/history path and autosave semantics remain unchanged.
3. AST, viewport index, identity reconciliation, measurements and composition plans remain immutable derived snapshots. They are revision-scoped and are never persisted as document state.
4. Source ranges remain UTF-16 half-open `[start, end)`. Grapheme-aware source mutation remains the responsibility of the existing document transaction path.
5. A segment identity match requires stable ID, node type and exact source fingerprint. No identity may be inferred from position or neighboring content.
6. Measured geometry may be reused only when the complete layout key matches. The key must cover width, text scale, typography/font metrics, direction, theme/style and renderer version.
7. Selection and composing ranges must pin every intersecting segment. Stale revision callbacks must be discarded.
8. The composition plan must fail closed on gaps, overlaps, duplicate IDs, stale revisions or incomplete source coverage.
9. No Sliver production renderer, custom RenderObject, split TextField, WidgetSpan editing surface, lazy detach/reattach, or production interactive adapter is authorized by this ADR.
10. Phase 3 behavior is not reopened by this decision.

## 5. Conditions required to reverse the NO-GO

A future proposal may request a new explicit decision only after all of the following evidence exists:

- Production-equivalent adapters for table, callout, math, Mermaid and code blocks, with defined state ownership and disposal.
- Automated tests for forward and reverse selection across ordinary text and interactive blocks, caret restoration, focus continuity and edits adjacent to each slot.
- Active IME composition tests, including composition start/update/commit/cancel, keyboard dismissal, and edits at both boundaries of interactive slots.
- Clipboard copy/paste, undo/redo, accessibility semantics/actions and keyboard navigation tests.
- Arabic/RTL and mixed bidi fixtures with selection and caret behavior, not merely parser/source fixtures.
- Physical-device evidence on supported Android and iOS targets, including keyboard/IME behavior and profile-mode interaction.
- A defined scroll-anchor policy for insertions, deletions and height corrections.
- Bounded mount-count evidence under a large-document workload, plus profile-mode frame-time and memory measurements against the recorded baseline.
- Lifecycle evidence showing that offscreen adapters are disposed/recreated without losing canonical source, editor state or transaction semantics.
- CI passing the complete Flutter suite and relevant platform builds for the candidate implementation.

Missing any required proof keeps the production decision at NO-GO.

## 6. Explicitly deferred

The following remain outside the approved implementation: production virtualization, lazy mounting, widget lifecycle manager, scheduler, cache/eviction policy, scroll anchoring, character-level vertical hit-testing, real interactive adapters in the prototype, and physical-device performance certification.

## 7. Consequences

The application retains the safer and already validated single-TextField editing contract. The viewport model and identity foundation may be used for offline planning, measurement experiments and future prototypes, but must not be interpreted as permission to detach live text or widgets. Any implementation that crosses these boundaries requires a new ADR review backed by the evidence in Section 5.

**Final outcome:** 5.0.B-F is approved with a production-renderer NO-GO. The decision is complete, explicit and reversible only through the evidence gate above.
