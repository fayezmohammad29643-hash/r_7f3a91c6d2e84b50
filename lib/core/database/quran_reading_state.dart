import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Canonical, versioned position of the reader in the active Quran edition.
class QuranReadingPosition {
  final String riwayahId;
  final int surahNumber;
  final int ayahNumber;
  final int pageNumber;
  final int? juzNumber;
  final String? displayMode;
  final int updatedAt;

  const QuranReadingPosition({
    required this.riwayahId,
    required this.surahNumber,
    required this.ayahNumber,
    required this.pageNumber,
    this.juzNumber,
    this.displayMode,
    required this.updatedAt,
  });

  Map<String, Object?> toJson() => {
        'version': 1,
        'riwayahId': riwayahId,
        'surahNumber': surahNumber,
        'ayahNumber': ayahNumber,
        'pageNumber': pageNumber,
        'juzNumber': juzNumber,
        'displayMode': displayMode,
        'updatedAt': updatedAt,
      };

  static QuranReadingPosition? fromJson(Object? value) {
    if (value is! Map) return null;
    final riwayahId = value['riwayahId'];
    final surah = value['surahNumber'];
    final ayah = value['ayahNumber'];
    final page = value['pageNumber'];
    final juz = value['juzNumber'];
    final updatedAt = value['updatedAt'];
    final displayMode = value['displayMode'];

    if (value['version'] != 1 ||
        riwayahId is! String || riwayahId.trim().isEmpty ||
        surah is! num || ayah is! num || page is! num ||
        updatedAt is! num || updatedAt.toInt() <= 0) {
      return null;
    }

    final surahNumber = surah.toInt();
    final ayahNumber = ayah.toInt();
    final pageNumber = page.toInt();
    final juzNumber = juz is num ? juz.toInt() : null;
    if (surahNumber < 1 || surahNumber > 114 ||
        ayahNumber < 1 || ayahNumber > 286 ||
        pageNumber < 1 || pageNumber > 604 ||
        (juzNumber != null && (juzNumber < 1 || juzNumber > 30))) {
      return null;
    }
    if (displayMode != null &&
        displayMode is! String) {
      return null;
    }

    return QuranReadingPosition(
      riwayahId: riwayahId,
      surahNumber: surahNumber,
      ayahNumber: ayahNumber,
      pageNumber: pageNumber,
      juzNumber: juzNumber,
      displayMode: displayMode as String?,
      updatedAt: updatedAt.toInt(),
    );
  }
}

/// Shared persistence contract for the reader position and one reading marker
/// per surah. Legacy keys remain mirrored for safe downgrade compatibility.
class QuranReadingStateRepository {
  QuranReadingStateRepository._();

  static const String readingPositionKey = 'quran_reading_position_v1';
  static const String readingBookmarksKey = 'quran_reading_bookmarks_v1';
  static const String legacyBookmarksKey = 'saved_mushaf_multi_bookmarks';

  static Future<void> _writeQueue = Future<void>.value();

  static Future<void> _enqueue(Future<void> Function() operation) {
    final completer = Completer<void>();
    _writeQueue = _writeQueue.catchError((_) {}).then((_) async {
      try {
        await operation();
        completer.complete();
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  static Future<void> saveReadingPosition(
    QuranReadingPosition position,
  ) {
    return _enqueue(() async {
      final prefs = await SharedPreferences.getInstance();
      final existingJson = prefs.getString(readingPositionKey);
      if (existingJson != null) {
        try {
          final existing = QuranReadingPosition.fromJson(
            jsonDecode(existingJson),
          );
          if (existing != null && existing.updatedAt > position.updatedAt) {
            return;
          }
        } catch (_) {
          // A malformed current value must not block a valid replacement.
        }
      }

      await prefs.setString(
        readingPositionKey,
        jsonEncode(position.toJson()),
      );
      await prefs.setString('last_active_screen', 'mushaf');
      await prefs.setInt('last_mushaf_surah', position.surahNumber);
      await prefs.setInt('last_mushaf_ayah', position.ayahNumber);
      await prefs.setInt('last_mushaf_page', position.pageNumber);
      await prefs.setString('last_mushaf_riwayah', position.riwayahId);
    });
  }

  /// Loads the canonical record, migrating the legacy scalar keys once when
  /// necessary. The caller must validate the position against the active DB.
  static Future<QuranReadingPosition?> loadReadingPosition({
    required String fallbackRiwayahId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final savedJson = prefs.getString(readingPositionKey);
    if (savedJson != null && savedJson.isNotEmpty) {
      try {
        final saved = QuranReadingPosition.fromJson(jsonDecode(savedJson));
        if (saved != null) return saved;
      } catch (_) {
        // Fall through to the legacy record; do not destroy either value.
      }
    }

    final surah = prefs.getInt('last_mushaf_surah') ?? 1;
    final page = prefs.getInt('last_mushaf_page') ?? 1;
    final ayah = prefs.getInt('last_mushaf_ayah') ?? 1;
    final riwayah = prefs.getString('last_mushaf_riwayah') ??
        fallbackRiwayahId;
    if (surah < 1 || surah > 114 ||
        page < 1 || page > 604 ||
        ayah < 1 || ayah > 286 ||
        riwayah.trim().isEmpty) {
      return null;
    }

    final migrated = QuranReadingPosition(
      riwayahId: riwayah,
      surahNumber: surah,
      ayahNumber: ayah,
      pageNumber: page,
      updatedAt: DateTime.now().microsecondsSinceEpoch,
    );
    await saveReadingPosition(migrated);
    return migrated;
  }

  /// Returns a sanitized map of surah number to ayah number.
  ///
  /// Migration preference for legacy multi-type marks is reading first,
  /// then recitation, then attachments. This preserves the user's explicit
  /// reading marker when multiple old marker categories occupied one surah.
  static Future<Map<int, int>> loadReadingBookmarks() async {
    final prefs = await SharedPreferences.getInstance();
    final currentJson = prefs.getString(readingBookmarksKey);
    if (currentJson != null && currentJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(currentJson);
        if (decoded is Map && decoded['version'] == 1 &&
            decoded['bookmarks'] is Map) {
          return _sanitizeBookmarkMap(decoded['bookmarks'] as Map);
        }
      } catch (_) {
        // Fall back to the legacy data without overwriting it on parse failure.
      }
    }

    final legacyJson = prefs.getString(legacyBookmarksKey);
    if (legacyJson == null || legacyJson.isEmpty) return <int, int>{};

    try {
      final decoded = jsonDecode(legacyJson);
      if (decoded is! Map) return <int, int>{};
      final migrated = <int, int>{};
      final entries = decoded.entries.toList()
        ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
      for (final entry in entries) {
        final parts = entry.key.toString().split('_');
        if (parts.length != 2 || entry.value is! List) continue;
        final surah = int.tryParse(parts[0]);
        final ayah = int.tryParse(parts[1]);
        if (surah == null || ayah == null ||
            surah < 1 || surah > 114 || ayah < 1 || ayah > 286) {
          continue;
        }
        final types = (entry.value as List).whereType<String>().toSet();
        final candidateRank = _legacyBookmarkRank(types);
        if (candidateRank == 0) continue;
        final existingAyah = migrated[surah];
        final existingTypes = existingAyah == null
            ? <String>{}
            : ((decoded['${surah}_${existingAyah}'] as List?)
                    ?.whereType<String>()
                    .toSet() ??
                <String>{});
        if (candidateRank > _legacyBookmarkRank(existingTypes)) {
          migrated[surah] = ayah;
        }
      }
      await saveReadingBookmarks(migrated);
      return migrated;
    } catch (_) {
      return <int, int>{};
    }
  }

  static int _legacyBookmarkRank(Set<String> types) {
    if (types.contains('reading')) return 3;
    if (types.contains('recitation')) return 2;
    if (types.contains('attachments')) return 1;
    return 0;
  }

  static Map<int, int> _sanitizeBookmarkMap(Map source) {
    final result = <int, int>{};
    for (final entry in source.entries) {
      final surah = int.tryParse(entry.key.toString());
      final value = entry.value;
      if (surah == null || value is! num) continue;
      final ayah = value.toInt();
      if (surah >= 1 && surah <= 114 && ayah >= 1 && ayah <= 286) {
        result[surah] = ayah;
      }
    }
    return result;
  }

  static Future<void> saveReadingBookmarks(Map<int, int> bookmarks) {
    final sanitized = _sanitizeBookmarkMap(bookmarks);
    return _enqueue(() async {
      final prefs = await SharedPreferences.getInstance();
      final sortedSurahs = sanitized.keys.toList()..sort();
      final serialized = <String, int>{
        for (final surah in sortedSurahs) surah.toString(): sanitized[surah]!,
      };
      final legacy = <String, List<String>>{
        for (final surah in sortedSurahs)
          '${surah}_${sanitized[surah]}': <String>['reading'],
      };
      await prefs.setString(
        readingBookmarksKey,
        jsonEncode({'version': 1, 'bookmarks': serialized}),
      );
      await prefs.setString(legacyBookmarksKey, jsonEncode(legacy));
    });
  }
}
