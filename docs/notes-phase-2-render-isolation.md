# Notes editor rendering — Phase 2

> **Historical phase record — superseded where it describes the retired Quill/NoteBlock implementation.** This document is retained for audit context, not as the current architecture or an active implementation requirement. The current contract is [Observant Markdown Specification](notes-markdown-specification.md); see [the Markdown-first architecture](architecture/observant-notes-markdown-first.md) for the final system.


## Objective

Introduce block-scoped render identity and selective paint isolation before attempting any change to the editor's document or scrolling model. The editor remains one Flutter Quill document backed by the existing NoteBlock codec.

## Changes

- Give every registered custom embed a stable widget key derived from its persisted `NoteBlock.id`, not its current Quill document offset.
- Apply the same identity boundary to inline images and files while preserving each builder's `expanded` and `buildWidgetSpan` behavior.
- Add a dedicated `RepaintBoundary` only around expensive table, image, file, callout, math, diagram, chart, properties, and tags embeds. Lightweight links, toggles, page links, and dividers retain stable identity without adding unnecessary paint layers.
- Keep image selection/transform UI unchanged; inline media does not receive the generic embed selection frame.

## Compatibility constraints

This phase does not split the Quill document into multiple controllers, alter Delta operations, change selection or undo/redo history, modify the NoteBlock/SQLite schema, or change image dimensions, position, rotation, or gesture semantics. A repaint boundary preserves the child's layout constraints and hit-testing tree; it is a paint-performance boundary, not a layout or virtualization mechanism.

## Automated coverage

`note_block_render_boundary_test.dart` verifies stable block keys, selective paint isolation, unchanged child geometry, and state retention when block order changes. The full Flutter analyzer/test suite and Android release build remain the merge gate.

## Device verification

Measure typing near a large image, table, and rich-document embed with detailed diagnostics enabled. Compare frame timings and scroll/selection behavior on the target Android device. CI and widget tests do not establish device-specific frame-rate improvements.
