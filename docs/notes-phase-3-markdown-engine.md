# Notes Phase 3 — Markdown Engine

> **Historical phase record — superseded where it describes the retired Quill/NoteBlock implementation.** This document is retained for audit context, not as the current architecture or an active implementation requirement. The current contract is [Observant Markdown Specification](notes-markdown-specification.md); see [the Markdown-first architecture](architecture/observant-notes-markdown-first.md) for the final system.


**Status:** Implemented parser/AST/renderer foundation  
**Target branch:** \`feature/observant-phase-0-diagnostics-copy\`  
**Specification:** \`docs/notes-markdown-specification.md\` §§4–13

## Scope

Phase 3 supplies one in-memory Markdown engine and one renderer that consumes its output. It does not replace the current editor, change Repository persistence, modify the SQLite schema, or remove Quill/NoteBlock compatibility. Those changes remain assigned to Phases 4–9.

## Components

- \`note_markdown_ast.dart\`: immutable document, node, source-range, diagnostic and reference contracts. There are no JSON or SQLite serializers for these types.
- \`note_markdown_engine.dart\`: CommonMark/GFM parsing through the Dart Markdown parser, normalization of Observant extensions, source-preserving recovery, and extraction of references from the same AST.
- \`note_markdown_renderer.dart\`: read-only Flutter rendering of that AST. It does not parse source, save content, access the filesystem or automatically fetch remote images.

## Syntax covered by this phase

Standard headings, paragraphs, blockquotes, unordered/ordered and task lists, inline marks, code spans/fences (including unclosed-fence recovery), thematic breaks, GFM tables, callouts, collapsible toggles, display/inline math, Mermaid fences, footnotes with missing/duplicate-definition diagnostics, explicit anchors with marker source ranges, inline tags, comments, legacy wiki-link input, Markdown links/images and canonical Observant URI families.

Reference validation recognizes note IDs, note embeds as a distinct reference kind, attachment IDs, Quran ayah IDs, Dhikr IDs, schedule task IDs, reserved Project IDs and supported external URL schemes. Each Markdown link destination retains its own source range, including repeated identical destinations. Project references remain reserved and unresolved. Title-based wiki links remain unresolved until a later repository-aware phase can resolve them unambiguously.

## Source preservation and security

The parser retains the exact original source string on \`NoteMarkdownDocument\`. AST ranges are expressed in Dart string offsets (UTF-16 code units). Parser diagnostics are content-free and carry source ranges. A malformed construct is reported rather than silently deleting or rewriting the input.

HTML outside the allowlist is represented as complete inert source for safe text fallback, including inline elements rejected for event attributes. Unsafe table-container and cell attributes are rejected rather than ignored. Raw HTML links/images are not navigable. Unsupported URI schemes, filesystem paths and active destinations are inert; the renderer never opens a path or fetches a remote image. A shared conservative Mermaid policy rejects active links, HTML, external URLs, resource directives and initialization directives; rejected diagrams retain a selectable code fallback and a parser diagnostic.

Note embeds are supplied through an explicit renderer callback and are guarded by a recursion stack and maximum depth. Attachment references are parsed and presented as safe unresolved placeholders (or through an injected renderer callback); resolving managed file IDs to local binaries belongs to Phase 7. Reserved Project references remain non-activatable because no Project navigation adapter exists.

## Verification

Run the Phase 3 gate:

\`\`\`sh
flutter pub get
dart format --output=none --set-exit-if-changed \\
  lib/features/notes/markdown/note_markdown_ast.dart \\
  lib/features/notes/markdown/note_markdown_engine.dart \\
  lib/features/notes/markdown/note_markdown_renderer.dart \\
  test/features/notes/markdown
flutter analyze \\
  lib/features/notes/markdown \\
  test/features/notes/markdown
flutter test --no-pub test/features/notes/markdown
\`\`\`

The automated suite covers parser and GFM structures, Observant extensions, exact and repeated link ranges, distinct note-embed references, anchor-marker ranges, missing/duplicate footnotes, malformed fences, URL-fragment tag exclusions, invalid URI handling, HTML source preservation, source immutability and bidi-safe inline-code/embed fallbacks. Real-device typography, accessibility audits, IME behavior, attachment resolution, repository-backed target lookup and frame-time measurements are not claimed by this phase.

## Explicit non-goals

No Markdown editing surface, autosave coordinator, SQLite writes, revision model, FTS rebuild, backlink persistence, attachment file resolver, import/export workflow, or deletion of NoteBlock/Quill code is introduced here.
