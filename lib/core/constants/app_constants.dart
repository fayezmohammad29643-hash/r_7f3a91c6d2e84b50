/// ثوابت التطبيق وإعدادات الربط المركزي والتخزين الدائم
class AppConstants {
  // اسم التطبيق العام
  static const String appName = 'Observant';

  // -------------------------------------------------------------
  // إعدادات Supabase المركزية
  // (ضع معرف مشروعك الخاص هنا وسينعكس تلقائياً على كامل التطبيق)
  // -------------------------------------------------------------
  static const String supabaseProjectRef = 'vqtgwxpcynsqgnxltdid';
  static const String supabaseUrl = 'https://vqtgwxpcynsqgnxltdid.supabase.co';
  static const String supabaseAnonKey = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZxdGd3eHBjeW5zcWdueGx0ZGlkIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODcyMTQzNjEsImV4cCI6MjEwMjc5MDM2MX0.zpyUmjRDJUv4a1TdMzIFt_us7XCunf89qx0-ZTLx7SI';

  // رابط مجلد الصوتيات العام المشتق تلقائياً من Supabase Storage
  static const String supabaseAudioBaseUrl =
      '$supabaseUrl/storage/v1/object/public/audio_athan';

  // مفاتيح التخزين المحلي (Storage Keys)
  static const String keyIsFirstRun = 'is_first_run';
  static const String keyLatitude = 'saved_latitude';
  static const String keyLongitude = 'saved_longitude';
  static const String keyCityName = 'saved_city_name';
  static const String keyCountryName = 'saved_country_name';
  static const String keyCalculationMethod = 'saved_calc_method';
  static const String keyThemeMode = 'saved_theme_mode';
  static const String keyEnableIqamaNotification = 'saved_enable_iqama';
  static const String keyIqamaDelayMinutes = 'saved_iqama_delay_minutes';

  // مفاتيح التعديل اليدوي للدقائق (+ / -)
  static const String keyAdjFajr = 'adj_fajr';
  static const String keyAdjSunrise = 'adj_sunrise';
  static const String keyAdjDhuhr = 'adj_dhuhr';
  static const String keyAdjAsr = 'adj_asr';
  static const String keyAdjMaghrib = 'adj_maghrib';
  static const String keyAdjIsha = 'adj_isha';

  // القيم الافتراضية
  static const int defaultIqamaDelayMinutes = 15;
  static const String defaultMethod = 'umm_al_qura';

  // طرق الحساب المدعومة
  static const Map<String, String> calculationMethodsArabic = {
    'umm_al_qura': 'أم القرى - مكة المكرمة (Umm Al-Qura)',
    'muslim_world_league': 'رابطة العالم الإسلامي (MWL)',
    'isna': 'الجمعية الإسلامية لأمريكا الشمالية (ISNA)',
    'egyptian': 'الهيئة المصرية العامة للمساحة',
    'karachi': 'جامعة العلوم الإسلامية بكراتشي',
    'dubai': 'دبي (الشؤون الإسلامية)',
    'kuwait': 'الكويت',
    'qatar': 'قطر',
    'singapore': 'سنغافورة (MUIS)',
  };

  // أسماء الصلوات بالعربية
  static const String fajrArabic = 'الفجر';
  static const String sunriseArabic = 'الشروق';
  static const String dhuhrArabic = 'الظهر';
  static const String asrArabic = 'العصر';
  static const String maghribArabic = 'المغرب';
  static const String ishaArabic = 'العشاء';
}
