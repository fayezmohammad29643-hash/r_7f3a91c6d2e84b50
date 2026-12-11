import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/widgets/note_category_icon_registry.dart';

void main() {
  group('NoteCategoryIconRegistry', () {
    test('resolves each supported stored icon code point', () {
      for (final icon in NoteCategoryIconRegistry.availableIcons) {
        expect(
          NoteCategoryIconRegistry.resolve(icon.codePoint).codePoint,
          icon.codePoint,
        );
      }
    });

    test('uses the journal icon when the stored code point is unknown', () {
      expect(
        NoteCategoryIconRegistry.resolve(-1, isJournal: true).codePoint,
        Icons.auto_stories_rounded.codePoint,
      );
    });

    test('uses the folder icon when a non-journal code point is unknown', () {
      expect(
        NoteCategoryIconRegistry.resolve(-1).codePoint,
        Icons.folder_open_rounded.codePoint,
      );
    });
  });
}
