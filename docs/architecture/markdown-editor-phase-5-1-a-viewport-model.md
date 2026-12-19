# Phase 5.1.A — Viewport Model and Rendering Architecture Audit

**Branch:** `work/phase-1-markdown-editor-foundation-20261212`  
**Inspected base commit:** `a9bfdf7515a30ab038c14630343089a0c68b84ff`  
**Scope:** 5.6.A prerequisite baseline plus 5.1.A only. This document does not claim that 5.1.B virtualization is implemented.

## 1. Questions answered from the current source

### What is the actual editing surface?
`NoteMarkdownLiveEditor` is the actual live editing surface. Its `_editor()` creates exactly one `TextField` keyed `note-markdown-content-field`, whose `_LivePreviewTextEditingController` displays the complete projection of the Markdown document. The field is not a collection of per-paragraph TextFields.

### Where does canonical state live?
`NoteMarkdownEditorScreen` owns one `NoteMarkdownDocumentController`. Its `state.source` is passed to the live editor and save snapshots. The controller owns source-space selection, composing range, revision, AST, decorations, position map, dirty state and history. The viewport model must remain derived and must not become another source of truth.

### What is rendered today?
`NoteMarkdownLiveEditor.build` returns a `SingleChildScrollView` containing one `Column`. Before the unified editor field, it eagerly creates separate lists of Callout, Table, Math, Mermaid and Code Block editor widgets. Each list walks the AST and creates a widget for every matching node. Thus:
- the complete source is still presented through one editable TextField;
- interactive widgets are all constructed for the document on each build;
- interactive widgets are grouped by type (Callouts, then Tables, then Math, then Mermaid, then Code), not interleaved at their Markdown source positions;
- this is not yet a source-ordered segment renderer or viewport virtualization.

The new baseline widget test records this current behavior using a 600-paragraph document and one instance of each interactive construct. It deliberately asserts structure, not timing budgets.

### Are AST stable IDs durable across edits?
No. `NoteMarkdownNode.stableId` is transient/document-local. `NoteMarkdownAstMetadata` carries IDs across a revision only when source-preserving ranges can be proven; ambiguous identical siblings can be reassigned. Layout records therefore include both revision and a source fingerprint, and must be rebuilt/reconciled after edits. They must never be persisted.

### Does the existing PositionMap solve source-to-layout mapping?
No. `NoteMarkdownPositionMap` maps UTF-16 offsets between canonical Markdown and the syntax-hidden display string, including grapheme-safe boundaries. It does not provide vertical geometry or text hit-testing. The viewport index added here maps a source offset to its top-level segment and a vertical coordinate to a segment/local-Y pair. Exact character-to-Y mapping remains the responsibility of a laid-out child.

### What is the role of NoteMarkdownLineIndex?
It is a UTF-16 line/source structural index used by parsing and reparse planning. It is not a measured layout index and contains no pixel geometry. Reusing it as a viewport index would conflate source lines with rendered heights.

### Can we safely virtualize by hiding off-screen pieces of the TextField?
Not on current evidence. The single TextField owns the whole projected string, selection and composing range. Removing arbitrary text portions from its child tree would change the editing coordinate space and risk IME/selection corruption. 5.1.B must preserve this unified field contract or prove an alternative with a separate IME prototype; the new model alone does not authorize splitting the field.

## 2. Baseline evidence

The existing `test/performance/note_markdown_render_pipeline_benchmark_test.dart` measures parser, AST reuse, decorations, PositionMap, projection, controller update, TextSpan construction and widget updates. The older Phase 1 baseline document describes an active-block temporary controller, but that description is stale relative to the current branch source: the current Live Editor owns one complete-document TextField and projects the full source into it. It is observational and explicitly has no CI performance budgets. It does not measure viewport candidate counts or the full interactive widget population for a large document.

The added `test/performance/note_markdown_viewport_baseline_test.dart` captures the missing structural baseline:
- 600 ordinary paragraphs plus a table, callout, inline math, block math, Mermaid and code block;
- one Live Editor and one document-wide editable TextField containing the complete projection; the code-block preview also contributes a separate read-only EditableText, so the baseline counts TextField rather than all EditableText nodes;
- all five interactive widget categories (six instances counting two Math widgets) are mounted immediately, even though their source appears after the long paragraph prefix;
- current outer scroll structure is SingleChildScrollView + Column.

This is a deterministic structural baseline, not a device performance measurement. No wall-clock, frame-time or memory claim is made.

## 3. Viewport model implemented in this package

`note_markdown_viewport_layout_index.dart` is a pure derived layout model:
- creates one record per non-empty top-level AST block;
- records stable ID, AST type, half-open UTF-16 source range, source order, document revision, SHA-256 source fingerprint, estimated height, optional measured height and computed vertical top;
- requires a caller-supplied positive height estimator; no unverified universal height is invented;
- validates unique IDs, contiguous order, non-overlapping source ranges and valid heights;
- supports source-offset → segment mapping, vertical-offset → segment/local-Y mapping, viewport/prefetch queries, and pinned segments for caret, selection and IME composing ranges;
- applies measured heights only for the matching document revision and reflows all later segment tops immutably;
- treats the model as derived state; it neither changes Markdown nor creates Widgets.

The vertical mapping is block-level only. Character-level vertical hit-testing, width-dependent text layout, scroll anchoring, dynamic insert/delete reconciliation, and actual Widget virtualization remain out of scope for 5.1.A / later packages. Source offsets in AST whitespace gaps are anchored to the nearest segment (ties downstream); this is an explicit caret-pinning fallback, not an assertion that the blank line belongs semantically to that AST node.

## 4. Design decisions and answers to the key questions

| Question | Decision |
|---|---|
| AST node to source | Use top-level AST block stableId + exact parser-provided `[start,end)` range. |
| Source to layout | Resolve source offset to a segment; segment carries top/height. Do not claim intra-text pixel mapping. |
| Unified field and interactive widgets | Keep the one document-wide TextField. Interactive widgets are currently separate and must eventually be interleaved by source order. |
| Is display order currently Markdown order? | No for the interactive widgets: the build concatenates type-specific lists before the text field. This is directly visible in build(). |
| What is built today? | One complete TextField plus all interactive widgets found by AST walks. |
| What can be deferred? | Interactive widgets can be considered for deferral only after preserving their edit state and their relation to the unified field. TextField source itself cannot be sliced based only on viewport geometry. |
| What must be pinned? | Any segment containing the caret, any selected source range, or any active composing range. |
| Height changes | Accept measurements only for the current revision; rebuild immutable index and shift later vertical tops. |
| Search/link to distant source | Use source offset → segment lookup as a foundation; activation/scroll coordination is later integration work. |
| Flutter/IME/RTL | Preserve UTF-16 offsets and current PositionMap/grapheme behavior; no widget detachment while composing is proven safe yet. |

## 5. Prototype test coverage

The new model tests cover:
1. top-level source-backed records and fingerprints with Arabic and joined emoji;
2. viewport, prefetch and an element crossing the viewport boundary;
3. pinning caret, multi-segment selection and composing range outside the viewport;
4. unknown estimated height becoming measured and shifting later blocks;
5. stale measurement rejection and invalid geometry;
6. UTF-16 source offset mapping and EOF handling.

The existing editor IME and Phase 4 integration tests remain the behavioral reference. The new tests do not replace them.

## 6. Risks and open questions

| Risk | Evidence / required next proof |
|---|---|
| TextField covers the full document | Current implementation. A segment-level editor cannot be inferred from block-level geometry. |
| Interactive widget order differs from source | Current type-grouped child list. 5.1.B needs a source-ordered composition model. |
| AST IDs may change | Metadata contract; use revision + fingerprint and explicit reconciliation. |
| Height estimates vary | Require device/style-specific estimator and replace estimates with measurements. |
| IME composing range | Pin model exists; actual detach/reattach safety still needs widget/device proof. |
| Selection across blocks | Pin every intersected segment; actual selection rendering across mixed interactive/text regions needs prototype. |
| Text layout depends on width, scale, fonts and direction | Estimator key/configuration must include these inputs before reuse. |
| Blank source between AST blocks | AST block ranges do not necessarily represent rendered inter-block spacing; estimator/layout adapter must account for gaps explicitly. |

## 7. Gate result

**5.1.A model implementation: completed in source and tests, including bounded viewport/range queries and immutable height updates.**  
**5.1.A behavioral acceptance: passed Flutter format, full analyze, recorder test and complete Flutter suite in CI run 50450295747. Device performance acceptance is deferred to 5.6.B/5.8.B.**  
**5.1.B production viewport rendering: not started.**

No Sliver, CustomScrollView or custom RenderObject is selected here. The decisive architectural constraint is the complete-document TextField; the next prototype must prove a safe composition strategy before choosing a scrolling primitive.
