# Markdown Editor — Mermaid Package 5.1

- **Status:** Implemented source model, fail-closed preflight contract, and unit tests.
- **Scope:** Mermaid Source Model & Security only. This document does not claim that source editing, live preview, renderer recovery, or transaction integration (5.2/5.3) is implemented.

## Source ownership and mapping

- The canonical Markdown source remains owned by `NoteMarkdownDocumentController`.
- `NoteMarkdownMermaidModel` is ephemeral and revision-bound.
- Its source range is the AST Mermaid block range in UTF-16 offsets; its snapshot is verified against the exact source substring.
- The model retains both the complete original fenced Markdown and the parser-ready body. It does not reconstruct fences or normalize line endings.
- A model is rejected when node type, transient identity, bounds, or raw source cannot be verified.

## Validation pipeline

1. Empty body detection.
2. Existing `NoteMarkdownSafety.isSafeMermaidSource` policy.
3. Diagram declaration detection (comments and optional YAML frontmatter are skipped).
4. Membership check against a supported-type set supplied by the adapter for the resolved Mermaid dependency.
5. Syntax validation through an injected synchronous parser adapter.
6. Content-free diagnostic result with the verified block range.

Unsafe input is rejected before the parser adapter is called. Parser exceptions are contained and their raw text is not copied into diagnostics because it may include user-authored source.

## Dependency compatibility boundary

The repository declares `mermaid_flutter: ^0.5.0`. The branch does not track `pubspec.lock`; the GitHub Actions dependency-install step resolved both `mermaid_flutter 0.5.0` and its `mermaid_core 0.5.0` dependency. The implementation now declares `mermaid_core: ^0.5.0` directly so the parser API is an explicit compile-time dependency rather than an accidental transitive import.

`NoteMarkdownMermaidValidator.forInstalledRenderer()` uses the `Mermaid.render` parser/layout pipeline from that resolved core package with `ApproximateTextMeasurer`. It builds only an in-memory scene; it does not paint a widget, create SVG/HTML, execute callbacks, or fetch resources. Parse/layout exceptions are converted to content-free diagnostics. The supported diagram-type set is maintained against the 28 diagram families exposed by this dependency line and is checked before invoking the parser.

The renderer and validator therefore share the same `mermaid_core` parser family. If the Mermaid dependency is upgraded, update the supported-type set and parser regression tests in the same change; do not infer support from Mermaid.js upstream alone.

## Explicit non-goals

- No changes to the existing security deny-list.
- No Mermaid widget or live editor.
- No source mutation, transaction, persistence, or independent undo history.
- No claim that a syntactically accepted diagram is guaranteed to render on every device.
- No guessed line/column positions for parser errors.
