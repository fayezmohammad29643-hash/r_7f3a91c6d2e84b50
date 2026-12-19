# Phase 4 — Package 6.2: Code Editing UI & Integration

## Scope

Integrate the 6.1 source-mapping/controller foundation into the existing unified Markdown Live Editor without creating a per-code-block editing surface, controller, focus node, or undo stack.

## Corrected interaction model

- Each eligible ordinary fenced code block is represented by a read-only source-backed preview card.
- The card displays the language and selectable code body, and copies the exact body snapshot to the clipboard.
- The body **Edit** action selects the exact source-backed body range in the existing document-wide Markdown TextField and requests the existing document FocusNode. All typing then follows the existing projection/position-map, IME, transaction, dirty-state, autosave, and undo/redo pipeline.
- While the selection is inside an eligible code body, the shared field styles that source range in monospace and temporarily uses LTR paragraph direction. The editor returns to the document's normal resolved direction when the selection leaves the code body.
- The language menu performs an explicit language-token operation through `NoteMarkdownCodeBlockController.changeLanguage` and the 6.1 language serializer. It changes only the language token and creates one shared document transaction; no language TextField or local editing controller is created.
- There is no per-card draft, local TextEditingController, local FocusNode, local commit/cancel state, or independent history. Body typing is ordinary live editing in the canonical source field; the document's shared undo/redo is the recovery mechanism.

## Integration and fail-closed boundary

- `NoteMarkdownLiveEditor` discovers codeBlock AST nodes and builds a card only when the 6.1 source mapper verifies the current revision, source slice, fence metadata, and top-level AST ownership.
- Nested code blocks (list, blockquote, callout, or other AST containers), container-prefixed forms, indented code, malformed fences, and ambiguous source mappings are rejected by the source mapper and remain editable through the unified Markdown field. The mapper now checks `parentStableId` so a nested block cannot be mistaken for a top-level fenced block merely because its local source slice resembles a fence.
- Body selection and language changes re-check the captured revision before acting. Language changes are serialized against the exact current node and committed through the existing interactive transaction path.
- Math and Mermaid blocks remain in their dedicated feature editors and are never exposed as ordinary code-language options.
- The preview does not execute code, evaluate user content, load remote resources, or create a secondary persistence model.
- No database, Supabase/RLS, schema, or persistence implementation changes are included.

## Regression coverage

### Package 6.2 UI and integration

- Widget coverage verifies the card is read-only (no TextField), delegates body/language actions, and copies the exact code body including line endings.
- Integration coverage verifies a single shared TextField and the existing FocusNode are reused; the body source range is selected; body typing enters shared history; undo/redo restore the exact source; and language changes go through the language serializer as one shared transaction.
- Additional integration coverage verifies multiple code blocks select the requested body while retaining one TextField, LTR direction and monospace styling while editing code in an RTL document, and fail-closed fallback for unsupported container code.
- Screen-level persistence coverage edits a fenced body, waits for autosave, closes the editor, reopens the note, and compares the exact canonical Markdown source.

### Package 6.1 audit acceptance matrix

The new `note_markdown_code_block_acceptance_matrix_test.dart` expands focused coverage across:

- Backtick/tilde fences, minimum and longer fence lengths, opening indentation, raw info strings, empty/unknown/mixed-case language identifiers.
- Empty, one-line, multi-line, blank-line, LF, and CRLF bodies; exact UTF-16 source ranges; Arabic/mixed-direction text, combining marks, emoji, tabs, trailing spaces, and long lines.
- Fence-like content that is not a closing fence; unclosed, nested/container-prefixed, and indented forms rejected fail-closed.
- Body and language serialization preserving all unrelated source, fence-collision rejection, stale-session and IME-composition rejection, failed-operation atomicity, repeated commits, shared undo/redo with selection restoration, adjacent Markdown/table/Math/Mermaid preservation, and exact saved-source restoration.

Existing 6.1 model, serializer, and controller tests continue to cover detached/stale nodes, source mismatch, revision checks, and transaction invariants.

## Validation

On code head `8d93d794b6078ec35e321177f547067904456d76`, GitHub Actions push run `49999196023` completed successfully:

- Changed-Dart formatting: passed.
- Full Flutter application analysis: passed with no issues.
- Complete Flutter test suite: **560 tests passed**.

The documentation head `d41686e72854aaf1db4b7a8da8ffd772e0939648` also passed PR workflow run `49999776196`: changed-Dart formatting, full Flutter analysis, and all **560 tests** succeeded. No APK/device build or physical-device profiling is claimed by this package.
