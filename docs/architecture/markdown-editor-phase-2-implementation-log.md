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
