import '../note_markdown_ast.dart';
import 'note_markdown_viewport_layout_index.dart';

/// Describes who owns a source interval in the safe 5.1.B composition
/// prototype. This is a planning model, not a Widget renderer.
enum NoteMarkdownViewportCompositionKind {
  /// Source remains editable in the single document-wide TextField.
  textField,

  /// A block-level interactive editor is eligible for a future viewport slot.
  interactiveBlock,
}

class NoteMarkdownViewportCompositionEntry {
  const NoteMarkdownViewportCompositionEntry({
    required this.kind,
    required this.sourceRange,
    required this.revision,
    this.stableId,
    this.nodeType,
  });

  final NoteMarkdownViewportCompositionKind kind;
  final NoteMarkdownSourceRange sourceRange;
  final int revision;
  final String? stableId;
  final NoteMarkdownNodeType? nodeType;

  bool get isInteractive =>
      kind == NoteMarkdownViewportCompositionKind.interactiveBlock;
}

/// Source-ordered ownership plan for a unified Markdown editing surface.
///
/// The complete source remains owned by one TextField. Interactive entries are
/// metadata for a later renderer; this prototype deliberately does not detach,
/// replace, or virtualize any part of that TextField's text.
class NoteMarkdownViewportCompositionPlan {
  factory NoteMarkdownViewportCompositionPlan.fromDocument({
    required NoteMarkdownDocument document,
    required int revision,
    required NoteMarkdownViewportLayoutIndex layoutIndex,
  }) {
    if (layoutIndex.revision != revision ||
        layoutIndex.sourceLength != document.source.length) {
      throw StateError(
        'Composition plan and viewport index must describe the same revision '
        'and source length.',
      );
    }

    final nodesById = <String, NoteMarkdownNode>{};
    for (final node in document.blocks) {
      if (node.stableId.isEmpty || nodesById.containsKey(node.stableId)) {
        throw StateError(
          'Top-level AST nodes must have unique, non-empty stable IDs.',
        );
      }
      nodesById[node.stableId] = node;
    }

    final entries = <NoteMarkdownViewportCompositionEntry>[];
    var sourceCursor = 0;

    void addTextRange(int start, int end, {String? stableId}) {
      if (end <= start) return;
      entries.add(
        NoteMarkdownViewportCompositionEntry(
          kind: NoteMarkdownViewportCompositionKind.textField,
          sourceRange: NoteMarkdownSourceRange(start, end),
          revision: revision,
          stableId: stableId,
        ),
      );
    }

    for (final segment in layoutIndex.segments) {
      if (segment.revision != revision) {
        throw StateError('Viewport segment belongs to a stale revision.');
      }
      final node = nodesById[segment.stableId];
      if (node == null || node.range != segment.sourceRange) {
        throw StateError(
          'Viewport segment no longer matches its top-level AST node.',
        );
      }
      if (segment.sourceRange.start < sourceCursor ||
          segment.sourceRange.end > document.source.length) {
        throw StateError('Composition source ranges are not monotonic.');
      }

      // Blank lines and other parser gaps remain editable source, not dropped
      // layout whitespace. They are explicitly owned by the unified TextField.
      addTextRange(sourceCursor, segment.sourceRange.start);
      final interactive = _isInteractiveBlock(node.type);
      entries.add(
        NoteMarkdownViewportCompositionEntry(
          kind: interactive
              ? NoteMarkdownViewportCompositionKind.interactiveBlock
              : NoteMarkdownViewportCompositionKind.textField,
          sourceRange: segment.sourceRange,
          revision: revision,
          stableId: segment.stableId,
          nodeType: node.type,
        ),
      );
      sourceCursor = segment.sourceRange.end;
    }

    addTextRange(sourceCursor, document.source.length);

    // Fail closed: every UTF-16 code unit must have exactly one owner.
    var expectedStart = 0;
    for (final entry in entries) {
      if (entry.revision != revision ||
          entry.sourceRange.start != expectedStart ||
          entry.sourceRange.end <= entry.sourceRange.start) {
        throw StateError(
          'Composition plan contains a gap, overlap, or stale entry.',
        );
      }
      expectedStart = entry.sourceRange.end;
    }
    if (expectedStart != document.source.length) {
      throw StateError('Composition plan does not cover the complete source.');
    }

    return NoteMarkdownViewportCompositionPlan._(
      document.source,
      revision,
      entries,
    );
  }

  NoteMarkdownViewportCompositionPlan._(
    this.source,
    this.revision,
    List<NoteMarkdownViewportCompositionEntry> entries,
  ) : entries = List.unmodifiable(entries);

  /// Canonical complete Markdown source; never sliced for the TextField.
  final String source;
  final int revision;
  final List<NoteMarkdownViewportCompositionEntry> entries;

  List<NoteMarkdownViewportCompositionEntry> get interactiveEntries =>
      List.unmodifiable(entries.where((entry) => entry.isInteractive));

  List<NoteMarkdownViewportCompositionEntry> get textFieldEntries =>
      List.unmodifiable(entries.where((entry) => !entry.isInteractive));

  /// Reconstructs the exact source to make source loss/duplication testable.
  String get reconstructedSource => entries
      .map(
        (entry) =>
            source.substring(entry.sourceRange.start, entry.sourceRange.end),
      )
      .join();

  static bool _isInteractiveBlock(NoteMarkdownNodeType type) => switch (type) {
    NoteMarkdownNodeType.callout ||
    NoteMarkdownNodeType.table ||
    NoteMarkdownNodeType.mathBlock ||
    NoteMarkdownNodeType.mermaidBlock ||
    NoteMarkdownNodeType.codeBlock => true,
    _ => false,
  };
}
