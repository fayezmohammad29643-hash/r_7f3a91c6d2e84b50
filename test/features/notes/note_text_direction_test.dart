import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_text_direction.dart';

void main() {
  group('resolveNoteTextDirection', () {
    test('uses the first strong Arabic character after neutral content', () {
      expect(
        resolveNoteTextDirection('  123 — مرحبًا hello'),
        TextDirection.rtl,
      );
    });

    test('ignores Arabic punctuation before the first strong character', () {
      expect(
        resolveNoteTextDirection('، 123 مرحبًا'),
        TextDirection.rtl,
      );
      expect(
        resolveNoteTextDirection('، 123 Hello', fallback: TextDirection.rtl),
        TextDirection.ltr,
      );
    });

    test('uses the first strong Latin character after neutral content', () {
      expect(
        resolveNoteTextDirection('  ١٢٣ — Hello مرحبًا'),
        TextDirection.ltr,
      );
    });

    test('keeps the supplied fallback for text without a strong character', () {
      expect(
        resolveNoteTextDirection('123 😀 !!!', fallback: TextDirection.rtl),
        TextDirection.rtl,
      );
    });

    test('supports an explicit direction override', () {
      expect(
        resolveNoteTextDirection(
          'مرحبا',
          preference: NoteTextDirectionPreference.leftToRight,
        ),
        TextDirection.ltr,
      );
      expect(
        resolveNoteTextDirection(
          'Hello',
          preference: NoteTextDirectionPreference.rightToLeft,
        ),
        TextDirection.rtl,
      );
    });

    test('persists and restores direction preferences', () {
      expect(
        noteTextDirectionPreferenceFromValue('ltr'),
        NoteTextDirectionPreference.leftToRight,
      );
      expect(
        noteTextDirectionPreferenceFromValue('rtl'),
        NoteTextDirectionPreference.rightToLeft,
      );
      expect(
        noteTextDirectionPreferenceFromValue('unknown'),
        NoteTextDirectionPreference.automatic,
      );
      expect(
        noteTextDirectionPreferenceToValue(NoteTextDirectionPreference.automatic),
        'auto',
      );
    });
  });
}
