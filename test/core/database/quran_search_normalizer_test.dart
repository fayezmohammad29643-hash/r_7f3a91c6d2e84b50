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

    test('trailing space requires a complete word, not a prefix', () {
      expect(
        QuranSearchNormalizer.matchesQuery('الحي ثم الحياة', 'الحي '),
        isTrue,
      );
      expect(
        QuranSearchNormalizer.matchesQuery('الحياة طويلة', 'الحي '),
        isFalse,
      );
      expect(
        QuranSearchNormalizer.matchesQuery('والحي يعيش', 'الحي '),
        isFalse,
      );
      expect(
        QuranSearchNormalizer.matchesQuery('هذا الحي', 'الحي '),
        isTrue,
      );
      expect(
        QuranSearchNormalizer.matchesQuery('الحياة طويلة', 'الحي'),
        isTrue,
      );
    });

    test('Dart matching still ignores Arabic diacritics', () {
      expect(
        QuranSearchNormalizer.matchesQuery(
          'بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ',
          'الرحمن',
        ),
        isTrue,
      );
    });

    test('SQLite requires both word boundaries after a trailing space', () async {
      final database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      try {
        await database.execute(
          'CREATE TABLE ayat (surah INTEGER, ayah INTEGER, page INTEGER, text TEXT)',
        );
        await database.insert('ayat', {
          'surah': 1,
          'ayah': 1,
          'page': 1,
          'text': 'هذا الحي ثم الحياة',
        });
        await database.insert('ayat', {
          'surah': 1,
          'ayah': 2,
          'page': 1,
          'text': 'هذه الحياة طويلة',
        });
        await database.insert('ayat', {
          'surah': 1,
          'ayah': 3,
          'page': 1,
          'text': 'والحي يعيش',
        });

        final expression =
            QuranSearchNormalizer.normalizedSqlExpression('text');
        final wholeWordRows = await database.rawQuery(
          '''
          SELECT ayah FROM ayat
          WHERE instr(' ' || $expression || ' ', ?) > 0
          ORDER BY ayah
          ''',
          [' ' + QuranSearchNormalizer.normalize('الحي ') + ' '],
        );
        expect(wholeWordRows.map((row) => row['ayah']).toList(), [1]);

        final prefixRows = await database.rawQuery(
          '''
          SELECT ayah FROM ayat
          WHERE instr(' ' || $expression || ' ', ?) > 0
          ORDER BY ayah
          ''',
          [QuranSearchNormalizer.normalize('الحي')],
        );
        expect(prefixRows.map((row) => row['ayah']).toList(), [1, 2, 3]);
      } finally {
        await database.close();
      }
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
