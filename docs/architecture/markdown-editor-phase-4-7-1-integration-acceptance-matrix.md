# Phase 4.7.1 — Cross-Element Integration & Regression Acceptance Matrix

**Target baseline:** `work/phase-1-markdown-editor-foundation-20261212`  
**Baseline commit:** `2a330b16b26f7a134282a23c0cc8c28ab1c0b787`  
**Execution branch:** `work/phase-4-7-1-integration-acceptance-20261217`  
**Scope:** Package 7.1 only. Package 7.2 (performance, accessibility release sign-off, Android IME device validation) is explicitly out of scope.

## 1. Purpose and acceptance rule

This matrix is the test contract for closing Phase 4.7.1. A widget being present, an isolated unit test passing, or an element rendering successfully is not sufficient. The integrated document must preserve the canonical Markdown source, AST, source ranges, selection/history behavior, neighboring content, and persisted content across the edit lifecycle.

Each row must be marked **PASS** only after the named automated test is implemented and run successfully on the final candidate commit. **EXISTING** means relevant coverage already exists but does not yet satisfy the integrated acceptance scenario. **GAP** means no sufficient evidence was found at baseline. A failure must be fixed at its root cause or recorded as a blocker; it must not be hidden by weakening an assertion.

## 2. Baseline evidence inspected before implementation

| Area | Existing evidence | Baseline assessment |
|---|---|---|
| Composite document fixture | `test/features/notes/markdown/phase4_interactive_elements_integration_test.dart` contains Arabic text, table, internal-link syntax, callout, inline/block math, Mermaid, code, HTML details/toggle, and attachment syntax. | EXISTING |
| Shared editing surface | The integration test asserts one `NoteMarkdownLiveEditor` and one body `TextField`; `note_markdown_live_editor.dart` owns the unified source-backed field and projection. | EXISTING |
| Table edit | Composite test edits a cell through `NoteMarkdownTableController`. | EXISTING |
| Callout edit | Composite test updates a callout through `NoteMarkdownCalloutController`. | EXISTING |
| Math edit | Composite test applies a revision-bound source-range transaction to inline math. | EXISTING |
| Mermaid edit | Composite test applies a revision-bound source-range transaction to Mermaid content. | EXISTING |
| Code edit | Composite test selects code in the unified editor and changes its body. | EXISTING |
| Link navigation | Link resolver/live-editor/screen tests exist separately; the composite fixture only asserts the internal-link Markdown string remains unchanged. | GAP in the combined journey |
| Global undo/redo | Composite test undoes and redoes all edits in the document controller. | EXISTING; strengthen exact source and AST assertions after every step |
| Toggle/attachment preservation | Composite test checks their source strings survive edits. | EXISTING; needs persistence proof |
| Stale revision/source range | Shared interactive helper tests cover stale sessions and source mismatch in isolation. | EXISTING; add cross-element regression sequence |
| Target deleted after session starts | No integrated evidence found at baseline. | GAP |
| Adjacent element edit invalidates old session | No integrated evidence found at baseline. | GAP |
| Active IME composition conflict | Shared helper rejects active composition; no composite regression scenario found. | GAP |
| Autosave + close/reopen of the same composite document | Screen tests prove persistence for individual callout, code block and table cases, not the complete multi-element fixture. | GAP |
| Parser/renderer/persistence failure and neighboring-source integrity | Autosave retry tests and individual validators exist; no integrated failure journey covers the composite source. | GAP |

## 3. Composite canonical fixture contract

The acceptance fixture must contain all of the following in one source document:

- Heading and ordinary paragraphs before, between and after interactive blocks.
- An Arabic RTL paragraph and a mixed Arabic/English paragraph.
- A GFM table with at least one editable body cell.
- An external link and an internal note link.
- A callout with title and multiple body lines.
- Inline math and block math.
- A Mermaid fenced block.
- A fenced code block with a language tag.
- An HTML details/toggle block.
- An attachment reference.
- Stable sentinel text immediately before and after the interactive elements.

The fixture must be immutable test input. Tests must compare the exact expected Markdown, not merely use `contains` for every assertion. The only expected changes are those deliberately made by the scenario.

## 4. Acceptance matrix

| ID | Scenario | Required assertion/evidence | Baseline | Closure test |
|---|---|---|---|---|
| DOC-01 | Composite fixture parses | Required AST node types exist; document AST source equals controller source; all required sentinel ranges are in bounds. | EXISTING | Composite integration |
| DOC-02 | One canonical editor | Exactly one body editor/TextField; interactive editing does not mount a competing document editor. | EXISTING | Composite integration |
| TBL-01 | Edit a table cell | Exact cell value changes; table delimiters/alignment/other cells remain byte-for-byte unchanged. | EXISTING | Composite integration |
| LNK-01 | Activate internal link | Link is resolved from current source range and invokes the screen navigation callback with the intended target; no mutation to source. | GAP | Composite navigation test |
| LNK-02 | External link policy | External URI passes the existing safe resolver path; unsafe/unsupported schemes do not navigate. | EXISTING separately | Resolver regression |
| CAL-01 | Edit callout | Type/title/body update; prefix/quote markers and adjacent text are preserved. | EXISTING | Composite integration |
| MAT-01 | Edit inline and block math | Both content ranges update while delimiters and neighboring Markdown remain exact. | EXISTING partially | Composite integration |
| MER-01 | Edit Mermaid | Diagram source changes; fence/language and unrelated code/math blocks remain exact. | EXISTING | Composite integration |
| COD-01 | Edit code block | Code body changes through the unified field; fence and language remain exact. | EXISTING | Composite integration |
| REG-01 | Preserve toggle and attachment | Both remain exact after all interactive edits and after undo/redo. | EXISTING | Composite integration |
| TXN-01 | Global undo | Undo each integrated edit in reverse order; source and AST return to the exact original fixture. | EXISTING partially | Composite integration |
| TXN-02 | Global redo | Redo count equals undo count; exact final source and AST are restored. | EXISTING partially | Composite integration |
| TXN-03 | Delete target after session creation | A previously opened editor/session cannot write into a deleted or replaced target; source remains unchanged and rejection is explicit. | GAP | Stale-session regression |
| TXN-04 | Adjacent edit invalidates old range | After editing an adjacent node, a session created from the old revision/range is rejected; no neighboring content is overwritten. | GAP | Stale-session regression |
| TXN-05 | Stale revision | A transaction with an old expected revision is rejected without changing source, revision, selection, or history. | EXISTING separately | Stale-session regression |
| TXN-06 | Stale source snapshot/range | A session whose source snapshot no longer matches is rejected; no partial mutation occurs. | EXISTING separately | Stale-session regression |
| IME-01 | Active composition conflict | An interactive structured edit is rejected while a composing range is active; source and composing range remain intact. | EXISTING helper behavior | Stale-session regression |
| SRC-01 | Source/AST consistency | After each successful edit, undo and redo, `state.document.source == state.source`; expected AST nodes remain parseable and ranges valid. | EXISTING partially | Composite integration |
| SRC-02 | Neighbor preservation | Exact prefix/suffix sentinels, links, toggle, attachment and unrelated element blocks remain unchanged except for the target edit. | EXISTING partially | Composite integration |
| SAV-01 | Autosave complete composite source | The repository receives the exact final Markdown snapshot, not a projection or a partial element draft. | GAP | Composite screen persistence |
| SAV-02 | Close/reopen | Dispose and recreate the editor using the saved page; reopened field/document source equals the exact final source and required elements parse again. | GAP for composite | Composite screen persistence |
| SAV-03 | Save failure | A failed persistence attempt leaves the in-memory source intact and dirty; a subsequent successful flush persists the same exact snapshot. | EXISTING coordinator unit tests | Composite screen persistence/failure |
| ERR-01 | Parser/validation failure | Invalid or unsupported interactive content remains recoverable as source; unrelated content is not deleted or rewritten. | EXISTING separately | Failure regression |
| ERR-02 | Renderer failure | Renderer/validator failure produces a safe diagnostic/fallback and never corrupts canonical source. | EXISTING partly | Failure regression |
| ERR-03 | Serialization/transaction failure | Rejected operation leaves source/history unchanged; no half-applied edit. | EXISTING partly | Failure regression |

## 5. Required execution order

1. **Composite edit journey:** DOC-01/02, TBL-01, CAL-01, MAT-01, MER-01, COD-01, REG-01, SRC-01/02, TXN-01/02.
2. **Navigation journey:** LNK-01 and LNK-02 against the same fixture; navigation must not mutate the source.
3. **Stale-session journey:** TXN-03/04/05/06 and IME-01.
4. **Persistence journey:** SAV-01/02/03 using the same final composite fixture and repository-backed screen lifecycle.
5. **Failure journey:** ERR-01/02/03; assert source integrity and editor recoverability.

## 6. Cross-cutting invariants (must hold in every journey)

- Markdown source is the sole canonical editable/persisted content.
- All successful structured edits enter the document-wide transaction/history path.
- Revision and source snapshot preconditions are checked before applying a stale session.
- A failed/rejected operation is atomic: no partial source mutation and no history pollution.
- AST source is identical to canonical controller source after every accepted mutation.
- Source ranges remain valid, ordered and contained within source length.
- Selection/composition is preserved or deliberately normalized only by a documented successful operation.
- Unrelated Markdown, neighboring elements, links, toggle/details and attachment references are byte-for-byte preserved.
- Undo/redo is global to the document, not local to an individual widget.
- Persistence stores the canonical Markdown source and a fresh editor reconstructs the same document from it.

## 7. Out of scope for 7.1

- Performance benchmarks, P50/P95, memory profiling and viewport virtualization.
- Full accessibility sign-off and screen-reader audit.
- Physical Android IME sign-off (tracked under 7.2).
- New editor architecture, a second text field per interactive element, a second persistence store, or database schema changes.
- Phase 5 viewport-aware rendering and caching.

## 8. Completion evidence

This matrix is a living acceptance record. For every row, record:
- test file and test name;
- final commit SHA;
- exact command/workflow run;
- result (PASS/FAIL/BLOCKED);
- concise evidence or linked failure log.

**7.1 may be closed only when every applicable row is PASS on the same final candidate commit, all related GitHub Actions runs complete successfully, and no known source-integrity regression remains.** Rows explicitly assigned to 7.2 remain open and must not be represented as 7.1 failures or as already completed release validation.

## 9. Baseline conclusion

At the inspected baseline, the existing composite test proves that table, callout, math, Mermaid and code edits share one document controller and global undo/redo. It does **not** prove internal-link activation within that journey, repository-backed save/close/reopen for the same combined document, or the complete stale-session/IME conflict matrix. These are the concrete gaps to close; do not reimplement the six interactive responsibilities.


## 10. Execution record — Phase 4.7.1 acceptance

**Validated implementation candidate:** `16f5fc50d742841e0e36f6f2b3b3e2fa3f511de0`  
**Scope validated:** Package 7.1 only. No production Dart implementation files were changed in this batch; the work closes evidence gaps with integrated regression tests and an auditable acceptance record.

### 10.1 Final acceptance status

| ID | Final status | Evidence |
|---|---|---|
| DOC-01 | PASS | Composite integration test verifies AST/source identity and valid node/reference ranges after each edit, undo and redo. |
| DOC-02 | PASS | Composite test asserts a single canonical body TextField. |
| TBL-01 | PASS | Composite integration test edits a table cell and verifies exact final source. |
| LNK-01 | PASS | Keyboard activation dispatches the source-backed internal note reference with target `page_42`; source, revision and history remain unchanged. |
| LNK-02 | PASS | Dedicated link resolver/navigation regression suite. |
| CAL-01 | PASS | Composite integration test commits callout title/body update while preserving neighboring source. |
| MAT-01 | PASS | Same composite journey updates both inline math and block math through revision-bound content ranges; delimiters remain exact in the final-source assertion. |
| MER-01 | PASS | Composite integration test commits Mermaid source while preserving its fence and neighboring elements. |
| COD-01 | PASS | Composite integration test edits code through the unified editor surface and verifies the exact source result. |
| REG-01 | PASS | Toggle/details and attachment references are preserved by exact-source, undo/redo and persistence assertions. |
| TXN-01 | PASS | Global undo restores the exact original composite Markdown and AST source. |
| TXN-02 | PASS | Global redo restores the exact expected composite Markdown and AST source. |
| TXN-03 | PASS | Session created before target deletion is rejected; deleted content is not recreated. |
| TXN-04 | PASS | Session created before an adjacent edit is rejected; adjacent source and history remain intact. |
| TXN-05 | PASS | Shared helper regression rejects stale revisions atomically. |
| TXN-06 | PASS | Shared helper regression rejects mismatched source/subrange preconditions atomically. |
| IME-01 | PASS | Active composing range blocks an interactive commit without source, revision, selection-composition or history mutation. |
| SRC-01 | PASS | AST source identity and all node/reference range bounds are checked after each composite mutation and history operation. |
| SRC-02 | PASS | Composite edit journey asserts a fully specified expected Markdown source, not only substring presence. |
| SAV-01 | PASS | Repository-backed screen test autosaves the complete composite Markdown snapshot exactly. |
| SAV-02 | PASS | Screen is disposed and reopened; canonical source and parsed anchor reference are reconstructed exactly. |
| SAV-03 | PASS | Test forces a persistence failure, verifies the in-memory canonical source remains intact, then verifies retry saves the exact same snapshot. |
| ERR-01 | PASS | Invalid Math/Mermaid drafts and the shared parser-failure regression leave the canonical document unchanged. |
| ERR-02 | PASS | Mermaid renderer-failure test reveals source fallback without changing canonical source. |
| ERR-03 | PASS | Invalid Callout serialization and rejected transaction/parser paths are atomic; source, revision and history remain unchanged. |

### 10.2 GitHub Actions evidence

All runs below completed with **success** on the same implementation candidate SHA:

| Workflow | Event | Run ID | Result |
|---|---|---:|---|
| Markdown editor rebuild — Phase 1 validation | pull_request | `50133475867` | PASS — formatting, analysis, **577 Flutter tests passed** |
| Markdown Links Phase 4.2 | push | `50133460862` | PASS — 33 link regression tests |
| Markdown Links Phase 4.2 | pull_request | `50133475701` | PASS — 33 link regression tests |
| Build Observant APK | pull_request | `50133475710` | PASS — Android 32-bit release APK built and artifact uploaded |

Full validation log:
- `flutter analyze`: **No issues found**.
- `flutter test`: **577 tests passed**.
- Dart formatting check: **PASS**.

The implementation candidate is therefore accepted for **Phase 4.7.1**. The acceptance record was refreshed against the latest candidate SHA above. The full Flutter validation, dedicated Markdown links validation, and Android APK build all completed successfully on that candidate. This record refresh is documentation-only and is revalidated by the branch workflows. Phase 4.7.2 remains open and is not claimed complete here.

### 10.3 Test locations added or extended

- `test/features/notes/markdown/phase4_interactive_elements_integration_test.dart`
  - internal-link activation;
  - inline + block math in the same composite document;
  - exact expected-source assertion;
  - AST/source-range integrity;
  - stale target after deletion and adjacent edits;
  - IME composition conflict;
  - invalid serialization, invalid Math, invalid/unsafe Mermaid failure safety.
- `test/features/notes/note_markdown_editor_screen_test.dart`
  - complete composite Markdown autosave;
  - forced persistence failure and retry;
  - close/reopen reconstruction and exact canonical-source verification.

### 10.4 Closure decision

**Phase 4.7.1 — CLOSED / PASS.**

No production editor architecture or persistence model was changed. The six interactive responsibilities remain intact; the remaining Phase 4 work is 7.2 (performance, accessibility, Android physical-device validation and release sign-off), followed by Phase 5 as defined by the roadmap.
