# Phase 5.1.B — Limited Interactive Composition Prototype

**Status:** isolated widget prototype implemented; production virtualization remains gated.

## What it proves

NoteMarkdownViewportCompositionPrototype consumes a validated source-ordered composition plan and renders ordinary text-owned intervals as read-only Text widgets and interactive block intervals through a caller-supplied slot builder. Widget order follows Markdown source order. The widget test verifies that a tappable slot appears between surrounding text and that activation reaches the callback. The plan reconstructs the exact source.

## Deliberate limitations

This harness is not connected to NoteMarkdownLiveEditor and is not an alternate editing surface. Text intervals are read-only; it does not prove caret, selection, IME composing, clipboard, accessibility, history or RTL behavior across the mixed tree.

The production editor remains unchanged: its single document-wide TextField retains the complete projection and canonical editing contract. No widget is detached or lazily mounted in this increment.

## Acceptance required before production

- Real interactive adapters for tables/callouts/math/Mermaid/code.
- Caret, forward/reverse cross-block selection and focus continuity.
- Active IME composition and edits adjacent to slots.
- Undo/redo, copy/paste, accessibility and RTL/bidi behavior.
- Device Profile and lifecycle/disposal evidence.
- Bounded mount counts under a large viewport workload.


## Validation evidence

The widget prototype's source-order and tap activation test passed as part of the complete Flutter suite in CI run 50450295747. This confirms only the isolated harness contract; it does not waive the IME, selection, accessibility, RTL or physical-device gates above.
