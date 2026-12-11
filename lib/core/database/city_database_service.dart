import 'dart:async';
import 'package:flutter/foundation.dart';
import 'db_helper.dart';

/// نموذج الدولة
class CountryItem {
  final String nameAr;
  final String nameEn;
  final String code;

  const CountryItem({
    required this.nameAr,
    required this.nameEn,
    required this.code,
  });

  String localizedName(String langCode) {
    if (langCode == 'ar') {
      return nameAr.isNotEmpty ? nameAr : nameEn;
    }
    return nameEn.isNotEmpty ? nameEn : nameAr;
  }
}

/// نموذج المحافظة أو الولاية
class StateLocation {
  final int id;
  final String nameAr;
  final String nameEn;
  final String countryCode;
  final String countryAr;
  final String countryEn;
  final double latitude;
  final double longitude;

  const StateLocation({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.countryCode,
    required this.countryAr,
    required this.countryEn,
    required this.latitude,
    required this.longitude,
  });

  String localizedName(String langCode) {
    if (langCode == 'ar') {
      return nameAr.isNotEmpty ? nameAr : nameEn;
    }
    return nameEn.isNotEmpty ? nameEn : nameAr;
  }
}

/// نموذج المنطقة أو المدينة
class CityLocation {
  final int id;
  final String nameAr;
  final String nameEn;
  final int stateId;
  final String countryCode;
  final String countryAr;
  final String countryEn;
  final double latitude;
  final double longitude;

  const CityLocation({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.stateId,
    required this.countryCode,
    required this.countryAr,
    required this.countryEn,
    required this.latitude,
    required this.longitude,
  });

  String localizedName(String langCode) {
    if (langCode == 'ar') {
      return nameAr.isNotEmpty ? nameAr : nameEn;
    }
    return nameEn.isNotEmpty ? nameEn : nameAr;
  }

  String localizedCountry(String langCode) {
    if (langCode == 'ar') {
      return countryAr.isNotEmpty ? countryAr : countryEn;
    }
    return countryEn.isNotEmpty ? countryEn : countryAr;
  }
}

/// خدمة إدارة واستعلام قاعدة بيانات المواقع الهرمية
class CityDatabaseService {
  CityDatabaseService._();

  /// 1. جلب قائمة الدول المتاحة
  static Future<List<CountryItem>> getCountries({String language = 'ar'}) async {
    try {
      final db = await DBHelper.database;
      final isAr = language == 'ar';

      final rows = await db.rawQuery('''
        SELECT DISTINCT country_ar, country_en, country_code
        FROM states
        WHERE country_ar IS NOT NULL AND TRIM(country_ar) != ''
        ORDER BY ${isAr ? "country_ar ASC" : "country_en ASC"}
      ''');

      return rows.map((r) {
        return CountryItem(
          nameAr: (r['country_ar'] as String?) ?? '',
          nameEn: (r['country_en'] as String?) ?? '',
          code: (r['country_code'] as String?) ?? '',
        );
      }).toList();
    } catch (e) {
      debugPrint('CityDatabaseService.getCountries error: $e');
      return [];
    }
  }

  /// 2. جلب محافظات دولة محددة
  static Future<List<StateLocation>> getStatesByCountry(
    String countryCode, {
    String language = 'ar',
  }) async {
    final isAr = language == 'ar';
    try {
      final db = await DBHelper.database;
      final rows = await db.rawQuery('''
        SELECT id, name_ar, name_en, country_code, country_ar, country_en, latitude, longitude
        FROM states
        WHERE country_code = ? OR country_ar = ? OR country_en = ?
        ORDER BY ${isAr ? "name_ar ASC" : "name_en ASC"}
      ''', [countryCode, countryCode, countryCode]);

      return rows.map((r) {
        return StateLocation(
          id: (r['id'] as num?)?.toInt() ?? 0,
          nameAr: (r['name_ar'] as String?) ?? '',
          nameEn: (r['name_en'] as String?) ?? '',
          countryCode: (r['country_code'] as String?) ?? '',
          countryAr: (r['country_ar'] as String?) ?? '',
          countryEn: (r['country_en'] as String?) ?? '',
          latitude: (r['latitude'] as num?)?.toDouble() ?? 0.0,
          longitude: (r['longitude'] as num?)?.toDouble() ?? 0.0,
        );
      }).toList();
    } catch (e) {
      debugPrint('CityDatabaseService.getStatesByCountry error: $e');
      return [];
    }
  }

  /// 3. جلب مناطق وبلدات محافظة محددة عبر معرف المحافظة (state_id)
  static Future<List<CityLocation>> getCitiesByState(
    int stateId, {
    String language = 'ar',
  }) async {
    final isAr = language == 'ar';
    try {
      final db = await DBHelper.database;
      final rows = await db.rawQuery('''
        SELECT id, name_ar, name_en, state_id, country_code, country_ar, country_en, latitude, longitude
        FROM cities
        WHERE state_id = ?
        ORDER BY ${isAr ? "name_ar ASC" : "name_en ASC"}
      ''', [stateId]);

      return rows.map((r) {
        return CityLocation(
          id: (r['id'] as num?)?.toInt() ?? 0,
          nameAr: (r['name_ar'] as String?) ?? '',
          nameEn: (r['name_en'] as String?) ?? '',
          stateId: (r['state_id'] as num?)?.toInt() ?? 0,
          countryCode: (r['country_code'] as String?) ?? '',
          countryAr: (r['country_ar'] as String?) ?? '',
          countryEn: (r['country_en'] as String?) ?? '',
          latitude: (r['latitude'] as num?)?.toDouble() ?? 0.0,
          longitude: (r['longitude'] as num?)?.toDouble() ?? 0.0,
        );
      }).toList();
    } catch (e) {
      debugPrint('CityDatabaseService.getCitiesByState error: $e');
      return [];
    }
  }
}
