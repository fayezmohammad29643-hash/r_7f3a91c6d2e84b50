import '../../editor/note_markdown_document_controller.dart';
import '../../note_markdown_ast.dart';

/// Immutable, revision-bound description of one AST element.
///
/// [sourceSnapshot] is an exact in-memory precondition, not a persisted ID.
/// It must never be logged or included in diagnostics.
class NoteMarkdownInteractiveElement {
  const NoteMarkdownInteractiveElement._({
    required this.revision,
    required this.nodeType,
    required this.nodeStableId,
    required this.nodeRange,
    required this.sourceRange,
    required this.sourceSnapshot,
  });

  factory NoteMarkdownInteractiveElement.fromCurrentNode({
    required NoteMarkdownDocumentState state,
    required NoteMarkdownNode node,
  }) {
    final matches = <NoteMarkdownNode>[];
    _collectIdentityMatches(state.document.blocks, node, matches);
    if (matches.length != 1) {
      throw StateError(
        'The AST node is not a unique member of the current document.',
      );
    }

    final nodeRange = node.range;
    if (nodeRange.start < 0 ||
        nodeRange.end < nodeRange.start ||
        nodeRange.end > state.source.length) {
      throw RangeError(
        'The AST node source range is outside the current document.',
      );
    }

    var sourceStart = nodeRange.start;
    var sourceEnd = nodeRange.end;
    for (final syntaxRange in node.syntaxRanges) {
      if (syntaxRange.start < 0 ||
          syntaxRange.end < syntaxRange.start ||
          syntaxRange.end > state.source.length) {
        throw RangeError(
          'The AST syntax range is outside the current document.',
        );
      }
      if (syntaxRange.start < sourceStart) sourceStart = syntaxRange.start;
      if (syntaxRange.end > sourceEnd) sourceEnd = syntaxRange.end;
    }
    final sourceRange = NoteMarkdownSourceRange(sourceStart, sourceEnd);

    return NoteMarkdownInteractiveElement._(
      revision: state.revision,
      nodeType: node.type,
      nodeStableId: node.stableId,
      nodeRange: nodeRange,
      sourceRange: sourceRange,
      sourceSnapshot: state.source.substring(sourceStart, sourceEnd),
    );
  }

  final int revision;
  final NoteMarkdownNodeType nodeType;
  final String nodeStableId;

  /// AST semantic range, used to re-resolve the exact node.
  final NoteMarkdownSourceRange nodeRange;

  /// Editing range expanded to include the node's own syntax delimiters.
  final NoteMarkdownSourceRange sourceRange;
  final String sourceSnapshot;

  static void _collectIdentityMatches(
    List<NoteMarkdownNode> nodes,
    NoteMarkdownNode target,
    List<NoteMarkdownNode> matches,
  ) {
    for (final node in nodes) {
      if (identical(node, target)) matches.add(node);
      _collectIdentityMatches(node.children, target, matches);
    }
  }
}
