// ============================================================================
// FILE: lib/core/database/asbab_db_service.dart
// Description: خدمة إدارة قواعد بيانات أسباب نزول القرآن (الصحيح المسند + الواحدي)
// مع فك ضغط Brotli وتطهير وسوم HTML ومطابقة آيات الروايات وكاش LRU
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'package:brotli/brotli.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'ayah_mapping_service.dart';
import 'ayah_mapping_result.dart';
import 'supabase_other_storage_service.dart';

class AsbabDbService {
  AsbabDbService._();
  static final AsbabDbService instance = AsbabDbService._();

  static const String _wahidiLocalDbFileName = 'asbab_al_wahidi.sqlite';

  static const String _sahihLocalDbFileName = 'sahih_asbab_al_nuzul.sqlite';

  static const int _maxCacheSize = 50;

  Database? _wahidiDb;
  Completer<Database>? _wahidiInitCompleter;

  Database? _sahihDb;
  Completer<Database>? _sahihInitCompleter;

  // كاش في الذاكرة: مفتاحه "book_riwayahId_surah_ayah"
  final Map<String, String> _lruCache = {};

  /// تهيئة وفتح قاعدة أسباب النزول للواحدي
  Future<Database> _getOrOpenWahidiDatabase() async {
    if (_wahidiDb != null && _wahidiDb!.isOpen) {
      return _wahidiDb!;
    }

    if (_wahidiInitCompleter != null) {
      return _wahidiInitCompleter!.future;
    }

    _wahidiInitCompleter = Completer<Database>();

    try {
      final db = await _downloadAndOpenDb(fileName: _wahidiLocalDbFileName);
      _wahidiDb = db;
      _wahidiInitCompleter!.complete(db);
      return db;
    } catch (e, st) {
      _wahidiInitCompleter!.completeError(e, st);
      debugPrint('AsbabDbService: failed to open Wahidi DB: $e\n$st');
      rethrow;
    } finally {
      _wahidiInitCompleter = null;
    }
  }

  /// تهيئة وفتح قاعدة الصحيح المسند من أسباب النزول
  Future<Database> _getOrOpenSahihDatabase() async {
    if (_sahihDb != null && _sahihDb!.isOpen) {
      return _sahihDb!;
    }

    if (_sahihInitCompleter != null) {
      return _sahihInitCompleter!.future;
    }

    _sahihInitCompleter = Completer<Database>();

    try {
      final db = await _downloadAndOpenDb(fileName: _sahihLocalDbFileName);
      _sahihDb = db;
      _sahihInitCompleter!.complete(db);
      return db;
    } catch (e, st) {
      _sahihInitCompleter!.completeError(e, st);
      debugPrint('AsbabDbService: failed to open Sahih DB: $e\n$st');
      rethrow;
    } finally {
      _sahihInitCompleter = null;
    }
  }

  /// تنزيل قاعدة أسباب النزول عند أول استعمال، ثم فتحها محلياً للقراءة فقط.
  Future<Database> _downloadAndOpenDb({required String fileName}) async {
    final databasesPath = await getDatabasesPath();
    final dbPath = p.join(databasesPath, fileName);

    final localFile = await SupabaseOtherStorageService.ensureLocalFile(
      storagePath: fileName,
      localPath: dbPath,
      description: 'قاعدة بيانات أسباب النزول ($fileName)',
      validate: _validateAsbabDatabase,
    );

    return openDatabase(localFile.path, readOnly: true);
  }

  /// رفض أي ملف غير مكتمل أو لا يحتوي الجداول التي تعتمد عليها الاستعلامات.
  Future<void> _validateAsbabDatabase(String path) async {
    final database = await openDatabase(path, readOnly: true);
    try {
      final rows = await database.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final tables = rows
          .map((row) => (row['name'] as String?)?.toLowerCase())
          .whereType<String>()
          .toSet();
      const requiredTables = {'ayah_links', 'asbab', 'texts'};
      if (!requiredTables.every(tables.contains)) {
        throw const FormatException(
          'قاعدة أسباب النزول لا تحتوي البنية المطلوبة.',
        );
      }
    } finally {
      await database.close();
    }
  }

  /// تطهير وسوم الـ HTML وتحويل الفواصل النصية إلى نسق مقروء ونظيف
  static String _cleanHtmlText(String rawHtml) {
    if (rawHtml.isEmpty) return '';

    var text = rawHtml;

    text = text.replaceAll(RegExp(r'<(br|BR)\s*/?>'), '\n');
    text = text.replaceAll(RegExp(r'</(p|P|div|DIV)>'), '\n\n');
    text = text.replaceAll(RegExp(r'<(p|P|div|DIV)[^>]*>'), '');
    text = text.replaceAll(RegExp(r'<[^>]+>'), '');

    text = text.replaceAll('&nbsp;', ' ');
    text = text.replaceAll('&quot;', '"');
    text = text.replaceAll('&apos;', '\'');
    text = text.replaceAll('&amp;', '&');
    text = text.replaceAll('&lt;', '<');
    text = text.replaceAll('&gt;', '>');

    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');

    return text.trim();
  }

  /// خط استعلام موحد للبحث في قاعدة محددة وفك ضغط Brotli
  Future<String?> _queryAsbabCore({
    required Database db,
    required String cachePrefix,
    required int surahNumber,
    required int ayahNumber,
    required String riwayahId,
  }) async {
    final cleanRiwayah = riwayahId.toLowerCase().trim();

    try {
      final mapping = await AyahMappingService.instance.resolveHafsAyahs(
        riwayahId: cleanRiwayah,
        surahNumber: surahNumber,
        ayahNumber: ayahNumber,
      );
      final hafsAyahs = mapping.requireHafsAyahs();
      final cacheKey =
          '${mapping.cacheToken}|$cachePrefix|$cleanRiwayah|$surahNumber|$ayahNumber';
      if (_lruCache.containsKey(cacheKey)) {
        final cachedText = _lruCache.remove(cacheKey)!;
        _lruCache[cacheKey] = cachedText;
        return cachedText;
      }

      final Set<int> seenTextIds = {};
      final List<String> paragraphs = [];

      for (final hAyah in hafsAyahs) {
        final List<Map<String, dynamic>> rows = await db.rawQuery(
          '''
          SELECT
              a.id AS asbab_id,
              t.id AS text_id,
              t.text AS compressed_text
          FROM ayah_links AS l
          JOIN asbab AS a ON a.id = l.asbab_id
          JOIN texts AS t ON t.id = a.text_id
          WHERE l.surah = ? AND l.ayah = ?
          ORDER BY a.id ASC
          ''',
          [surahNumber, hAyah],
        );

        for (final row in rows) {
          final textId = (row['text_id'] as num).toInt();

          if (!seenTextIds.contains(textId)) {
            seenTextIds.add(textId);

            final rawBlob = row['compressed_text'];
            Uint8List compressedBytes;

            if (rawBlob is Uint8List) {
              compressedBytes = rawBlob;
            } else if (rawBlob is List<int>) {
              compressedBytes = Uint8List.fromList(rawBlob);
            } else {
              continue;
            }

            final decompressedBytes = brotli.decode(compressedBytes);
            final decodedRaw = utf8.decode(decompressedBytes);

            final cleanText = _cleanHtmlText(decodedRaw);
            if (cleanText.isNotEmpty) {
              paragraphs.add(cleanText);
            }
          }
        }
      }

      if (paragraphs.isEmpty) {
        return null;
      }

      final combinedText = paragraphs.join('\n\n---\n\n');

      if (_lruCache.length >= _maxCacheSize) {
        _lruCache.remove(_lruCache.keys.first);
      }
      _lruCache[cacheKey] = combinedText;

      return combinedText;
    } on AyahMappingException {
      rethrow;
    } catch (e, st) {
      debugPrint('AsbabDbService error [$cachePrefix] $surahNumber:$ayahNumber: $e\n$st');
      return null;
    }
  }

  /// 1. جلب أسباب النزول من كتاب "الصحيح المسند من أسباب النزول"
  Future<String?> getSahihAsbab({
    required int surahNumber,
    required int ayahNumber,
    String riwayahId = 'hafs',
  }) async {
    final db = await _getOrOpenSahihDatabase();
    return _queryAsbabCore(
      db: db,
      cachePrefix: 'sahih',
      surahNumber: surahNumber,
      ayahNumber: ayahNumber,
      riwayahId: riwayahId,
    );
  }

  /// 2. جلب أسباب النزول من كتاب "أسباب نزول القرآن للواحدي"
  Future<String?> getWahidiAsbab({
    required int surahNumber,
    required int ayahNumber,
    String riwayahId = 'hafs',
  }) async {
    final db = await _getOrOpenWahidiDatabase();
    return _queryAsbabCore(
      db: db,
      cachePrefix: 'wahidi',
      surahNumber: surahNumber,
      ayahNumber: ayahNumber,
      riwayahId: riwayahId,
    );
  }

  /// دالة متوافقة مع الكود السابق تشير إلى الواحدي
  Future<String?> getAsbab({
    required int surahNumber,
    required int ayahNumber,
    String riwayahId = 'hafs',
  }) {
    return getWahidiAsbab(
      surahNumber: surahNumber,
      ayahNumber: ayahNumber,
      riwayahId: riwayahId,
    );
  }

  /// مسح الكاش المؤقت
  void clearCache() {
    _lruCache.clear();
  }

  /// إغلاق قواعد البيانات
  Future<void> close() async {
    if (_wahidiDb != null) {
      try {
        await _wahidiDb!.close();
        _wahidiDb = null;
      } catch (_) {}
    }
    if (_sahihDb != null) {
      try {
        await _sahihDb!.close();
        _sahihDb = null;
      } catch (_) {}
    }
  }
}
