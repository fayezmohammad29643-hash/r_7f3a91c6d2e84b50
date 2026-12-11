import 'note_page.dart';

/// A page together with the section label needed by global notes views.
class NotePageCollectionEntry {
  const NotePageCollectionEntry({
    required this.page,
    required this.categoryName,
    this.categoryColorValue,
    this.preview = '',
  });

  final NotePage page;
  final String categoryName;
  final int? categoryColorValue;
  final String preview;
}

enum NotePageCollection {
  favorites,
  pinned,
  archived,
  trash,
}
