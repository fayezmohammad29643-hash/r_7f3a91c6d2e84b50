import '../../note_markdown_ast.dart';

/// Immutable, revision-bound description of one Mermaid fenced block.
///
/// [sourceRange] is the complete Markdown block range, including its fence.
/// [mermaidSource] is the parser-ready body extracted by the Markdown engine.
/// Both are derived from the canonical source; this model is never persisted.
class NoteMarkdownMermaidModel {
  const NoteMarkdownMermaidModel({
    required this.nodeStableId,
    required this.revision,
    required this.sourceRange,
    required this.sourceSnapshot,
    required this.originalSource,
    required this.mermaidSource,
    required this.language,
  });

  final String nodeStableId;
  final int revision;
  final NoteMarkdownSourceRange sourceRange;

  /// Exact Markdown slice captured when this model was created.
  final String sourceSnapshot;

  /// Exact original fenced block, retained for lossless recovery.
  final String originalSource;

  /// Mermaid body supplied by the existing Markdown parser.
  final String mermaidSource;

  /// Original fenced language, normalized to lowercase.
  final String language;

  /// Creates a model only when the AST node maps to an exact source slice.
  ///
  /// Returns null rather than guessing when the node type, identity, range, or
  /// raw source cannot be verified against [source].
  static NoteMarkdownMermaidModel? tryFromNode({
    required String source,
    required int revision,
    required NoteMarkdownNode node,
  }) {
    if (revision < 0 ||
        node.type != NoteMarkdownNodeType.mermaidBlock ||
        node.stableId.isEmpty ||
        node.range.start < 0 ||
        node.range.end <= node.range.start ||
        node.range.end > source.length) {
      return null;
    }

    final original = source.substring(node.range.start, node.range.end);
    if (node.rawSource.isNotEmpty && node.rawSource != original) return null;

    return NoteMarkdownMermaidModel(
      nodeStableId: node.stableId,
      revision: revision,
      sourceRange: node.range,
      sourceSnapshot: original,
      originalSource: original,
      mermaidSource: node.text,
      language: node.language.trim().toLowerCase(),
    );
  }

  /// Confirms both the revision and the exact source slice before later use.
  bool isCurrent({required String source, required int revision}) {
    if (revision != this.revision ||
        sourceRange.start < 0 ||
        sourceRange.end < sourceRange.start ||
        sourceRange.end > source.length) {
      return false;
    }
    final current = source.substring(sourceRange.start, sourceRange.end);
    return current == sourceSnapshot && current == originalSource;
  }
}
