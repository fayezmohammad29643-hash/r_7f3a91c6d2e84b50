/// Ephemeral syntax tree and reference contracts for Markdown-first notes.
///
/// These objects are in-memory parse results only. They are never serialized,
/// written to SQLite, or used as an alternative note-body representation.
enum NoteMarkdownNodeType {
  document,
  paragraph,
  heading,
  blockquote,
  callout,
  toggle,
  unorderedList,
  orderedList,
  listItem,
  codeBlock,
  mathBlock,
  mermaidBlock,
  table,
  tableRow,
  tableCell,
  thematicBreak,
  footnoteDefinition,
  text,
  strong,
  emphasis,
  strikethrough,
  inlineCode,
  link,
  image,
  hardBreak,
  underline,
  superscript,
  subscript,
  highlight,
  inlineMath,
  footnoteReference,
  inlineFootnote,
  tag,
  comment,
  wikiLink,
  rawHtml,
  unknown,
}

enum NoteMarkdownReferenceType {
  note,
  noteEmbed,
  attachment,
  quranAyah,
  dhikr,
  scheduleTask,
  project,
  externalLink,
  tag,
  anchor,
  legacyWikiLink,
  invalid,
}

enum NoteMarkdownReferenceStatus {
  validSyntax,
  unresolved,
  reserved,
  invalid,
  inert,
}

class NoteMarkdownSourceRange {
  const NoteMarkdownSourceRange(this.start, this.end)
    : assert(start >= 0),
      assert(end >= start);

  final int start;
  final int end;

  int get length => end - start;

  bool contains(int offset) => offset >= start && offset < end;

  bool overlaps(NoteMarkdownSourceRange other) =>
      start < other.end && other.start < end;

  @override
  bool operator ==(Object other) =>
      other is NoteMarkdownSourceRange &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => '[$start, $end)';
}

class NoteMarkdownDiagnostic {
  const NoteMarkdownDiagnostic({
    required this.code,
    required this.message,
    required this.range,
    this.isError = false,
  });

  /// Stable machine-readable diagnostic code. Never includes note content.
  final String code;

  /// Safe, content-free description suitable for logs and UI.
  final String message;

  final NoteMarkdownSourceRange range;
  final bool isError;
}

class NoteMarkdownNode {
  NoteMarkdownNode({
    required this.type,
    required this.range,
    this.rawSource = '',
    this.text = '',
    this.label = '',
    this.destination = '',
    this.language = '',
    this.referenceId = '',
    this.anchorId = '',
    NoteMarkdownSourceRange? anchorRange,
    this.calloutType = '',
    this.title = '',
    this.ordered = false,
    this.checked,
    this.level = 0,
    this.startNumber = 1,
    this.isCollapsible = false,
    this.initiallyExpanded = false,
    this.alignment = 'default',
    this.stableId = '',
    this.parentStableId = '',
    List<NoteMarkdownSourceRange> syntaxRanges = const [],
    Map<String, String> attributes = const {},
    List<NoteMarkdownNode> children = const [],
  }) : anchorRange = anchorRange,
       syntaxRanges = List<NoteMarkdownSourceRange>.unmodifiable(syntaxRanges),
       attributes = Map<String, String>.unmodifiable(attributes),
       children = List<NoteMarkdownNode>.unmodifiable(children);

  final NoteMarkdownNodeType type;
  final NoteMarkdownSourceRange range;

  /// Exact source slice when it is safe and practical to retain it.
  final String rawSource;

  final String text;
  final String label;
  final String destination;
  final String language;
  final String referenceId;
  final String anchorId;
  final NoteMarkdownSourceRange? anchorRange;
  final String calloutType;
  final String title;
  final bool ordered;
  final bool? checked;
  final int level;
  final int startNumber;
  final bool isCollapsible;
  final bool initiallyExpanded;
  final String alignment;

  /// Transient identity retained for source-preserving nodes across document
  /// edits when the edit range proves that their complete source span survived.
  /// It is document-local and must never be persisted as note content.
  final String stableId;

  /// Stable identity of the parent node, or an empty string for a document root.
  final String parentStableId;

  /// Exact source spans occupied by Markdown syntax for this node.
  /// These ranges are derived from [NoteMarkdownDocument.source].
  final List<NoteMarkdownSourceRange> syntaxRanges;

  final Map<String, String> attributes;
  final List<NoteMarkdownNode> children;

  NoteMarkdownNode copyWith({
    NoteMarkdownNodeType? type,
    NoteMarkdownSourceRange? range,
    String? rawSource,
    String? text,
    String? label,
    String? destination,
    String? language,
    String? referenceId,
    String? anchorId,
    NoteMarkdownSourceRange? anchorRange,
    String? calloutType,
    String? title,
    bool? ordered,
    bool? checked,
    int? level,
    int? startNumber,
    bool? isCollapsible,
    bool? initiallyExpanded,
    String? alignment,
    String? stableId,
    String? parentStableId,
    List<NoteMarkdownSourceRange>? syntaxRanges,
    Map<String, String>? attributes,
    List<NoteMarkdownNode>? children,
  }) {
    return NoteMarkdownNode(
      type: type ?? this.type,
      range: range ?? this.range,
      rawSource: rawSource ?? this.rawSource,
      text: text ?? this.text,
      label: label ?? this.label,
      destination: destination ?? this.destination,
      language: language ?? this.language,
      referenceId: referenceId ?? this.referenceId,
      anchorId: anchorId ?? this.anchorId,
      anchorRange: anchorRange ?? this.anchorRange,
      calloutType: calloutType ?? this.calloutType,
      title: title ?? this.title,
      ordered: ordered ?? this.ordered,
      checked: checked ?? this.checked,
      level: level ?? this.level,
      startNumber: startNumber ?? this.startNumber,
      isCollapsible: isCollapsible ?? this.isCollapsible,
      initiallyExpanded: initiallyExpanded ?? this.initiallyExpanded,
      alignment: alignment ?? this.alignment,
      stableId: stableId ?? this.stableId,
      parentStableId: parentStableId ?? this.parentStableId,
      syntaxRanges: syntaxRanges ?? this.syntaxRanges,
      attributes: attributes ?? this.attributes,
      children: children ?? this.children,
    );
  }
}

class NoteMarkdownReference {
  const NoteMarkdownReference({
    required this.type,
    required this.status,
    required this.uri,
    required this.targetId,
    required this.label,
    required this.range,
    this.anchorId = '',
    this.isEmbed = false,
  });

  final NoteMarkdownReferenceType type;
  final NoteMarkdownReferenceStatus status;
  final String uri;
  final String targetId;
  final String label;
  final String anchorId;
  final NoteMarkdownSourceRange range;
  final bool isEmbed;

  bool get canNavigate =>
      status == NoteMarkdownReferenceStatus.validSyntax ||
      status == NoteMarkdownReferenceStatus.unresolved;
}

class NoteMarkdownDocument {
  NoteMarkdownDocument({
    required this.source,
    required List<NoteMarkdownNode> blocks,
    required List<NoteMarkdownReference> references,
    required List<NoteMarkdownDiagnostic> diagnostics,
  }) : blocks = List<NoteMarkdownNode>.unmodifiable(blocks),
       references = List<NoteMarkdownReference>.unmodifiable(references),
       diagnostics = List<NoteMarkdownDiagnostic>.unmodifiable(diagnostics);

  /// The original source string, byte-for-byte/code-unit-for-code-unit unchanged.
  final String source;
  final List<NoteMarkdownNode> blocks;
  final List<NoteMarkdownReference> references;
  final List<NoteMarkdownDiagnostic> diagnostics;

  bool get hasErrors => diagnostics.any((diagnostic) => diagnostic.isError);
}
