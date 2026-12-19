# Phase 5.1.C — Segment Identity and Layout Mapping Foundation

**Status:** foundation implemented; production renderer integration is not approved.

## Identity contract

A viewport segment is an ephemeral view of one top-level AST block. Reconciliation accepts a match only when AST stableId, node type and SHA-256 fingerprint of the exact source slice agree. Identity is not persisted.

A matching segment may retain measured height only when the caller also supplies the same layoutKey. The key must encode all layout-affecting inputs: available width, text scale, typography/font metrics, text direction, theme/style and renderer version. A changed key discards measured geometry even when source identity is unchanged.

## Source and vertical mapping

The viewport index maps UTF-16 source offsets to top-level segments and vertical offsets to segment-local Y. These are block-level mappings only; character hit-testing remains with the laid-out child. Parser gaps map to the nearest segment for caret pinning, ties downstream; this is not semantic whitespace ownership.

Viewport/prefetch selection and selection/composition pinning use lower-bound searches over ordered vertical/source ranges, then visit only intersecting segments. Query cost is O(log n + k) for viewport candidates and each pinned range.

## Reconciliation result

NoteMarkdownViewportIdentityReconciliation.between(previous, current) returns immutable sets of preserved, invalidated, added and removed stable IDs. It rejects non-forward revisions. It does not infer identity from neighboring position or equal text alone, because duplicate sibling blocks can be ambiguous.

## Lifecycle

- Build a new index for each document revision; never mutate a previous snapshot.
- Discard stale revision measurements.
- Retain measured geometry only for preserved identity with an identical layoutKey.
- Invalidate geometry and interactive local state when type/source fingerprint/layout key changes.
- Removed segments release future widget/session resources; added segments start unmeasured.
- Never persist viewport identities, offsets, measured heights or composition plans.

## Scope boundary

No production Render Tree, Sliver list, scheduler, cache, scroll anchor or widget lifecycle manager is created here. The unified TextField is not detached.


## Validation evidence

The identity foundation tests passed in CI run 50450295747, alongside complete Flutter analysis and the full test suite. The layout-key invalidation case is explicitly covered: identity may remain preserved while geometry is discarded when layout configuration changes. This distinction prevents a correct semantic identity from being mistaken for reusable pixel geometry.
