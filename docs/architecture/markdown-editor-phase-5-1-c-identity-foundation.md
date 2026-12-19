# Phase 5.1.C — Segment Identity and Layout Mapping Foundation

**Status:** COMPLETE — foundation implemented, tested and closed.  
**Production renderer integration:** NOT APPROVED; governed by the final 5.0.B-F ADR.

## 1. Completed identity contract

A viewport segment is an ephemeral view of one top-level AST block. Reconciliation accepts a match only when AST stable ID, node type and SHA-256 fingerprint of the exact source slice agree. Identity is not persisted.

A matching segment may retain measured height only when the caller also supplies the same non-empty layout key. The key must encode all layout-affecting inputs: available width, text scale, typography/font metrics, text direction, theme/style and renderer version. A changed or absent key discards measured geometry even when source identity is unchanged.

## 2. Source and vertical mapping

The viewport index maps UTF-16 source offsets to top-level segments and vertical offsets to segment-local Y. These are block-level mappings only; character hit-testing remains with the laid-out child. Parser gaps map to the nearest segment for caret pinning, ties downstream; this is not semantic whitespace ownership.

Viewport/prefetch selection and selection/composition pinning use lower-bound searches over ordered vertical/source ranges, then visit only intersecting segments. Query cost is O(log n + k) for viewport candidates and each pinned range.

## 3. Reconciliation result and invariants

`NoteMarkdownViewportIdentityReconciliation.between(previous, current)` returns immutable sets of preserved, invalidated, added and removed stable IDs. It rejects non-forward revisions. It does not infer identity from neighboring position or equal text alone, because duplicate sibling blocks can be ambiguous.

- Build a new index for each document revision; never mutate a previous snapshot.
- Discard stale revision measurements.
- Retain measured geometry only for preserved identity with an identical non-empty layout key.
- Invalidate geometry and interactive local state when type/source fingerprint/layout key changes.
- Removed segments release future widget/session resources; added segments start unmeasured.
- Never persist viewport identities, offsets, measured heights or composition plans.

## 4. Validation completed

The foundation is covered by tests for:

- ordered source-backed records, source fingerprints, UTF-16 ranges and Unicode/Arabic/emoji source;
- visible, prefetch and boundary-crossing viewport candidates;
- caret, multi-segment selection and composing-range pinning outside the viewport;
- immutable height updates and downstream vertical reflow;
- stale measurement and invalid geometry rejection;
- source-offset and vertical-offset lookup;
- identity preservation, additions, and geometry invalidation when layout keys differ;
- immutable reconciliation snapshots and rejection of non-forward revisions.

The composition-plan tests additionally verify exact source reconstruction, complete contiguous ownership, interactive/text interleaving, inline-math remaining text-owned, immutable entries, stale revision rejection and empty-AST source preservation.

CI evidence: full Flutter format, analysis, recorder test and complete Flutter suite passed in run `50450295747`. The current branch's subsequent validation runs are recorded in `markdown-editor-phase-5-0-b-final-adr.md`.

## 5. Completion boundary

**5.1.C foundation is complete and closed.** This closure means the identity and layout-mapping foundation has an explicit contract, implementation, automated coverage and CI evidence.

It does **not** mean production renderer integration is complete or approved. There is no production Render Tree, Sliver list, scheduler, cache, scroll anchor or widget lifecycle manager in this phase. The unified TextField is not detached. The physical-device IME, cross-block selection, clipboard, accessibility, RTL/bidi and profile-performance gates remain open under 5.0.B-F.

No Phase 3 behavior is changed or reopened.
