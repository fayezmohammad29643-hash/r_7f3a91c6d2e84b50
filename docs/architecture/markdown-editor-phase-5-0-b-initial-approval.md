# Phase 5.0.B-I — Initial Rendering Architecture Approval

**Decision:** APPROVED WITH EXPLICIT PROTOTYPE GATES  
**Scope:** Phase 5 viewport architecture only; not production virtualization approval.

## Decision

Adopt a derived, source-ordered viewport composition model around the existing canonical Markdown document. Preserve the document controller, source offsets, PositionMap, single document-wide editable TextField, FocusNode ownership and transaction/history semantics. Keep viewport indexes and composition plans immutable and revision-scoped.

## Required invariants

1. NoteMarkdownDocumentController.state.source remains the only canonical Markdown source.
2. AST, decorations, position maps, viewport segments, identity maps and composition plans are derived snapshots, never independently writable state.
3. Source ranges use UTF-16 half-open [start, end) offsets; grapheme-aware transactions remain the only source mutation path.
4. Every layout/measurement callback is revision-scoped; stale results are rejected.
5. Segment identity is conservative: AST stable ID + node type + SHA-256 source fingerprint. No identity is persisted.
6. Measured geometry is reusable only when identity and the complete layout configuration key match (width, text scale, typography, direction, theme/style and renderer version).
7. Selection and composing ranges pin every intersecting segment. Caret pinning uses the nearest-segment fallback for AST whitespace gaps.
8. Composition ownership covers the entire source exactly once, in source order, without gaps or overlaps.
9. Production editing remains one TextField until a separate IME/selection prototype proves a different contract on physical devices.

## Selected architecture

- Canonical model: existing NoteMarkdownDocumentController and NoteMarkdownDocumentState.
- Semantic structure: ephemeral Markdown AST with parser-provided ranges.
- Viewport model: immutable NoteMarkdownViewportLayoutIndex, one record per non-empty top-level AST block.
- Identity foundation: revision reconciliation by stable ID, node type and source fingerprint; ambiguous/changed nodes are invalidated.
- Composition: source-ordered plan; ordinary source and parser gaps remain text-owned, eligible blocks become interactive slots.
- Prototype renderer: isolated read-only text ranges and caller-built tappable slots. It does not replace or split the live TextField.
- Future production renderer: undecided pending widget/device evidence. No Sliver or custom RenderObject is mandated.

## Options considered

| Option | Decision | Reason |
|---|---|---|
| Split Markdown into per-block TextFields | Rejected | Changes selection/IME offset contract and creates multiple focus owners. |
| Slice the current TextField by viewport | Rejected | Breaks global display offsets and can detach active composition. |
| WidgetSpan inside editable text | Deferred | Requires selection, composing, accessibility, copy/paste and bidi proof. |
| Eager source-ordered composition | Approved as prototype | Proves ordering and ownership without altering canonical editing. |
| Custom RenderObject / bespoke text layout | Deferred | No measured evidence justifies its complexity. |
| Sliver-based production virtualization | Deferred | Needs stable identity, measured geometry, anchoring and IME-safe lifecycle. |

## Failure and invalidation policy

- Revision mismatch: reject the callback or composition plan.
- Duplicate/missing IDs, overlapping ranges, invalid heights or incomplete coverage: fail closed.
- Changed source fingerprint or node type: invalidate geometry and interactive local state.
- Changed layout key: invalidate measured heights even if source identity is unchanged.
- Unmatched/ambiguous identity: treat as a new segment; never guess from position alone.
- Future async work must carry revision + stable ID + fingerprint + layout key and be cancellable or safely discarded.

## Gate status

| Gate | Result in this increment |
|---|---|
| 5.0.B-I initial approval | Approved |
| 5.1.A viewport model | Implementation completed; CI passed in run 50450295747 |
| 5.1.C identity foundation | Implemented; CI passed in run 50450295747 |
| 5.1.B limited prototype | Isolated read-only interactive harness; widget test passed in run 50450295747 |
| 5.0.B-F final ADR | Not approved; requires device/IME evidence |

## Explicit non-goals

No production Live Editor, TextField, FocusNode, IME, autosave, undo/redo, parser, AST, renderer or Phase 3 behavior changes. No claim of production virtualization, lazy mounting, scroll anchoring, scheduler, cache or eviction.

## Exit criteria before production renderer work

Run all tests; capture widget interaction and source-order evidence; obtain physical-device keyboard/IME and Arabic/RTL evidence; define segment lifecycle/disposal; measure candidate/mount counts; and complete the final 5.0.B decision with explicit go/no-go.
