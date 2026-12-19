# Phase 4 — Code Blocks: Architecture Audit & Contracts

- **Package:** 0.1 — Architecture Audit & Contracts (Code Blocks addendum).
- **Audited branch:** work/phase-1-markdown-editor-foundation-20261212.
- **Audited code revision:** cb69d152b81ee168bd6c5f1ea93813c610ab8497 (the branch head before the documentation-only Package 0.1 commits).
- **Scope:** Read-only audit of the existing Code Block AST, source metadata, renderer, unified live-editing surface, shared interactive transaction core, and current tests. This document defines the implementation contract for Responsibilities 6.1 and 6.2; it does not implement either responsibility.
- **Canonical source:** The Markdown string owned by NoteMarkdownDocumentController. No code-specific source store, AST, history, or persistence model is permitted.
- **Parent document:** markdown-editor-phase-4-architecture.md.
- **Execution plan:** markdown-editor-phase-4-implementation-plan.md.

> This audit distinguishes observed implementation from future contracts. Existing parsing or read-only rendering must not be mistaken for interactive editing.

## 1. Executive result

The repository already parses ordinary fenced code blocks into the existing Markdown AST and can render their code text as selectable, read-only content. It does **not** yet contain a Code Block-specific source map, model, controller, serializer, editable interaction widget, or Code Block-focused test suite.

The current implementation is a suitable foundation. No AST rewrite, second editor, second document controller, or persistence change is justified.

The critical design decision for Responsibility 6 is:

**A Code Block is an interactive region of the existing Markdown document, not a separate editable document.** Its source edits must converge on the existing document-wide editing surface and transaction/controller path. A dedicated preview/action widget may be added, but it must not introduce a per-Code-Block TextField or an independent Markdown editing buffer.

### 1.1 Verified implementation state

| Concern | Observed state | Consequence for Responsibility 6 |
|---|---|---|
| AST node type | NoteMarkdownNodeType.codeBlock exists | Reuse the current AST node. |
| Source snapshot | Nodes carry range and rawSource | Validate both against the current document before constructing an editable model. |
| Parsed code text | node.text contains parser-produced code text | Display convenience only; never use it to reconstruct or overwrite Markdown. |
| Language | node.language is populated from a parser class convention | Useful normalized hint, not a lossless representation of the opening info string. |
| Syntax metadata | node.syntaxRanges may include opening and closing fence-line ranges | These ranges do not currently provide a complete, dedicated code-block source map. |
| Renderer | _buildCode uses SelectableText in an LTR, monospace container | Read-only selection exists; editing, language presentation, and copy action are not implemented here. |
| Live editor | One document-wide _LivePreviewTextEditingController and one TextField | Code editing must reuse this surface and its selection/composition mapping. |
| Shared interactive core | Revision-bound element/session/helper and transaction result/error types exist | Use the shared core; do not create a Code Block-specific transaction path. |
| Persistence | Existing canonical Markdown save path | No schema or repository changes are needed. |
| Code-specific feature files | No interactive/code/ implementation exists in the audited tree | Responsibility 6.1 creates the source model/map/serializer/controller layer. |
| Code-specific tests | No Code Block model/source-map/serializer/widget test files exist | Add focused tests before wiring the feature into the live editor. |

## 2. Existing code path — detailed findings

### 2.1 AST representation

The AST model is defined in:

- lib/features/notes/markdown/note_markdown_ast.dart

The existing NoteMarkdownNode exposes the following relevant fields:

- type
- range
- rawSource
- text
- language
- syntaxRanges
- stableId
- parentStableId
- attributes
- children

The source range and raw source are the source-backed evidence. The parsed text and language are derived parser values.

The AST does **not** currently expose dedicated fields for:

- Opening fence range.
- Closing fence range.
- Code-content range.
- Fence character (backtick or tilde).
- Fence length.
- Opening indentation.
- Raw info string after the opening fence.
- Language-token range within the info string.
- Original line-ending convention.
- Whether the block is closed or parser-diagnosed as unclosed.

These belong in a Code Block source model/map, not as a second AST or persisted data structure. Do not expand the global AST solely to serve the first Code Block UI unless the source-map audit proves a shared AST contract is genuinely required.

### 2.2 Parser conversion

The parser conversion is in:

- lib/features/notes/markdown/note_markdown_engine.dart
- Method: _convertCodeBlock

Observed behavior:

1. It reads the parser's pre element and looks for a child code element.
2. It obtains code text from the code element's textContent, falling back to the parent element's textContent.
3. It reads the class attribute and recognizes a language only when it starts with language-.
4. The language suffix is lowercased and stored in node.language.
5. Ordinary languages produce NoteMarkdownNodeType.codeBlock.
6. The language aliases used for math/LaTeX are converted to mathBlock.
7. Mermaid and the configured diagram aliases are converted to mermaidBlock.

Implications:

- node.language is normalized metadata, not the original opening info string. It cannot safely reproduce casing, additional info-string tokens, spacing, or other parser-supported metadata.
- A Code Block feature must accept only codeBlock nodes. Math and Mermaid nodes are separate interactive domains and must not be silently reclassified or captured by the Code Block controller.
- The parser-produced node.text may have parser normalization semantics. It must not be treated as the exact source body for serialization.
- The original Markdown slice must be read from the canonical document using validated source offsets.

### 2.3 Source ranges and fence decorations

Source syntax metadata is added in:

- lib/features/notes/markdown/note_markdown_ast_metadata.dart
- Method: _addCodeFenceSyntax

Observed behavior:

- It inspects the source slice for the AST node.
- It recognizes opening fences made from at least three backticks or tildes, with up to three leading spaces or tabs in the current metadata recognizer.
- It records the entire opening line as a syntax range.
- It searches backward for a closing line made from the same fence character with a length at least as large as the opening fence, allowing trailing spaces/tabs.
- If found, it records the entire closing line as a syntax range.
- It does not expose a content-only range, a delimiter-only range, the info-string token range, or a parsed fence descriptor.

Important limitation to address in 6.1:

The metadata recognizer splits on LF and its closing-line expression allows only spaces/tabs after the fence. A CRLF closing line retains a CR character after splitting and is therefore not guaranteed to match that expression. Do not assume that the current syntaxRanges list is complete for CRLF documents. The dedicated source map must explicitly recognize and preserve LF and CRLF, and tests must prove it.

The metadata ranges are presentation hints. The Code Block source map must independently validate the complete source slice and must fail closed when it cannot identify the opening/body/closing boundaries unambiguously.

### 2.4 Raw source and parser diagnostics

The engine retains the original source in the document and the converted code node stores its raw source slice. Existing regression tests check that mapped node rawSource agrees with the corresponding source substring for representative Markdown constructs.

The parser also reports an unclosed-code-fence diagnostic for an unclosed tilde-fenced block, while retaining the code block and document source.

Contract:

- Preserve malformed or unclosed source exactly.
- An unclosed or ambiguously mapped block is not editable through the structured Code Block UI until a safe mapping can be established.
- Never synthesize a closing fence or normalize malformed source as a side effect of opening the editor.
- A source-mode repair can be considered separately; it must still use the shared document editing path.

### 2.5 Renderer behavior

The read-only renderer is:

- lib/features/notes/markdown/note_markdown_renderer.dart

For NoteMarkdownNodeType.codeBlock, it calls _buildCode(context, node.text). _buildCode currently:

- Renders a monospace, LTR SelectableText.
- Uses a styled container.
- Does not expose a Code Block editing callback.
- Does not expose a language selector or a Code Block source model.
- Does not serialize edits or interact with the document controller.

This is appropriate for a read-only renderer. Do not convert NoteMarkdownView into the editing authority. Code Block interaction belongs in the live-editor/presentation integration layer and the shared interactive transaction path.

### 2.6 Unified live-editor behavior

The editable surface is:

- lib/features/notes/widgets/note_markdown_live_editor.dart

Observed behavior:

- It maintains one _LivePreviewTextEditingController.
- It maintains one document-wide TextField with the existing focus node.
- It converts display-space editing values back to source-space values through NoteMarkdownLivePreviewProjection.
- It forwards the complete source editing value through the existing callback.
- It currently integrates interactive Callouts, Tables, Math, and Mermaid through dedicated widget builders.
- There is no Code Block-specific widget builder or Code Block editing controller.

The additional interactive widgets do not change the canonical source owner. For Code Blocks, do not add a TextField per block, a second focus node, or an independent undo stack. Any preview/action affordance must resolve to a current source range and use the document-wide editor for keyboard entry, selection, and IME behavior.

The Code Block UI must also avoid duplicating the code body in a second editable representation. If a separate preview card is used, it is a presentation of the source slice only; the canonical editable content remains in the unified surface.

## 3. Existing tests and verified coverage

Relevant existing tests include:

- test/features/notes/markdown/note_markdown_engine_test.dart
- test/features/notes/markdown/note_markdown_engine_regression_test.dart
- test/features/notes/markdown/note_markdown_view_test.dart
- test/features/notes/markdown/editor/note_markdown_live_editor_test.dart
- test/features/notes/markdown/editor/note_markdown_live_editor_ime_test.dart

Observed coverage includes:

- Recognition of fenced code as a codeBlock AST node.
- Fenced code does not contribute link/tag/attachment references.
- A tilde-fenced unclosed code block is retained and diagnosed.
- Representative node raw-source ranges agree with the source slice.
- The renderer and unified editor have their own broader rendering/editing tests.

Not established by the current test inventory:

- A Code Block-specific model or source-map test suite.
- Exact opening and closing fence ranges.
- Content-only range boundaries for backtick and tilde fences.
- Fence lengths greater than three and closing fences longer than opening fences.
- Raw info-string preservation, including additional tokens and unusual spacing.
- Language-token replacement that preserves unrelated info-string text.
- LF/CRLF fidelity for code-body edits.
- Tabs, indentation, and nested list/blockquote container prefixes.
- A closing-fence collision introduced by edited code content.
- Stale Code Block sessions, source mismatch, or Code Block transaction tests.
- Copy behavior, language changes, cancel/accept, and Code Block UI integration.
- Undo/redo and save/reopen acceptance specifically for Code Blocks.

These are explicit additions to the Responsibility 6 test plan, not claims that the existing parser or editor is broken.

## 4. Responsibility 6.1 — source model, mapping, and serializer contracts

### 4.1 Proposed implementation files

Create only after Package 0.2 contracts have been accepted and the exact existing helper APIs have been rechecked:

~~~text
lib/features/notes/markdown/interactive/code/
  note_markdown_code_block_model.dart
  note_markdown_code_block_controller.dart
  note_markdown_code_block_source_map.dart
  note_markdown_code_block_serializer.dart

test/features/notes/markdown/interactive/code/
  note_markdown_code_block_model_test.dart
  note_markdown_code_block_source_map_test.dart
  note_markdown_code_block_controller_test.dart
  note_markdown_code_block_serializer_test.dart
~~~

These are proposed paths, not existing files.

### 4.2 Model contract

The model is an immutable, revision-bound projection of one current AST Code Block. At minimum it should expose:

- Current node stable ID as a transient hint.
- Captured document revision.
- AST node range.
- Complete block source range.
- Opening fence line range.
- Opening fence token range.
- Optional info-string range and language-token range.
- Code content range.
- Closing fence line/token range when present.
- Fence character and exact fence length.
- Opening indentation/prefix information required to preserve container syntax.
- Exact raw info string.
- Normalized language identifier, if safely recognized.
- Exact original block source snapshot.
- Exact code-content source snapshot.
- Line-ending information needed for a source-preserving replacement.
- A validity/diagnostic result when a complete mapping cannot be proven.

All offsets are half-open UTF-16 offsets into the canonical document source, matching Dart String offsets and the document controller.

The model must not store a mutable code draft as an alternate source of truth. Any UI draft/checkpoint is transient interaction state and must be reconciled with the canonical controller before it is considered committed.

### 4.3 Source-map contract

The source map must:

1. Accept only a codeBlock node from the exact current document and revision.
2. Validate node bounds and exact source snapshot before deriving any subranges.
3. Identify the opening fence and closing fence from the original source, not from node.text.
4. Support both backtick and tilde fences and preserve the original character and length.
5. Respect the parser's accepted fence rules; it must not invent a competing Markdown grammar.
6. Identify the body range without consuming the opening/closing line terminators incorrectly.
7. Preserve LF and CRLF boundaries exactly.
8. Preserve indentation and any enclosing list/blockquote prefixes. If the parser's node range includes container syntax that cannot be mapped losslessly, reject structured editing rather than guessing.
9. Preserve the full original info string and identify the language token separately only when the token boundary is unambiguous.
10. Treat an unclosed fence, invalid source slice, ambiguous range, or unsupported indented-code representation as non-editable through this structured feature.
11. Never infer source offsets from rendered text, selectable text, or parser-normalized code text.
12. Return immutable ranges and a content-free diagnostic/result.

The parser remains authoritative for whether a node is a Code Block. The feature source map is responsible only for proving the source subranges needed for a safe edit.

### 4.4 Indented code and specialized blocks

The current AST uses the same broad parser conversion path for parser-produced code containers, but the Responsibility 6 plan is explicitly fence-oriented: it requires Fence Prefix/Suffix and fence preservation.

Therefore:

- Structured editing in 6.1 is initially limited to fenced code blocks whose complete source mapping can be proven.
- Indented code blocks without explicit fences remain read-only/source-editable through the normal document surface; they must not be assigned fabricated fence metadata.
- Math and Mermaid nodes remain owned by their dedicated feature models and controllers.
- Unsupported or malformed cases remain lossless and fail closed.

If product requirements later demand indented-code structural editing, it requires a separately specified serializer contract and test matrix rather than pretending it is a fenced block.

### 4.5 Serializer contract

The serializer must distinguish three independent edit intents:

1. **Body edit:** replace only the validated content range. Preserve the exact opening fence, info string, closing fence, surrounding Markdown, indentation, and line-ending convention.
2. **Language edit:** replace only the validated language token (or a precisely defined empty-token insertion point). Preserve the rest of the info string, opening fence, body, and closing fence.
3. **Fence edit:** a separate explicit operation. It must not happen as a side effect of body editing.

For ordinary body edits, preserve the original fence character and length. If the replacement body would contain a line that would terminate the existing fence under the parser's rules, reject the operation with a typed unsupported/validation result. Do not silently shorten, lengthen, or change the fence in a body-only operation.

If the product later elects to auto-lengthen a fence to accommodate such content, that must be a separately named full-block serialization operation with dedicated tests and explicit acceptance; it is not part of the default body-edit contract.

The serializer must:

- Preserve all source outside the requested replacement range byte-for-byte/code-unit-for-code-unit.
- Preserve the original line-ending convention.
- Preserve trailing newlines and blank lines intentionally.
- Never trim code content.
- Never normalize tabs or spaces.
- Never use node.text as the replacement source.
- Validate the resulting block by reparsing it before reporting success where the implementation boundary allows.
- Return a typed failure without mutation when the requested representation is unsafe or ambiguous.

### 4.6 Controller and transaction contract

The Code Block controller is a feature adapter, not a document owner.

- It resolves a fresh AST node from the current NoteMarkdownDocumentState.
- It creates a new NoteMarkdownInteractiveSession using NoteMarkdownInteractiveHelpers.beginSession.
- It validates that the session target type is codeBlock.
- It uses the model's current revision and source snapshot as preconditions.
- It delegates commit to NoteMarkdownInteractiveHelpers.commit.
- It never edits state.source directly and never calls repository save methods.
- It never creates Code Block-specific undo/redo history.
- A successful commit is one normal interactive document transaction with the mandatory expected revision.
- Stale revision, active IME composition, invalid range, source mismatch, parser/serializer failure, or ambiguous mapping leaves source and history unchanged.
- After every successful edit, the next interaction must resolve a fresh node/session from the new document state.

Body, language, and fence edits must be separately labelled operations with distinct validated source ranges. A body edit must never accidentally replace the language or delimiters.

## 5. Responsibility 6.2 — UI and live-editor integration contracts

### 5.1 Preview and editing surface

- Preview is a read-only presentation of the current code source.
- Editing is performed through the existing document-wide live TextField and its controller/focus node.
- Entering edit mode resolves the current Code Block model and moves the shared source-space selection to the mapped code-content range.
- The code editing region uses LTR direction and monospace presentation, while the surrounding document retains its own directionality and source-space selection semantics.
- No per-block TextField, independent TextEditingController, separate FocusNode, or independent undo stack is introduced.
- Long code blocks must remain usable without creating an unbounded collection of per-line widgets.
- Copy reads the exact validated code-content source slice and invokes the platform clipboard only after an explicit user action.
- Copy must not include fence markers unless the user explicitly chooses a separate “copy Markdown block” action.
- Language changes use the separate language-token serializer operation.
- A failed map/parse falls back to the original source presentation and does not hide or rewrite the code.

### 5.2 Accept and cancel

The implementation must define whether edits are live canonical edits or staged edits. The default contract is:

- Keyboard entry flows through the shared live editor and therefore updates canonical document state through normal transactions.
- If the UI exposes Cancel, it must use the existing document checkpoint/restore capability (or an equivalent controller-owned atomic mechanism) to restore the pre-session source, selection, composition, and history snapshot exactly.
- Cancel must not manually reconstruct a prior Markdown string or mutate a private copy into the document.
- Accept/finish closes the interaction session and leaves the committed canonical source in place; the existing screen autosave coordinator persists it.
- A per-Code-Block Saving indicator may reflect the screen/controller save lifecycle but must not initiate an independent persistence request.
- If the existing checkpoint API cannot provide the required atomic restoration semantics for this interaction, the UI must not expose a misleading Cancel action until that contract is implemented and tested.

### 5.3 Selection, IME, and accessibility

- All saved/restored positions are source-space UTF-16 offsets.
- Use the existing position map when translating from the visible projection.
- Preserve selection direction and affinity where possible.
- Do not replace the live editor controller or focus node during an edit.
- Do not commit a structured Code Block operation while a non-collapsed IME composing range is active; defer or reject and let the user finish composition.
- Test code containing Arabic comments, mixed Arabic/English text, combining marks, emoji, tabs, and long lines.
- Expose semantic labels for the Code Block, language, Copy, Edit, Finish, and Cancel actions.
- Keyboard navigation must not steal ordinary text-editing shortcuts or break the existing document-wide undo/redo behavior.

## 6. Security and safety

- Code is inert user-authored text. It must never be executed, evaluated, compiled, interpreted, or run automatically.
- No shell, Dart VM, JavaScript runtime, notebook kernel, remote execution service, or arbitrary plugin execution is part of Responsibility 6.
- Syntax highlighting, if introduced later, must be a presentation-only tokenizer/highlighter. It must not execute source or interpret embedded HTML/links.
- Do not render arbitrary code as HTML.
- Copy is an explicit user gesture; no automatic clipboard writes.
- Error messages, logs, analytics, and diagnostics must not contain code contents or complete Markdown source.
- Do not treat language identifiers as trusted executable commands or file paths.
- Keep unknown languages as inert text and preserve their original info string.

## 7. Required test matrix for Responsibilities 6.1 and 6.2

### 7.1 Source mapping

- Backtick and tilde fences.
- Minimum and longer fence lengths.
- Closing fence equal to and longer than opening fence.
- Opening indentation and valid whitespace.
- Empty body, one-line body, trailing newline, multiple blank lines.
- Empty info string, known language, unknown language, mixed-case language, and additional info-string tokens.
- LF and CRLF source.
- Arabic and mixed RTL/LTR code comments.
- Tabs, spaces, trailing spaces, and long lines.
- Code containing backticks or tildes that do not terminate the active fence.
- A body line that would collide with the active closing fence.
- Unclosed/malformed fences.
- Fenced code nested in blockquotes and lists.
- Indented code block rejection from the fenced-code model.
- Stale node/source snapshot and out-of-bounds AST ranges.
- Exact preservation of the source before and after the block.

### 7.2 Serialization and transaction behavior

- Body edit preserves opening fence, info string, closing fence, and line endings.
- Language edit preserves unrelated info-string tokens and code body.
- Body edit cannot alter the language token or fence ranges.
- Unsafe closing-fence collision is rejected without source/history mutation.
- Stale revision and source mismatch are rejected.
- Active composition is rejected/deferred without mutation.
- Each successful user operation creates one shared history entry.
- Undo/redo restores exact Markdown source and selection.
- Repeated edits to the same block undo/redo in order.
- A failed serializer/parser/controller operation leaves source, revision, selection, and history unchanged.
- A Code Block edit does not alter adjacent headings, paragraphs, tables, callouts, links, attachments, Toggle, math, Mermaid, or other code blocks.

### 7.3 UI and persistence acceptance

- Preview remains read-only until explicit edit intent.
- Edit focuses the existing document-wide field at the exact content range.
- No additional TextField or FocusNode is created for a Code Block.
- Copy copies exactly the code body.
- Language change updates only the language token.
- Cancel restores the exact checkpoint if offered.
- Finish/accept leaves source in the document controller and schedules normal autosave.
- Save, close, reopen, and compare the exact Markdown source.
- Test a long document with multiple code blocks and unrelated interactive elements.
- Test RTL surroundings and LTR code content on the same document.
- Verify that no code execution or network activity is triggered by rendering or editing.

## 8. Implementation dependency and file ownership

| Step | Responsibility | Depends on | Boundary |
|---|---|---|---|
| 0.1 | Architecture audit and contracts | Existing branch | This document and the parent Phase 4 architecture audit |
| 0.2 | Shared interactive infrastructure | Accepted 0.1 contracts | Shared element/session/helper/result/error only |
| 6.1 | Code model, source map, controller adapter, serializer | 0.2 and this Code Block contract | No live-editor UI yet |
| 6.2 | Preview/edit affordance and live-editor integration | 6.1 | Reuse the one document-wide editing surface |
| 7.1 | Cross-element regression | All six responsibilities | One mixed document and shared history |
| 7.2 | Release validation | 7.1 | Full test, save/reopen, device and performance gates |

Do not start 6.1 before Package 0.2 is present and its revision/range/history guarantees are verified. Do not start 6.2 before 6.1's source-map and serializer tests pass.

## 9. Open decisions and explicit non-goals

The following decisions are intentionally conservative:

1. Fenced code blocks are the initial structured-editing scope. Indented code remains outside the structured Code Block model.
2. The original fence character and length are preserved by body edits. A colliding body is rejected; automatic fence resizing is not assumed.
3. Language editing changes only a validated language token and preserves the rest of the info string.
4. No syntax-highlighting dependency is required to complete the source-editing contract.
5. No code execution, preview runtime, compiler, or external service is in scope.
6. No AST schema, database schema, repository persistence, or Phase 5 viewport architecture change is required.
7. If nested container prefixes cannot be mapped losslessly, the block is read-only through the structured UI until a tested mapping strategy exists.

These decisions keep the first implementation safe and source-preserving. Any change requires an explicit plan update and regression tests.

## 10. Package 0.1 Code Block audit exit criteria

- [x] AST node fields and parser conversion behavior inspected.
- [x] Math/Mermaid special-language routing distinguished from ordinary Code Blocks.
- [x] Fence syntax metadata behavior inspected, including its CRLF limitation.
- [x] Read-only renderer behavior inspected.
- [x] Unified live-editor ownership and current interactive integration inspected.
- [x] Existing parser, renderer, and live-editor test coverage inspected.
- [x] Missing Code Block models, source map, serializer, controller, UI, and focused tests identified.
- [x] Canonical-source, revision, selection, IME, transaction, history, persistence, and security contracts defined.
- [x] 6.1/6.2 dependencies, file ownership, test matrix, and fail-closed rules documented.
- [x] No application behavior or feature implementation changed by this audit.

**Package 0.1 Code Block addendum: complete.** The next implementation gate is Package 0.2 review/verification, followed by Responsibility 6.1.
