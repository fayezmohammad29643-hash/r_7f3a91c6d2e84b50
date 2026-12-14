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
