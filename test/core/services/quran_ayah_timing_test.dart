import 'package:flutter_test/flutter_test.dart';
import 'package:observant/core/services/quran_ayah_timing.dart';

void main() {
  group('QuranAyahTiming.parse', () {
    test('accepts valid ayah timing entries including the basmalah entry', () {
      final timings = QuranAyahTiming.parse([
        {'ayah': 0, 'start_time': 0, 'end_time': 900},
        {'ayah': 1, 'start_time': 900, 'end_time': 2100},
      ]);

      expect(timings, hasLength(2));
      expect(timings.first.ayah, 0);
      expect(timings.last.endTimeMs, 2100);
    });

    test('sorts valid entries by their actual audio position', () {
      final timings = QuranAyahTiming.parse([
        {'ayah': 2, 'start_time': 1000, 'end_time': 1800},
        {'ayah': 1, 'start_time': 0, 'end_time': 1000},
      ]);

      expect(timings.map((item) => item.ayah), [1, 2]);
    });

    test('rejects malformed intervals instead of coercing them to zero', () {
      final timings = QuranAyahTiming.parse([
        {'ayah': 1, 'start_time': 800, 'end_time': 700},
      ]);

      expect(timings, isEmpty);
    });

    test('rejects duplicate ayah identifiers and overlapping intervals', () {
      expect(
        QuranAyahTiming.parse([
          {'ayah': 1, 'start_time': 0, 'end_time': 1000},
          {'ayah': 1, 'start_time': 1000, 'end_time': 2000},
        ]),
        isEmpty,
      );
      expect(
        QuranAyahTiming.parse([
          {'ayah': 1, 'start_time': 0, 'end_time': 1100},
          {'ayah': 2, 'start_time': 1000, 'end_time': 2000},
        ]),
        isEmpty,
      );
    });
  });

  group('QuranAyahTiming.coversAyahRange', () {
    test('requires every ayah while allowing gaps on the audio timeline', () {
      final timings = QuranAyahTiming.parse([
        {'ayah': 1, 'start_time': 0, 'end_time': 400},
        {'ayah': 2, 'start_time': 600, 'end_time': 1000},
        {'ayah': 3, 'start_time': 1200, 'end_time': 1600},
      ]);
      expect(QuranAyahTiming.coversAyahRange(
        timings: timings, surah: 2, fromAyah: 1, toAyah: 3,
        readId: 5, expectedAyahCount: 3,
      ), isTrue);
    });

    test('rejects missing middle ayahs and requests beyond the known count', () {
      final timings = QuranAyahTiming.parse([
        {'ayah': 1, 'start_time': 0, 'end_time': 400},
        {'ayah': 3, 'start_time': 600, 'end_time': 1000},
      ]);
      expect(QuranAyahTiming.coversAyahRange(
        timings: timings, surah: 2, fromAyah: 1, toAyah: 3, readId: 5,
      ), isFalse);
      expect(QuranAyahTiming.coversAyahRange(
        timings: timings, surah: 2, fromAyah: 1, toAyah: 3,
        readId: 5, expectedAyahCount: 2,
      ), isFalse);
    });

    test('preserves the read 118 Al-Fatihah index mapping', () {
      final timings = QuranAyahTiming.parse([
        {'ayah': 0, 'start_time': 0, 'end_time': 400},
        {'ayah': 1, 'start_time': 400, 'end_time': 800},
        {'ayah': 2, 'start_time': 800, 'end_time': 1200},
      ]);
      expect(QuranAyahTiming.coversAyahRange(
        timings: timings, surah: 1, fromAyah: 1, toAyah: 3,
        readId: 118, expectedAyahCount: 7,
      ), isTrue);
    });
  });

  group('QuranAyahTiming.findForAyah', () {
    final timings = QuranAyahTiming.parse([
      {'ayah': 0, 'start_time': 0, 'end_time': 500},
      {'ayah': 1, 'start_time': 500, 'end_time': 1000},
      {'ayah': 2, 'start_time': 1000, 'end_time': 1500},
    ]);

    test('does not fall back to the first timing when an ayah is missing', () {
      expect(
        QuranAyahTiming.findForAyah(
          timings: timings,
          surah: 2,
          ayah: 99,
          readId: 5,
        ),
        isNull,
      );
    });

    test('maps read 118 Al-Fatihah timing indices to mushaf ayahs', () {
      expect(
        QuranAyahTiming.findForAyah(
          timings: timings,
          surah: 1,
          ayah: 1,
          readId: 118,
        )?.ayah,
        0,
      );
      expect(
        QuranAyahTiming.findForAyah(
          timings: timings,
          surah: 1,
          ayah: 3,
          readId: 118,
        )?.ayah,
        2,
      );
    });

    test('maps active timing entries back to Al-Fatihah mushaf ayahs', () {
      expect(
        QuranAyahTiming.mushafAyahAt(
          timings: timings,
          positionMs: 100,
          surah: 1,
          readId: 118,
        ),
        1,
      );
      expect(
        QuranAyahTiming.mushafAyahAt(
          timings: timings,
          positionMs: 750,
          surah: 1,
          readId: 118,
        ),
        2,
      );
    });
  });
}
