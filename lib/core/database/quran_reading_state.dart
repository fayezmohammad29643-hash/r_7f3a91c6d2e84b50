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


class QuranReadingMarker {
  const QuranReadingMarker({required this.markerId,required this.surahNumber,required this.originRiwayahId,required this.originAyahNumber,required this.hafsAyahs,this.mappingToken});
  final String markerId; final int surahNumber; final String originRiwayahId; final int originAyahNumber; final List<int> hafsAyahs; final String? mappingToken;
  Map<String,Object?> toJson()=>{'markerId':markerId,'surahNumber':surahNumber,'originRiwayahId':originRiwayahId,'originAyahNumber':originAyahNumber,'hafsAyahs':hafsAyahs,'mappingToken':mappingToken};
  static QuranReadingMarker? fromJson(Object? value) {
    if(value is! Map) return null;
    final id=value['markerId'],s=value['surahNumber'],r=value['originRiwayahId'],a=value['originAyahNumber'],refs=value['hafsAyahs'],token=value['mappingToken'];
    if(id is! String||id.isEmpty||s is! num||r is! String||r.trim().isEmpty||a is! num||refs is! List||(token!=null&&token is! String)) return null;
    final surah=s.toInt(),ayah=a.toInt();
    if(surah<1||surah>114||ayah<1||ayah>286) return null;
    final values=<int>[];
    for(final v in refs){if(v is! num||v!=v.toInt()||v.toInt()<1||v.toInt()>286)return null;values.add(v.toInt());}
    if(values.toSet().length!=values.length)return null;
    return QuranReadingMarker(markerId:id,surahNumber:surah,originRiwayahId:r,originAyahNumber:ayah,hafsAyahs:List.unmodifiable(values),mappingToken:token as String?);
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
  static Future<Map<int, int>> loadReadingBookmarks({
    required String riwayahId,
  }) async {
    if (riwayahId.trim().isEmpty) return <int, int>{};
    final prefs = await SharedPreferences.getInstance();
    final currentJson = prefs.getString(readingBookmarksKey);
    if (currentJson != null && currentJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(currentJson);
        if (decoded is Map && decoded['version'] == 2 &&
            decoded['riwayahs'] is Map) {
          final editions = decoded['riwayahs'] as Map;
          final editionBookmarks = editions[riwayahId];
          return editionBookmarks is Map
              ? _sanitizeBookmarkMap(editionBookmarks)
              : <int, int>{};
        }
        if (decoded is Map && decoded['version'] == 1 &&
            decoded['bookmarks'] is Map) {
          final legacyEdition =
              prefs.getString('last_mushaf_riwayah') ?? riwayahId;
          final migrated = _sanitizeBookmarkMap(decoded['bookmarks'] as Map);
          await saveReadingBookmarks(migrated, riwayahId: legacyEdition);
          return legacyEdition == riwayahId ? migrated : <int, int>{};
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
        final existingRaw = existingAyah == null
            ? null
            : decoded['${surah}_${existingAyah}'];
        final existingTypes = existingRaw is List
            ? existingRaw.whereType<String>().toSet()
            : <String>{};
        if (candidateRank > _legacyBookmarkRank(existingTypes)) {
          migrated[surah] = ayah;
        }
      }

      // Legacy bookmarks had no edition field. Associate them with the last
      // edition that actually opened the Mushaf, never with a newly selected
      // edition by assumption.
      final legacyEdition =
          prefs.getString('last_mushaf_riwayah') ?? riwayahId;
      await saveReadingBookmarks(migrated, riwayahId: legacyEdition);
      return legacyEdition == riwayahId ? migrated : <int, int>{};
    } catch (_) {
      return <int, int>{};
    }
  }

  static Future<void> saveReadingBookmarks(
    Map<int, int> bookmarks, {
    required String riwayahId,
  }) {
    if (riwayahId.trim().isEmpty) {
      return Future<void>.error(ArgumentError.value(riwayahId, 'riwayahId'));
    }
    final sanitized = _sanitizeBookmarkMap(bookmarks);
    return _enqueue(() async {
      final prefs = await SharedPreferences.getInstance();
      final editions = <String, Map<String, int>>{};
      final existingJson = prefs.getString(readingBookmarksKey);
      if (existingJson != null && existingJson.isNotEmpty) {
        try {
          final decoded = jsonDecode(existingJson);
          if (decoded is Map && decoded['version'] == 2 &&
              decoded['riwayahs'] is Map) {
            for (final entry in (decoded['riwayahs'] as Map).entries) {
              if (entry.value is Map) {
                final values = _sanitizeBookmarkMap(entry.value as Map);
                editions[entry.key.toString()] = {
                  for (final item in values.entries)
                    item.key.toString(): item.value,
                };
              }
            }
          } else if (decoded is Map && decoded['version'] == 1 &&
              decoded['bookmarks'] is Map) {
            final legacyEdition =
                prefs.getString('last_mushaf_riwayah') ?? riwayahId;
            final values = _sanitizeBookmarkMap(decoded['bookmarks'] as Map);
            editions[legacyEdition] = {
              for (final item in values.entries)
                item.key.toString(): item.value,
            };
          }
        } catch (_) {
          // Replace malformed storage with the current validated edition only.
        }
      }

      final sortedSurahs = sanitized.keys.toList()..sort();
      editions[riwayahId] = {
        for (final surah in sortedSurahs)
          surah.toString(): sanitized[surah]!,
      };
      final legacy = <String, List<String>>{
        for (final surah in sortedSurahs)
          '${surah}_${sanitized[surah]}': <String>['reading'],
      };
      await prefs.setString(
        readingBookmarksKey,
        jsonEncode({'version': 2, 'riwayahs': editions}),
      );
      await prefs.setString(legacyBookmarksKey, jsonEncode(legacy));
      await prefs.setString('last_mushaf_riwayah', riwayahId);
    });
  }

  static const String readingMarkersKey = 'quran_reading_markers_v3';

  static Future<List<QuranReadingMarker>> loadReadingMarkers() async {
    final prefs=await SharedPreferences.getInstance();
    final raw=prefs.getString(readingMarkersKey);
    if(raw!=null) {
      try {
        final decoded=jsonDecode(raw);
        if(decoded is Map&&decoded['version']==3&&decoded['markers'] is List) {
          final list=(decoded['markers'] as List).map(QuranReadingMarker.fromJson).whereType<QuranReadingMarker>().toList();
          final unique=<int,QuranReadingMarker>{for(final m in list)m.surahNumber:m};
          return unique.values.toList()..sort((a,b)=>a.surahNumber.compareTo(b.surahNumber));
        }
      } catch (_) {}
    }
    final migrated=<int,QuranReadingMarker>{};
    final old=prefs.getString(readingBookmarksKey);
    if(old!=null) {
      try {
        final decoded=jsonDecode(old);
        if(decoded is Map&&decoded['version']==2&&decoded['riwayahs'] is Map) {
          final editions=decoded['riwayahs'] as Map;
          final preferred=prefs.getString('last_mushaf_riwayah');
          final keys=editions.keys.map((e)=>e.toString()).toList()..sort((a,b)=>a==preferred?-1:(b==preferred?1:a.compareTo(b)));
          for(final edition in keys) {
            final values=editions[edition];
            if(values is! Map)continue;
            for(final e in values.entries) {
              final s=int.tryParse(e.key.toString()), a=e.value is num?(e.value as num).toInt():null;
              if(s==null||a==null||s<1||s>114||a<1||a>286||migrated.containsKey(s))continue;
              migrated[s]=QuranReadingMarker(markerId:'surah-$s',surahNumber:s,originRiwayahId:edition,originAyahNumber:a,hafsAyahs:const []);
            }
          }
        }
      } catch (_) {}
    }
    if(migrated.isEmpty) {
      final edition=prefs.getString('last_mushaf_riwayah')??'hafs';
      final legacy=await loadReadingBookmarks(riwayahId:edition);
      for(final e in legacy.entries) migrated[e.key]=QuranReadingMarker(markerId:'surah-${e.key}',surahNumber:e.key,originRiwayahId:edition,originAyahNumber:e.value,hafsAyahs:const []);
    }
    final list=migrated.values.toList()..sort((a,b)=>a.surahNumber.compareTo(b.surahNumber));
    if(list.isNotEmpty) await saveReadingMarkers(list);
    return list;
  }

  static Future<void> saveReadingMarkers(Iterable<QuranReadingMarker> values) {
    final bySurah=<int,QuranReadingMarker>{};
    for(final m in values) {
      if(m.surahNumber<1||m.surahNumber>114||m.originAyahNumber<1||m.originAyahNumber>286||m.originRiwayahId.trim().isEmpty) throw ArgumentError('Invalid reading marker.');
      bySurah[m.surahNumber]=m;
    }
    return _enqueue(() async {
      final prefs=await SharedPreferences.getInstance();
      final list=bySurah.values.toList()..sort((a,b)=>a.surahNumber.compareTo(b.surahNumber));
      await prefs.setString(readingMarkersKey,jsonEncode({'version':3,'markers':list.map((m)=>m.toJson()).toList()}));
      await prefs.setString(legacyBookmarksKey,jsonEncode({for(final m in list) '${m.surahNumber}_${m.originAyahNumber}':['reading']}));
    });
  }

  static Future<void> saveReadingMarker(QuranReadingMarker marker) async {
    final all=await loadReadingMarkers();
    all.removeWhere((m)=>m.surahNumber==marker.surahNumber);
    all.add(marker);
    await saveReadingMarkers(all);
  }

  static Future<void> removeReadingMarker(int surahNumber) async {
    final all=await loadReadingMarkers();
    all.removeWhere((m)=>m.surahNumber==surahNumber);
    await saveReadingMarkers(all);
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

}
