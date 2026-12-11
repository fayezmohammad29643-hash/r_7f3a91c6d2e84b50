// ============================================================================
// FILE: lib/core/database/tafsir_db_service.dart
// Description: خدمة إدارة قاعدة بيانات تفسير السعدي (ar.saddi.sqlite) وفك ضغط Brotli
// التعديلات الهندسية والمعمارية:
// 1. إضافة Completer Lock لمنع سباق البيانات (Race Conditions) أثناء التهيئة المتزامنة.
// 2. التكامل مع النسخة الجديدة من AyahMappingService لدعم روايات ورش، قالون، والدوري.
// 3. منع تكرار مقطع التفسير عند اشتراك آيات حفص المتعددة في نفس المرجع عبر (text_id).
// 4. فك ضغط Brotli المباشر بترميز UTF-8 الصريح دون المساس بالتشكيل أو الأقواس.
// 5. كاش LRU متطور في الذاكرة (سعة 50 تفسيراً) مفهرس برمز الرواية والسورة والآية.
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:brotli/brotli.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'ayah_mapping_service.dart';

class TafsirDbService {
  TafsirDbService._();
  static final TafsirDbService instance = TafsirDbService._();

  static const String _assetDbPath = 'assets/data/ar.saddi.sqlite';
  static const String _localDbFileName = 'ar.saddi.sqlite';
  static const int _maxCacheSize = 50;

  Database? _db;
  Completer<Database>? _dbInitCompleter;

  // كاش في الذاكرة: مفتاحه "riwayahId_surah_ayah"
  final Map<String, String> _lruCache = {};

  /// تهيئة وفتح قاعدة البيانات بأمان مع منع سباق الفتح المتزامن
  Future<Database> _getOrOpenDatabase() async {
    if (_db != null && _db!.isOpen) {
      return _db!;
    }

    if (_dbInitCompleter != null) {
      return _dbInitCompleter!.future;
    }

    _dbInitCompleter = Completer<Database>();

    try {
      final databasesPath = await getDatabasesPath();
      final dbPath = p.join(databasesPath, _localDbFileName);

      final exists = await databaseExists(dbPath);
      bool shouldCopy = !exists;

      if (exists) {
        final file = File(dbPath);
        // التأكد من أن الملف ليس تالفاً أو فارغاً (حجمه الطبيعي ~2.54MB)
        if (file.lengthSync() < 10000) {
          shouldCopy = true;
          try {
            file.deleteSync();
          } catch (_) {}
        }
      }

      if (shouldCopy) {
        await Directory(p.dirname(dbPath)).create(recursive: true);
        final byteData = await rootBundle.load(_assetDbPath);
        final bytes = byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        );
        await File(dbPath).writeAsBytes(bytes, flush: true);
        debugPrint('TafsirDbService: copied ar.saddi.sqlite successfully to $dbPath');
      }

      _db = await openDatabase(dbPath, readOnly: true);
      _dbInitCompleter!.complete(_db!);
      return _db!;
    } catch (e, st) {
      _dbInitCompleter!.completeError(e, st);
      debugPrint('TafsirDbService: failed to open database: $e\n$st');
      rethrow;
    } finally {
      _dbInitCompleter = null;
    }
  }

  /// جلب تفسير آية محددة بناءً على الرواية الحالية مع فك ضغط Brotli
  /// يعيد النص العربي الأصلي كاملاً بالتشكيل والأقواس دون أي تشويه أو تكرار.
  Future<String?> getTafsir({
    required int surahNumber,
    required int ayahNumber,
    String riwayahId = 'hafs',
  }) async {
    final cleanRiwayah = riwayahId.toLowerCase().trim();
    final cacheKey = '${cleanRiwayah}_${surahNumber}_$ayahNumber';

    // 1. التحقق من الكاش في الذاكرة أولاً
    if (_lruCache.containsKey(cacheKey)) {
      final cachedText = _lruCache.remove(cacheKey)!;
      _lruCache[cacheKey] = cachedText;
      return cachedText;
    }

    try {
      // 2. ترجمة آية الرواية الحالية إلى قائمة آيات حفص المناظرة
      final List<int> hafsAyahs = await AyahMappingService.instance.getHafsAyahs(
        riwayahId: cleanRiwayah,
        surahNumber: surahNumber,
        ayahNumber: ayahNumber,
      );

      if (hafsAyahs.isEmpty) {
        return null;
      }

      final db = await _getOrOpenDatabase();
      final Set<int> seenTextIds = {};
      final List<String> paragraphs = [];

      // 3. جلب نصوص التفسير لآيات حفص مع منع تكرار نفس text_id
      for (final hAyah in hafsAyahs) {
        final List<Map<String, dynamic>> rows = await db.rawQuery(
          '''
          SELECT t.id, t.text
          FROM ayah a
          JOIN texts t ON t.id = a.text_id
          WHERE a.surah = ? AND a.ayah = ?
          LIMIT 1
          ''',
          [surahNumber, hAyah],
        );

        if (rows.isNotEmpty) {
          final textId = (rows.first['id'] as num).toInt();

          // التحقق من عدم تكرار نفس المقطع التفسيري المشترك
          if (!seenTextIds.contains(textId)) {
            seenTextIds.add(textId);

            final rawBlob = rows.first['text'];
            Uint8List compressedBytes;

            if (rawBlob is Uint8List) {
              compressedBytes = rawBlob;
            } else if (rawBlob is List<int>) {
              compressedBytes = Uint8List.fromList(rawBlob);
            } else {
              continue;
            }

            // فك ضغط Brotli الصريح بترميز UTF-8 الأصلي
            final decompressedBytes = brotli.decode(compressedBytes);
            final decodedText = utf8.decode(decompressedBytes);

            if (decodedText.trim().isNotEmpty) {
              paragraphs.add(decodedText);
            }
          }
        }
      }

      if (paragraphs.isEmpty) {
        return null;
      }

      // 4. دمج الفقرات في حال تعدد مراجع حفص بنسق مرتب ونظيف
      final combinedTafsir = paragraphs.join('\n\n');

      // 5. حفظ الناتج في الكاش مع مراعاة السعة القصوى
      if (_lruCache.length >= _maxCacheSize) {
        _lruCache.remove(_lruCache.keys.first);
      }
      _lruCache[cacheKey] = combinedTafsir;

      return combinedTafsir;
    } catch (e, st) {
      debugPrint('TafsirDbService getTafsir error for $cleanRiwayah $surahNumber:$ayahNumber: $e\n$st');
      return null;
    }
  }

  /// مسح الكاش إن لزم الأمر لتحرير الذاكرة
  void clearCache() {
    _lruCache.clear();
  }

  /// إغلاق قاعدة البيانات
  Future<void> close() async {
    if (_db != null) {
      try {
        await _db!.close();
        _db = null;
      } catch (_) {}
    }
  }
}
