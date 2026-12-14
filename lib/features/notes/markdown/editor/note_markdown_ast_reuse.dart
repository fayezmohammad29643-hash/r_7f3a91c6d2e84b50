import '../note_markdown_ast.dart';

/// Reconciles unchanged AST nodes at every depth after parsing the new source.
///
/// The fresh parse remains authoritative. A previous node is reused only when
/// its complete mapped source span and every semantic/identity field match
/// the fresh node. Nodes intersecting an edit are never reused, but their
/// unchanged descendants are still considered independently.
class NoteMarkdownAstReuse {
  const NoteMarkdownAstReuse._();

  static List<NoteMarkdownNode> reuseBlocks({
    required String oldSource,
    required String newSource,
    required List<NoteMarkdownNode> oldBlocks,
    required List<NoteMarkdownNode> newBlocks,
    required NoteMarkdownSourceRange editRange,
    required int insertedLength,
    required NoteMarkdownSourceRange oldReparseRange,
    required bool allowSuffixReuse,
  }) {
    final newEditEnd = editRange.start + insertedLength;
    final editIsConsistent =
        editRange.start >= 0 &&
        editRange.end >= editRange.start &&
        editRange.end <= oldSource.length &&
        insertedLength >= 0 &&
        newEditEnd <= newSource.length &&
        oldSource.length - editRange.length + insertedLength ==
            newSource.length &&
        oldSource.substring(0, editRange.start) ==
            newSource.substring(0, editRange.start) &&
        oldSource.substring(editRange.end) == newSource.substring(newEditEnd);
    if (!editIsConsistent) {
      return List<NoteMarkdownNode>.unmodifiable(newBlocks);
    }

    final delta = newSource.length - oldSource.length;
    final candidates = <String, NoteMarkdownNode>{};

    void indexOldNodes(List<NoteMarkdownNode> nodes) {
      for (final node in nodes) {
        final isPrefix = node.range.end <= editRange.start;
        final isSuffix = allowSuffixReuse &&
            node.range.start >= editRange.end &&
            node.range.start >= oldReparseRange.end;
        if (isPrefix || isSuffix) {
          final shift = isSuffix ? delta : 0;
          final mapped = NoteMarkdownSourceRange(
            node.range.start + shift,
            node.range.end + shift,
          );
          if (mapped.start >= 0 &&
              mapped.end <= newSource.length &&
              oldSource.substring(node.range.start, node.range.end) ==
                  newSource.substring(mapped.start, mapped.end)) {
            candidates.putIfAbsent(_key(node.type, mapped), () => node);
          }
        }
        // Index descendants independently: a parent may intersect the edit
        // while a child before or after the edit remains wholly unchanged.
        indexOldNodes(node.children);
      }
    }

    indexOldNodes(oldBlocks);

    NoteMarkdownNode reconcile(NoteMarkdownNode freshNode) {
      final reconciledChildren = freshNode.children
          .map(reconcile)
          .toList(growable: false);
      final fresh = identicalChildren(
        freshNode,
        reconciledChildren,
      );

      final oldNode = candidates[_key(fresh.type, fresh.range)];
      if (oldNode == null) {
        return fresh;
      }

      final shift = fresh.range.start - oldNode.range.start;
      final mappedOld = shift == 0 ? oldNode : _shiftNode(oldNode, shift);
      if (!_sameSemantics(mappedOld, fresh)) {
        return fresh;
      }

      // Reuse object identity only when parent identity and all descendants
      // already agree. Otherwise keep the fresh wrapper and retain any
      // independently reusable descendants beneath it.
      return shift == 0 ? oldNode : mappedOld;
    }

    return List<NoteMarkdownNode>.unmodifiable(
      newBlocks.map(reconcile),
    );
  }

  static NoteMarkdownNode identicalChildren(
    NoteMarkdownNode node,
    List<NoteMarkdownNode> children,
  ) {
    if (node.children.length == children.length) {
      var unchanged = true;
      for (var index = 0; index < children.length; index++) {
        if (!identical(node.children[index], children[index])) {
          unchanged = false;
          break;
        }
      }
      if (unchanged) return node;
    }
    return node.copyWith(children: children);
  }

  static String _key(
    NoteMarkdownNodeType type,
    NoteMarkdownSourceRange range,
  ) => '${type.name}:${range.start}:${range.end}';

  static NoteMarkdownNode _shiftNode(NoteMarkdownNode node, int delta) {
    NoteMarkdownSourceRange shiftRange(NoteMarkdownSourceRange range) =>
        NoteMarkdownSourceRange(range.start + delta, range.end + delta);

    return node.copyWith(
      range: shiftRange(node.range),
      anchorRange: node.anchorRange == null
          ? null
          : shiftRange(node.anchorRange!),
      syntaxRanges: node.syntaxRanges.map(shiftRange).toList(growable: false),
      children: node.children
          .map((child) => _shiftNode(child, delta))
          .toList(growable: false),
    );
  }

  static bool _sameSemantics(NoteMarkdownNode a, NoteMarkdownNode b) {
    if (a.type != b.type ||
        a.range != b.range ||
        a.rawSource != b.rawSource ||
        a.text != b.text ||
        a.label != b.label ||
        a.destination != b.destination ||
        a.language != b.language ||
        a.referenceId != b.referenceId ||
        a.anchorId != b.anchorId ||
        a.anchorRange != b.anchorRange ||
        a.calloutType != b.calloutType ||
        a.title != b.title ||
        a.ordered != b.ordered ||
        a.checked != b.checked ||
        a.level != b.level ||
        a.startNumber != b.startNumber ||
        a.isCollapsible != b.isCollapsible ||
        a.initiallyExpanded != b.initiallyExpanded ||
        a.alignment != b.alignment ||
        a.stableId != b.stableId ||
        a.parentStableId != b.parentStableId ||
        a.attributes.length != b.attributes.length ||
        a.syntaxRanges.length != b.syntaxRanges.length ||
        a.children.length != b.children.length) {
      return false;
    }

    for (final entry in a.attributes.entries) {
      if (b.attributes[entry.key] != entry.value) return false;
    }
    for (var index = 0; index < a.syntaxRanges.length; index++) {
      if (a.syntaxRanges[index] != b.syntaxRanges[index]) return false;
    }
    for (var index = 0; index < a.children.length; index++) {
      if (!_sameSemantics(a.children[index], b.children[index])) return false;
    }
    return true;
  }
}
