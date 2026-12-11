// ============================================================================
// FILE: lib/core/database/quran_db_service.dart
// Description: خدمة إدارة قواعد بيانات القرآن الكريم والروايات والخطوط
// التعديلات المعمارية:
// 1. التطهير التام لكافة دوال ومصفوفات تنزيل ملفات الـ JSON الـ 604 القديمة.
// 2. إزالة توكنات الإلغاء وعملاء HTTP القديمة التي كانت مخصصة لإحداثيات المضلعات.
// 3. الحفاظ الكامل على استعلامات الآيات والبحث وفهارس السور وتحميل الخطوط ديناميكياً.
// ============================================================================

import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../features/quran/models/quran_riwayah_model.dart';
import '../../features/quran/models/quran_surah_index.dart';

/// نموذج بيانات الآية الكريمة
class AyahItem {
  final int surahNumber;
  final int ayahNumber;
  final int pageNumber;
  final int? juzNumber;
  final String text;

  const AyahItem({
    required this.surahNumber,
    required this.ayahNumber,
    required this.pageNumber,
    this.juzNumber,
    required this.text,
  });
}

/// نموذج نتيجة البحث الشامل
class QuranSearchResult {
  final int surahNumber;
  final String surahNameAr;
  final String surahNameEn;
  final int ayahNumber;
  final int pageNumber;
  final String text;

  const QuranSearchResult({
    required this.surahNumber,
    required this.surahNameAr,
    required this.surahNameEn,
    required this.ayahNumber,
    required this.pageNumber,
    required this.text,
  });
}

class QuranDbService {
  QuranDbService._();
  static final QuranDbService instance = QuranDbService._();

  static const String _keySelectedRiwayah = 'selected_quran_riwayah_id';
  static const String _hafsAssetDbPath = 'assets/data/quran.sqlite';

  Database? _activeDatabase;
  QuranRiwayah _activeRiwayah = QuranRiwayah.hafs;
  DynamicQuranIndex? _cachedIndex;

  final Map<int, List<AyahItem>> _pageCache = {};
  final Map<int, List<AyahItem>> _surahCache = {};
  final Map<int, List<AyahItem>> _juzCache = {};
  final Set<String> _loadedFontFamilies = {};
  final Set<String> _downloadingRiwayahs = {};

  QuranRiwayah get activeRiwayah => _activeRiwayah;
  DynamicQuranIndex? get cachedIndex => _cachedIndex;
  bool isDownloading(String riwayahId) => _downloadingRiwayahs.contains(riwayahId);

  Future<Directory> _getMushafsDirectory() async {
    final dir = await getApplicationDocumentsDirectory();
    final mushafDir = Directory(p.join(dir.path, 'mushafs'));
    if (!mushafDir.existsSync()) {
      mushafDir.createSync(recursive: true);
    }
    return mushafDir;
  }

  /// التحقق من اكتمال تنزيل قاعدة بيانات وخط الرواية
  Future<bool> isRiwayahDownloaded(QuranRiwayah riwayah) async {
    if (riwayah.isDefaultAsset) return true;

    final dir = await _getMushafsDirectory();
    final dbFile = File(p.join(dir.path, riwayah.dbFileName));
    final fontFile = File(p.join(dir.path, riwayah.fontFileName));

    return dbFile.existsSync() &&
        dbFile.lengthSync() > 10000 &&
        fontFile.existsSync() &&
        fontFile.lengthSync() > 10000;
  }

  /// تنزيل قاعدة بيانات وخط الرواية المختارة من Supabase
  Future<bool> downloadRiwayah(QuranRiwayah riwayah) async {
    if (riwayah.dbDownloadUrl == null || riwayah.fontDownloadUrl == null) {
      return false;
    }

    _downloadingRiwayahs.add(riwayah.id);
    final client = http.Client();

    try {
      final dir = await _getMushafsDirectory();
      final dbPath = p.join(dir.path, riwayah.dbFileName);
      final fontPath = p.join(dir.path, riwayah.fontFileName);

      final dbResponse = await client.get(
        Uri.parse(riwayah.dbDownloadUrl!),
        headers: {'User-Agent': 'Observant-App/1.0'},
      ).timeout(const Duration(seconds: 90));

      if (dbResponse.statusCode != 200 || dbResponse.bodyBytes.length < 10000) {
        return false;
      }
      await File(dbPath).writeAsBytes(dbResponse.bodyBytes, flush: true);

      final fontResponse = await client.get(
        Uri.parse(riwayah.fontDownloadUrl!),
        headers: {'User-Agent': 'Observant-App/1.0'},
      ).timeout(const Duration(seconds: 90));

      if (fontResponse.statusCode != 200 || fontResponse.bodyBytes.length < 10000) {
        return false;
      }
      await File(fontPath).writeAsBytes(fontResponse.bodyBytes, flush: true);

      await _loadFontDynamically(riwayah);
      return true;
    } catch (e) {
      debugPrint('downloadRiwayah error: $e');
      return false;
    } finally {
      _downloadingRiwayahs.remove(riwayah.id);
      client.close();
    }
  }

  Future<void> _loadFontDynamically(QuranRiwayah riwayah) async {
    if (riwayah.isDefaultAsset || _loadedFontFamilies.contains(riwayah.fontFamily)) {
      return;
    }

    try {
      final dir = await _getMushafsDirectory();
      final fontFile = File(p.join(dir.path, riwayah.fontFileName));

      if (fontFile.existsSync()) {
        final fontLoader = FontLoader(riwayah.fontFamily);
        final bytes = await fontFile.readAsBytes();
        fontLoader.addFont(Future.value(ByteData.view(bytes.buffer)));
        await fontLoader.load();
        _loadedFontFamilies.add(riwayah.fontFamily);
      }
    } catch (e) {
      debugPrint('Error loading font dynamically: $e');
    }
  }

  Future<void> initActiveRiwayah() async {
    final prefs = await SharedPreferences.getInstance();
    final savedId = prefs.getString(_keySelectedRiwayah) ?? 'hafs';
    _activeRiwayah = QuranRiwayah.fromId(savedId);

    if (!await isRiwayahDownloaded(_activeRiwayah)) {
      _activeRiwayah = QuranRiwayah.hafs;
    }

    await _loadFontDynamically(_activeRiwayah);
  }

  Future<Database> _getOrOpenDatabase() async {
    if (_activeDatabase != null && _activeDatabase!.isOpen) {
      return _activeDatabase!;
    }

    String dbPath;
    if (_activeRiwayah.isDefaultAsset) {
      final databasesPath = await getDatabasesPath();
      dbPath = p.join(databasesPath, 'quran.sqlite');

      final exists = await databaseExists(dbPath);
      if (!exists) {
        try {
          await Directory(p.dirname(dbPath)).create(recursive: true);
          final byteData = await rootBundle.load(_hafsAssetDbPath);
          final bytes = byteData.buffer.asUint8List();
          await File(dbPath).writeAsBytes(bytes, flush: true);
        } catch (e) {
          debugPrint('Failed to copy hafs asset DB: $e');
          rethrow;
        }
      }
    } else {
      final dir = await _getMushafsDirectory();
      dbPath = p.join(dir.path, _activeRiwayah.dbFileName);
    }

    _activeDatabase = await openDatabase(dbPath, readOnly: true);
    return _activeDatabase!;
  }

  Future<DynamicQuranIndex> switchRiwayah(QuranRiwayah newRiwayah) async {
    if (_activeRiwayah.id == newRiwayah.id && _cachedIndex != null) {
      return _cachedIndex!;
    }

    if (_activeDatabase != null) {
      try {
        await _activeDatabase!.close();
      } catch (_) {}
      _activeDatabase = null;
    }

    _pageCache.clear();
    _surahCache.clear();
    _juzCache.clear();
    _cachedIndex = null;
    _activeRiwayah = newRiwayah;

    await _loadFontDynamically(newRiwayah);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySelectedRiwayah, newRiwayah.id);

    return await loadDynamicIndex(forceRefresh: true);
  }

  Future<DynamicQuranIndex> loadDynamicIndex({bool forceRefresh = false}) async {
    if (_cachedIndex != null && !forceRefresh) {
      return _cachedIndex!;
    }

    final db = await _getOrOpenDatabase();

    final maxPageRows = await db.rawQuery('SELECT MAX(page) as max_page FROM ayat');
    int totalPages = 604;
    if (maxPageRows.isNotEmpty && maxPageRows.first['max_page'] != null) {
      totalPages = (maxPageRows.first['max_page'] as num).toInt();
    }

    final surahRows = await db.rawQuery('''
      SELECT surah, 
             COUNT(*) as total_verses, 
             MIN(page) as start_page, 
             MAX(page) as end_page, 
             MIN(juz) as start_juz
      FROM ayat
      GROUP BY surah
      ORDER BY surah ASC
    ''');

    final Map<int, Map<String, dynamic>> surahStatsMap = {};
    for (final row in surahRows) {
      final sNum = (row['surah'] as num).toInt();
      surahStatsMap[sNum] = row;
    }

    final List<DynamicSurahItem> dynamicSurahs = [];

    for (final meta in QuranStaticMetadata.surahs) {
      final stats = surahStatsMap[meta.number];

      final verses = stats != null ? (stats['total_verses'] as num).toInt() : 0;
      final startP = stats != null ? (stats['start_page'] as num).toInt() : 1;
      final endP = stats != null ? (stats['end_page'] as num).toInt() : startP;
      final startJ = stats != null ? (stats['start_juz'] as num?)?.toInt() ?? 1 : 1;

      dynamicSurahs.add(
        DynamicSurahItem(
          number: meta.number,
          nameAr: meta.nameAr,
          nameEn: meta.nameEn,
          isMakki: meta.isMakki,
          versesCount: verses,
          startPage: startP,
          endPage: endP,
          startJuz: startJ,
        ),
      );
    }

    _cachedIndex = DynamicQuranIndex(
      riwayahId: _activeRiwayah.id,
      surahs: dynamicSurahs,
      totalPages: totalPages,
    );

    return _cachedIndex!;
  }

  static String normalizeArabic(String text) {
    var out = text.replaceAll(RegExp(r'[\u064B-\u065F\u0670\u06D6-\u06ED]'), '');
    out = out.replaceAll(RegExp(r'[إأآٱ]'), 'ا');
    out = out.replaceAll('ى', 'ي');
    out = out.replaceAll('ة', 'ه');
    out = out.replaceAll(RegExp(r'[\{\}\(\)﴿﴾]'), '');
    return out.toLowerCase().trim();
  }

  Future<List<QuranSearchResult>> searchAyahs(String rawQuery) async {
    final queryWithTashkeel = rawQuery.trim();
    final cleanQuery = normalizeArabic(rawQuery);
    if (cleanQuery.isEmpty) return [];

    final List<QuranSearchResult> results = [];
    final index = await loadDynamicIndex();

    try {
      final db = await _getOrOpenDatabase();

      final List<Map<String, dynamic>> rows = await db.query(
        'ayat',
        columns: ['surah', 'ayah', 'page', 'text'],
        where: 'text LIKE ?',
        whereArgs: ['%$queryWithTashkeel%'],
        orderBy: 'surah ASC, ayah ASC',
        limit: 80,
      );

      for (final r in rows) {
        final fullText = (r['text'] as String?)?.trim() ?? '';
        final sNum = (r['surah'] as num).toInt();
        final aNum = (r['ayah'] as num).toInt();
        final pageNum = (r['page'] as num).toInt();

        final surahItem = index.surahs.firstWhere(
          (s) => s.number == sNum,
          orElse: () => index.surahs.first,
        );

        results.add(
          QuranSearchResult(
            surahNumber: sNum,
            surahNameAr: surahItem.nameAr,
            surahNameEn: surahItem.nameEn,
            ayahNumber: aNum,
            pageNumber: pageNum,
            text: fullText,
          ),
        );
      }

      if (results.isEmpty) {
        final List<Map<String, dynamic>> fallbackRows = await db.query(
          'ayat',
          columns: ['surah', 'ayah', 'page', 'text'],
          orderBy: 'surah ASC, ayah ASC',
        );

        for (final r in fallbackRows) {
          final fullText = (r['text'] as String?)?.trim() ?? '';
          final normText = normalizeArabic(fullText);

          if (normText.contains(cleanQuery)) {
            final sNum = (r['surah'] as num).toInt();
            final aNum = (r['ayah'] as num).toInt();
            final pageNum = (r['page'] as num).toInt();

            final surahItem = index.surahs.firstWhere(
              (s) => s.number == sNum,
              orElse: () => index.surahs.first,
            );

            results.add(
              QuranSearchResult(
                surahNumber: sNum,
                surahNameAr: surahItem.nameAr,
                surahNameEn: surahItem.nameEn,
                ayahNumber: aNum,
                pageNumber: pageNum,
                text: fullText,
              ),
            );

            if (results.length >= 80) break;
          }
        }
      }
    } catch (e) {
      debugPrint('QuranDbService searchAyahs error: $e');
    }

    return results;
  }

  Future<List<AyahItem>> getAyahsBySurah(int surahNumber) async {
    if (_surahCache.containsKey(surahNumber)) {
      return _surahCache[surahNumber]!;
    }

    try {
      final db = await _getOrOpenDatabase();
      final List<Map<String, dynamic>> rows = await db.query(
        'ayat',
        where: 'surah = ?',
        whereArgs: [surahNumber],
        orderBy: 'ayah ASC',
      );

      final List<AyahItem> ayahs = rows.map((row) {
        return AyahItem(
          surahNumber: (row['surah'] as num?)?.toInt() ?? surahNumber,
          ayahNumber: (row['ayah'] as num?)?.toInt() ?? 1,
          pageNumber: (row['page'] as num?)?.toInt() ?? 1,
          juzNumber: (row['juz'] as num?)?.toInt(),
          text: (row['text'] as String?)?.trim() ?? '',
        );
      }).toList();

      _surahCache[surahNumber] = ayahs;
      return ayahs;
    } catch (e) {
      debugPrint('getAyahsBySurah error for surah $surahNumber: $e');
      return [];
    }
  }

  Future<List<AyahItem>> getAyahsByPage(int pageNumber) async {
    if (_pageCache.containsKey(pageNumber)) {
      return _pageCache[pageNumber]!;
    }

    try {
      final db = await _getOrOpenDatabase();
      final List<Map<String, dynamic>> rows = await db.query(
        'ayat',
        where: 'page = ?',
        whereArgs: [pageNumber],
        orderBy: 'surah ASC, ayah ASC',
      );

      final List<AyahItem> ayahs = rows.map((row) {
        final surah = (row['surah'] as num?)?.toInt() ?? 1;
        final ayah = (row['ayah'] as num?)?.toInt() ?? 1;
        final page = (row['page'] as num?)?.toInt() ?? pageNumber;
        final juz = (row['juz'] as num?)?.toInt();
        final text = (row['text'] as String?)?.trim() ?? '';

        return AyahItem(
          surahNumber: surah,
          ayahNumber: ayah,
          pageNumber: page,
          juzNumber: juz,
          text: text,
        );
      }).toList();

      _pageCache[pageNumber] = ayahs;
      return ayahs;
    } catch (e) {
      debugPrint('getAyahsByPage error for page $pageNumber: $e');
      return [];
    }
  }

  /// استرجاع جميع آيات الجزء المحدد بالترتيب المصحفي الصحيح (عابر للسور)
  Future<List<AyahItem>> getAyahsByJuz(int juzNumber) async {
    if (_juzCache.containsKey(juzNumber)) {
      return _juzCache[juzNumber]!;
    }

    try {
      final db = await _getOrOpenDatabase();
      final List<Map<String, dynamic>> rows = await db.query(
        'ayat',
        where: 'juz = ?',
        whereArgs: [juzNumber],
        orderBy: 'surah ASC, ayah ASC',
      );

      final List<AyahItem> ayahs = rows.map((row) {
        final surah = (row['surah'] as num?)?.toInt() ?? 1;
        final ayah = (row['ayah'] as num?)?.toInt() ?? 1;
        final page = (row['page'] as num?)?.toInt() ?? 1;
        final juz = (row['juz'] as num?)?.toInt() ?? juzNumber;
        final text = (row['text'] as String?)?.trim() ?? '';

        return AyahItem(
          surahNumber: surah,
          ayahNumber: ayah,
          pageNumber: page,
          juzNumber: juz,
          text: text,
        );
      }).toList();

      _juzCache[juzNumber] = ayahs;
      return ayahs;
    } catch (e) {
      debugPrint('getAyahsByJuz error for juz $juzNumber: $e');
      return [];
    }
  }
}
