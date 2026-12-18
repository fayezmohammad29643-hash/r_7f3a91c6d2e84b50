# Phase 5.1.B — Safe unified-field composition prototype

**Branch:** `work/phase-1-markdown-editor-foundation-20261212`  
**Status:** prototype contract and source-ownership tests; production virtualization is gated.

## Purpose

Prove the source-ownership contract required before rendering interactive Markdown blocks in source order while retaining the current document-wide TextField. This prototype starts from the immutable viewport index delivered in 5.1.A.

## What was added

- `NoteMarkdownViewportCompositionPlan` builds an ordered ownership plan from the AST and the matching viewport index.
- Ordinary Markdown blocks and parser gaps remain owned by the single unified TextField.
- Top-level block widgets (callout, table, block math, Mermaid and code) are represented as interactive slots at their exact source ranges.
- The plan validates revision agreement, AST/layout identity, monotonic ranges, complete source coverage and absence of gaps/overlaps.
- Tests verify exact UTF-16 source reconstruction, ordering, supported block slot types, inline math remaining in text ownership, stale revision rejection and empty-AST fallback.

## Critical safety boundary

This is deliberately **not** a production renderer and does not change `NoteMarkdownLiveEditor`. The current TextField still receives the complete live-preview projection and remains the sole editable text surface. The composition plan is a non-visual prototype: it does not yet mount interactive widgets inline, detach text, split the TextField, or claim viewport virtualization.

That boundary is intentional. Flutter's editable text pipeline uses display-string offsets for selection and IME composing. A WidgetSpan or per-block TextField changes those offset semantics and is not accepted without a dedicated widget/device proof. The plan makes source ownership testable without risking the live editor.

## Acceptance gate before production 5.1.B

The following are still required:

1. A Flutter widget prototype that demonstrates source-ordered interactive composition without changing the unified TextField's canonical display/selection/composing contract.
2. Widget tests for caret movement, forward/reverse cross-block selection, active IME composing, edits around interactive blocks, undo/redo and focus continuity.
3. A physical-device pass for Arabic/RTL, mixed LTR code, hardware/software keyboards and composition text.
4. Measured height updates, scroll anchoring, viewport activation and disposal/recreation tests.
5. A large-document assertion showing interactive widget mounts are bounded by viewport + prefetch + pinned segments.

Until these pass, the existing live editor is intentionally unchanged and the gate remains closed. Passing this prototype's source-ownership tests is necessary but not sufficient for production virtualization.
