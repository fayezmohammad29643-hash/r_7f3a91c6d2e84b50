import 'package:flutter/material.dart';

/// The supported category icons, declared as compile-time constants so
/// Flutter can safely tree-shake unused Material icon glyphs in release builds.
class NoteCategoryIconRegistry {
  NoteCategoryIconRegistry._();

  static const List<IconData> availableIcons = <IconData>[
    Icons.auto_stories_rounded,
    Icons.menu_book_rounded,
    Icons.lightbulb_outline_rounded,
    Icons.school_outlined,
    Icons.work_outline_rounded,
    Icons.spa_outlined,
    Icons.favorite_border_rounded,
    Icons.folder_open_rounded,
    Icons.edit_note_rounded,
    Icons.travel_explore_rounded,
    Icons.music_note_rounded,
    Icons.bookmark_border_rounded,
  ];

  static IconData resolve(int? codePoint, {bool isJournal = false}) {
    final fallback = isJournal
        ? Icons.auto_stories_rounded
        : Icons.folder_open_rounded;
    final requestedCodePoint = codePoint ?? fallback.codePoint;

    for (final icon in availableIcons) {
      if (icon.codePoint == requestedCodePoint) return icon;
    }

    // Older or unknown code points should never crash category rendering.
    return fallback;
  }
}
