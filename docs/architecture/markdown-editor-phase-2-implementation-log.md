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
