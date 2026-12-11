import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_page_date_formatter.dart';

void main() {
  group('NotePageDateFormatter', () {
    final now = DateTime(2026, 12, 6);

    test('shows weekday and day only within the current month', () {
      expect(
        NotePageDateFormatter.format(
          updatedAt: DateTime(2026, 12, 6),
          now: now,
          isArabic: true,
        ),
        'الأحد 6',
      );
      expect(
        NotePageDateFormatter.format(
          updatedAt: DateTime(2026, 12, 6),
          now: now,
          isArabic: false,
        ),
        'Sunday 6',
      );
    });

    test('adds month when the edit belongs to another month this year', () {
      expect(
        NotePageDateFormatter.format(
          updatedAt: DateTime(2026, 11, 29),
          now: now,
          isArabic: true,
        ),
        'الأحد 29 نوفمبر',
      );
      expect(
        NotePageDateFormatter.format(
          updatedAt: DateTime(2026, 11, 29),
          now: now,
          isArabic: false,
        ),
        'Sunday 29 November',
      );
    });

    test('adds month and year when the edit belongs to another year', () {
      expect(
        NotePageDateFormatter.format(
          updatedAt: DateTime(2025, 3, 15),
          now: now,
          isArabic: true,
        ),
        'السبت 15 مارس 2025',
      );
      expect(
        NotePageDateFormatter.format(
          updatedAt: DateTime(2025, 3, 15),
          now: now,
          isArabic: false,
        ),
        'Saturday 15 March 2025',
      );
    });
  });
}
