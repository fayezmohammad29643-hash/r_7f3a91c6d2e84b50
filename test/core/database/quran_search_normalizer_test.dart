import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:observant/core/database/quran_search_normalizer.dart';

void main() {
  setUpAll(sqfliteFfiInit);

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

    test('matches Arabic search text in SQLite without LIKE escaping', () async {
      final database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      try {
        await database.execute(
          'CREATE TABLE ayat (surah INTEGER, ayah INTEGER, page INTEGER, text TEXT)',
        );
        await database.insert('ayat', {
          'surah': 1,
          'ayah': 1,
          'page': 1,
          'text': 'بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ',
        });

        final expression =
            QuranSearchNormalizer.normalizedSqlExpression('text');
        final rows = await database.rawQuery(
          '''
          SELECT surah, ayah, page, text
          FROM ayat
          WHERE instr($expression, ?) > 0
          ORDER BY surah ASC, ayah ASC
          LIMIT 80
          ''',
          [QuranSearchNormalizer.normalize('الرحمن')],
        );
        expect(rows, hasLength(1));
        expect(rows.single['surah'], 1);
      } finally {
        await database.close();
      }
    });

    test('Dart fallback performs the same diacritic-insensitive match', () {
      expect(
        QuranSearchNormalizer.normalize(
          'بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ',
        ).contains(QuranSearchNormalizer.normalize('الرحمن')),
        isTrue,
      );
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
