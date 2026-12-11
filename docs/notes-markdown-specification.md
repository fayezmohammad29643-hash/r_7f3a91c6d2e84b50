# Observant Markdown Specification

**Status:** Normative design for the Markdown-first notes architecture  
**Specification version:** 1.0  
**Applies to:** Note content, parsing, rendering, references, attachments, import and export  
**Target branch:** `feature/observant-phase-0-diagnostics-copy`

---

## 1. Purpose and non-negotiable invariants

This document defines the one persisted content format for Observant Notes. It is the contract for the Markdown parser, renderer, reference extractor, editor, repository, attachment resolver and import/export services.

The existing implementation is still based on `NoteBlock` / Quill. Existing behavior and source files were inspected when defining this specification. They are useful evidence of features that must be preserved, but they are not the target storage model.

The following rules are mandatory:

1. **`note_pages.content_md` is the only durable source of note-body content.** The title, summary, category, properties and lifecycle fields remain independent metadata.
2. Markdown is the text the user edits and the repository saves. Saving must not serialize Markdown through Blocks, Quill Delta, a document JSON object, an AST or another content model.
3. An AST is an ephemeral parse result. It may be cached in memory for performance, but it is never persisted as another representation of the note.
4. Preview, search text, backlinks, internal/external reference rows and tag indexes are derived views. They must be rebuildable from Markdown, Metadata and authoritative domain data.
5. Attachment records and binary files are independent of text positions and paragraph identities. Markdown refers to an attachment by its stable attachment ID, never by a local filesystem path.
6. The parser and renderer must preserve source text they do not understand. Unknown or malformed syntax must never make content disappear or be rewritten during ordinary save.
7. The renderer and reference extractor must consume the same parse result and the same syntax rules. A second, divergent regex-based reference parser is not permitted.
8. No automatic block IDs are generated. A block anchor exists only when a user or an explicit import supplies one.
9. Markdown parsing and preview are read-only with respect to the source string. Only an explicit editing or import operation may change `content_md`.
10. There is one canonical storage spelling for every Observant URI and extension. Legacy forms are accepted only at the import/compatibility boundary; they are not alternative canonical forms.

The keywords **MUST**, **MUST NOT**, **SHOULD**, **SHOULD NOT** and **MAY** are normative.

## 2. Ownership and content boundaries

### 2.1 Source-of-truth matrix

| Information | Authoritative source | Markdown representation |
|---|---|---|
| Note body and formatting | `note_pages.content_md` | The complete Markdown string |
| Note ID | `note_pages.id` | Appears only as a reference target URI |
| Title | `note_pages.title` | Not duplicated in the body or frontmatter |
| Summary | `note_pages.summary` | Not duplicated in the body or frontmatter |
| Category | `note_pages.category_id` and `note_categories` | Not duplicated in the body |
| Administrative properties | Note metadata | Not duplicated in the body or frontmatter |
| Archived/pinned/favorite/deleted state | Note metadata | Not represented in Markdown |
| Revisions | `note_revisions.content_md` | A complete Markdown snapshot |
| Attachment identity and file metadata | Attachment record | Stable attachment URI |
| Attachment bytes | App-managed file store | Never embedded as an absolute local path |
| Links and backlinks | Extracted index, plus separately-owned domain relationships where applicable | Stable URI in Markdown for content-authored references |
| Inline tags | Markdown source | `#tag` syntax; index is derived |
| Managed tags | Note metadata | Separate from inline tags |
| Search index | Rebuildable FTS/index tables | Derived from title, summary, content and allowed metadata |
| Preview | Renderer output | Derived from the current Markdown buffer |
| AST | In-memory parser result | Never persisted |

### 2.2 No Frontmatter for Observant Metadata

Canonical Observant notes MUST NOT use YAML frontmatter to duplicate title, summary, category, aliases, administrative properties, timestamps or flags.

For example, the following is **not** a canonical Observant note header:

```yaml
---
title: Project Planning
summary: Delivery plan
aliases:
  - Roadmap
---
```

Those values belong to the note metadata model. A Markdown file beginning with `---` is parsed as Markdown content unless an explicit import workflow recognizes and offers to map external frontmatter. Import mapping is a deliberate user/import decision; the normal editor and save path MUST NOT move values between body and metadata automatically.

A user-authored YAML example or YAML code block remains body content. It must not be mistaken for Observant metadata.

### 2.3 Metadata properties versus visible content

The Metadata UI owns administrative properties and aliases. The Markdown body owns text and inline references.

A legacy structured “properties” block that represented note administration is not retained as a second properties system. During an explicit conversion, it may be mapped to independent metadata only when the mapping is unambiguous. Otherwise its source is preserved as Markdown/YAML text or a fenced `yaml` code block, with an import warning where needed.

Do not display two independent, competing tag/property systems as though they were the same field.


### 2.4 Canonical Metadata record

The SQLite row for a note owns Metadata independently of the Markdown body. The canonical note_pages Metadata fields are:

| Field | Type | Ownership and rules |
|---|---|---|
| id | TEXT | Stable, immutable note identity |
| category_id | TEXT | Reference to the owning note category |
| title | TEXT | Independent display title; never inferred from or prepended to Markdown |
| summary | TEXT NULL | Independent summary; never duplicated into the body |
| properties_json | TEXT containing a JSON object | Aliases, managed properties and managed tags; schema below |
| cover_local_path | TEXT NULL | App-managed cover-file metadata, not body content |
| entry_date | TEXT NULL | Calendar date metadata |
| is_pinned, is_favorite | INTEGER / boolean | Independent lifecycle flags |
| sort_order | INTEGER | Category ordering metadata |
| created_at, updated_at | TEXT | Metadata timestamps |
| last_opened_at | TEXT NULL | Last-opened metadata |
| archived_at, deleted_at | TEXT NULL | Archive/trash lifecycle metadata |

content_md and content_version are content fields, not Metadata. They are listed separately in §2.5.

### 2.4.1 properties_json version 1

properties_json MUST be a JSON object using this stable shape:

~~~json
{
  "version": 1,
  "aliases": ["Roadmap"],
  "properties": [
    {
      "key": "Priority",
      "type": "text",
      "value": "High"
    },
    {
      "key": "Review date",
      "type": "date",
      "value": "2026-12-10"
    }
  ],
  "tags": ["work", "planning"]
}
~~~

Rules:

1. version MUST be the integer 1 for this shape.
2. aliases MUST be an array of non-empty strings, unique within the note, and MUST NOT repeat that note's current title. Alias lookup is case-insensitive after trim/whitespace normalization. An alias that conflicts with another active note title or alias is unresolved/rejected rather than selected ambiguously.
3. properties MUST be an array of objects with exactly one logical key per normalized key. Each item has key, type and value.
4. Supported property types are text, list, number, checkbox, date, datetime and tags. Unknown stored types are read as text without modifying content_md.
5. list and tags values are non-empty arrays of trimmed strings; number is a finite JSON number; checkbox is a JSON boolean; date is a valid YYYY-MM-DD calendar date; datetime is a valid ISO-8601 string; text is a trimmed non-empty string. Invalid typed values are omitted from the normalized Metadata record and reported to the caller; they do not alter content_md.
6. tags is reserved for tags explicitly managed through Metadata UI. Inline Markdown tags remain in content_md; their index is derived and is not copied into this array.
7. Unknown top-level keys MUST be preserved during a Metadata-only update when their value is valid JSON. Metadata updates MUST NOT rewrite content_md or increment content_version.

The default value for a new page is:

~~~json
{"version":1,"aliases":[],"properties":[],"tags":[]}
~~~

Do not create a second Metadata table or store a copy of these values in Markdown frontmatter.

### 2.5 Content and related records

- note_pages.content_md is TEXT NOT NULL DEFAULT '' and is the only durable current body.
- note_pages.content_version is an integer starting at 1. It increments only when content_md actually changes. Metadata-only updates do not increment it.
- note_revisions.content_md stores one immutable Markdown body snapshot. Revision ordering/retention fields such as revision_number are allowed; blocks_json, Delta and document JSON are not.
- note_templates.content_md stores the template body. Name, title template and summary template remain independent template Metadata.
- note_attachments is page-owned and has no block identifier or block foreign key. Its existing local-storage naming (page_id, local_path, size_bytes, checksum) is retained in this migration; these fields represent the note owner, managed storage location, file size and content hash respectively. A later attachment phase may normalize the public model names without reintroducing a block relationship.
- note_links is a derived relationship index. It is not the source of truth for aliases or properties, and it can be cleared and rebuilt from Markdown plus Metadata.

## 3. Encoding and source-preservation rules

- `content_md` is a Unicode string stored as UTF-8 by SQLite.
- The editor MUST edit that string directly.
- Ordinary load, parse, preview, indexing and save MUST NOT trim the beginning/end, normalize Unicode, rewrite line endings, reorder attributes, rewrite URLs, or regenerate Markdown from an AST.
- CRLF and LF input are both accepted. A parser may use an internal normalized view only when it can map source offsets back to the original string. The persisted string remains unchanged unless the user edits it.
- UTF-16 offsets are used at Flutter text-editing boundaries. Parser source ranges must be mapped consistently; do not split surrogate pairs or combining sequences.
- Arabic, English, bidirectional text, emoji, combining marks and mixed-script identifiers are valid.
- A parse error is a diagnostic, not permission to discard or auto-correct source text.
- Import-time normalization is allowed only as an explicit, reported import transformation. It must not be hidden inside ordinary autosave.

## 4. Markdown dialect

Observant uses **CommonMark block/inline semantics plus the explicit extensions in this document**. GitHub-Flavored Markdown-compatible pipe tables, task lists and strikethrough are supported. Obsidian-compatible callouts, comments, wiki-link input and explicit block-anchor input are supported under the rules below.

The specification defines behavior, not a Flutter package choice. The implementation may choose a maintained Dart parser, but it MUST expose the same AST semantics to rendering and reference extraction. It MUST NOT implement a second independent parser for links or attachments.

### 4.1 Standard block syntax

| Feature | Canonical syntax | Required behavior |
|---|---|---|
| Paragraph | Ordinary Markdown paragraph | Preserve text and blank-line separation |
| Heading | `#` through `######` | Six levels; heading content remains editable text |
| Thematic break | `---`, `***` or `___` on a line by itself | Render a divider |
| Blockquote | `> quoted text` | Support nested quote depth |
| Unordered list | `- item`, `* item` or `+ item` | Support nested lists and continuation lines |
| Ordered list | `1. item` (also `1)` on import) | Preserve order and nesting |
| Checklist | `- [ ] item`, `- [x] item` | Checked marker is case-insensitive on import; canonical output uses lowercase `x` |
| Fenced code | Three or more backticks or tildes, optional language | Preserve code bytes inside the fence; do not parse links/tags inside |
| Indented code | Standard CommonMark indented code | Preserve as code, not prose |
| Pipe table | GFM header + delimiter + rows | Support per-column left/center/right alignment |
| Footnote definition | `[^label]: text` | Support indented continuation lines |
| Footnote reference | `[^label]` | Resolve within the same note when a definition exists |
| Inline footnote | `^[inline text]` | Render as an inline footnote/callout marker |
| Link | `[label](destination "optional title")` | Parse destination separately from label |
| Image | `![alt](destination "optional title")` | Special Observant schemes are resolved as described below |

CommonMark escaping rules apply. An escaped marker is literal text, not a formatting instruction.

### 4.2 Inline formatting

The renderer MUST support:

| Formatting | Canonical input |
|---|---|
| Bold | `**text**` |
| Italic | `*text*` |
| Bold + italic | `***text***` |
| Strikethrough | `~~text~~` |
| Inline code | `` `code` `` (longer matching backtick runs as required) |
| Highlight | `==text==` |
| Underline | `<u>text</u>` |
| Superscript | `<sup>text</sup>` and the supported Obsidian `^text^` input form |
| Subscript | `<sub>text</sub>` and the supported Obsidian `~text~` input form |
| Inline math | `$expression$` |
| Inline link | `[label](destination)` |
| Footnote reference | `[^label]` |
| Inline footnote | `^[text]` |

Code spans take precedence over formatting, tag, footnote and reference recognition. Escaped delimiters remain literal. Unsupported nesting must degrade to readable source rather than dropping characters.

The `==...==`, underline and script forms are Observant extensions, not a claim that every external Markdown renderer supports them.

### 4.3 Code fences and language labels

- Opening fences use at least three backticks or tildes.
- Closing fences use the same marker character and at least the opening run length.
- The parser MUST treat fenced content as opaque. It must not extract note links, tags, attachments or external references from code.
- Language labels are display/highlighting hints only. They are never executable instructions.
- Unknown language labels render as plain code.
- The renderer MUST preserve code source even when syntax highlighting is unavailable.

### 4.4 Tables

A headered table uses GFM pipe syntax:

```markdown
| Component | Owner | Status |
| :--- | :---: | ---: |
| Parser | Notes | Ready |
| Renderer | Notes | Planned |
```

Column alignment is read from the delimiter row:

- `:---` = left.
- `:---:` = center.
- `---:` = right.
- `---` = default.

Headerless tables must not silently promote their first data row into a header. To preserve imported spreadsheet semantics, headerless tables use the safe HTML table subset defined in §11.2:

```html
<table>
  <tbody>
    <tr><td>First value</td><td>Second value</td></tr>
    <tr><td>Third value</td><td>Fourth value</td></tr>
  </tbody>
</table>
```

The renderer must preserve row/column order, empty cells, text, alignment and RTL/LTR cell direction. A pipe inside a cell is escaped as `\|`; a line break in a cell may use `<br>`. Table bounds and malformed rows must be handled without truncating the source.

### 4.5 Callouts

Callouts use the Obsidian-compatible blockquote form:

```markdown
> [!NOTE] A useful detail
> This is the callout body.
> It can span multiple quoted lines.
```

A collapsible callout uses a state marker:

```markdown
> [!WARNING]- Review before release
> This callout starts collapsed.
```

Rules:

- `[!TYPE]` identifies the callout; type matching is case-insensitive.
- No `+`/`-` marker means a normal, non-collapsible callout.
- `+` means collapsible and initially expanded.
- `-` means collapsible and initially collapsed.
- The optional text after the marker is the title.
- The following quoted lines are the body. A new callout header starts a new callout.
- Known types SHOULD have a semantic accent/icon (at minimum NOTE, TIP, IMPORTANT, WARNING, CAUTION, DANGER, ERROR, SUCCESS, QUESTION, ABSTRACT/SUMMARY and EXAMPLE).
- Unknown type names remain valid callouts with a neutral presentation. They MUST NOT be discarded or converted to a different known type.

### 4.6 Toggle / collapsible content

A toggle is distinct from a callout. It uses the allowlisted HTML details extension:

```html
<details>
<summary>Implementation details</summary>

This body may contain ordinary Markdown paragraphs, lists and code.

- First item
- Second item

</details>
```

`<details open>` means initially expanded; `<details>` means initially collapsed. Only the `open` boolean attribute is allowed. The summary text is a label, not a second copy of the note title. The body is parsed as Markdown using the same parser rules.

The renderer MUST preserve a toggle as one collapsible semantic region. It MUST NOT execute arbitrary HTML contained inside its body.

### 4.7 Display math

Display math uses:

```markdown
$$
\frac{a+b}{c}
$$
```

The parser also accepts legacy fenced `math`, `latex`, `tex` and `katex` blocks at the import boundary. Canonical output uses `$$` delimiters.

Math is rendered as mathematical notation, not evaluated as code. If TeX parsing fails, display the original expression in a safe selectable fallback with a diagnostic. Do not delete it.

### 4.8 Mermaid diagrams and charts

Canonical diagrams use a `mermaid` fence:

```mermaid
flowchart TD
  A[Plan] --> B[Build]
  B --> C[Review]
```

Mermaid chart syntaxes such as `xychart` and `pie` are supported by the same Mermaid renderer. Legacy `chart`, `mmd`, `diagram`, `flowchart`, `mindmap`, `gantt`, `erd`, `erdiagram`, `sequencediagram`, `classdiagram` and `statediagram` fence labels are accepted during import and normalized to the canonical `mermaid` fence when an explicit import conversion is requested.

Mermaid input is untrusted. The renderer MUST use a strict/sanitized configuration: no script execution, no arbitrary HTML, no automatic external resource loading and no unsafe link activation. On a render error, show the original source in a selectable code fallback.

### 4.9 Footnotes

Both standard references and inline footnotes are supported:

```markdown
A statement with a reference.[^source]

An inline note^[This is a short inline note.]

[^source]: Source details, with optional indented continuation lines.
```

Definitions remain in the document source at their original positions. Reading presentation MAY collect and display referenced definitions in a footnote section, but this must not alter source order or `content_md`. Unreferenced definitions remain visible or discoverable; they must not be silently deleted.

### 4.10 Horizontal separators and comments

- `---`/`***`/`___` outside frontmatter import handling are thematic breaks according to CommonMark context.
- Obsidian comments `%% hidden note %%` are not shown in normal preview and are ignored by reference extraction, but remain in `content_md`.
- Standard HTML comments are not rendered. They are never a durable place to store NoteBlock identity or other hidden copies of content.
- Comment recognition is disabled inside code spans and fenced code.
- An unmatched `%%` opener is treated as literal text with a parse diagnostic; it must not hide the rest of the note.

## 5. Canonical Observant links

### 5.1 General rules

A canonical internal link is a normal Markdown link whose destination is an Observant URI. The target's immutable ID, not its title, is the identity.

```markdown
[Project Planning](observant://note/NOTE_ID)
```

Rules:

- `NOTE_ID` is the exact ID returned by the notes repository.
- The visible label is editable and may differ from the current note title.
- Renaming a target note never changes the reference.
- The URI MUST NOT contain a note title as a substitute for its ID.
- The parser validates scheme, host, path shape, percent-encoding and target ID.
- A missing target produces an unresolved/broken reference; it does not delete or rewrite the link text.
- The link is navigated through the existing note navigation/repository boundary, never by opening a filesystem path.
- For a self-reference to an explicit anchor, a local fragment may be used: `[Important section](#^important-section)`.

### 5.2 Note embeds

A note embed is represented as an image-style Markdown embed with the Observant note URI:

```markdown
![Project overview](observant://note/NOTE_ID)
```

A note link and a note embed are different AST/reference kinds:

- `[label](observant://note/ID)` opens the target note.
- `![label](observant://note/ID)` embeds a read-only rendered view of the target note.

Embeds MUST use the same note ID identity as links. They MUST NOT resolve by title alone in canonical content.

Cycles must be prevented. The renderer maintains an embed recursion stack and detects a target already on that stack. A cycle, deleted target, inaccessible target or depth-limit condition is shown as a finite fallback card/link. It must not recurse indefinitely. The same note may be embedded more than once in separate, non-cyclic locations.

### 5.3 Wiki-link input compatibility

The editor MAY offer short-form input completion for legacy-friendly entry:

```text
[[Project Planning]]
[[Project Planning|Roadmap]]
![[Project Planning]]
[[Project Planning#^important-section]]
```

These are input conveniences, not the canonical storage identity.

When the user selects a concrete suggestion, the editor inserts the canonical ID-based Markdown link/embed. A title-only link that cannot be resolved uniquely remains literal unresolved text until the user resolves it; the parser MUST NOT guess among duplicate titles or invent a new ID.

The legacy wiki forms are accepted by import and compatibility code as described in §10. They must not become a second persistent link format.

### 5.4 URI grammar and normalization

Canonical Observant URIs use lowercase scheme and host names. Opaque identifiers are percent-encoded as URI path segments; decoding occurs exactly once before the corresponding domain codec/repository validates the ID.

Canonical forms:

| Purpose | Canonical destination |
|---|---|
| Note link | `observant://note/{NOTE_ID}` |
| Note embed | `observant://note/{NOTE_ID}` used as an image destination |
| Note block anchor | `observant://note/{NOTE_ID}#^{ANCHOR_ID}` |
| Local block anchor | `#^{ANCHOR_ID}` |
| Attachment | `observant-attachment://{ATTACHMENT_ID}` |
| Quran ayah | `observant://quran/ayah/{QURAN_REFERENCE_ID}` |
| Dhikr item | `observant://dhikr/{DHIKR_REFERENCE_ID}` |
| Schedule task | `observant://schedule/task/{TASK_ID}` |
| Project | `observant://project/{PROJECT_ID}` |

Canonical Observant URIs MUST NOT contain credentials, arbitrary query parameters, filesystem paths or alternate title-based identifiers. Empty IDs and malformed percent-encoding are invalid. The URI parser must reject extra path segments unless the grammar explicitly defines them.

## 6. External entity references

External references point to entities owned by another Observant feature. Markdown owns the textual reference; the original feature continues to own the target data.

```markdown
[Al-Baqarah 2:255](observant://quran/ayah/s2%3Aa255)
[Morning remembrance](observant://dhikr/DHIKR_REFERENCE_ID)
[Review report](observant://schedule/task/TASK_ID)
[Product roadmap](observant://project/PROJECT_ID)
```

### 6.1 Quran Ayah

- The existing `NoteLinkReferenceCodec.quranAyah` type remains `quran_ayah`.
- The ID MUST be produced/validated by the existing codec: `s{surahNumber}:a{ayahNumber}`.
- Surah and ayah values are numeric references validated against the active Quran data at navigation time. No random or locally invented ayah IDs are allowed.
- The URI path segment is percent-decoded before passing to `parseQuranAyahId`.
- Opening continues through the existing Quran navigation service, including active-riwayah validation.

### 6.2 Dhikr

- The existing target type remains `dhikr`.
- The ID MUST be produced by `NoteLinkReferenceCodec.dhikrId(category: ..., zekr: ...)`.
- Its current identity is based on the exact category and Arabic dhikr text, encoded as the existing `dhikr_` Base64URL identifier. It is not a list position.
- URI decoding must pass the exact ID to `parseDhikrId`; do not decode/rebuild it with a different algorithm.
- Navigation continues to resolve against the Dhikr service's authoritative dataset. A missing dhikr is a broken reference, not a reason to synthesize a replacement ID.

### 6.3 Schedule Task

- The existing target type remains `schedule_task`.
- The identifier MUST be the authoritative `ScheduleTask.id`.
- Do not use the task title, array index, due date or a generated surrogate as identity.
- Navigation continues through the current schedule task lookup/storage boundary.
- A normal Markdown checklist (`- [ ] ...`) is not a Schedule Task reference. Only the explicit Observant URI creates an external task relationship.

### 6.4 Project

- The existing codec declares `NoteLinkReferenceCodec.project`, but the inspected branch does not contain a project feature/model or a completed project navigation case in `NoteLinkNavigation`.
- `observant://project/{PROJECT_ID}` is therefore a **reserved syntax shape**, not a claim that Project navigation is implemented.
- `PROJECT_ID` MUST come from the eventual authoritative project domain model/service. Until that source and its validation contract exist, implementations MUST keep the reference unresolved and MUST NOT invent, hash, derive or persist replacement project identifiers.
- A later phase must verify the real owner/model/service before enabling Project resolution.

### 6.5 External reference extraction

The extractor returns an external-reference node containing at least:

- reference kind (`quran_ayah`, `dhikr`, `schedule_task`, `project`);
- exact decoded target ID;
- visible label;
- source range in the Markdown string;
- URI validity and resolution state.

The derived relationship table may store a projection of this data. It does not own the referenced Quran, Dhikr, Task or Project record.

## 7. Attachments

### 7.1 Canonical syntax

An image uses an image embed:

```markdown
![Architecture diagram](observant-attachment://ATTACHMENT_ID)
```

A non-image file uses a normal link:

```markdown
[Download document](observant-attachment://ATTACHMENT_ID)
```

The renderer determines image/file presentation from the authoritative attachment metadata (including MIME type), not from a guessed filesystem path or the display label.

### 7.2 Ownership and resolution

- The attachment ID is independent of its path and independent of a text block, paragraph, AST node or editor offset.
- An attachment belongs to a note through `note_id`; there is no block foreign key.
- The resolver validates the URI, attachment ID, owning note, metadata row and file existence before returning a managed file handle/path.
- The Markdown renderer MUST call the resolver. It MUST NOT open arbitrary paths supplied by Markdown.
- A missing row or missing binary is displayed as a broken attachment placeholder while retaining the original Markdown reference.
- A note may reference one attachment ID multiple times. Multiple references do not imply multiple copies.
- No Markdown content may contain `/Users/...`, `/storage/emulated/...`, `C:\...`, a `file://` URI or any other private/local absolute path.
- Temporary picker paths and source-provider paths are never valid attachment destinations.

### 7.3 File lifecycle

The attachment row and binary file are separate resources. Removal from the current Markdown does not prove that the attachment is unused: retained revisions may still reference it.

A cleanup operation must inspect the current note and all retained revisions, plus any legitimate shared ownership, before deleting a binary. The policy must distinguish:

- missing file referenced by Markdown;
- valid file referenced by current content;
- valid file referenced only by a retained revision;
- orphaned file with no authoritative attachment row;
- attachment row whose file is missing;
- a file referenced multiple times.

The resolver and cleanup service must not trust a path embedded in Markdown.

### 7.4 Export/import boundary

Plain `.md` export preserves the canonical URI and content. It does not silently inline local bytes or expose local paths.

A portable Observant bundle may carry attachment bytes and a manifest in a later phase. During bundle import, files are copied to managed storage, new attachment IDs may be assigned, and the Markdown URIs are rewritten in one explicit import transaction. The manifest contains attachment metadata, not a second copy of the note body.

## 8. Explicit block anchors

### 8.1 Syntax

Anchors are opt-in and appear as a standalone suffix line after the block they identify:

```markdown
This section contains important information.
^important-section
```

A reference uses the exact ID:

```markdown
[Important section](observant://note/NOTE_ID#^important-section)
```

### 8.2 Rules

- No anchor is created automatically for a paragraph, heading, list item, table row or other block.
- Valid IDs match `^[A-Za-z][A-Za-z0-9-]{0,63}$` and are case-sensitive.
- An anchor belongs to the immediately preceding supported block. It is not an invisible persisted Block object.
- Anchors inside fenced/inline code or comments are literal and are not extracted.
- Duplicate anchor IDs within one note are invalid; report a parse diagnostic and do not silently select one.
- Moving an anchored block moves its anchor with it.
- Renaming the visible text does not change the anchor ID.
- Deleting an anchor leaves inbound references intact as broken references. The parser/indexer must not delete or rewrite links in other notes.
- If an anchor is intentionally renamed, the user must explicitly update references or accept broken links. No fuzzy, title-based auto-redirect is permitted.
- There is no auto-generated anchor fallback for a heading slug. A heading title is mutable and is not an identity.

The extractor records explicit anchors and their source ranges. It must not allocate IDs.

## 9. Tags

Two origins are supported and must remain distinguishable:

### 9.1 Inline Markdown tags

```markdown
Project status: #planning #work/observant
قراءة اليوم: #قراءة
```

- Tags are text authored in the note body.
- They are extracted from parsed visible text nodes, not from code, comments, URLs, Markdown heading markers, link destinations or escaped `\#`.
- Unicode letters (including Arabic), digits, `_`, `-` and `/` are supported. Spaces terminate a tag.
- A tag's original spelling/case remains in `content_md`. The index may maintain a normalized lookup key.
- Extraction is derived and can be rebuilt.
- A tag-looking token inside code, a URL fragment or an unresolved wiki-link is not a tag.

### 9.2 Managed metadata tags

Tags added through the note Metadata UI are metadata. They are not written into Markdown behind the user's back.

The metadata store is the source of truth for managed tags; Markdown is the source of truth for inline tags. The UI may show one deduplicated tag collection, but it must retain provenance so removing a managed tag does not delete text and editing text does not delete a managed tag. Do not write an index row back into either source of truth.

## 10. Legacy import and compatibility

Legacy syntax is accepted at a deliberate import/compatibility boundary. The canonical editor/save path stores the canonical form specified above. Compatibility parsing must be deterministic and loss-preserving.

| Legacy form found in the inspected branch | Import rule |
|---|---|
| `[[Page]]`, `[[Page|Alias]]` | Resolve by exact active title/alias only when unique; rewrite to ID URI only after confirmed resolution |
| `[[Page#Heading]]` | Resolve note by unique title; preserve heading as an unresolved fragment unless a stable explicit anchor can be identified |
| `[[Page#^anchor]]` | Resolve unique note title and explicit anchor; store the ID URI with the same anchor |
| `![[Page]]` | Same resolution rule as wiki links; canonicalize to image-style Observant note embed only after the target ID is confirmed |
| `[[#^anchor]]` | Convert to a local explicit anchor link only when that anchor exists in the same note |
| `observant://notes/page/{id}` | Accept as the old note URI; validate the ID against the notes repository, then canonicalize to `observant://note/{id}` |
| `observant-note://page/{id}` | Treat as a legacy editor/runtime URI only if its ID can be verified against a real note; otherwise preserve it as inert source |
| `observant-tag://tag/{id}` | Legacy editor/runtime link only; do not invent a tag or infer a new target from an opaque ID |
| `<!-- observant:block:v1:... -->` and `<!-- observant:empty-block:v1 -->` | Recognize as obsolete editor projection markers. They are not semantic anchors and must not become IDs in the new model |
| `^block-id` suffixes stored as `obsidian_block_id` | Retain only when they satisfy the explicit anchor grammar and are present in actual source; never recreate IDs for unanchored blocks |
| `$$ ... $$` | Already canonical display-math syntax; preserve |
| fenced `math`, `latex`, `tex`, `katex` | Recognize and explicitly convert to `$$ ... $$`; preserve source if malformed |
| fenced `mermaid`, `mmd`, `diagram`, `chart`, `flowchart`, etc. | Recognize as diagram/chart source; canonicalize to `mermaid` fence on explicit conversion |
| `<details><summary>...</summary>...</details>` | Recognize only the safe toggle subset in §11.2 |
| `<table>...</table>` emitted for headerless imported spreadsheets | Parse only safe table tags/attributes and preserve headerless row semantics |
| Legacy `properties` block/frontmatter emitted by the temporary Markdown codec | In an explicit import review, map supported fields to independent Metadata only when unambiguous; otherwise preserve as YAML/source content |
| Image/file blocks whose Markdown export contains only a textual “Image attached” / “Attachment” placeholder | Replace with an attachment URI only when a matching authoritative attachment row is unambiguous; otherwise preserve the visible placeholder and report the missing mapping |
| Absolute paths and `file://` destinations | Never load them. Preserve them as inert source or replace only through an explicit, validated import-file mapping |

Additional requirements:

1. An importer may resolve a title-based link only when exactly one active note matches. Ambiguous and missing titles remain visible and unresolved.
2. Do not generate IDs from titles, hashes, positions or random fallback values during parsing.
3. Legacy frontmatter is never silently injected into canonical content and never silently overwrites existing note Metadata.
4. Unknown legacy syntax remains visible source with an import warning.
5. All import rewrites are explicit, reportable transformations. Ordinary save never invokes a legacy codec.
6. Importing an external Markdown file does not grant it access to the device filesystem. Relative media paths may be resolved only inside a user-selected package/root directory and only after path-traversal validation. Otherwise retain an inert reference.

## 11. HTML and active-content security

### 11.1 Security posture

Markdown is untrusted input even when it was typed inside Observant. The renderer must use a default-deny HTML policy.

The following are prohibited:

- JavaScript execution, event-handler attributes and script URLs;
- `<script>`, `<iframe>`, `<object>`, `<embed>`, `<form>`, `<input>` and arbitrary active elements;
- inline CSS, arbitrary `style`, `class`, `id`, `srcdoc` and unknown attributes;
- auto-loading remote images, fonts, media, stylesheets or other resources;
- `javascript:`, `data:`, `vbscript:`, `file:`, unknown custom schemes or untrusted local paths;
- automatic file opening or external application launches merely because a note was rendered;
- arbitrary HTML navigation or resource fetches;
- Mermaid features/configuration that can execute scripts, inject HTML or load untrusted resources.

Links are parsed and validated before navigation. Only explicitly supported external schemes (initially `https`, `http` and `mailto`) may be handed to the external launcher, and only on user activation. Observant URIs go through the appropriate internal resolver. Unknown/invalid destinations are inert and retain their source.

### 11.2 HTML allowlist

Only these HTML elements are permitted as Observant Markdown extensions:

| Element | Purpose | Allowed attributes |
|---|---|---|
| `u` | Underline | None |
| `sup` | Superscript | None |
| `sub` | Subscript | None |
| `br` | Line break in a table cell/inline fragment | None |
| `details` | Collapsible toggle container | `open` boolean only |
| `summary` | Toggle label | None |
| `table` | Headerless/legacy table | None |
| `thead` | Table header group | None |
| `tbody` | Table body group | None |
| `tr` | Table row | None |
| `th` | Header cell | `align` = `left`, `center` or `right` |
| `td` | Data cell | `align` = `left`, `center` or `right` |

Unknown elements are not executed. The parser must preserve their visible text/source using a safe fallback. Unknown attributes are discarded from the rendered representation and never interpreted. The original source string remains unchanged unless the user edits it.

`<a>` and `<img>` HTML tags are not canonical. Use Markdown links/images so that all destinations pass through the same URI validation and resolver boundary.

### 11.3 External resource loading

- A Markdown image using an `https:` URL must not be fetched automatically during note rendering. Show a safe placeholder/link and require an explicit user action/consent before fetching or opening it.
- App-managed images use `observant-attachment://ID`.
- The renderer never maps Markdown path text directly to `File(path)`.
- Mermaid and Math rendering must operate locally on the supplied source and must show the source in a safe fallback if rendering fails.
- Any future HTML extension requires an explicit security review and a specification update before implementation.

## 12. Parser and renderer contract

### 12.1 Parser

Input: the exact `String contentMd`.

Output: an ephemeral parse result containing:

- a semantic AST (or equivalent transient tree);
- source ranges mapped to the original string;
- parse diagnostics and recovery information;
- extension nodes for callouts, toggles, tables, math, Mermaid, note links/embeds, attachments, external references, anchors, tags and footnotes.

The parser MUST:

- implement the dialect in §§4–11;
- keep unknown syntax losslessly representable;
- distinguish inline links from embeds and code from prose;
- expose malformed URI, duplicate anchor, unclosed construct and unsupported-extension diagnostics;
- avoid mutating the input string;
- tolerate incomplete Markdown while the user is typing.

The AST MUST NOT be written to SQLite, JSON, autosave journals, revisions or export bundles. Do not make it the editor's canonical buffer.

### 12.2 Renderer

The renderer consumes the parser result and produces Flutter widgets/spans. It does not save, normalize or rewrite Markdown.

Required presentation semantics:

- Arabic/mixed paragraphs infer direction per block; do not force the entire note to RTL.
- Code and URI/identifier fragments use an appropriate LTR/isolate boundary inside RTL paragraphs.
- Table direction and cell direction are resolved independently; mixed Arabic/English cells remain readable.
- Callouts and toggles render as semantic, accessible regions with explicit expanded/collapsed state.
- Math/Mermaid failures show the source rather than blank content.
- Missing notes, anchors and attachments render explicit, non-destructive unresolved states.
- Unknown syntax remains visible/selectable through a safe fallback.
- Note embeds use the same renderer recursively but obey cycle/depth limits.
- A render operation cannot change `content_md`.

### 12.3 Reference extractor

The reference extractor consumes the same AST and extension nodes as the renderer. It must not re-tokenize the raw document with a separate set of regex rules.

It extracts, with source ranges where applicable:

- note links;
- note embeds;
- attachment references;
- Quran, Dhikr, Schedule Task and reserved Project references;
- explicit block anchors and inbound anchor targets;
- inline tags;
- broken/malformed/unresolved reference states.

It ignores code and comments according to the parser rules. Reference extraction is read-only and must not rewrite source.

### 12.4 Syntax helpers and validation

Small helpers may provide formatting snippets, URI construction/validation, safe link classification, anchor validation and import diagnostics. They must delegate to the same grammar/codec rules used by the parser, not introduce an alternate syntax.

Validation errors are diagnostics. They must not prevent a user from keeping or saving otherwise readable source.

## 13. Error recovery and unknown syntax

The preservation rule is stronger than successful rich rendering.

| Condition | Required behavior |
|---|---|
| Unclosed code fence | Treat remaining source as code according to Markdown fence rules; preserve it |
| Unclosed inline code marker | Treat unmatched marker as literal text |
| Unclosed `%%` comment marker | Show literal marker/source and a diagnostic; do not hide the remainder |
| Unclosed toggle/details | Render safe fallback/source; do not consume or discard the rest of the note |
| Malformed link | Render the visible label/source as text; keep the original destination inert |
| Invalid Observant URI | Keep literal Markdown and show unresolved/invalid reference state |
| Missing note/attachment/entity | Preserve reference and show broken/missing state |
| Duplicate anchor | Report ambiguity; do not select a target arbitrarily |
| Unknown callout type | Render a generic callout |
| Unknown fenced language | Render as code |
| Unknown Markdown extension | Preserve source visibly; never silently drop it |
| Invalid HTML | Sanitized fallback showing visible content/source; no active behavior |
| Very large note | May use bounded/incremental parsing, but must not truncate or overwrite source |
| Unicode/RTL edge cases | Preserve exact source; never split a grapheme/surrogate pair when mapping selections |

Diagnostics may be exposed to the editor or logs, but must not contain private note text, filenames, local paths or other sensitive source material.

## 14. Export contract

### 14.1 Plain Markdown export

- Export the exact `content_md` body.
- Do not reconstruct it from AST, widgets, rendered text or a legacy block collection.
- Do not add a title heading, summary quote or Metadata frontmatter.
- Do not rewrite canonical URIs, tags, anchors, whitespace or unknown syntax.
- Keep Observant attachment/note/entity references intact.
- A plain Markdown export is a content export, not a full portable backup.

### 14.2 Portable Observant package

A future full backup may use a package such as:

```text
note-export/
  manifest.json
  content.md
  attachments/
    ATTACHMENT_ID.bin
```

`content.md` is the only note-body copy. `manifest.json` carries independent metadata and attachment mapping only. Import must validate the package, reject path traversal, stage files safely, remap attachment IDs when needed and rewrite only the corresponding canonical attachment URIs in one explicit transaction. Do not place a second content string in the manifest.

## 15. Acceptance examples

The parser, renderer and extractor must agree on the semantics of this complete example:

```markdown
# Project Planning

This note mixes **Arabic العربية**, English, `code`, and a stable reference to
[Architecture](observant://note/ARCHITECTURE_NOTE_ID).

> [!IMPORTANT]+ Delivery constraint
> Keep note content in Markdown and keep administrative metadata separate.

- [ ] Prepare the parser
- [x] Confirm the content source
- Review #planning #work/observant

| Area | Owner | State |
| :--- | :---: | ---: |
| Parser | Notes | Ready |
| Renderer | Notes | Planned |

$$
\sum_{n=1}^{N} n = \frac{N(N+1)}{2}
$$

```mermaid
flowchart TD
  Spec --> Parser --> Renderer
  Parser --> References
```

<details>
<summary>Implementation notes</summary>

The implementation may be staged, but it must preserve the Markdown source.

</details>

A Quran reference: [Ayat al-Kursi](observant://quran/ayah/s2%3Aa255).

An attachment image: ![Architecture diagram](observant-attachment://ATTACHMENT_ID).

A file: [Download design](observant-attachment://DOCUMENT_ATTACHMENT_ID).

An embedded note: ![Architecture notes](observant://note/ARCHITECTURE_NOTE_ID).

A footnote reference.[^source]

[^source]: A source description.

This block has an explicit anchor.
^important-section

[Jump to the section](observant://note/THIS_NOTE_ID#^important-section)
```

Acceptance observations:

1. The source string remains exactly as provided after parsing and rendering.
2. The note link and note embed are extracted as different reference kinds with the same target ID.
3. The attachment image and file are resolved by attachment ID, not by a path.
4. The Quran ID decodes to the existing `s2:a255` codec value.
5. The task checklist is not reported as a Schedule Task relationship.
6. Inline tags are extracted; tags inside code, comments and URLs are not.
7. The anchor is explicit and the inbound link targets that exact ID.
8. The callout, table, math, Mermaid, toggle and footnote all render through the same parse result used by extraction.
9. A missing target or a failed renderer leaves the source intact.
10. No page Metadata is read from or written into this Markdown body.

## 16. Required test matrix for the Markdown Engine

This is the minimum test contract for the next implementation phase. These tests are not claimed to exist merely because the specification describes them.

| Group | Minimum cases |
|---|---|
| Standard Markdown | Heading levels 1–6, paragraphs, thematic breaks, nested quotes, nested ordered/unordered lists |
| Task lists | Unchecked, checked, uppercase `X`, nested tasks, ordinary checklist versus external schedule-task URI |
| Inline formatting | Bold, italic, combinations, strike, code, highlight, underline, superscript, subscript, nested links, escaping |
| Code | Backtick/tilde fences, longer fences, unclosed fences, inline code and fake links/tags inside code |
| Tables | Headered table, alignment, escaped pipe, newline cell, empty cell, RTL/LTR, headerless HTML table, malformed table |
| Callouts | All known types, unknown type, title/no title, nested quote, adjacent callouts, foldable expanded/collapsed |
| Toggles | Closed/open, Markdown body, nested list/code, malformed/unclosed details |
| Math and Mermaid | Inline/display math, legacy math fences, valid/invalid TeX, valid/invalid Mermaid, unsafe Mermaid directives/links |
| Footnotes | Reference/definition, multiple references, missing definition, continuation lines, inline footnote, code/comment exclusions |
| Links and embeds | Stable note ID, alias label, note embed, broken ID, duplicate embed, self-cycle, multi-note cycle, depth limit |
| Attachments | Image URI, file URI, missing row, missing binary, foreign-note ownership, repeated references |
| External references | Quran, Dhikr, Schedule Task, reserved Project, invalid IDs, deleted targets |
| Anchors | Valid, invalid, duplicate, deleted, moved, explicit inbound link, code/comment false positives |
| Tags | Arabic, English, nested paths, punctuation, duplicates, URL/code/comment/heading/escaped false positives |
| HTML security | Every allowlisted tag/attribute, event attributes, scripts, iframe, SVG, CSS, unsafe href/src, external auto-load |
| Legacy import | Wiki links, old note URI, old block markers, frontmatter, old table/toggle/math/diagram forms, unresolved attachment paths |
| Preservation | Original string equality before/after parse/render/extract; malformed input; unknown syntax; CRLF; long text |
| Localization | Arabic-only, English-only, mixed-direction paragraphs, code inside RTL, emoji and combining marks |

At least one corpus test must assert that the renderer and extractor interpret every link/attachment/custom extension consistently from the same parsed representation.

## 17. Implementation boundaries

Phase 1 establishes syntax and semantics only. Later phases choose and implement the parser package, renderer widgets, editor buffer, SQLite schema, reference tables and URI resolver.

The implementation must not:

- add a NoteBlock/Delta compatibility storage layer;
- introduce a second permanent note body;
- create IDs for every paragraph;
- serialize an AST;
- execute HTML or Mermaid content;
- infer note identity from a title after canonicalization;
- generate Quran, Dhikr, Task or Project IDs;
- store filesystem paths in Markdown;
- let unknown syntax disappear;
- rewrite Markdown during preview or ordinary save;
- change Supabase or enable note cloud synchronization as part of this specification.

## 18. Phase 1 completion criteria

Phase 1 is complete when this document is reviewed and accepted as the one syntax contract and an independent developer can determine, without architectural guessing:

1. how a note body is written;
2. how each standard and custom syntax form is parsed;
3. how the same parsed form is rendered;
4. how internal and external references are identified and validated;
5. how note embeds differ from links and how cycles are prevented;
6. how attachments are addressed without filesystem paths or block IDs;
7. how explicit anchors behave when renamed or deleted;
8. how inline tags differ from managed Metadata tags;
9. which HTML is allowed and how untrusted content is handled;
10. which legacy formats are imported and how unknown/malformed syntax is preserved.

**No database migration, editor replacement, Repository rewrite, legacy deletion or Main merge is part of Phase 1.** Those changes begin only in their assigned later phases and must use this specification as the contract.


## 19. Phase 2 SQLite schema acceptance

The Markdown-first SQLite schema MUST contain note_pages.content_md, note_pages.content_version and note_pages.properties_json; note_revisions.content_md; and note_templates.content_md.

It MUST NOT contain note_blocks, a blocks_json content column, an attachment block_id column or an attachment foreign key to a block. FTS content is derived from content_md and allowed Metadata/attachment fields, never from block JSON.

The local SQLite upgrade is versioned and transactional. It preserves non-note application tables, note categories and page Metadata, migrates existing aliases/properties into properties_json, and preserves page-owned attachment records while removing their block association. Because the app is pre-release and the old body is stored only as NoteBlock data, the migration intentionally resets old note-body content and old block-based revision bodies rather than retaining a competing representation or inventing a lossy hidden converter. Existing custom template identity and descriptive Metadata are preserved, but old block-based template bodies become empty. The upgrade MUST NOT alter the historical Supabase migrations or enable note synchronization.
