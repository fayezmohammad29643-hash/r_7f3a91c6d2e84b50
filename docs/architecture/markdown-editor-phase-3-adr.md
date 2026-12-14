# ADR-003: Unified Markdown Editing Surface Prototype

- **Status:** Prototype accepted for Phase 3, Batch 1; production surface not yet selected.
- **Date:** 2026-12-14
- **Scope:** Architecture spike and correctness contract for a single, document-wide editable surface.
- **Related records:** `markdown-editor-phase-1-baseline.md`, `markdown-editor-phase-2-adr.md`.

## Context

The current `NoteMarkdownLiveEditor` is explicitly block-oriented. It parses the source, renders blocks outside the active range, and replaces the active block with a dedicated `TextField`. The active field owns a block-local controller; edits are translated back into complete-source coordinates before reaching the screen. This preserves the canonical source but does not provide one continuous editing surface. It also reparses the full source in the widget's activation and build paths, independently of the already-existing document state.

Phase 1 already supplies the required source-centric foundation:
- `NoteMarkdownDocumentController` owns the canonical in-memory source, revision, selection, composing range, history, AST, decorations, and position map.
- `NoteEditTransaction` is the only supported source mutation path.
- `NoteMarkdownPositionMap` maps UTF-16 source/display offsets and selections, with grapheme-boundary snapping.
- `NoteMarkdownEngine` remains the semantic parser and Phase 2 incremental wrapper.
- `NoteMarkdownRenderer` remains a read-only renderer for non-editing views and advanced embedded content.

This batch must not replace the renderer, create one field per paragraph, add a second document model, or alter persistence. `note_pages.content_md` remains the only durable body.

## Alternatives

### A. One source-backed EditableText

A single Flutter `EditableText`/ `TextField` receives the canonical Markdown source directly. Its selection and composing range therefore remain in source UTF-16 coordinates, and the platform text-input client edits the same string that the document controller owns.

**Strengths**
- Lowest-risk path for native selection, clipboard, keyboard navigation, autocorrect, and IME composition.
- No source/display translation is needed for ordinary editing.
- Every input update can be applied directly as one `NoteEditTransaction`.

**Limitations**
- Markdown delimiters remain part of the editable text. A normal `TextSpan` style cannot safely remove characters from the editable projection while pretending the offsets still refer to the unchanged source.
- Hiding delimiters by changing span text risks a mismatch between the rendered span and Flutter's editing value/selection model.
- It does not by itself deliver the required Live Preview appearance.

### B. One display-projection-backed EditableText

A single Flutter `EditableText` receives a display projection generated from the current document's decorations and `NoteMarkdownPositionMap`. Each edit is diffed in display space, translated back to a source range, and applied to the canonical controller through one transaction. The renderer is not used as the editable surface.

**Strengths**
- Can show formatted text and omit syntax delimiters while keeping one continuous editable field.
- Reuses the existing source/display mapping contract rather than inventing a second AST or content model.
- Can preserve untouched Markdown delimiters by mapping only the changed display range back into the original source.
- A single field avoids the current per-block focus/controller hand-off.

**Risks**
- Selection, composing ranges, replacement ranges, and post-edit caret positions all require explicit mapping.
- Mapping can become stale as soon as the source changes.
- IME composition must not be disrupted by rebuilding or changing the display projection mid-composition.
- Parser/decorations updates and Flutter text-input updates must be coordinated against one document revision.

## Prototype implemented in this batch

A test-only projection adapter exercises the highest-risk mapping boundary without making it the production editor:
1. Start with a `NoteMarkdownDocumentController` and its revision-matched position map.
2. Diff the previous and incoming display values on extended-grapheme boundaries.
3. Translate the changed display range to a source range. A collapsed insertion uses forward bias; a non-empty replacement uses forward start/backward end bias so opening and closing syntax remain outside the replacement.
4. Translate the resulting caret/selection back into source coordinates.
5. Apply the edit using the controller's existing `NoteEditTransaction` contract and expected revision.
6. If the incoming value has an active composing range, defer committing the projection edit. Keep the projection/map stable until composition ends, then commit the completed display edit against the same source baseline.

The prototype tests cover preserving bold delimiters, nested inline syntax, Arabic and joined-emoji offsets, and deferring an IME-composing edit until commit. These are deterministic adapter tests; they are not a claim that a real Android keyboard/IME has been validated.

## Batch 1 decision

**Advance the display-projection-backed single-field approach as the leading prototype, but do not wire it into the production screen yet.** The source-backed approach remains the native-input reference and fallback. The prototype establishes that the existing map can translate a constrained display edit back into source without deleting the Markdown syntax around the edited text.

No production architecture is considered accepted until the next batch proves the widget-level surface can maintain one focus node and one editing controller across the entire document, applies every source change through `NoteMarkdownDocumentController`, and passes Flutter widget tests. Real-device IME, Arabic/RTL, autocorrect, and keyboard validation remain explicit later gates.

## Non-goals and invariants

- No production editor replacement in this batch.
- No change to `NoteMarkdownRenderer` or existing block-oriented fallback.
- No new persistence model, database column, or serialized editor state.
- No per-paragraph/per-block `TextField`.
- No direct source mutation outside `NoteEditTransaction`.
- No claim of viewport virtualization or complete incremental rendering.
- Keep PR #3 open as Draft.

## Acceptance evidence

- The source-backed and projection-backed approaches are compared with explicit trade-offs.
- Projection edit mapping is tested against exact source preservation and source-space selection.
- Nested syntax and Unicode grapheme boundaries are covered.
- IME composition is deferred rather than committed against a changing projection.
- Existing Phase 1/2 contracts and the production editor remain unchanged.
- Flutter CI must pass formatting, analysis, and the new focused tests before Batch 1 is marked complete.


## Batch 2 production-surface decision

The production widget-level spike uses **one source-backed TextField** rather than wiring the display-projection adapter into Flutter's platform text-input client. The display-projection adapter remains a deterministic, test-only experiment.

This is a deliberate safety choice, not a change to the canonical document model:
- Flutter's editing value, selection, replacement ranges, and IME composing range remain in the same UTF-16 coordinate space as the canonical Markdown source.
- One long-lived `TextEditingController` and one `FocusNode` span the entire document. Parent echoes and document restores update the existing controller instead of replacing it.
- Every edit is handed to `NoteMarkdownDocumentController.applyTextEditingValue`, which computes a grapheme-safe minimal edit and commits it through `NoteEditTransaction`. Phase 2's incremental engine remains behind the document controller.
- The widget no longer parses the document or creates block-local fields. It rebuilds only its document-listenable subtree; the screen does not rebuild its entire scaffold on every source keystroke.
- Native Markdown delimiters remain visible in this batch. Hiding them is a later decoration/projection concern and must not be introduced until selection and IME behavior can be proven end-to-end.

The projection adapter is not yet a production-safe IME implementation: its composing updates are deferred against a stable baseline, but the Flutter widget/platform lifecycle and selection replacement semantics have not been proven on a real device. It will remain isolated until the later decoration batch can validate those conditions without sacrificing text-input correctness.

### Batch 2 acceptance boundary

This batch accepts the unified source-backed editing surface as the production editing foundation. It does not claim Live Preview syntax hiding, per-decoration rendering, Android device IME validation, or viewport virtualization. The single-field widget tests and full Flutter CI are required before the batch is accepted.
