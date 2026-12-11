import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_text_direction.dart';

void main() {
  group('resolveNoteTextDirection', () {
    test('resolves English and Arabic paragraphs independently', () {
      expect(resolveNoteTextDirection('Observant is a note editor'), TextDirection.ltr);
      expect(resolveNoteTextDirection('محرر الملاحظات'), TextDirection.rtl);
    });

    test('uses the first strong script for mixed-language paragraphs', () {
      expect(
        resolveNoteTextDirection('المعرفة Knowledge'),
        TextDirection.rtl,
      );
      expect(
        resolveNoteTextDirection('Knowledge المعرفة'),
        TextDirection.ltr,
      );
    });

    test('ignores digits and punctuation before the first strong character', () {
      expect(resolveNoteTextDirection('123 — Knowledge'), TextDirection.ltr);
      expect(resolveNoteTextDirection('123 — معرفة'), TextDirection.rtl);
    });

    test('uses the supplied fallback for neutral-only content', () {
      expect(
        resolveNoteTextDirection('123 + 456', fallback: TextDirection.rtl),
        TextDirection.rtl,
      );
    });

    test('honors explicit direction preferences', () {
      expect(
        resolveNoteTextDirection(
          'محتوى عربي',
          preference: NoteTextDirectionPreference.leftToRight,
        ),
        TextDirection.ltr,
      );
      expect(
        resolveNoteTextDirection(
          'English content',
          preference: NoteTextDirectionPreference.rightToLeft,
        ),
        TextDirection.rtl,
      );
    });
  });
}
