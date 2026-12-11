import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../models/dhikr_model.dart';

/// خدمة تحميل وإدارة والبحث في بيانات الأذكار مع دعم المعالجة الذاتية للـ JSON
class DhikrService {
  DhikrService._();
  static final DhikrService instance = DhikrService._();

  List<DhikrItem>? _cachedDhikrs;

  /// المسارات المحتملة لملف البيانات لتفادي مشكلات اختلاف حالة الأحرف
  static const List<String> _candidateAssetPaths = [
    'assets/data/muslim_life.json',
    'assets/data/Muslim_life.json',
  ];

  /// تنظيف وتطهير نص الـ JSON من أي تعليقات (Comments) أو أخطاء صياغة غير متوافقة
  static String _sanitizeJsonString(String raw) {
    var text = raw;

    // 1. إزالة أي علامة BOM في بداية الملف إن وجدت
    if (text.startsWith('\uFEFF')) {
      text = text.substring(1);
    }

    // 2. إزالة التعليقات متعددة الأسطر /* ... */
    text = text.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');

    // 3. إزالة تعليقات السطر الواحد // ...
    text = text.replaceAll(RegExp(r'//[^\n\r]*'), '');

    // 4. إزالة الفواصل الزائدة قبل إغلاق المصفوفات أو الكائنات (Trailing Commas)
    text = text.replaceAll(RegExp(r',\s*([\]}])'), r'$1');

    return text.trim();
  }

  /// تطبيع النصوص العربية لتسهيل البحث الدقيق (تجريد التشكيل وتوحيد الهمزات)
  static String normalizeArabic(String text) {
    var output = text;

    // إزالة علامات التشكيل
    output = output.replaceAll(RegExp(r'[\u064B-\u065F\u0670]'), '');

    // توحيد أشكال الألف
    output = output.replaceAll(RegExp(r'[إأآٱ]'), 'ا');

    // توحيد الياء والتاء المربوطة
    output = output.replaceAll('ى', 'ي');
    output = output.replaceAll('ة', 'ه');

    return output.toLowerCase().trim();
  }

  /// تحميل جميع الأذكار من الحزمة مع التطهير والتخزين المؤقت
  Future<List<DhikrItem>> loadAllDhikrs() async {
    if (_cachedDhikrs != null && _cachedDhikrs!.isNotEmpty) {
      return _cachedDhikrs!;
    }

    String? jsonString;
    dynamic lastError;

    for (final path in _candidateAssetPaths) {
      try {
        jsonString = await rootBundle.loadString(path);
        if (jsonString.isNotEmpty) {
          break;
        }
      } catch (e) {
        lastError = e;
      }
    }

    if (jsonString == null || jsonString.isEmpty) {
      debugPrint('DhikrService: Failed to load asset JSON. Last error: $lastError');
      return [];
    }

    try {
      // تطهير النص قبل التمرير إلى json.decode
      final sanitizedString = _sanitizeJsonString(jsonString);
      final dynamic decoded = json.decode(sanitizedString);

      if (decoded is List) {
        _cachedDhikrs = decoded
            .whereType<Map<String, dynamic>>()
            .map((item) => DhikrItem.fromJson(item))
            .toList();
      } else if (decoded is Map<String, dynamic> && decoded['data'] is List) {
        _cachedDhikrs = (decoded['data'] as List)
            .whereType<Map<String, dynamic>>()
            .map((item) => DhikrItem.fromJson(item))
            .toList();
      } else {
        _cachedDhikrs = [];
      }

      return _cachedDhikrs!;
    } catch (e, st) {
      debugPrint('DhikrService: JSON parsing exception: $e\n$st');
      return [];
    }
  }

  /// جلب الأذكار مجمعة حسب التصنيف (مع الحفاظ على ترتيب الورود)
  Future<Map<String, List<DhikrItem>>> getDhikrsGroupedByCategory() async {
    final list = await loadAllDhikrs();
    final Map<String, List<DhikrItem>> grouped = {};

    for (final item in list) {
      final categoryName = item.category.isNotEmpty ? item.category : 'أذكار عامة';
      grouped.putIfAbsent(categoryName, () => []).add(item);
    }

    return grouped;
  }

  /// دالة البحث الفوري في الأذكار عبر النصوص، الشروح، المصادر، والكلمات الدلالية
  Future<List<DhikrItem>> searchDhikrs(String rawQuery) async {
    final query = normalizeArabic(rawQuery);
    if (query.isEmpty) return [];

    final list = await loadAllDhikrs();
    final List<DhikrItem> results = [];

    for (final item in list) {
      final zekrNorm = normalizeArabic(item.zekr);
      final catNorm = normalizeArabic(item.category);
      final searchNorm = normalizeArabic(item.search);
      final descNorm = normalizeArabic(item.description);
      final refNorm = normalizeArabic(item.reference);
      final enSearch =
          '${item.translation.toLowerCase()} ${item.categoryEn.toLowerCase()} ${item.searchEn.toLowerCase()}';

      if (zekrNorm.contains(query) ||
          catNorm.contains(query) ||
          searchNorm.contains(query) ||
          descNorm.contains(query) ||
          refNorm.contains(query) ||
          enSearch.contains(rawQuery.toLowerCase())) {
        results.add(item);
      }
    }

    return results;
  }

  /// مسح الكاش
  void clearCache() {
    _cachedDhikrs = null;
  }
}
