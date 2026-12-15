# Markdown editor — Phase 2 implementation log

## Incremental parsing foundation: line and structural indexes

This first Phase 2 increment adds a parser-independent substrate for locating
source lines and classifying conservative block context. It deliberately does
not change \`NoteMarkdownEngine.parse\`: the current full parse remains the
correctness oracle until incremental range parsing and convergence are
implemented and differentially verified.

### Added

- \`NoteMarkdownLineIndex\` records UTF-16 source offsets, content boundaries,
  and line terminators. LF, CRLF, empty input, trailing newlines, and offsets
  at EOF are represented explicitly.
- \`NoteMarkdownStructuralIndex\` conservatively classifies blank lines,
  paragraphs, ATX headings, Setext underline candidates, fenced code,
  blockquotes, Observant callouts, list markers, table candidates, thematic
  breaks, and HTML block candidates.
- Fenced-code state honors the opening marker character and minimum closing
  marker length. Fence-looking content inside a fence is never reclassified
  as a heading, list, or quote.
- \`safeBlockStartLine\` supplies only a conservative initial boundary. It is
  not a convergence algorithm and must not be treated as proof that later
  block context is unchanged.

### Explicit non-goals for this increment

- No claim of incremental parsing: the semantic and source-span parsers still
  parse the full source.
- No AST reuse, parse-result caching, asynchronous parsing, or UI changes.
- No changes to persisted Markdown, AST semantics, source ranges, or rendering.

### Validation gate

The dedicated tests cover UTF-16 offsets (including supplementary Unicode),
LF/CRLF, EOF and empty ranges, fenced-code continuation/closing, nested
blockquotes, callouts, list indentation, table candidates, Setext headings,
and conservative block-boundary selection. The complete Flutter analysis and
test suite remains the required CI gate.

## Second increment: conservative reparse-window planning

- Added `NoteMarkdownReparsePlanner`, which accepts before/after structural
  indexes plus the old-source edit range and inserted UTF-16 length.
- The planner backs the start up to a conservative block boundary and scans
  the unchanged suffix for structural convergence.
- A convergence candidate must be an unchanged blank/heading/thematic-break/
  closing-fence boundary and must be followed by a second unchanged line with
  matching context. This avoids treating a coincidental line match as proof.
- If context does not converge (for example, deleting a closing code fence),
  the plan explicitly extends to EOF.
- The plan returns half-open old/new UTF-16 ranges and line bounds. It is
  planning infrastructure only: the document controller still invokes the
  full semantic parser. Partial parsing, AST splicing/reuse, and differential
  equivalence remain subsequent work.

## Third increment: convergence-gated AST block reuse

- The engine now builds the before/after structural indexes and invokes the
  reparse planner when a previous document and exact edit metadata are
  available.
- After the authoritative full parse and metadata annotation, unchanged
  top-level blocks outside the planned window are candidates for reuse.
- A candidate is reused only when the mapped source slice and the complete
  semantic tree (node fields, attributes, syntax ranges, anchor ranges, and
  descendants) exactly match the freshly parsed block.
- Prefix blocks retain their original object identity. Suffix blocks retain
  their stable identity while all source, syntax, anchor, and descendant
  ranges are shifted by the document-length delta.
- Suffix reuse is disabled unless the planner proves structural convergence.
  Inconsistent edit metadata disables all reuse. Unmatched or semantically
  changed nodes always remain the fresh parser output.
- Footnote validation, Mermaid diagnostics, and reference extraction run
  against the final combined block list.

### Correctness boundary

This increment introduces verified AST block reuse, not yet partial parser
execution. The Markdown parsers still parse the complete source on every edit;
the full parse is intentionally retained as the semantic oracle while block
reuse is validated. No parser-time or keystroke-latency improvement is claimed
from this increment. A later increment can replace the full parse only after
partial parsing is proven equivalent for cross-block constructs and global
reference/footnote dependencies.

## Fourth increment: bounded partial parsing with conservative fallback

- The engine now parses only the planner's new source window when the previous
  document has no diagnostics and the document contains no detected
  cross-window reference-definition, footnote, or block-anchor constructs.
- Unchanged prefix blocks are retained, the changed window is parsed with
  absolute UTF-16 source offsets, and converged suffix blocks are shifted and
  merged before metadata annotation and stable-identity restoration.
- Footnote validation, Mermaid diagnostics, and reference extraction still
  run over the complete merged AST.
- Any invalid range, boundary-crossing block, source mismatch, prior parser
  diagnostic, or detected global dependency takes the authoritative full-parse
  path. A missing convergence point reparses through EOF.
- Differential tests compare complete AST fingerprints (including syntax
  ranges and attributes), references, and diagnostics with a fresh full parse.
- This is the first partial-parser execution path, but it is intentionally
  eligibility-gated. Unsupported or uncertain documents continue to use full
  parsing; no blanket incremental-parsing claim is made.

## Fifth increment: document revision synchronization

- The controller now treats each synchronous parse candidate as belonging to
  the exact source/revision being built and rejects a parser result whose
  returned source differs from the requested source.
- Edit publication is guarded by the identity of the state snapshot from
  which the transaction started. If a newer state is committed reentrantly
  while a candidate is being parsed, the older candidate is discarded instead
  of replacing the newer document.
- Document reset uses the same snapshot guard, so a stale replacement cannot
  clear history or overwrite a newer edit after parsing.
- Existing expected-revision checks continue to reject stale transactions;
  undo, redo, and reset advance revisions monotonically rather than restoring
  an older revision number.
- Controller tests now exercise rapid sequential edits, undo/redo/reset
  revision monotonicity, source/AST synchronization, and a reentrant parse
  race in which the newer edit must remain published.
- Parsing remains synchronous in this implementation. There are no background
  parse jobs to cancel or await yet; the guards establish safe publication
  semantics for the current pipeline and prevent stale synchronous candidates
  from overwriting a newer state. An asynchronous scheduler will still need
  cancellation/coalescing tokens if introduced later.

## Sixth increment: differential verification of incremental parsing

- Expanded the incremental-parse differential suite from a small set of
  representative examples into six explicit verification scenarios.
- Every supported edit is applied to an existing parsed document, then the
  incremental result is compared with a fresh full parse of the exact updated
  source. The evolving-document scenario performs three consecutive edits,
  using each verified incremental result as the next edit's prior document.
- The scenarios cover length-changing edits, Markdown block transitions
  (paragraph/heading, list/blockquote, blockquote/fenced code, and ATX/Setext
  heading), Arabic and supplementary Unicode, rich nested Markdown nodes,
  reference extraction, and inconsistent edit metadata fallback.
- The differential fingerprint includes every AST node's semantic fields,
  source range, anchor range, syntax ranges, sorted attributes, and recursive
  children. It also compares reference type/status/URI/target/label/range/
  anchor/embed fields and diagnostic code/message/range/severity.
- CI on the sixth increment passed formatting verification, full Flutter
  analysis, and the complete Flutter test suite: 362 tests passed.
- The initial CI attempt stopped at the changed-file formatter gate; the test
  file was formatted and pushed in a follow-up commit before the successful
  run. No parser implementation change was needed by the differential cases.

### Verification boundary

The differential tests establish equivalence for the enumerated deterministic
scenarios, not exhaustive equivalence for every possible Markdown document or
edit sequence. Partial parsing remains eligibility-gated and retains the
authoritative full-parse fallback for unsupported or uncertain cases. Fuzz
coverage and repeatable performance benchmarking remain part of the seventh
increment; no general latency or throughput improvement is claimed here.

## Seventh increment: deterministic regression, fuzzing, and parser benchmarks

- Added seeded edit fuzzing across three fixed seeds and 45 edits per seed
  (135 sequential edits). Each generated edit is applied to the evolving
  document, and the incremental result is compared against a fresh full parse.
- Generated replacements cover headings, paragraphs, nested and ordered
  lists, blockquotes, fenced-code markers, tables, thematic breaks, callouts,
  HTML details markers, reference definitions/uses, Arabic, emoji, empty
  lines, and malformed/intermediate Markdown states.
- Added focused regression scenarios for deleting a fence delimiter, changing
  quote continuation, changing nested-list indentation, and editing a global
  reference definition. The same AST/reference/diagnostic fingerprint is used
  as the full-parse oracle.
- Added a repeatable parser microbenchmark with a fixed 180-section document,
  one middle-of-document length-changing edit, four warmups, and twenty
  measured iterations for each path. It records p50/p95 full and incremental
  parse times, source/window UTF-16 sizes, convergence, top-level AST reuse,
  and the incremental/full p50 ratio in CI logs.
- Benchmark timings are observations tied to the CI runner and are not hard
  pass/fail latency thresholds. Device-level profiling remains necessary
  before making mobile performance claims.

### Fuzz-discovered HTML block boundary hardening

- Seeded fuzzing exposed a real convergence hazard: inserting an opening
  Observant HTML details block at a candidate partial-parse boundary could
  leave the closing tag outside the parsed window. The window parser then
  omitted the full-document unclosed-toggle diagnostic and produced a
  different trailing AST.
- The incremental eligibility gate now forces an authoritative full parse
  whenever details/table HTML tags occur in either source. These constructs
  are extracted as complete source blocks and are not yet represented in the
  line-context convergence model.
- The parser benchmark fixture was corrected to target the actual generated
  middle paragraph label. The benchmark remains a comparison harness and
  does not assert an unmeasured speedup.

## Reparse boundary verification follow-up

- The planner now verifies the entry boundary in both source versions: the
  mapped offsets must be exact line starts, the unchanged prefix must match,
  the entry contexts must match, and the entry must be either the document
  root or follow a known independent block boundary.
- The planner now refuses to report convergence at all when either structural index marks the document as requiring a full parse. A verified root entry does not make an un-serializable container state safe to resume from.
- A convergence candidate is no longer accepted merely because two adjacent
  lines match. The line after the candidate boundary must itself be a valid
  independent parser entry in both versions, with matching text and structural
  context. This prevents resuming from a line that still inherits list,
  blockquote, or multiline-container state.
- NoteMarkdownReparsePlan exposes explicit entry/exit verification flags.
  Partial parsing is gated on both flags, and the engine repeats the gate
  before preparing a source window. A missing convergence point uses EOF as
  the verified exit boundary; an unverified entry rejects partial parsing.
- Added planner regressions for a newly introduced list container and a
  blank-line continuation, while retaining root-of-document container edits
  as valid parser entries. Differential engine tests continue to compare
  eligible incremental results against a fresh full parse.
- This is a conservative boundary proof for the currently eligible scanner
  subset, not a serialized CommonMark parser state. Context-dependent
  documents remain on the authoritative full-parse path.

## Structural context hardening follow-up

- Expanded the line-context scanner to retain explicit context fingerprints and
  dependency flags instead of treating each non-fence line as independently
  parseable. The scanner now tracks fenced-code state, display-math delimiters,
  multiline HTML/comment blocks, blockquote depth and lazy quote continuation,
  list marker/indent/content-indent state, list continuation across eligible
  blank lines, indented continuation, and table candidates.
- A blank line inside a potentially continuing list or quote is not treated as
  an unconditional convergence boundary. The safe-start calculation walks
  backwards across context-dependent lines to a known independent boundary.
- The reparse planner now compares the complete lightweight context signature
  and refuses convergence on context-dependent lines, even when source text
  matches.
- Most importantly, the engine does not attempt a partial parse when either
  source contains a context-dependent construct that the lightweight scanner
  cannot serialize as the parser's complete container state. Such edits use
  the authoritative full parse. This deliberately trades incremental coverage
  for correctness until a parser-state-aware window interface exists.
- Added regressions for list continuation after blank lines, nested list
  indentation, lazy and nested blockquotes, display math, multiline details
  HTML, tables, fenced code, planner convergence, and differential parity
  against a fresh full parse.
- This is conservative structural-context hardening, not a claim that the
  lightweight scanner fully implements CommonMark container parsing. In
  particular, the parser remains authoritative for nested container semantics;
  unsupported or uncertain constructs continue to fall back to full parsing.


## Recursive AST reuse follow-up

- Replaced top-level-only candidate matching with a recursive reconciliation
  pass that indexes unchanged nodes at every depth, including descendants of
  a parent whose source span intersects the edit.
- Candidate nodes must be wholly outside the exact edit range, map to the
  same new UTF-16 source span, and retain an identical source slice.
- Reuse compares all semantic fields and metadata, including stable identity,
  parent identity, attributes, syntax/anchor ranges, and recursively compared
  children. Any mismatch keeps the fresh parser node.
- When a changed parent receives a new stable identity, its unchanged child
  wrapper is kept fresh so its `parentStableId` remains correct; deeper
  descendants whose own parent identity is unchanged can still retain object
  identity. This avoids preserving stale parent links merely to maximize
  object reuse.
- Length-shifted suffix nodes are copied with every descendant, syntax, and
  anchor range shifted. Their stable identities are retained, but their
  object identity changes because their immutable source ranges changed.
- Added a regression proving that editing text in a paragraph changes the
  parent and updates the unchanged emphasis node's parent identity while
  retaining the identity of its unchanged text descendant.
- The full parser remains the semantic oracle; this work improves recursive
  AST identity reuse and does not claim additional parser-time savings.


## Differential fingerprint completeness follow-up

- Closed the identity-metadata gap in the incremental/full-parse oracle: every
  AST node fingerprint now includes both `stableId` and `parentStableId`,
  recursively at every depth, in addition to the complete semantic fields,
  source/anchor/syntax ranges, sorted attributes, and children.
- Reference fingerprints explicitly include `anchorId` and `isEmbed` as
  well as type, status, URI, target, label, and exact range.
- Diagnostic fingerprints explicitly include the safe diagnostic message in
  addition to code, exact range, and severity.
- Added a compound evolving-document differential scenario with edits in
  separate document regions: inline syntax insertion, an independent heading
  rename, and a block-structure change. Each intermediate incremental result
  becomes the next edit's prior document and is compared to a fresh full parse.
- The recursive AST reuse suite separately asserts object identity where
  reuse is required; the differential fingerprint checks that incremental
  and full parses agree on stable and parent identity metadata, not merely
  visible rendering semantics.

### Seeded fuzz coverage expansion

- Retained the original three fixed seeds and 135 sequential single-line replacement
  operations, and added a second deterministic campaign of 180 operations
  (60 per seed) against an evolving document.
- The expanded campaign randomly performs multi-line insertion, deletion, and
  replacement over one-to-three source lines. Generated blocks include nested
  lists, blockquotes, fenced code, tables, HTML details, footnotes, headings,
  Arabic/emoji text, blank content, and malformed intermediate constructs.
- The campaign runs with both LF and CRLF source documents. Edit offsets are
  selected at line boundaries, so supplementary Unicode graphemes are never
  split by the generator.
- Added fixed differential regressions for CRLF documents, nested list and
  quote context changes, display-math delimiter changes, HTML details changes,
  and malformed-to-valid fenced-code transitions.
- Added a controller-level sequence that edits three independent document
  regions, compares each published AST with a fresh full parse, then repeats
  the comparison after undo and redo.
- All comparisons use the same recursive AST, reference, and diagnostic
  fingerprint as the differential suite. The expanded cases verify
  equivalence, not a broader claim that every generated edit takes the
  partial-parser path; conservative full-parse fallback remains valid.
- CI for this expansion passed changed-file formatting, complete Flutter
  analysis, and all 378 Flutter tests.

## Seventh increment: reproducible performance benchmark matrix

The previous single mid-document benchmark was too narrow to characterize the
incremental path. The dedicated benchmark now emits one JSON matrix containing
25 deterministic scenarios:

- Small (12 sections), medium (80), large (360), and structurally complex
  (100) documents.
- Beginning, middle, and end edits for both inline text and block-structural
  changes.
- A reference-definition-heavy case that exercises the engine's conservative
  document-wide dependency fallback.
- Two warm-up iterations and eight measured iterations per scenario. The
  report includes p50/p95 wall time for incremental and fresh full parses,
  their p50 ratio and delta, source UTF-16 length, old/new top-level node
  counts, planned parse-window length/fraction, planner convergence and
  examined line pairs, and top-level object reuse.
- Every scenario compares the complete semantic/source fingerprint of the
  incremental result against a fresh full parse before and during measurement.

The benchmark deliberately makes no timing threshold assertions: wall-clock
results vary by runner, runtime warm-up, and host load. The reported ratio is
an end-to-end engine measurement, not an isolated parser speedup. It includes
structural-index construction, planning, safety checks, metadata/anchor work,
validation, reference extraction, and reuse overhead. Parse-window size is
reported separately so a smaller window is not mistaken for proof of a faster
end-to-end edit. Top-level reuse count is an allocation/retention proxy only;
it is not a heap-allocation or peak-memory measurement.

The editor validation workflow now watches `test/performance/**` and this
implementation log, ensuring benchmark changes run through formatting,
complete Flutter analysis, and the complete test suite. Benchmark output is
printed with the `MARKDOWN_PARSE_BENCHMARK_MATRIX` prefix in the test log.
No performance improvement is claimed until the resulting runner-specific
measurements have been inspected.

### First measured matrix run

The matrix was executed by GitHub Actions run
[49299048206](https://github.com/fayezmohammad29643-hash/r_7f3a91c6d2e84b50/actions/runs/49299048206)
on the repository's pinned Flutter 3.47.5 toolchain (Ubuntu 26.04 runner).
It completed 25 scenarios, each with two warm-ups and eight measured iterations.
The following figures are averages across the per-scenario p50 measurements
within each group; the ratio is the mean of the per-scenario incremental/full
p50 ratios, not a universal speedup guarantee.

| Document group | Scenarios | Mean incremental p50 | Mean full p50 | Mean p50 ratio | Mean actual engine input |
| --- | ---: | ---: | ---: | ---: | ---: |
| Small (12 sections) | 6 | 6.33 ms | 7.68 ms | 0.842 | 31.5% of source |
| Medium (80 sections) | 6 | 16.12 ms | 20.77 ms | 0.805 | 26.0% of source |
| Large (360 sections) | 6 | 98.85 ms | 144.98 ms | 0.688 | 25.3% of source |
| Complex (100 sections) | 6 | 44.84 ms | 41.04 ms | 1.097 | 100% (full fallback) |
| Reference-heavy fallback | 1 | 25.76 ms | 24.05 ms | 1.071 | 100% (full fallback) |

The simple-document groups show lower end-to-end p50 measurements in this
runner, while both conservative fallback groups are slower than a direct full
parse. This is expected overhead when safety checks and incremental planning
run but the parser must still consume the whole source. The result confirms
that the current implementation benefits the tested simple-document cases,
not that every Markdown document or device is faster. The benchmark now
reports both planned window size and actual parser input size so fallback
overhead is visible rather than hidden behind a small planner window.

The matrix's complete differential fingerprints passed for every scenario.
The same CI run passed formatting, full application analysis, and the complete
Flutter suite: `+379: All tests passed!`.

### Differential finding fixed by the benchmark

The expanded fingerprint exposed stale `referenceRangeStart` and
`referenceRangeEnd` attributes in reused suffix nodes after a length-changing
edit before a link. The suffix shift now translates those embedded UTF-16
offsets recursively along with node, syntax, and anchor ranges. A focused
incremental-parser regression test compares the shifted offsets with the
original AST metadata and checks the full-parse differential fingerprint.



## Architecture decision record

- Added `docs/architecture/markdown-editor-phase-2-adr.md` to close the architecture-decision documentation gap identified in the Phase 2 review.
- The ADR explicitly compares the three requested directions: an incremental wrapper around the current parser, an intermediate reusable representation, and a parser with native incremental support.
- It selects the current wrapper because it preserves existing CommonMark/GFM and Observant semantics, is reversible, and retains full parse as the correctness oracle and fallback.
- The decision records the benchmark evidence already collected, including the measured gains in the tested simple-document groups and the measured overhead in full-fallback groups. It does not generalize those runner-specific results.
- Evidence boundary: only the selected wrapper has a repository implementation and measured benchmark prototype. The intermediate representation and native-incremental parser were assessed architecturally, not prototyped; the ADR states this explicitly rather than inventing comparative results.
- The ADR also records operational safety rules, current pipeline limitations, and concrete triggers for reconsidering the decision.


## Phase 2.8 — parser verification and performance evidence closure

### Parser-boundary instrumentation

- Added opt-in `NoteMarkdownParseMetrics` to the existing engine parse call. It does not retain source text or publish telemetry; callers explicitly provide a metrics object.
- UTF-16 input counters are incremented immediately at each concrete semantic Markdown parser and source-span parser invocation, including nested Observant blocks. Calls that throw are still counted, and parser durations are recorded in `finally` blocks.
- Reports the actual selected path (`partial` or `full`), a content-free fallback reason, structural-index timing, reparse-planning timing, per-parser invocation counts and elapsed time, total parser input, and derived/reconciliation time.
- The benchmark no longer derives parser input from its scenario's `forcedFallback` flag or planned window. Scenario intent remains separate from observed engine behavior.

### Recursive AST identity evidence

- The engine metrics walk the complete previous and resulting AST trees using identity-based membership. Reused object identities and rebuilt nodes are counted recursively, including descendants under changed parents.
- The existing top-level reuse count remains in the report for continuity; it is now accompanied by recursive reuse and rebuild counts.
- Node counts are identity-retention evidence only, not heap allocation or peak-memory measurements.

### Verification coverage

- Added direct assertions that a convergent edit reports the actual partial parser input and that a structurally ineligible HTML edit reports full-parse fallback with full-source parser input.
- The deterministic 25-scenario matrix now records observed engine path, fallback reason, actual parser inputs, parser calls/timings, indexing and planning time, derived/reconciliation time, recursive AST identity reuse, and aggregate partial/fallback counts and ratio. It retains differential comparison against fresh full parses and has no wall-clock CI threshold.
- The existing expanded deterministic differential and seeded fuzz suites remain the correctness corpus. They cover nested structures, malformed transitions, Unicode, LF/CRLF, repeated edits, and undo/redo; this closure does not broaden partial-parse eligibility.

### Evidence boundary

- Instrumentation measures the concrete inputs passed to both parser implementations. Since both parser implementations process each prepared source window, their UTF-16 input counters are reported separately and must not be conflated with unique source characters.
- Timing fields are stage observations on the current runner, not device latency guarantees. Derived/reconciliation time is the residual of measured pipeline time after planner/index and parser durations; it includes preparation, AST conversion/metadata, reuse, validation, and reference extraction.
- No Android/iOS device profiling or heap profiling is claimed.


### Phase 2.8 CI evidence (2026-12-15)

- Validation commit: `0c426df28a8ae7553b310db95ef53a49bfe1f2ad`; GitHub Actions run `49653533926` completed successfully: changed-Dart formatting, full `flutter analyze`, and the complete Flutter test suite. The suite reported **464 tests passed**.
- The 25-case incremental-parse matrix reported **9 partial parses and 16 full parses** (observed fallback ratio **64%**). All nine simple-document inline edits used the partial path. All nine simple-document structural edits conservatively used full parse with `structural_context_requires_full_parse`; the six complex-document cases used the same structural fallback, and the reference-definition case used `incremental_window_ineligible`.
- Across the nine partial cases, the median of per-case incremental/full P50 ratios was **0.598**. Across the 16 full-fallback cases it was **1.149**. These are runner-specific observations, not acceptance thresholds or device performance claims. They confirm both the benefit in eligible inline edits and the overhead of planning plus fallback in ineligible cases.
- Actual parser input counters were populated for both parser implementations in every case. The matrix also recorded indexing, planning, parser, and derived/reconciliation timings and recursive identity reuse/rebuild counts.
