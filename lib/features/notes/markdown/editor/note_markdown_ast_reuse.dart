import '../note_markdown_ast.dart';

/// Reuses unchanged top-level AST blocks after the full parser has produced
/// the new document.
///
/// The full parse remains authoritative. Reuse is accepted only when the
/// mapped source slice and every semantic field (including descendants)
/// match the freshly parsed block. This preserves object identity without
/// allowing stale nodes to mask a parser or reference-resolution change.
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

    final candidates = <String, NoteMarkdownNode>{
      for (final node in newBlocks) _key(node.type, node.range): node,
    };
    final delta = newSource.length - oldSource.length;
    final result = <NoteMarkdownNode>[];

    for (final oldNode in oldBlocks) {
      final isPrefix = oldNode.range.end <= oldReparseRange.start;
      final isSuffix =
          allowSuffixReuse && oldNode.range.start >= oldReparseRange.end;
      if (!isPrefix && !isSuffix) continue;

      final shift = isSuffix ? delta : 0;
      final mappedStart = oldNode.range.start + shift;
      final mappedEnd = oldNode.range.end + shift;
      if (mappedStart < 0 ||
          mappedEnd > newSource.length ||
          mappedEnd < mappedStart) {
        continue;
      }

      final key = _key(
        oldNode.type,
        NoteMarkdownSourceRange(mappedStart, mappedEnd),
      );
      final freshNode = candidates[key];
      if (freshNode == null) continue;
      if (oldSource.substring(oldNode.range.start, oldNode.range.end) !=
          newSource.substring(mappedStart, mappedEnd)) {
        continue;
      }

      final shifted = shift == 0 ? oldNode : _shiftNode(oldNode, shift);
      if (_sameSemantics(shifted, freshNode)) result.add(shifted);
    }

    if (result.isEmpty) return List<NoteMarkdownNode>.unmodifiable(newBlocks);
    final reusedByKey = <String, NoteMarkdownNode>{
      for (final node in result) _key(node.type, node.range): node,
    };
    return List<NoteMarkdownNode>.unmodifiable([
      for (final node in newBlocks)
        reusedByKey[_key(node.type, node.range)] ?? node,
    ]);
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
