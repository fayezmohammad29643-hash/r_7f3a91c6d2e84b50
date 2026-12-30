// ============================================================================
// FILE: lib/core/database/quranpedia_tafsir_service.dart
// Description: خدمة تنزيل وتخزين وفهرسة كتب التفسير المعتمدة من Quranpedia محلياً
// كقواعد بيانات SQLite مفهرسة وسريعة مع معالجة في Isolate مستقل وتطهير المعرفات
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'ayah_mapping_service.dart';
import 'ayah_mapping_result.dart';
import 'tafsir_db_service.dart';
import '../../features/quran/models/quranpedia_tafsir_book.dart';

// ----------------------------------------------------------------------------
// أدوات الترقيم: تحويل (سورة، آية) <-> رقم الآية العام (1..6236)
// ----------------------------------------------------------------------------

const List<int> _kHafsSurahAyahCounts = [
  7, 286, 200, 176, 120, 165, 206, 75, 129, 109, 123, 111, 43, 52, 99, 128,
  111, 110, 98, 135, 112, 78, 118, 64, 77, 227, 93, 88, 69, 60, 34, 30, 73,
  54, 45, 83, 182, 88, 75, 85, 54, 53, 89, 59, 37, 35, 38, 29, 18, 45, 60,
  49, 62, 55, 78, 96, 29, 22, 24, 13, 14, 11, 11, 18, 12, 12, 30, 52, 52,
  44, 28, 28, 20, 56, 40, 31, 50, 40, 46, 42, 29, 19, 36, 25, 22, 17, 19,
  26, 30, 20, 15, 21, 11, 8, 8, 19, 5, 8, 8, 11, 11, 8, 3, 9, 5, 4, 7, 3,
  6, 3, 5, 4, 5, 6,
];

List<int>? _cumulativeCache;
List<int> get _cumulative {
  var c = _cumulativeCache;
  if (c == null) {
    c = List<int>.filled(115, 0);
    for (var i = 0; i < 114; i++) {
      c[i + 1] = c[i] + _kHafsSurahAyahCounts[i];
    }
    _cumulativeCache = c;
  }
  return c;
}

int _globalAyahId(int surah, int ayah) => _cumulative[surah - 1] + ayah;

/// يرجع (surah, ayah) من رقم عام، أو null إن كان خارج النطاق.
MapEntry<int, int>? _fromGlobalAyahId(int id) {
  final c = _cumulative;
  if (id < 1 || id > c[114]) return null;
  var lo = 1, hi = 114;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (id <= c[mid]) {
      hi = mid;
    } else {
      lo = mid + 1;
    }
  }
  return MapEntry(lo, id - c[lo - 1]);
}

int? _toInt(dynamic v) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

/// يحلل حقل `ayahs` ويرجع أرقام الآيات العامة
List<int> _parseAyahIds(String raw) {
  final out = <int>[];
  final seen = <int>{};
  void add(int id) {
    if (id >= 1 && id <= 6236 && seen.add(id)) out.add(id);
  }

  if (raw.contains(':')) {
    final re = RegExp(r'(\d{1,3})\s*:\s*(\d{1,3})(?:\s*-\s*(?:(\d{1,3})\s*:\s*)?(\d{1,3}))?');
    for (final m in re.allMatches(raw)) {
      final s1 = int.parse(m.group(1)!);
      final a1 = int.parse(m.group(2)!);
      final s2 = m.group(3) != null ? int.parse(m.group(3)!) : s1;
      final a2 = m.group(4) != null ? int.parse(m.group(4)!) : a1;
      if (s1 < 1 || s1 > 114 || s2 < 1 || s2 > 114) continue;
      if (a1 < 1 || a1 > _kHafsSurahAyahCounts[s1 - 1]) continue;
      if (a2 < 1 || a2 > _kHafsSurahAyahCounts[s2 - 1]) continue;
      final from = _globalAyahId(s1, a1);
      final to = _globalAyahId(s2, a2);
      if (to < from || to - from > 400) continue;
      for (var id = from; id <= to; id++) {
        add(id);
      }
    }
  } else {
    for (final m in RegExp(r'\d+').allMatches(raw)) {
      final v = int.tryParse(m.group(0)!);
      if (v != null) add(v);
    }
  }
  return out;
}

dynamic _findAyahList(dynamic root, [int depth = 0]) {
  if (depth > 4) return null;
  if (root is Map) {
    final a = root['ayahs'];
    if (a is List) return a;
    for (final key in const ['data', 'result', 'response']) {
      final found = _findAyahList(root[key], depth + 1);
      if (found != null) return found;
    }
  } else if (root is List &&
      root.isNotEmpty &&
      root.first is Map &&
      (root.first as Map).containsKey('content')) {
    return root;
  }
  return null;
}

/// يُنفَّذ داخل Isolate مستقل: فك الضغط + قراءة JSON + إزالة التكرار
Map<String, Object?> _parseDumpInIsolate(String path) {
  try {
    Uint8List bytes = File(path).readAsBytesSync();
    if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
      bytes = Uint8List.fromList(gzip.decode(bytes));
    }
    final decoded = json.fuse(utf8).decode(bytes);
    bytes = Uint8List(0);

    final ayahList = _findAyahList(decoded);
    if (ayahList == null) {
      final shape = decoded is Map
          ? 'المفاتيح العليا: ${decoded.keys.take(15).join(', ')}'
          : 'نوع الجذر: ${decoded.runtimeType}';
      return {'error': 'بنية الملف غير مدعومة (لا توجد قائمة ayahs). $shape'};
    }

    final byKey = <String, int>{};
    final entries = <List<Object?>>[];

    for (final node in ayahList) {
      if (node is! Map) continue;
      final surah = _toInt(node['surah']);
      final ayah = _toInt(node['ayah']);
      final content = node['content'];
      if (surah == null || ayah == null || content is! List) continue;
      if (surah < 1 || surah > 114) continue;
      if (ayah < 1 || ayah > _kHafsSurahAyahCounts[surah - 1]) continue;
      final ownId = _globalAyahId(surah, ayah);

      for (final c in content) {
        if (c is! Map) continue;
        final rawText = c['text'];
        if (rawText is! String) continue;
        final text = rawText.trim();
        if (text.isEmpty) continue;

        final raw = (c['ayahs'] ?? '').toString();
        final key = '${c['part']}|${c['page']}|$raw|${text.length}|${text.hashCode}';
        var index = byKey[key];
        if (index == null) {
          index = entries.length;
          byKey[key] = index;
          entries.add([
            text,
            _toInt(c['part']),
            _toInt(c['page']),
            raw,
            _parseAyahIds(raw),
          ]);
        }
        final ids = entries[index][4] as List<int>;
        if (!ids.contains(ownId)) ids.add(ownId);
      }
    }

    if (entries.isEmpty) {
      return {'error': 'لم أجد أي نص تفسير داخل الملف.'};
    }
    return {'entries': entries};
  } catch (e) {
    return {'error': 'فشل قراءة ملف التفسير: $e'};
  }
}

class QuranpediaTafsirService {
  QuranpediaTafsirService._();
  static final QuranpediaTafsirService instance = QuranpediaTafsirService._();

  static const String _keyActiveBookIds = 'active_quranpedia_tafsir_book_ids';
  static const String _dumpBaseUrl = 'https://api.quranpedia.net/dumps/tafsir-book-';

  final Map<int, Database> _openDatabases = {};
  final Map<int, double> _downloadProgress = {};
  final Map<int, http.Client> _activeClients = {};
  final Map<String, String> _ayahCache = {};
  String? _lastDownloadError;
  String? _lastConversionError;

  String? get lastDownloadError => _lastDownloadError;

  List<int> _activeBookIds = [3]; // السعدي افتراضياً

  List<int> get activeBookIds => List.unmodifiable(_activeBookIds);

  double? getDownloadProgress(int bookId) => _downloadProgress[bookId];
  bool isDownloading(int bookId) => _downloadProgress.containsKey(bookId);

  /// تهيئة وقراءة ترتيب الكتب النشطة مع قصرها حصراً على الكتب المعتمدة
  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedList = prefs.getStringList(_keyActiveBookIds);
      final validAllowedIds = QuranpediaTafsirBook.allBooks.map((b) => b.id).toSet();

      if (savedList != null && savedList.isNotEmpty) {
        final sanitized = savedList
            .map((e) => int.tryParse(e))
            .whereType<int>()
            .where((id) => validAllowedIds.contains(id))
            .toList();

        _activeBookIds = sanitized.isNotEmpty ? sanitized : [3];
      } else {
        _activeBookIds = [3]; // السعدي كافتراضي
        await _saveActiveIds();
      }
    } catch (_) {
      _activeBookIds = [3];
    }
  }

  Future<void> _saveActiveIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _keyActiveBookIds,
        _activeBookIds.map((e) => e.toString()).toList(),
      );
    } catch (_) {}
  }

  Future<Directory> _getTafsirsDirectory() async {
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDir.path, 'downloaded_tafsirs'));
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  Future<String> _getBookDbPath(int bookId) async {
    final dir = await _getTafsirsDirectory();
    return p.join(dir.path, 'tafsir_$bookId.sqlite');
  }

  Future<bool> isBookDownloaded(int bookId) async {
    if (bookId == 3) return true; // السعدي مدمج في أصول التطبيق
    final path = await _getBookDbPath(bookId);
    final file = File(path);
    return file.existsSync() && file.lengthSync() > 5000;
  }

  bool isBookActive(int bookId) {
    return _activeBookIds.contains(bookId);
  }

  Future<void> activateBook(int bookId) async {
    if (!_activeBookIds.contains(bookId)) {
      _activeBookIds.add(bookId);
      await _saveActiveIds();
    }
  }

  Future<void> deactivateBook(int bookId) async {
    if (_activeBookIds.contains(bookId)) {
      _activeBookIds.remove(bookId);
      await _saveActiveIds();
    }
  }

  Future<void> reorderActiveBooks(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _activeBookIds.length) return;
    if (newIndex < 0 || newIndex > _activeBookIds.length) return;


    final item = _activeBookIds.removeAt(oldIndex);
    _activeBookIds.insert(newIndex, item);
    await _saveActiveIds();
  }

  /// تنزيل dump وتثبيت قاعدة SQLite ذرياً مع تفريغ الحساب في Isolate
  Future<bool> downloadBook(
    int bookId, {
    void Function(double progress)? onProgress,
  }) async {
    if (bookId == 3) return true;
    if (_downloadProgress.containsKey(bookId)) {
      _lastDownloadError = 'هذا الكتاب قيد التنزيل بالفعل.';
      return false;
    }

    final client = http.Client();
    _activeClients[bookId] = client;
    _downloadProgress[bookId] = 0.0;
    _lastDownloadError = null;
    onProgress?.call(0.0);

    void report(double value) {
      _downloadProgress[bookId] = value;
      onProgress?.call(value);
    }

    final dir = await _getTafsirsDirectory();
    final compressedPath = p.join(dir.path, 'temp_book_$bookId.json.gz');
    final dbPath = await _getBookDbPath(bookId);
    final stagingDbPath = '$dbPath.new';
    final compressedFile = File(compressedPath);
    final stagingDbFile = File(stagingDbPath);

    try {
      final downloadUrl = '$_dumpBaseUrl$bookId.json.gz';
      final request = http.Request('GET', Uri.parse(downloadUrl));
      request.headers['User-Agent'] = 'Observant-App/1.0';
      request.headers['Accept'] = 'application/gzip, application/json;q=0.9, */*;q=0.8';

      final response = await client.send(request).timeout(
        const Duration(seconds: 45),
        onTimeout: () => throw TimeoutException('انتهت مهلة الاتصال بخادم Quranpedia.'),
      );

      if (response.statusCode != 200) {
        _lastDownloadError = 'HTTP ${response.statusCode} عند تنزيل الكتاب $bookId.';
        debugPrint('Quranpedia tafsir download failed: $downloadUrl (${response.statusCode})');
        try {
          await response.stream.drain<void>();
        } catch (_) {}
        return false;
      }

      if (compressedFile.existsSync()) await compressedFile.delete();
      if (stagingDbFile.existsSync()) await stagingDbFile.delete();

      final contentLength = response.contentLength ?? 0;
      final sink = compressedFile.openWrite();
      var received = 0;
      var lastReported = 0.0;
      try {
        await for (final chunk in response.stream.timeout(const Duration(seconds: 45))) {
          sink.add(chunk);
          received += chunk.length;
          if (contentLength > 0) {
            final progress = (received / contentLength).clamp(0.0, 1.0) * 0.70;
            if (progress - lastReported >= 0.01) {
              lastReported = progress;
              report(progress);
            }
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (!compressedFile.existsSync() || compressedFile.lengthSync() < 2) {
        throw const FormatException('ملف التنزيل فارغ أو غير مكتمل.');
      }

      // فك الضغط والتحليل في Isolate لتجنب تعليق الواجهة تماماً
      report(0.72);
      final parsed = await compute(_parseDumpInIsolate, compressedPath);
      final parseError = parsed['error'] as String?;
      if (parseError != null) throw FormatException(parseError);
      final entries = (parsed['entries'] as List).cast<List<Object?>>();

      try {
        if (compressedFile.existsSync()) await compressedFile.delete();
      } catch (_) {}

      // بناء قاعدة SQLite على دفعات خفيفة
      report(0.80);
      final converted = await _importEntriesToSqlite(
        entries: entries,
        targetDbPath: stagingDbPath,
        onImportProgress: (fraction) => report(0.80 + fraction * 0.16),
      );
      if (!converted) {
        throw FormatException(
          _lastConversionError ??
              'تم تنزيل الملف، لكن تعذر استيراد سجلات التفسير إلى SQLite.',
        );
      }

      report(0.97);
      await _installStagedDatabase(
        bookId: bookId,
        stagingPath: stagingDbPath,
        targetPath: dbPath,
      );

      _ayahCache.removeWhere((key, _) => key.startsWith('${bookId}_'));
      report(1.0);
      _lastDownloadError = null;
      debugPrint('Quranpedia tafsir $bookId downloaded and imported successfully.');
      return true;
    } on TimeoutException catch (e) {
      _lastDownloadError = e.message ?? 'انتهت مهلة الاتصال بخادم Quranpedia.';
      debugPrint('Quranpedia tafsir timeout for book $bookId: $e');
      return false;
    } on SocketException catch (e) {
      _lastDownloadError = 'تعذر الاتصال بخادم Quranpedia: ${e.message}';
      debugPrint('Quranpedia network error for book $bookId: $e');
      return false;
    } on FormatException catch (e) {
      _lastDownloadError = e.message;
      debugPrint('Invalid Quranpedia dump for book $bookId: ${e.message}');
      return false;
    } catch (e, stack) {
      _lastDownloadError = 'حدث خطأ أثناء تنزيل الكتاب أو استيراده.';
      debugPrint('Error downloading tafsir $bookId: $e\n$stack');
      return false;
    } finally {
      for (final file in [compressedFile, stagingDbFile]) {
        try {
          if (file.existsSync()) await file.delete();
        } catch (_) {}
      }
      _downloadProgress.remove(bookId);
      _activeClients.remove(bookId);
      client.close();
    }
  }

  Future<void> _installStagedDatabase({
    required int bookId,
    required String stagingPath,
    required String targetPath,
  }) async {
    final openDb = _openDatabases.remove(bookId);
    if (openDb != null) {
      try {
        await openDb.close();
      } catch (_) {}
    }

    final target = File(targetPath);
    final staging = File(stagingPath);
    final backup = File('$targetPath.backup');
    if (!staging.existsSync() || staging.lengthSync() <= 5000) {
      throw const FormatException('قاعدة البيانات الناتجة غير مكتملة.');
    }

    if (backup.existsSync()) await backup.delete();
    var movedOldFile = false;
    if (target.existsSync()) {
      await target.rename(backup.path);
      movedOldFile = true;
    }

    try {
      await staging.rename(targetPath);
      if (backup.existsSync()) {
        try {
          await backup.delete();
        } catch (_) {}
      }
    } catch (_) {
      if (movedOldFile && backup.existsSync() && !target.existsSync()) {
        try {
          await backup.rename(targetPath);
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<bool> _importEntriesToSqlite({
    required List<List<Object?>> entries,
    required String targetDbPath,
    required void Function(double fraction) onImportProgress,
  }) async {
    Database? db;
    _lastConversionError = null;
    try {
      final target = File(targetDbPath);
      if (target.existsSync()) await target.delete();

      db = await openDatabase(
        targetDbPath,
        version: 3,
        onConfigure: (database) async {
          try {
            await database.rawQuery('PRAGMA journal_mode = OFF');
            await database.execute('PRAGMA synchronous = OFF');
          } catch (_) {}
        },
        onCreate: (database, version) async {
          await database.execute('''
            CREATE TABLE tafsir_entries (
              id INTEGER PRIMARY KEY,
              text TEXT NOT NULL,
              part INTEGER,
              page INTEGER,
              ayahs_raw TEXT NOT NULL
            )
          ''');
          await database.execute('''
            CREATE TABLE tafsir_entry_ayahs (
              surah INTEGER NOT NULL,
              ayah INTEGER NOT NULL,
              entry_id INTEGER NOT NULL,
              PRIMARY KEY (surah, ayah, entry_id)
            ) WITHOUT ROWID
          ''');
          await database.execute(
            'CREATE INDEX idx_tafsir_entry_id ON tafsir_entry_ayahs(entry_id)',
          );
        },
      );

      const batchSize = 120;
      var insertedEntries = 0;
      var insertedLinks = 0;

      for (var start = 0; start < entries.length; start += batchSize) {
        final end = (start + batchSize < entries.length) ? start + batchSize : entries.length;
        await db.transaction((txn) async {
          final batch = txn.batch();
          for (var i = start; i < end; i++) {
            final e = entries[i];
            final entryId = i + 1;
            batch.insert('tafsir_entries', {
              'id': entryId,
              'text': e[0] as String,
              'part': e[1] as int?,
              'page': e[2] as int?,
              'ayahs_raw': (e[3] as String?) ?? '',
            });
            for (final globalId in (e[4] as List).cast<int>()) {
              final ref = _fromGlobalAyahId(globalId);
              if (ref == null) continue;
              batch.insert(
                'tafsir_entry_ayahs',
                {'surah': ref.key, 'ayah': ref.value, 'entry_id': entryId},
                conflictAlgorithm: ConflictAlgorithm.ignore,
              );
              insertedLinks++;
            }
            insertedEntries++;
          }
          await batch.commit(noResult: true);
        });
        onImportProgress(end / entries.length);
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }

      if (insertedEntries == 0 || insertedLinks == 0) {
        _lastConversionError =
            'لم تُنتج عملية الاستيراد أي سجلات؛ عدد العناصر المكتشفة: ${entries.length}.';
        return false;
      }

      final checkEntries = await db.rawQuery('SELECT COUNT(*) AS count FROM tafsir_entries');
      final checkLinks = await db.rawQuery('SELECT COUNT(*) AS count FROM tafsir_entry_ayahs');
      final savedEntries = (checkEntries.first['count'] as num?)?.toInt() ?? 0;
      final savedLinks = (checkLinks.first['count'] as num?)?.toInt() ?? 0;
      await db.close();
      db = null;

      if (savedEntries == 0 || savedLinks == 0) return false;
      debugPrint('Imported Quranpedia tafsir: $savedEntries entries, $savedLinks ayah links.');
      return true;
    } catch (e, stack) {
      _lastConversionError = 'فشل بناء قاعدة SQLite: $e';
      debugPrint('Error importing Quranpedia tafsir: $e\n$stack');
      return false;
    } finally {
      if (db != null) {
        try {
          await db.close();
        } catch (_) {}
      }
    }
  }

  Future<void> deleteDownloadedBook(int bookId) async {
    if (bookId == 3) return; // السعدي لا يُحذف

    await deactivateBook(bookId);

    if (_openDatabases.containsKey(bookId)) {
      try {
        await _openDatabases[bookId]!.close();
      } catch (_) {}
      _openDatabases.remove(bookId);
    }

    final path = await _getBookDbPath(bookId);
    final file = File(path);
    if (file.existsSync()) {
      try {
        file.deleteSync();
      } catch (_) {}
    }

    _ayahCache.removeWhere((k, _) => k.startsWith('${bookId}_'));
  }

  Future<Database?> _getOrOpenBookDatabase(int bookId) async {
    if (_openDatabases.containsKey(bookId) && _openDatabases[bookId]!.isOpen) {
      return _openDatabases[bookId]!;
    }

    final path = await _getBookDbPath(bookId);
    if (!File(path).existsSync()) return null;

    final db = await openDatabase(path, readOnly: true);
    _openDatabases[bookId] = db;
    return db;
  }

  static String cleanHtml(String raw) {
    if (raw.isEmpty) return '';
    var text = raw;
    text = text.replaceAll(RegExp(r'<(br|BR)\s*/?>'), '\n');
    text = text.replaceAll(RegExp(r'</(p|P|div|DIV)>'), '\n\n');
    text = text.replaceAll(RegExp(r'<(p|P|div|DIV)[^>]*>'), '');
    text = text.replaceAll(RegExp(r'<[^>]+>'), '');
    text = text.replaceAll('&nbsp;', ' ');
    text = text.replaceAll('&quot;', '"');
    text = text.replaceAll('&amp;', '&');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }

  /// جلب نص التفسير لآية معينة من كتاب محدد
  Future<String?> getTafsirForAyah({
    required int bookId,
    required int surahNumber,
    required int ayahNumber,
    String riwayahId = 'hafs',
    int maxEntries = 8,
  }) async {
    // السعدي مفوض لمحرك السعدي المعتمد
    if (bookId == 3) {
      return await TafsirDbService.instance.getTafsir(
        surahNumber: surahNumber,
        ayahNumber: ayahNumber,
        riwayahId: riwayahId,
      );
    }

    final cleanRiwayah = riwayahId.toLowerCase().trim();

    try {
      final mapping = await AyahMappingService.instance.resolveHafsAyahs(
        riwayahId: cleanRiwayah,
        surahNumber: surahNumber,
        ayahNumber: ayahNumber,
      );
      final hafsAyahs = mapping.requireHafsAyahs();
      final cacheKey =
          '${mapping.cacheToken}|$bookId|$cleanRiwayah|$surahNumber|$ayahNumber|$maxEntries';
      if (_ayahCache.containsKey(cacheKey)) {
        return _ayahCache[cacheKey];
      }
      final db = await _getOrOpenBookDatabase(bookId);
      if (db == null) return null;

      final tableRows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN "
        "('tafsir_entries', 'tafsir_entry_ayahs', 'ayat_tafsir')",
      );
      final tableNames = tableRows
          .map((row) => row['name'] as String?)
          .whereType<String>()
          .toSet();
      final hasRangeAwareSchema = tableNames.contains('tafsir_entries') &&
          tableNames.contains('tafsir_entry_ayahs');

      final blocks = <String>[];
      final seenTexts = <String>{};

      if (hasRangeAwareSchema) {
        final placeholders = List.filled(hafsAyahs.length, '?').join(',');
        final rows = await db.rawQuery(
          '''
          SELECT e.id AS id,
                 e.text AS text,
                 (SELECT MIN(x.ayah) FROM tafsir_entry_ayahs x
                   WHERE x.entry_id = e.id AND x.surah = ?) AS first_ayah,
                 (SELECT MAX(x.ayah) FROM tafsir_entry_ayahs x
                   WHERE x.entry_id = e.id AND x.surah = ?) AS last_ayah
          FROM tafsir_entries e
          INNER JOIN tafsir_entry_ayahs a ON a.entry_id = e.id
          WHERE a.surah = ? AND a.ayah IN ($placeholders)
          GROUP BY e.id
          ORDER BY e.part, e.page, e.id
          ''',
          [surahNumber, surahNumber, surahNumber, ...hafsAyahs],
        );

        var skipped = 0;
        for (final row in rows) {
          final cleaned = cleanHtml((row['text'] as String?) ?? '');
          if (cleaned.isEmpty || !seenTexts.add(cleaned)) continue;
          if (maxEntries > 0 && blocks.length >= maxEntries) {
            skipped++;
            continue;
          }
          final first = (row['first_ayah'] as num?)?.toInt();
          final last = (row['last_ayah'] as num?)?.toInt();
          final label = (first != null && last != null && first != last)
              ? '﴿ الآيات $first–$last ﴾\n'
              : '';
          blocks.add('$label$cleaned');
        }
        if (skipped > 0) {
          blocks.add('… يتبع $skipped صفحة أخرى من هذا المقطع.');
        }
      } else if (tableNames.contains('ayat_tafsir')) {
        for (final hAyah in hafsAyahs) {
          final rows = await db.query(
            'ayat_tafsir',
            columns: ['text'],
            where: 'surah = ? AND ayah = ?',
            whereArgs: [surahNumber, hAyah],
            limit: 1,
          );
          for (final row in rows) {
            final cleaned = cleanHtml((row['text'] as String?) ?? '');
            if (cleaned.isNotEmpty && seenTexts.add(cleaned)) blocks.add(cleaned);
          }
        }
      } else {
        return null;
      }

      if (blocks.isEmpty) return null;

      final result = blocks.join('\n\n---\n\n');
      if (_ayahCache.length >= 100) {
        _ayahCache.remove(_ayahCache.keys.first);
      }
      _ayahCache[cacheKey] = result;
      return result;
    } on AyahMappingException {
      rethrow;
    } catch (e) {
      debugPrint('Error getting tafsir for book $bookId: $e');
      return null;
    }
  }

  Future<void> close() async {
    for (final db in _openDatabases.values) {
      try {
        await db.close();
      } catch (_) {}
    }
    _openDatabases.clear();
    _ayahCache.clear();
  }
}
