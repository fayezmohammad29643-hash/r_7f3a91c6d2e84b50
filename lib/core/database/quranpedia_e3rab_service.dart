// ============================================================================
// FILE: lib/core/database/quranpedia_e3rab_service.dart
// Description: إدارة وتنزيل كتب إعراب القرآن من Supabase وقراءتها محلياً
// يحفظ الكتب كقواعد SQLite، ولا يفعّل أي كتاب افتراضياً.
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brotli/brotli.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'ayah_mapping_service.dart';
import 'ayah_mapping_result.dart';

/// بيانات كتاب إعراب متاح للتنزيل.
class QuranpediaE3rabBook {
  final String id;
  final String name;
  final String author;
  final String url;
  final String fileName;

  const QuranpediaE3rabBook({
    required this.id,
    required this.name,
    required this.author,
    required this.url,
    required this.fileName,
  });

  static const List<QuranpediaE3rabBook> allBooks = [
    QuranpediaE3rabBook(
      id: 'daass',
      name: 'إعراب القرآن للدعاس',
      author: 'مجموعة من المؤلفين',
      fileName: 'e3rab_al_daass.sqlite',
      url: 'https://vqtgwxpcynsqgnxltdid.supabase.co/storage/v1/object/public/E3rab/e3rab_al_daass.sqlite',
    ),
    QuranpediaE3rabBook(
      id: 'mujtaba',
      name: 'المجتبى من مشكل إعراب القرآن',
      author: 'أحمد بن محمد الخراط',
      fileName: 'e3rab_al_mujtaba.sqlite',
      url: 'https://vqtgwxpcynsqgnxltdid.supabase.co/storage/v1/object/public/E3rab/e3rab_al_mujtaba.sqlite',
    ),
    QuranpediaE3rabBook(
      id: 'nahhas',
      name: 'إعراب القرآن للنحاس',
      author: 'أبو جعفر أحمد بن محمد بن إسماعيل المصري النحوي',
      fileName: 'e3rab_al_nahhas.sqlite',
      url: 'https://vqtgwxpcynsqgnxltdid.supabase.co/storage/v1/object/public/E3rab/e3rab_al_nahhas.sqlite',
    ),
    QuranpediaE3rabBook(
      id: 'tibyan',
      name: 'التبيان في إعراب القرآن',
      author: 'أبو البقاء العكبري',
      fileName: 'e3rab_al_tibyan.sqlite',
      url: 'https://vqtgwxpcynsqgnxltdid.supabase.co/storage/v1/object/public/E3rab/e3rab_al_tibyan.sqlite',
    ),
  ];

  static QuranpediaE3rabBook? findById(String id) {
    for (final book in allBooks) {
      if (book.id == id) return book;
    }
    return null;
  }
}

class QuranpediaE3rabService {
  QuranpediaE3rabService._();
  static final QuranpediaE3rabService instance = QuranpediaE3rabService._();

  static const String _activeIdsKey = 'active_quranpedia_e3rab_book_ids';
  static const int _maxAyahCacheEntries = 96;

  List<String> _activeBookIds = <String>[];
  bool _initialized = false;
  Future<void>? _initializing;

  final Map<String, Database> _openDatabases = {};
  final Map<String, Future<Database?>> _openingDatabases = {};
  final Map<String, double> _downloadProgress = {};
  final Map<String, http.Client> _activeClients = {};
  final Map<String, String?> _ayahCache = <String, String?>{};

  String? _lastDownloadError;

  String? get lastDownloadError => _lastDownloadError;
  List<String> get activeBookIds => List.unmodifiable(_activeBookIds);

  bool isBookActive(String bookId) => _activeBookIds.contains(bookId);
  bool isDownloading(String bookId) => _downloadProgress.containsKey(bookId);
  double? getDownloadProgress(String bookId) => _downloadProgress[bookId];

  Future<void> init() {
    if (_initialized) return Future<void>.value();
    return _initializing ??= _initInternal();
  }

  Future<void> _initInternal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_activeIdsKey);
      final validIds = QuranpediaE3rabBook.allBooks.map((b) => b.id).toSet();
      final sanitized = <String>[];
      for (final raw in saved ?? const <String>[]) {
        final id = raw.trim();
        if (validIds.contains(id) && !sanitized.contains(id)) {
          sanitized.add(id);
        }
      }

      // لا توجد كتب نشطة افتراضياً؛ والقائمة الفارغة المخزنة اختيار صالح.
      _activeBookIds = sanitized;
      if (saved == null) await prefs.setStringList(_activeIdsKey, <String>[]);
    } catch (e) {
      debugPrint('QuranpediaE3rabService.init failed: $e');
      _activeBookIds = <String>[];
    } finally {
      _initialized = true;
      _initializing = null;
    }
  }

  Future<void> _saveActiveIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_activeIdsKey, _activeBookIds);
    } catch (e) {
      debugPrint('QuranpediaE3rabService: saving active books failed: $e');
    }
  }

  Future<Directory> _getBooksDirectory() async {
    final appDir = await getApplicationDocumentsDirectory();
    final directory = Directory(p.join(appDir.path, 'downloaded_e3rab'));
    if (!directory.existsSync()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  Future<String> _getBookPath(String bookId) async {
    final book = QuranpediaE3rabBook.findById(bookId);
    if (book == null) throw ArgumentError.value(bookId, 'bookId', 'Unknown e3rab book');
    final dir = await _getBooksDirectory();
    return p.join(dir.path, book.fileName);
  }

  Future<bool> isBookDownloaded(String bookId) async {
    if (QuranpediaE3rabBook.findById(bookId) == null) return false;
    try {
      final path = await _getBookPath(bookId);
      final file = File(path);
      return file.existsSync() && file.lengthSync() > 10000;
    } catch (_) {
      return false;
    }
  }

  Future<void> activateBook(String bookId) async {
    await init();
    if (QuranpediaE3rabBook.findById(bookId) == null) return;
    if (!await isBookDownloaded(bookId)) return;
    if (!_activeBookIds.contains(bookId)) {
      _activeBookIds.add(bookId);
      await _saveActiveIds();
    }
  }

  Future<void> deactivateBook(String bookId) async {
    await init();
    if (_activeBookIds.remove(bookId)) await _saveActiveIds();
  }

  Future<void> reorderActiveBooks(int oldIndex, int newIndex) async {
    await init();
    if (oldIndex < 0 || oldIndex >= _activeBookIds.length) return;
    if (newIndex < 0 || newIndex > _activeBookIds.length) return;
    final id = _activeBookIds.removeAt(oldIndex);
    _activeBookIds.insert(newIndex, id);
    await _saveActiveIds();
  }

  /// Downloads the prebuilt SQLite database and installs it only after validation.
  Future<bool> downloadBook(
    String bookId, {
    void Function(double progress)? onProgress,
  }) async {
    final book = QuranpediaE3rabBook.findById(bookId);
    if (book == null) {
      _lastDownloadError = 'الكتاب غير معروف.';
      return false;
    }
    if (_downloadProgress.containsKey(bookId)) {
      _lastDownloadError = 'هذا الكتاب قيد التنزيل بالفعل.';
      return false;
    }

    final client = http.Client();
    _activeClients[bookId] = client;
    _downloadProgress[bookId] = 0.0;
    _lastDownloadError = null;
    onProgress?.call(0.0);

    File? temporaryFile;
    try {
      final targetPath = await _getBookPath(bookId);
      temporaryFile = File('$targetPath.part');
      if (temporaryFile.existsSync()) await temporaryFile.delete();

      final request = http.Request('GET', Uri.parse(book.url));
      request.headers['User-Agent'] = 'Observant-App/1.0';
      request.headers['Accept'] = 'application/vnd.sqlite3, application/octet-stream, */*';

      final response = await client.send(request).timeout(
        const Duration(seconds: 45),
        onTimeout: () => throw TimeoutException('انتهت مهلة الاتصال بخادم التنزيل.'),
      );

      if (response.statusCode != 200) {
        try { await response.stream.drain<void>(); } catch (_) {}
        _lastDownloadError = 'تعذر تنزيل الكتاب (HTTP ${response.statusCode}).';
        return false;
      }

      final expectedLength = response.contentLength ?? 0;
      final sink = temporaryFile.openWrite();
      var received = 0;
      var lastProgress = 0.0;
      try {
        await for (final chunk in response.stream.timeout(const Duration(seconds: 45))) {
          sink.add(chunk);
          received += chunk.length;
          if (expectedLength > 0) {
            final progress = (received / expectedLength).clamp(0.0, 0.96).toDouble();
            if (progress - lastProgress >= 0.01) {
              lastProgress = progress;
              _downloadProgress[bookId] = progress;
              onProgress?.call(progress);
            }
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (!temporaryFile.existsSync() || temporaryFile.lengthSync() < 10000) {
        throw const FormatException('الملف الذي تم تنزيله فارغ أو غير مكتمل.');
      }

      _downloadProgress[bookId] = 0.97;
      onProgress?.call(0.97);
      await _validateDatabase(temporaryFile.path);

      // Replace the existing copy only after the downloaded database validates.
      final targetFile = File(targetPath);
      if (targetFile.existsSync()) await targetFile.delete();
      await temporaryFile.rename(targetPath);
      temporaryFile = null;

      _downloadProgress[bookId] = 1.0;
      onProgress?.call(1.0);
      _ayahCache.removeWhere((key, _) => key.startsWith('$bookId|'));
      _lastDownloadError = null;
      return true;
    } on TimeoutException catch (e) {
      _lastDownloadError = e.message ?? 'انتهت مهلة الاتصال بخادم التنزيل.';
      return false;
    } on SocketException catch (e) {
      _lastDownloadError = 'تعذر الاتصال بخادم التنزيل: ${e.message}';
      return false;
    } on FormatException catch (e) {
      _lastDownloadError = e.message;
      return false;
    } catch (e, stack) {
      _lastDownloadError = 'حدث خطأ أثناء تنزيل كتاب الإعراب أو التحقق منه.';
      debugPrint('QuranpediaE3rabService.downloadBook($bookId): $e\n$stack');
      return false;
    } finally {
      try {
        if (temporaryFile != null && temporaryFile.existsSync()) {
          await temporaryFile.delete();
        }
      } catch (_) {}
      _downloadProgress.remove(bookId);
      _activeClients.remove(bookId);
      client.close();
    }
  }

  Future<void> _validateDatabase(String path) async {
    Database? db;
    try {
      db = await openDatabase(path, readOnly: true);
      final rows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final tables = rows.map((r) => r['name'] as String?).whereType<String>().toSet();
      const required = {'book', 'entries', 'texts', 'ayah_entries', 'ayahs'};
      if (!tables.containsAll(required)) {
        throw const FormatException('قاعدة البيانات لا تحتوي على جداول الإعراب المطلوبة.');
      }
      final entryRows = await db.rawQuery('SELECT COUNT(*) AS count FROM entries');
      final textRows = await db.rawQuery('SELECT COUNT(*) AS count FROM texts');
      final entryCount = (entryRows.first['count'] as num?)?.toInt() ?? 0;
      final textCount = (textRows.first['count'] as num?)?.toInt() ?? 0;
      if (entryCount <= 0 || textCount <= 0) {
        throw const FormatException('قاعدة البيانات لا تحتوي على نصوص إعراب صالحة.');
      }
    } finally {
      if (db != null && db.isOpen) await db.close();
    }
  }

  Future<Database?> _getDatabase(String bookId) async {
    final existing = _openDatabases[bookId];
    if (existing != null && existing.isOpen) return existing;
    final inflight = _openingDatabases[bookId];
    if (inflight != null) return inflight;

    final future = () async {
      try {
        final path = await _getBookPath(bookId);
        final file = File(path);
        if (!file.existsSync() || file.lengthSync() < 10000) return null;
        final db = await openDatabase(path, readOnly: true);
        _openDatabases[bookId] = db;
        return db;
      } catch (e) {
        debugPrint('QuranpediaE3rabService: opening $bookId failed: $e');
        return null;
      } finally {
        _openingDatabases.remove(bookId);
      }
    }();
    _openingDatabases[bookId] = future;
    return future;
  }

  /// Fetches and joins all grammar records linked to this ayah. Coordinates are
  /// resolved through the same riwayah mapping service used by the other add-ons.
  Future<String?> getE3rabForAyah({
    required String bookId,
    required int surahNumber,
    required int ayahNumber,
    String riwayahId = 'hafs',
  }) async {
    await init();
    try {
      final cleanRiwayah = riwayahId.toLowerCase().trim();
      final mapping = await AyahMappingService.instance.resolveHafsAyahs(
        riwayahId: cleanRiwayah,
        surahNumber: surahNumber,
        ayahNumber: ayahNumber,
      );
      final hafsAyahs = mapping.requireHafsAyahs();
      final cacheKey =
          '${mapping.cacheToken}|$bookId|$cleanRiwayah|$surahNumber:$ayahNumber';
      if (_ayahCache.containsKey(cacheKey)) {
        final cached = _ayahCache.remove(cacheKey);
        _ayahCache[cacheKey] = cached;
        return cached;
      }
      final db = await _getDatabase(bookId);
      if (db == null) return null;

      final seenEntryIds = <int>{};
      final paragraphs = <String>[];
      for (final hafsAyah in hafsAyahs) {
        final rows = await db.rawQuery(
          '''
          SELECT e.id AS entry_id, t.text AS compressed_text
          FROM ayah_entries AS ae
          INNER JOIN entries AS e ON e.id = ae.entry_id
          INNER JOIN texts AS t ON t.id = e.text_id
          WHERE ae.surah = ? AND ae.ayah = ?
          ORDER BY ae.position ASC
          ''',
          [surahNumber, hafsAyah],
        );

        for (final row in rows) {
          final entryId = (row['entry_id'] as num?)?.toInt();
          if (entryId == null || !seenEntryIds.add(entryId)) continue;
          final rawBlob = row['compressed_text'];
          final Uint8List compressedBytes;
          if (rawBlob is Uint8List) {
            compressedBytes = rawBlob;
          } else if (rawBlob is List<int>) {
            compressedBytes = Uint8List.fromList(rawBlob);
          } else {
            continue;
          }
          final decompressed = brotli.decode(compressedBytes);
          final rawText = utf8.decode(decompressed);
          final cleaned = _cleanHtmlText(rawText);
          if (cleaned.isNotEmpty) paragraphs.add(cleaned);
        }
      }

      final result = paragraphs.isEmpty ? null : paragraphs.join('\n\n');
      if (_ayahCache.length >= _maxAyahCacheEntries) {
        _ayahCache.remove(_ayahCache.keys.first);
      }
      _ayahCache[cacheKey] = result;
      return result;
    } on AyahMappingException {
      rethrow;
    } catch (e, stack) {
      debugPrint('QuranpediaE3rabService.getE3rabForAyah($bookId, $surahNumber:$ayahNumber): $e\n$stack');
      return null;
    }
  }

  String _cleanHtmlText(String rawHtml) {
    if (rawHtml.isEmpty) return '';
    var text = rawHtml;
    text = text.replaceAll(RegExp(r'<\s*br\s*/?\s*>', caseSensitive: false), '\n');
    text = text.replaceAll(
      RegExp(r'</\s*(p|div|li|h[1-6]|tr|blockquote)\s*>', caseSensitive: false),
      '\n\n',
    );
    text = text.replaceAll(RegExp(r'<[^>]+>'), '');
    text = text
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&#160;', ' ')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&');
    text = text.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final code = int.tryParse(m.group(1)!);
      if (code == null || code < 0 || code > 0x10FFFF) return m.group(0)!;
      return String.fromCharCode(code);
    });
    text = text.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
      final code = int.tryParse(m.group(1)!, radix: 16);
      if (code == null || code < 0 || code > 0x10FFFF) return m.group(0)!;
      return String.fromCharCode(code);
    });
    text = text.replaceAll(RegExp(r'[ \t]+\n'), '\n');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }

  Future<void> close() async {
    for (final client in _activeClients.values) {
      client.close();
    }
    _activeClients.clear();
    for (final db in _openDatabases.values) {
      try {
        if (db.isOpen) await db.close();
      } catch (_) {}
    }
    _openDatabases.clear();
    _ayahCache.clear();
  }
}
