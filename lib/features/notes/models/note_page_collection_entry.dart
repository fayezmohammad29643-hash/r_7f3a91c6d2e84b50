import 'note_page.dart';

/// A page together with the section label needed by global notes views.
class NotePageCollectionEntry {
  const NotePageCollectionEntry({
    required this.page,
    required this.categoryName,
    this.categoryColorValue,
    this.preview = '',
    this.sourceRangeStart,
    this.sourceRangeEnd,
    this.sourceContentVersion,
  });

  final NotePage page;
  final String categoryName;
  final int? categoryColorValue;
  final String preview;

  /// UTF-16 offsets into [page.contentMd] for a body match, when present.
  final int? sourceRangeStart;
  final int? sourceRangeEnd;
  final int? sourceContentVersion;
}

enum NotePageCollection {
  favorites,
  pinned,
  archived,
  trash,
}
