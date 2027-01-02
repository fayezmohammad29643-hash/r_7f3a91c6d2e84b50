import 'package:flutter_test/flutter_test.dart';
import 'package:observant/core/services/quran_audio_request_validator.dart';

void main() {
  group('QuranAudioRequestValidator', () {
    test('accepts only valid surah and ayah identifiers', () {
      expect(QuranAudioRequestValidator.isValidSurahNumber(1), isTrue);
      expect(QuranAudioRequestValidator.isValidSurahNumber(114), isTrue);
      expect(QuranAudioRequestValidator.isValidSurahNumber(0), isFalse);
      expect(QuranAudioRequestValidator.isValidSurahNumber(115), isFalse);
      expect(QuranAudioRequestValidator.isValidAyahNumber(1), isTrue);
      expect(QuranAudioRequestValidator.isValidAyahNumber(0), isFalse);
    });

    test('rejects empty queues, invalid indices and invalid targets', () {
      expect(
        QuranAudioRequestValidator.isValidQueue(
          queueLength: 2,
          startIndex: 0,
          hasInvalidTarget: false,
        ),
        isTrue,
      );
      for (final index in [-1, 2]) {
        expect(
          QuranAudioRequestValidator.isValidQueue(
            queueLength: 2,
            startIndex: index,
            hasInvalidTarget: false,
          ),
          isFalse,
        );
      }
      expect(
        QuranAudioRequestValidator.isValidQueue(
          queueLength: 0,
          startIndex: 0,
          hasInvalidTarget: false,
        ),
        isFalse,
      );
      expect(
        QuranAudioRequestValidator.isValidQueue(
          queueLength: 2,
          startIndex: 0,
          hasInvalidTarget: true,
        ),
        isFalse,
      );
    });

    test('validates ranges and full-surah start semantics', () {
      final valid = {
        'surahNumber': 2,
        'fromAyah': 3,
        'toAyah': 8,
        'verseRepeatCount': 1,
        'rangeRepeatCount': 2,
        'isStartOfFullSurah': false,
      };
      expect(
        QuranAudioRequestValidator.isValidRange(
          surahNumber: 2,
          fromAyah: 3,
          toAyah: 8,
          verseRepeatCount: 1,
          rangeRepeatCount: 2,
          isStartOfFullSurah: false,
        ),
        isTrue,
      );
      expect(
        QuranAudioRequestValidator.isValidRange(
          surahNumber: 2,
          fromAyah: 3,
          toAyah: 8,
          verseRepeatCount: 1,
          rangeRepeatCount: 2,
          isStartOfFullSurah: true,
        ),
        isFalse,
      );
      expect(
        QuranAudioRequestValidator.isValidRange(
          surahNumber: 2,
          fromAyah: 9,
          toAyah: 8,
          verseRepeatCount: 1,
          rangeRepeatCount: 1,
          isStartOfFullSurah: false,
        ),
        isFalse,
      );
      expect(
        QuranAudioRequestValidator.isValidRange(
          surahNumber: 115,
          fromAyah: 1,
          toAyah: 2,
          verseRepeatCount: 1,
          rangeRepeatCount: 1,
          isStartOfFullSurah: false,
        ),
        isFalse,
      );
      expect(valid['toAyah'], 8);
    });

    test('accepts only finite playback rates from 0.5 through 2.0', () {
      for (final rate in [0.5, 1.0, 1.25, 2.0]) {
        expect(QuranAudioRequestValidator.isValidPlaybackRate(rate), isTrue);
      }
      for (final rate in [0.0, 0.49, 2.01, double.nan, double.infinity]) {
        expect(QuranAudioRequestValidator.isValidPlaybackRate(rate), isFalse);
      }
    });
  });
}
