/// Input contracts shared by Quran playback entry points and unit tests.
class QuranAudioRequestValidator {
  const QuranAudioRequestValidator._();

  static bool isValidSurahNumber(int surahNumber) =>
      surahNumber >= 1 && surahNumber <= 114;

  static bool isValidAyahNumber(int ayahNumber) => ayahNumber >= 1;

  static bool isValidAyahRequest({
    required int surahNumber,
    required int ayahNumber,
  }) =>
      isValidSurahNumber(surahNumber) && isValidAyahNumber(ayahNumber);

  static bool isValidQueue({
    required int queueLength,
    required int startIndex,
    required bool hasInvalidTarget,
  }) =>
      queueLength > 0 &&
      startIndex >= 0 &&
      startIndex < queueLength &&
      !hasInvalidTarget;

  static bool isValidRange({
    required int surahNumber,
    required int fromAyah,
    required int toAyah,
    required int verseRepeatCount,
    required int rangeRepeatCount,
    required bool isStartOfFullSurah,
  }) =>
      isValidSurahNumber(surahNumber) &&
      isValidAyahNumber(fromAyah) &&
      toAyah >= fromAyah &&
      verseRepeatCount >= 1 &&
      rangeRepeatCount >= 1 &&
      (!isStartOfFullSurah || fromAyah == 1);

  static bool isValidPlaybackRate(double rate) =>
      rate.isFinite && rate >= 0.5 && rate <= 2.0;
}
