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

    final range = node.range;
    if (range.start < 0 ||
        range.end < range.start ||
        range.end > state.source.length) {
      throw RangeError(
        'The AST node source range is outside the current document.',
      );
    }

    return NoteMarkdownInteractiveElement._(
      revision: state.revision,
      nodeType: node.type,
      nodeStableId: node.stableId,
      sourceRange: range,
      sourceSnapshot: state.source.substring(range.start, range.end),
    );
  }

  final int revision;
  final NoteMarkdownNodeType nodeType;
  final String nodeStableId;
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
