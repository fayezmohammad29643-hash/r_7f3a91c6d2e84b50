import 'package:flutter_test/flutter_test.dart';
import 'package:observant/core/database/quran_search_normalizer.dart';

void main() {
  group('QuranSearchNormalizer', () {
    test('removes tashkeel and Quranic annotation marks', () {
      expect(QuranSearchNormalizer.normalize('الرَّحْمَٰن'), 'الرحمن');
      expect(QuranSearchNormalizer.normalize('هُدًى ۚ'), 'هدي');
    });

    test('normalizes alef variants and alef maqsura', () {
      expect(QuranSearchNormalizer.normalize('إِيمَان'), 'ايمان');
      expect(QuranSearchNormalizer.normalize('موسَى'), 'موسي');
    });

    test('preserves semantically distinct taa marbuta', () {
      expect(QuranSearchNormalizer.normalize('رحمة'), 'رحمة');
      expect(QuranSearchNormalizer.normalize('رحمه'), 'رحمه');
    });

    test('collapses whitespace and removes mushaf brackets', () {
      expect(QuranSearchNormalizer.normalize('  ﴿نُورٌ﴾   الله '), 'نور الله');
    });

    test('escapes SQL LIKE metacharacters', () {
      expect(QuranSearchNormalizer.toLikePattern(r'a%_\\b'), r'%a\%\_\\\\b%');
    });

    test('builds a SQL expression for the same normalization rules', () {
      final expression =
          QuranSearchNormalizer.normalizedSqlExpression('text');
      expect(expression, contains("replace("));
      expect(expression, contains("'ٱ', 'ا'"));
      expect(expression, contains("'ى', 'ي'"));
      expect(expression, isNot(contains("'ة', 'ه'")));
    });
  });
}
