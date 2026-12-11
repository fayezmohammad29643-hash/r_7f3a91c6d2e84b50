import 'dart:convert';
import 'package:adhan/adhan.dart';

/// خيارات التنبيه لكل صلاة
enum PrayerNotificationMode {
  silent,       // كتم
  notification, // إشعار وتنبيه بسيط
  fullAdhan,    // أذان كامل أو تكبيرات
}

/// نموذج حفظ تفضيلات وإعدادات التطبيق الشاملة
class AppSettings {
  // معرّف لوحة الألوان المختارة (معرّفات ثابتة للحفاظ على الإعدادات المحفوظة)
  final int paletteId;

  // إعدادات الأرقام
  final bool isArabicDigits;

  // إعدادات الموقع
  final bool isAutoLocation;
  final double latitude;
  final double longitude;
  final String cityName;
  final String countryName;

  // إعدادات الحساب الفلكي
  final CalculationMethod calculationMethod;
  final Madhab madhab;

  // تعديل التقويم الهجري (بالأيام -2 إلى +2)
  final int hijriOffsetDays;

  // تعديل مواقيت الصلاة بالدقائق (+ / -)
  final Map<String, int> manualPrayerOffsets;

  // أوقات انتظار الإقامة بالدقائق لكل صلاة
  final Map<String, int> iqamahDurations;

  // نمط التنبيهات لكل صلاة
  final Map<String, PrayerNotificationMode> prayerNotificationModes;

  // صوت الأذان أو التكبيرات المخصص لكل صلاة على حدة (fajr, dhuhr, asr, maghrib, isha)
  final Map<String, String> selectedPrayerAdhans;

  const AppSettings({
    this.paletteId = 0,
    this.isArabicDigits = true,
    this.isAutoLocation = true,
    this.latitude = 21.4225, // مكة المكرمة كافتراضي
    this.longitude = 39.8262,
    this.cityName = 'مكة المكرمة',
    this.countryName = 'المملكة العربية السعودية',
    this.calculationMethod = CalculationMethod.muslim_world_league,
    this.madhab = Madhab.shafi,
    this.hijriOffsetDays = 0,
    this.manualPrayerOffsets = const {
      'fajr': 0,
      'sunrise': 0,
      'dhuhr': 0,
      'asr': 0,
      'maghrib': 0,
      'isha': 0,
    },
    this.iqamahDurations = const {
      'fajr': 20,
      'dhuhr': 15,
      'asr': 15,
      'maghrib': 10,
      'isha': 15,
    },
    this.prayerNotificationModes = const {
      'fajr': PrayerNotificationMode.fullAdhan,
      'sunrise': PrayerNotificationMode.silent,
      'dhuhr': PrayerNotificationMode.fullAdhan,
      'asr': PrayerNotificationMode.fullAdhan,
      'maghrib': PrayerNotificationMode.fullAdhan,
      'isha': PrayerNotificationMode.fullAdhan,
    },
    this.selectedPrayerAdhans = const {
      'fajr': 'qattami',
      'dhuhr': 'qattami',
      'asr': 'qattami',
      'maghrib': 'qattami',
      'isha': 'qattami',
    },
  });

  AppSettings copyWith({
    int? paletteId,
    bool? isArabicDigits,
    bool? isAutoLocation,
    double? latitude,
    double? longitude,
    String? cityName,
    String? countryName,
    CalculationMethod? calculationMethod,
    Madhab? madhab,
    int? hijriOffsetDays,
    Map<String, int>? manualPrayerOffsets,
    Map<String, int>? iqamahDurations,
    Map<String, PrayerNotificationMode>? prayerNotificationModes,
    Map<String, String>? selectedPrayerAdhans,
  }) {
    return AppSettings(
      paletteId: paletteId ?? this.paletteId,
      isArabicDigits: isArabicDigits ?? this.isArabicDigits,
      isAutoLocation: isAutoLocation ?? this.isAutoLocation,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      cityName: cityName ?? this.cityName,
      countryName: countryName ?? this.countryName,
      calculationMethod: calculationMethod ?? this.calculationMethod,
      madhab: madhab ?? this.madhab,
      hijriOffsetDays: hijriOffsetDays ?? this.hijriOffsetDays,
      manualPrayerOffsets: manualPrayerOffsets ?? this.manualPrayerOffsets,
      iqamahDurations: iqamahDurations ?? this.iqamahDurations,
      prayerNotificationModes: prayerNotificationModes ?? this.prayerNotificationModes,
      selectedPrayerAdhans: selectedPrayerAdhans ?? this.selectedPrayerAdhans,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'paletteId': paletteId,
      'isArabicDigits': isArabicDigits,
      'isAutoLocation': isAutoLocation,
      'latitude': latitude,
      'longitude': longitude,
      'cityName': cityName,
      'countryName': countryName,
      'calculationMethod': calculationMethod.name,
      'madhab': madhab.name,
      'hijriOffsetDays': hijriOffsetDays,
      'manualPrayerOffsets': manualPrayerOffsets,
      'iqamahDurations': iqamahDurations,
      'prayerNotificationModes': prayerNotificationModes.map((k, v) => MapEntry(k, v.name)),
      'selectedPrayerAdhans': selectedPrayerAdhans,
    };
  }

  factory AppSettings.fromMap(Map<String, dynamic> map) {
    CalculationMethod method = CalculationMethod.muslim_world_league;
    if (map['calculationMethod'] != null) {
      method = CalculationMethod.values.firstWhere(
        (m) => m.name == map['calculationMethod'] && m != CalculationMethod.other,
        orElse: () => CalculationMethod.muslim_world_league,
      );
    }

    Madhab mMadhab = Madhab.shafi;
    if (map['madhab'] != null) {
      mMadhab = Madhab.values.firstWhere(
        (m) => m.name == map['madhab'],
        orElse: () => Madhab.shafi,
      );
    }

    Map<String, PrayerNotificationMode> notificationModes = {
      'fajr': PrayerNotificationMode.fullAdhan,
      'sunrise': PrayerNotificationMode.silent,
      'dhuhr': PrayerNotificationMode.fullAdhan,
      'asr': PrayerNotificationMode.fullAdhan,
      'maghrib': PrayerNotificationMode.fullAdhan,
      'isha': PrayerNotificationMode.fullAdhan,
    };

    if (map['prayerNotificationModes'] != null) {
      final rawModes = Map<String, dynamic>.from(map['prayerNotificationModes']);
      rawModes.forEach((k, v) {
        notificationModes[k] = PrayerNotificationMode.values.firstWhere(
          (mode) => mode.name == v,
          orElse: () => PrayerNotificationMode.fullAdhan,
        );
      });
    }

    Map<String, String> prayerAdhans = {
      'fajr': 'qattami',
      'dhuhr': 'qattami',
      'asr': 'qattami',
      'maghrib': 'qattami',
      'isha': 'qattami',
    };

    if (map['selectedPrayerAdhans'] != null) {
      prayerAdhans = Map<String, String>.from(map['selectedPrayerAdhans']);
    }

    return AppSettings(
      paletteId: map['paletteId'] ?? 0,
      isArabicDigits: map['isArabicDigits'] ?? true,
      isAutoLocation: map['isAutoLocation'] ?? true,
      latitude: (map['latitude'] as num?)?.toDouble() ?? 21.4225,
      longitude: (map['longitude'] as num?)?.toDouble() ?? 39.8262,
      cityName: map['cityName'] ?? 'مكة المكرمة',
      countryName: map['countryName'] ?? 'المملكة العربية السعودية',
      calculationMethod: method,
      madhab: mMadhab,
      hijriOffsetDays: map['hijriOffsetDays'] ?? 0,
      manualPrayerOffsets: map['manualPrayerOffsets'] != null
          ? Map<String, int>.from(map['manualPrayerOffsets'])
          : const {'fajr': 0, 'sunrise': 0, 'dhuhr': 0, 'asr': 0, 'maghrib': 0, 'isha': 0},
      iqamahDurations: map['iqamahDurations'] != null
          ? Map<String, int>.from(map['iqamahDurations'])
          : const {'fajr': 20, 'dhuhr': 15, 'asr': 15, 'maghrib': 10, 'isha': 15},
      prayerNotificationModes: notificationModes,
      selectedPrayerAdhans: prayerAdhans,
    );
  }

  String toJson() => json.encode(toMap());

  factory AppSettings.fromJson(String source) =>
      AppSettings.fromMap(json.decode(source) as Map<String, dynamic>);
}
