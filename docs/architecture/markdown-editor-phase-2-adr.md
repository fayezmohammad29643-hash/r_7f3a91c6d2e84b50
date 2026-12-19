# ADR-002: Incremental Markdown Parsing Architecture

- **Status:** Accepted for Phase 2; subject to the reconsideration triggers below.
- **Date:** 2026-12-14
- **Decision owners:** Markdown editor implementation
- **Scope:** Incremental updates to the existing Observant Markdown document engine.
- **Related records:** `markdown-editor-phase-1-baseline.md`, `markdown-editor-phase-2-implementation-log.md`.

## Context

The editor needs responsive document updates while preserving the existing Markdown/GFM behavior and Observant-specific syntax. The current semantic parser is the compatibility authority. Incremental parsing must remain observationally equivalent to a fresh full parse, including source ranges, syntax ranges, AST metadata, references, and diagnostics.

The implementation has a conservative planner and structural context index, parses an isolated source window when eligibility and convergence can be established, reconciles reusable AST nodes recursively, and retains full parsing as the authoritative fallback. The parser does not currently expose a serializable/restorable parser state for arbitrary offsets, so the wrapper must only parse windows that are independently valid and proven to converge.

This ADR records the decision between the three architectural directions identified in the Phase 2 review. It does not claim that all three alternatives were implemented as production prototypes.

## Decision drivers

1. Preserve existing CommonMark/GFM and Observant custom-syntax behavior.
2. Keep full parsing as a correctness oracle and fallback.
3. Require differential equivalence rather than trusting planner heuristics.
4. Limit migration risk and avoid changing the canonical Markdown source representation.
5. Make performance observable end-to-end, including planning, indexing, validation, metadata, and reuse overhead.
6. Keep the design replaceable if broader workloads show that the wrapper's full-document work dominates.

## Alternatives considered

### A. Incremental wrapper around the current parser — selected

The engine retains the existing semantic parser and introduces a conservative incremental orchestration layer:

- Build structural context and plan a candidate source window.
- Reject partial parsing when dependencies, boundaries, diagnostics, or convergence cannot be proven safe.
- Parse the isolated window with absolute UTF-16 source offsets.
- Reconcile unchanged AST nodes recursively and shift suffix ranges/embedded offsets where needed.
- Recompute document-level derived information and compare against full-parse behavior in tests.
- Fall back to a full parse whenever eligibility or equivalence assumptions are uncertain.

**Advantages**
- Preserves the current parser's semantics and custom syntax behavior.
- Can be introduced incrementally without replacing the AST or renderer contracts.
- Full parse remains a simple authoritative recovery path.
- Existing regression and differential suites can compare the new path directly with the old behavior.

**Costs and limits**
- The planner's lightweight context model is not a complete CommonMark parser-state snapshot.
- Structural indexing, safety checks, anchor work, reference/footnote validation, and other derived passes may still inspect the whole document.
- Full fallback can cost more than a direct full parse because planning and safety checks have already run.
- The approach only safely covers constructs whose isolated window and convergence can be demonstrated.

### B. Intermediate reusable representation — not selected for this phase

This option would introduce a stable intermediate document representation (for example, reusable block records with dependency metadata) between source text and the renderer-facing AST. Edits would update affected records, and the AST/derived views would be materialized from that representation.

**Advantages**
- Could centralize source spans, structural context, dependency tracking, and reuse.
- Could make line indexes, references, and other derived structures locally updateable.
- Could reduce repeated traversal if the representation carries complete dependency information.

**Costs and risks**
- Adds a second semantic representation that must remain consistent with the parser AST and canonical source.
- Requires a complete mapping for custom Observant syntax, nested containers, source ranges, diagnostics, and references.
- Migration and validation cost is substantial; it risks duplicating parser behavior rather than reusing it.
- No repository prototype or measured evidence currently demonstrates that this additional layer would outperform the selected wrapper.

### C. Parser with native incremental support — not selected for this phase

This option would replace or substantially adapt the semantic parser so it accepts edits or restorable parser state and natively reparses affected regions.

**Advantages**
- Potentially avoids reparsing isolated fragments and rebuilding parser state from scratch.
- Could provide precise parser-state convergence and reduce wrapper-specific heuristics.
- May be the cleanest long-term design if a compatible parser supports all required syntax.

**Costs and risks**
- Requires a parser with compatible CommonMark/GFM behavior and extension points for Observant syntax, or a substantial parser fork.
- Semantic differences can affect rendering, diagnostics, references, and source offsets throughout the application.
- Parser replacement would have a much larger compatibility and maintenance surface than the current phase allows.
- No candidate native-incremental parser prototype has been validated against the repository's complete Markdown/custom-syntax regression suite.

## Evidence and prototype assessment

The selected wrapper is the only alternative implemented and measured in this repository. Evidence available at this decision:

- The 25-scenario deterministic benchmark matrix covers small, medium, large, structurally complex, and reference-heavy documents; edits at beginning/middle/end; and inline/structural changes.
- Every benchmark scenario checks the incremental result against a fresh full parse using the differential fingerprint.
- The first recorded GitHub Actions matrix run (run `49299048206`, pinned Flutter 3.47.5 on an Ubuntu runner) measured mean per-scenario p50 ratios of 0.842 (small), 0.805 (medium), and 0.688 (large) for the simple-document groups.
- The complex and reference-heavy groups used full fallback and measured ratios of 1.097 and 1.071 respectively. This exposes the overhead of planning/safety work before fallback; it is not evidence that fallback is faster.
- These measurements are runner-specific observations, not performance guarantees. The benchmark reports end-to-end engine time separately from planned and actual parser input size. Node reuse is only an allocation/retention proxy, not a heap or peak-memory measurement.
- The implementation log records differential and fuzz validation, including conservative fallback for constructs whose parser state cannot be represented safely.

Alternatives B and C were evaluated by design inspection against the decision drivers; they were **not** implemented as competing prototypes and have no measured performance results. Their expected benefits and costs above are architectural assessments, not experimental findings. A future ADR revision should require a representative prototype and the same differential corpus before claiming comparative performance.

## Decision

Adopt **Alternative A: an incremental wrapper around the current semantic parser**, with a strict fail-closed policy and full-parse fallback.

The reason is compatibility and reversibility: it improves the measured common cases while retaining the existing parser as semantic authority. Current measurements show useful results for the tested simple-document groups, but also demonstrate that fallback overhead is real. Therefore, the decision is to keep the wrapper conservative rather than expand partial parsing based solely on performance pressure.

## Operational rules

1. Full parse remains the correctness oracle and fallback.
2. Never use a partial window when structural context, parser independence, dependencies, edit metadata, or convergence is uncertain.
3. Do not treat two matching lines or a small planned window as proof of semantic convergence by themselves.
4. Keep differential tests over AST semantics, source/syntax/anchor ranges, references, diagnostics, and identity metadata; separately assert object identity where reuse is required.
5. Keep deterministic fuzz coverage and benchmark reporting in CI, but do not assert wall-clock thresholds on shared runners.
6. Report fallback cases honestly. A full fallback may be slower than a direct full parse because the incremental path incurs planning and validation overhead.
7. Do not describe the whole update pipeline as fully incremental while document-wide indexing or derived-data passes remain.

## Reconsider this decision when

- End-to-end profiling shows structural indexing or document-wide derived passes dominate typical edits.
- A reusable intermediate representation can be prototyped with complete source, diagnostic, reference, and custom-syntax fidelity and demonstrates lower end-to-end cost.
- A native incremental parser candidate passes the complete differential corpus for CommonMark/GFM and Observant extensions, including malformed-to-valid transitions and exact source ranges.
- The current parser changes or custom syntax requirements make isolated-window parsing too fallback-heavy to justify its maintenance cost.

Any reconsideration must include a side-by-side prototype, correctness parity evidence, workload-representative benchmark results, and migration/maintenance analysis. Until then, retain this ADR's selected approach and conservative fallback policy.


## Phase 2.8 verification closure

The benchmark's former `engine_parse_input_utf16_units` field was inferred from the scenario's forced-fallback label and planned parse window. It was not a direct observation of parser calls. Phase 2.8 replaces that inference with opt-in counters at the concrete semantic and source-span parser boundaries. Every call, including nested parser calls and calls that throw, contributes its actual Dart UTF-16 input length and elapsed time.

The report distinguishes structural indexing, reparse planning, each parser's input and time, and derived/reconciliation work. It also reports the observed partial/full case totals and fallback ratio across the matrix. It also measures recursive AST object-identity retention against the previous document. This is not a heap measurement. The 25-case benchmark continues to compare each incremental result with a fresh full parse and intentionally avoids runner-dependent timing gates. The implementation log records the instrumentation and its measurement limits.


### Phase 2.8 measured outcome

GitHub Actions run `49653533926` passed formatting, full Flutter analysis, and all 464 tests on the validation commit. The instrumented 25-case matrix observed 9 partial parses and 16 full parses (64% fallback). All nine simple inline edits were partial; all nine simple structural edits and all six complex cases correctly stayed on the full-parse path, while the reference-heavy case fell back because the incremental window was ineligible. The median of per-case incremental/full P50 ratios was 0.598 for partial cases and 1.149 for full-fallback cases. These runner-specific results are evidence of the current conservative eligibility boundary, not a device performance guarantee or a reason to broaden eligibility without additional differential proof.
