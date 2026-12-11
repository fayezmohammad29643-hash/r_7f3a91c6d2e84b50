// مساعدة لتهيئة وفتح قاعدة بيانات المدن من مجلد assets إلى مجلد قواعد البيانات المحلي
// - ينسخ assets/data/cities.db إلى المسار المحلي إن لم تكن موجودة
// - يفتح قاعدة البيانات ويحتفظ بها كـ singleton للاستخدام اللاحق
//
// متطلبات: وجود ملف assets/data/cities.db مضافاً في pubspec.yaml تحت assets:
//
// flutter:
//   assets:
//     - assets/data/cities.db
//
// ملاحظة: إذا فضلت عدم تضمين ملف DB في الريبو، سأضع بدلاً منه عملية إنشاء من JSON لاحقاً.

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';

class DBHelper {
  DBHelper._();

  static Database? _db;
  static const String _dbFileName = 'cities.db';
  static const String _assetPath = 'assets/data/cities.db';

  /// تهيئة قاعدة البيانات: نسخ من assets إذا لم تكن موجودة ثم فتحها.
  static Future<Database> initAndGetDatabase() async {
    if (_db != null && _db!.isOpen) return _db!;

    final databasesPath = await getDatabasesPath();
    final dbPath = join(databasesPath, _dbFileName);

    // إذا كانت القاعدة غير موجودة في المسار المحلي، حاول نسخها من assets
    final exists = await databaseExists(dbPath);
    if (!exists) {
      try {
        // تأكد من وجود مجلد الوجهة
        try {
          await Directory(dirname(dbPath)).create(recursive: true);
        } catch (_) {}

        // حمل الملف الثنائي من assets
        final byteData = await rootBundle.load(_assetPath);
        final bytes = byteData.buffer.asUint8List();

        // اكتب الملف إلى المسار المحلي
        final file = File(dbPath);
        await file.writeAsBytes(bytes, flush: true);
        debugPrint('DBHelper: copied asset DB to $dbPath');
      } catch (e, st) {
        debugPrint('DBHelper: failed to copy DB from assets — $e\n$st');
        // إذا فشل النسخ من assets، لا نستطيع المتابعة لفتح DB
        rethrow;
      }
    } else {
      debugPrint('DBHelper: database already exists at $dbPath');
    }

    // افتح القاعدة كقراءة فقط إن أمكن لتأمينها ضد الكتابة العرضية
    try {
      _db = await openDatabase(dbPath, readOnly: true);
      debugPrint('DBHelper: opened database at $dbPath (readOnly)');
      return _db!;
    } catch (e, st) {
      debugPrint('DBHelper: failed to open database — $e\n$st');
      rethrow;
    }
  }

  /// احصل على مثيل قاعدة البيانات المفتوح (يفتحها إذا لم تكن مفتوحة)
  static Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    return await initAndGetDatabase();
  }

  /// أغلق قاعدة البيانات إذا كانت مفتوحة
  static Future<void> close() async {
    if (_db != null) {
      try {
        await _db!.close();
        _db = null;
        debugPrint('DBHelper: database closed');
      } catch (e) {
        debugPrint('DBHelper: error closing database — $e');
      }
    }
  }
}
