# Phase 4 — Responsibility 6.1 Implementation Record

- Package: 6.1 — Code Block Source Mapping & Editor foundation.
- Scope: immutable source model, fenced-block mapping, intent-specific serialization, and document-controller adapter.
- Out of scope: UI widgets, language picker, clipboard UI, Live Editor projection changes, execution, and persistence.

## Implemented

Four implementation files were added under the Code Block interactive feature directory:

- note_markdown_code_block_model.dart
- note_markdown_code_block_source_map.dart
- note_markdown_code_block_serializer.dart
- note_markdown_code_block_controller.dart

The model is immutable and revision-bound. All ranges are half-open UTF-16 offsets into the canonical document source. The mapper requires the exact current AST node, verifies rawSource against its source slice, and derives opening fence, info string, language token, body, and closing fence ranges directly from source.

Only fenced ordinary codeBlock nodes are eligible. Unclosed blocks, indented code, container-prefixed blocks, malformed line endings, ambiguous delimiters, and parser/source mismatches fail closed. Math and Mermaid remain separate feature domains.

The serializer separates body and language edits. Body edits preserve the original fence, info string, surrounding source, and LF/CRLF convention; a closing-fence collision is rejected rather than silently resizing delimiters. Language edits replace only the first non-whitespace info-string token or insert at a validated empty info-string slot. The serializer rejects reserved Math and Mermaid aliases so a Code Block edit cannot silently change the AST node's feature domain; valid punctuation-bearing tags such as C# remain supported.

The controller is an adapter only. It delegates to the shared interactive commit helper, preserving revision checks, IME composition protection, document-wide undo/redo, and transaction history. It owns no source, history, focus, editor, or persistence state.

## Test coverage

Three focused suites cover model/mapping, serializer behavior, and shared-controller integration. Fixtures include backtick/tilde fences, longer closing fences, info-string metadata, LF/CRLF, empty/multiple-line bodies, Unicode source offsets, stale revisions, fence collisions, IME composition, and shared undo/redo.

## Deliberate limitations

This package does not claim that every parser-produced code node is editable. Container-prefixed and indented code blocks remain available through ordinary document editing and read-only presentation until their source-prefix contract is separately specified. This avoids manufacturing source positions or stripping list/blockquote prefixes.

The UI work in 6.2 must use the existing document-wide Live Editor. This package introduces no per-block TextField, TextEditingController, FocusNode, execution engine, or persistence path.

## Validation

Verified on the implementation branch at commit ba64329d5da8cb3780219b0b96a495262c153803. The GitHub Actions push run 49986198060 and pull-request run 49986203992 both completed successfully: changed-Dart formatting, full-app Flutter analysis, and the complete Flutter test suite (535 tests) all passed.
