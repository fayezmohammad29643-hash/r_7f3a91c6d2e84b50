// ============================================================================
// FILE: lib/core/database/ayah_mapping_service.dart
// Description: خدمة جسر التعيين اللحظي بين روايات القرآن وترقيم حفص للملحقات
// التعديلات الهندسية المعمارية:
// 1. التوافق التام مع الجدول الجديد (ayah_hafs_map) والمعرفات الجديدة (ورش: 2، قالون: 3، الدوري: 4).
// 2. فحص ذاتي ذكي للبنية (Self-Healing): استبدال الملف القديم العالق في هاتف المستخدم بالملف الجديد تلقائياً.
// 3. قفل غير متزامن (Completer Lock) لمنع سباق البيانات (Race Conditions) عند تعدد طلبات الفتح المتزامنة.
// 4. استعلام تصاعدي (ORDER BY hafs_ayah ASC) لحالات الآيات المتعددة (covers_multiple).
// 5. كاش LRU خفيف وسريع في الذاكرة (100 عنصر) يمنع استهلاك موارد المعالج.
// ============================================================================

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'supabase_other_storage_service.dart';

class AyahMappingService {
  AyahMappingService._();
  static final AyahMappingService instance = AyahMappingService._();

  static const String _localDbFileName = 'ayah_mapping.sqlite';
  static const int _maxCacheSize = 100;

  Database? _db;
  Completer<Database>? _dbInitCompleter;

  // كاش في الذاكرة: مفتاحه "riwayahId_surah_ayah" والقيمة هي قائمة آيات حفص المقابلة
  final Map<String, List<int>> _mappingCache = {};

  /// مطابقة معرف الرواية في التطبيق مع edition_id المعتمد بالقاعدة الجديدة
  int? _resolveEditionId(String riwayahId) {
    switch (riwayahId.toLowerCase().trim()) {
      case 'hafs':
        return 1; // hafs-6236
      case 'warsh':
        return 2; // warsh-6213
      case 'qaloun':
      case 'qalun':
        return 3; // qalun-6214
      case 'douri':
        return 4; // douri-6217
      default:
        return null;
    }
  }

  /// تنزيل قاعدة المطابقة عند أول حاجة إليها، والتحقق من بنيتها قبل تثبيتها.
  Future<Database> _getOrOpenDatabase() async {
    if (_db != null && _db!.isOpen) {
      return _db!;
    }

    // صمام أمان لمنع التنافس (Race Condition) عند استدعاء الدالة بالتوازي.
    if (_dbInitCompleter != null) {
      return _dbInitCompleter!.future;
    }

    _dbInitCompleter = Completer<Database>();

    try {
      final databasesPath = await getDatabasesPath();
      final dbPath = p.join(databasesPath, _localDbFileName);
      final localFile = await SupabaseOtherStorageService.ensureLocalFile(
        storagePath: _localDbFileName,
        localPath: dbPath,
        description: 'قاعدة مطابقة أرقام الآيات',
        validate: _validateMappingDatabase,
      );

      _db = await openDatabase(localFile.path, readOnly: true);
      _dbInitCompleter!.complete(_db!);
      return _db!;
    } catch (e, st) {
      _dbInitCompleter!.completeError(e, st);
      debugPrint('AyahMappingService open error: $e\n$st');
      rethrow;
    } finally {
      _dbInitCompleter = null;
    }
  }

  Future<void> _validateMappingDatabase(String path) async {
    final database = await openDatabase(path, readOnly: true);
    try {
      final rows = await database.rawQuery(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='ayah_hafs_map' LIMIT 1",
      );
      if (rows.isEmpty) {
        throw const FormatException(
          'قاعدة مطابقة الآيات لا تحتوي جدول ayah_hafs_map المطلوب.',
        );
      }
    } finally {
      await database.close();
    }
  }

  /// إرجاع قائمة أرقام آيات حفص المقابلة لآية الرواية الحالية
  /// إذا كانت الرواية حفص: يتم إرجاع [ayahNumber] فوراً دون أي استعلام.
  /// إذا كانت رواية أخرى: يتم الاستعلام عن كافة المراجع بالترتيب التصاعدي.
  Future<List<int>> getHafsAyahs({
    required String riwayahId,
    required int surahNumber,
    required int ayahNumber,
  }) async {
    final cleanRiwayah = riwayahId.toLowerCase().trim();

    // 1. التجاوز السريع لرواية حفص (Zero-I/O)
    if (cleanRiwayah == 'hafs') {
      return [ayahNumber];
    }

    final editionId = _resolveEditionId(cleanRiwayah);
    // إذا كانت رواية غير مدعومة بالخريطة، نرجع الآية نفسها كإجراء وقائي
    if (editionId == null) {
      return [ayahNumber];
    }

    final cacheKey = '${cleanRiwayah}_${surahNumber}_$ayahNumber';

    // 2. التحقق من الكاش في الذاكرة
    if (_mappingCache.containsKey(cacheKey)) {
      final cachedList = _mappingCache.remove(cacheKey)!;
      _mappingCache[cacheKey] = cachedList;
      return cachedList;
    }

    try {
      final db = await _getOrOpenDatabase();

      // 3. استعلام خريطة الآيات من الجدول الجديد ayah_hafs_map
      final List<Map<String, dynamic>> rows = await db.rawQuery(
        '''
        SELECT hafs_ayah
        FROM ayah_hafs_map
        WHERE edition_id = ? AND surah = ? AND ayah = ?
        ORDER BY hafs_ayah ASC
        ''',
        [editionId, surahNumber, ayahNumber],
      );

      List<int> resultAyahs;

      if (rows.isNotEmpty) {
        resultAyahs = rows
            .map((r) => (r['hafs_ayah'] as num).toInt())
            .toList();
      } else {
        // في حال عدم وجود مطابقة، نستخدم نفس رقم الآية كـ fallback آمن
        resultAyahs = [ayahNumber];
      }

      // 4. الحفظ في الكاش مع مراعاة الحجم الأقصى (LRU Cache)
      if (_mappingCache.length >= _maxCacheSize) {
        _mappingCache.remove(_mappingCache.keys.first);
      }
      _mappingCache[cacheKey] = resultAyahs;

      return resultAyahs;
    } catch (e, st) {
      debugPrint('AyahMappingService error for $cleanRiwayah $surahNumber:$ayahNumber: $e\n$st');
      return [ayahNumber];
    }
  }

  /// مسح الكاش المؤقت
  void clearCache() {
    _mappingCache.clear();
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
