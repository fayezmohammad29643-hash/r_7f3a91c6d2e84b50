import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:observant/core/database/quran_reading_state.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('QuranReadingPosition', () {
    test('round-trips the complete, versioned position contract', () {
      const position = QuranReadingPosition(
        riwayahId: 'hafs',
        surahNumber: 2,
        ayahNumber: 255,
        pageNumber: 42,
        juzNumber: 3,
        displayMode: 'vertical',
        updatedAt: 123456,
      );

      expect(
        QuranReadingPosition.fromJson(position.toJson())?.toJson(),
        position.toJson(),
      );
    });

    test('rejects unsupported versions and out-of-range coordinates', () {
      expect(
        QuranReadingPosition.fromJson({
          'version': 2,
          'riwayahId': 'hafs',
          'surahNumber': 1,
          'ayahNumber': 1,
          'pageNumber': 1,
          'updatedAt': 1,
        }),
        isNull,
      );
      expect(
        QuranReadingPosition.fromJson({
          'version': 1,
          'riwayahId': 'hafs',
          'surahNumber': 115,
          'ayahNumber': 1,
          'pageNumber': 1,
          'updatedAt': 1,
        }),
        isNull,
      );
    });
  });

  group('QuranReadingStateRepository', () {
    test('migrates legacy position keys without losing the saved ayah', () async {
      SharedPreferences.setMockInitialValues({
        'last_mushaf_surah': 18,
        'last_mushaf_ayah': 10,
        'last_mushaf_page': 295,
        'last_mushaf_riwayah': 'warsh',
      });

      final position =
          await QuranReadingStateRepository.loadReadingPosition(
        fallbackRiwayahId: 'hafs',
      );

      expect(position?.riwayahId, 'warsh');
      expect(position?.surahNumber, 18);
      expect(position?.ayahNumber, 10);
      expect(position?.pageNumber, 295);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('quran_reading_position_v1'), isNotNull);
    });

    test('migrates one marker per surah preferring reading over old types',
        () async {
      SharedPreferences.setMockInitialValues({
        'saved_mushaf_multi_bookmarks': jsonEncode({
          '2_20': ['recitation'],
          '2_30': ['reading'],
          '2_40': ['attachments'],
          '3_5': ['attachments'],
          '4_999': ['reading'],
          '0_1': ['reading'],
          '5_7': ['unknown'],
        }),
      });

      final bookmarks =
          await QuranReadingStateRepository.loadReadingBookmarks(
            riwayahId: 'hafs',
          );

      expect(bookmarks, {2: 30, 3: 5});
      final prefs = await SharedPreferences.getInstance();
      final stored = jsonDecode(
        prefs.getString('quran_reading_bookmarks_v1')!,
      ) as Map<String, dynamic>;
      expect(stored['version'], 2);
      expect(
        stored['riwayahs'],
        {'hafs': {'2': 30, '3': 5}},
      );
      expect(
        jsonDecode(prefs.getString('saved_mushaf_multi_bookmarks')!),
        {'2_30': ['reading'], '3_5': ['reading']},
      );
    });

    test('keeps legacy bookmarks with the last Mushaf riwayah', () async {
      SharedPreferences.setMockInitialValues({
        'last_mushaf_riwayah': 'warsh',
        'saved_mushaf_multi_bookmarks': jsonEncode({
          '2_10': ['reading'],
        }),
      });

      expect(
        await QuranReadingStateRepository.loadReadingBookmarks(
          riwayahId: 'warsh',
        ),
        {2: 10},
      );
      expect(
        await QuranReadingStateRepository.loadReadingBookmarks(
          riwayahId: 'hafs',
        ),
        isEmpty,
      );
    });

    test('sanitizes new bookmark records and serializes writes', () async {
      await QuranReadingStateRepository.saveReadingBookmarks({
        1: 7,
        2: 287,
        115: 1,
        3: 12,
      }, riwayahId: 'hafs');

      expect(
        await QuranReadingStateRepository.loadReadingBookmarks(
          riwayahId: 'hafs',
        ),
        {1: 7, 3: 12},
      );
    });


    test('keeps reading bookmarks isolated by riwayah', () async {
      await QuranReadingStateRepository.saveReadingBookmarks(
        {2: 255},
        riwayahId: 'hafs',
      );
      await QuranReadingStateRepository.saveReadingBookmarks(
        {2: 286},
        riwayahId: 'warsh',
      );

      expect(
        await QuranReadingStateRepository.loadReadingBookmarks(
          riwayahId: 'hafs',
        ),
        {2: 255},
      );
      expect(
        await QuranReadingStateRepository.loadReadingBookmarks(
          riwayahId: 'warsh',
        ),
        {2: 286},
      );
      expect(
        await QuranReadingStateRepository.loadReadingBookmarks(
          riwayahId: 'qaloun',
        ),
        isEmpty,
      );
    });

    test('stores one logical marker per surah and removes it as one unit', () async {
      await QuranReadingStateRepository.saveReadingMarker(
        const QuranReadingMarker(
          markerId: 'surah-2',
          surahNumber: 2,
          originRiwayahId: 'hafs',
          originAyahNumber: 100,
          hafsAyahs: [100],
          mappingToken: 'schema:1',
        ),
      );
      await QuranReadingStateRepository.saveReadingMarker(
        const QuranReadingMarker(
          markerId: 'surah-2',
          surahNumber: 2,
          originRiwayahId: 'warsh',
          originAyahNumber: 101,
          hafsAyahs: [100],
        ),
      );

      final stored = await QuranReadingStateRepository.loadReadingMarkers();
      expect(stored, hasLength(1));
      expect(stored.single.originRiwayahId, 'warsh');
      expect(stored.single.originAyahNumber, 101);
      expect(stored.single.hafsAyahs, [100]);

      await QuranReadingStateRepository.removeReadingMarker(2);
      expect(await QuranReadingStateRepository.loadReadingMarkers(), isEmpty);
    });

    test('migrates version two markers using the last opened riwayah', () async {
      SharedPreferences.setMockInitialValues({
        'last_mushaf_riwayah': 'warsh',
        'quran_reading_bookmarks_v1': jsonEncode({
          'version': 2,
          'riwayahs': {
            'hafs': {'2': 100},
            'warsh': {'2': 101, '3': 5},
          },
        }),
      });

      final markers = await QuranReadingStateRepository.loadReadingMarkers();
      expect(markers.map((m) => [m.surahNumber, m.originRiwayahId, m.originAyahNumber]),
          [[2, 'warsh', 101], [3, 'warsh', 5]]);
      expect(markers.every((m) => m.hafsAyahs.isEmpty), isTrue);
    });

    test('does not allow an older asynchronous position write to overwrite a newer one',
        () async {
      const newer = QuranReadingPosition(
        riwayahId: 'hafs',
        surahNumber: 2,
        ayahNumber: 20,
        pageNumber: 3,
        updatedAt: 200,
      );
      const older = QuranReadingPosition(
        riwayahId: 'hafs',
        surahNumber: 2,
        ayahNumber: 10,
        pageNumber: 2,
        updatedAt: 100,
      );

      await QuranReadingStateRepository.saveReadingPosition(newer);
      await QuranReadingStateRepository.saveReadingPosition(older);
      final restored =
          await QuranReadingStateRepository.loadReadingPosition(
        fallbackRiwayahId: 'hafs',
      );

      expect(restored?.ayahNumber, 20);
      expect(restored?.pageNumber, 3);
    });
  });
}
