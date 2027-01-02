import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/quran/models/quran_ayah_range_input.dart';

void main() {
  group('QuranAyahRangeInput', () {
    test('parses Western and Arabic-Indic digits', () {
      expect(QuranAyahRangeInput.tryParse('17'), 17);
      expect(QuranAyahRangeInput.tryParse('١٧'), 17);
      expect(QuranAyahRangeInput.tryParse(' ٢٨٦ '), 286);
    });

    test('returns null for incomplete or invalid numeric input', () {
      expect(QuranAyahRangeInput.tryParse(''), isNull);
      expect(QuranAyahRangeInput.tryParse('abc'), isNull);
    });

    test('normalizes values to the current surah boundaries', () {
      expect(
        QuranAyahRangeInput.normalize(
          '999',
          fallback: 1,
          maximum: 286,
        ),
        286,
      );
      expect(
        QuranAyahRangeInput.normalize(
          '0',
          fallback: 1,
          maximum: 286,
        ),
        1,
      );
      expect(
        QuranAyahRangeInput.normalize(
          '',
          fallback: 24,
          maximum: 286,
        ),
        24,
      );
    });

    test('formats verse numbers using the selected digit set', () {
      expect(
        QuranAyahRangeInput.format(17, isArabicDigits: true),
        '١٧',
      );
      expect(
        QuranAyahRangeInput.format(17, isArabicDigits: false),
        '17',
      );
    });
  });
}
