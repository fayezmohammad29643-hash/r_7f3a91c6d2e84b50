import 'note_markdown_viewport_layout_index.dart';

/// Conservative identity reconciliation between two document revisions.
class NoteMarkdownViewportIdentityReconciliation {
  factory NoteMarkdownViewportIdentityReconciliation.between({
    required NoteMarkdownViewportLayoutIndex previous,
    required NoteMarkdownViewportLayoutIndex current,
  }) {
    if (current.revision <= previous.revision) {
      throw ArgumentError('The current viewport revision must be newer.');
    }
    final preserved = <String>{};
    final invalidated = <String>{};
    final added = <String>{};
    final removed = <String>{};
    final previousById = {
      for (final item in previous.segments) item.stableId: item,
    };
    final currentById = {
      for (final item in current.segments) item.stableId: item,
    };
    for (final item in current.segments) {
      final old = previousById[item.stableId];
      if (old == null) {
        added.add(item.stableId);
      } else if (old.type == item.type && old.fingerprint == item.fingerprint) {
        preserved.add(item.stableId);
      } else {
        invalidated.add(item.stableId);
      }
    }
    for (final item in previous.segments) {
      if (!currentById.containsKey(item.stableId)) removed.add(item.stableId);
    }
    return NoteMarkdownViewportIdentityReconciliation._(
      previous.revision,
      current.revision,
      preserved,
      invalidated,
      added,
      removed,
    );
  }

  NoteMarkdownViewportIdentityReconciliation._(
    this.previousRevision,
    this.currentRevision,
    Set<String> preserved,
    Set<String> invalidated,
    Set<String> added,
    Set<String> removed,
  ) : preservedIds = Set.unmodifiable(preserved),
      invalidatedIds = Set.unmodifiable(invalidated),
      addedIds = Set.unmodifiable(added),
      removedIds = Set.unmodifiable(removed);

  final int previousRevision;
  final int currentRevision;
  final Set<String> preservedIds;
  final Set<String> invalidatedIds;
  final Set<String> addedIds;
  final Set<String> removedIds;
}
