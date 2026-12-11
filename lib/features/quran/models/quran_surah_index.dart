// ============================================================================
// FILE: lib/features/quran/models/quran_surah_index.dart
// Description: الفهرس الديناميكي للقرآن الكريم ومصدر أسماء السور الثابتة
// لا يحتوي على أي أرقام آيات أو صفحات مسبقة، بل يستقبلها من SQLite الرواية النشطة.
// ============================================================================

/// توصيف السورة الثابت (الاسم والتصنيف فقط)
class SurahMetadata {
  final int number;
  final String nameAr;
  final String nameEn;
  final bool isMakki;

  const SurahMetadata({
    required this.number,
    required this.nameAr,
    required this.nameEn,
    required this.isMakki,
  });
}

/// نموذج السورة الديناميكي المحسوب من قاعدة بيانات الرواية
class DynamicSurahItem {
  final int number;
  final String nameAr;
  final String nameEn;
  final bool isMakki;
  final int versesCount;
  final int startPage;
  final int endPage;
  final int startJuz;

  const DynamicSurahItem({
    required this.number,
    required this.nameAr,
    required this.nameEn,
    required this.isMakki,
    required this.versesCount,
    required this.startPage,
    required this.endPage,
    required this.startJuz,
  });

  String localizedType(bool isAr) {
    if (isAr) {
      return isMakki ? 'مكية' : 'مدنية';
    }
    return isMakki ? 'Meccan' : 'Medinan';
  }
}

/// الفهرس الشامل للرواية النشطة
class DynamicQuranIndex {
  final String riwayahId;
  final List<DynamicSurahItem> surahs;
  final int totalPages;

  const DynamicQuranIndex({
    required this.riwayahId,
    required this.surahs,
    required this.totalPages,
  });

  /// البحث عن السورة التي تنتمي إليها صفحة محددة
  DynamicSurahItem? getSurahForPage(int page) {
    for (final s in surahs) {
      if (page >= s.startPage && page <= s.endPage) {
        return s;
      }
    }
    return surahs.isNotEmpty ? surahs.first : null;
  }

  /// إرجاع قائمة السور المطابقة لبحث نصي
  List<DynamicSurahItem> search(String query) {
    final clean = query.trim().toLowerCase();
    if (clean.isEmpty) return surahs;

    return surahs.where((s) {
      return s.nameAr.contains(clean) ||
          s.nameEn.toLowerCase().contains(clean) ||
          s.number.toString() == clean;
    }).toList();
  }
}

/// المصدر الثابت لأسماء السور الـ 114
class QuranStaticMetadata {
  QuranStaticMetadata._();

  static const List<SurahMetadata> surahs = [
    SurahMetadata(number: 1, nameAr: 'الفاتحة', nameEn: 'Al-Fatihah', isMakki: true),
    SurahMetadata(number: 2, nameAr: 'البقرة', nameEn: 'Al-Baqarah', isMakki: false),
    SurahMetadata(number: 3, nameAr: 'آل عمران', nameEn: 'Ali \'Imran', isMakki: false),
    SurahMetadata(number: 4, nameAr: 'النساء', nameEn: 'An-Nisa', isMakki: false),
    SurahMetadata(number: 5, nameAr: 'المائدة', nameEn: 'Al-Ma\'idah', isMakki: false),
    SurahMetadata(number: 6, nameAr: 'الأنعام', nameEn: 'Al-An\'am', isMakki: true),
    SurahMetadata(number: 7, nameAr: 'الأعراف', nameEn: 'Al-A\'raf', isMakki: true),
    SurahMetadata(number: 8, nameAr: 'الأنفال', nameEn: 'Al-Anfal', isMakki: false),
    SurahMetadata(number: 9, nameAr: 'التوبة', nameEn: 'At-Tawbah', isMakki: false),
    SurahMetadata(number: 10, nameAr: 'يونس', nameEn: 'Yunus', isMakki: true),
    SurahMetadata(number: 11, nameAr: 'هود', nameEn: 'Hud', isMakki: true),
    SurahMetadata(number: 12, nameAr: 'يوسف', nameEn: 'Yusuf', isMakki: true),
    SurahMetadata(number: 13, nameAr: 'الرعد', nameEn: 'Ar-Ra\'d', isMakki: false),
    SurahMetadata(number: 14, nameAr: 'إبراهيم', nameEn: 'Ibrahim', isMakki: true),
    SurahMetadata(number: 15, nameAr: 'الحجر', nameEn: 'Al-Hijr', isMakki: true),
    SurahMetadata(number: 16, nameAr: 'النحل', nameEn: 'An-Nahl', isMakki: true),
    SurahMetadata(number: 17, nameAr: 'الإسراء', nameEn: 'Al-Isra', isMakki: true),
    SurahMetadata(number: 18, nameAr: 'الكهف', nameEn: 'Al-Kahf', isMakki: true),
    SurahMetadata(number: 19, nameAr: 'مريم', nameEn: 'Maryam', isMakki: true),
    SurahMetadata(number: 20, nameAr: 'طه', nameEn: 'Taha', isMakki: true),
    SurahMetadata(number: 21, nameAr: 'الأنبياء', nameEn: 'Al-Anbiya', isMakki: true),
    SurahMetadata(number: 22, nameAr: 'الحج', nameEn: 'Al-Hajj', isMakki: false),
    SurahMetadata(number: 23, nameAr: 'المؤمنون', nameEn: 'Al-Mu\'minun', isMakki: true),
    SurahMetadata(number: 24, nameAr: 'النور', nameEn: 'An-Nur', isMakki: false),
    SurahMetadata(number: 25, nameAr: 'الفرقان', nameEn: 'Al-Furqan', isMakki: true),
    SurahMetadata(number: 26, nameAr: 'الشعراء', nameEn: 'Ash-Shu\'ara', isMakki: true),
    SurahMetadata(number: 27, nameAr: 'النمل', nameEn: 'An-Naml', isMakki: true),
    SurahMetadata(number: 28, nameAr: 'القصص', nameEn: 'Al-Qasas', isMakki: true),
    SurahMetadata(number: 29, nameAr: 'العنكبوت', nameEn: 'Al-\'Ankabut', isMakki: true),
    SurahMetadata(number: 30, nameAr: 'الروم', nameEn: 'Ar-Rum', isMakki: true),
    SurahMetadata(number: 31, nameAr: 'لقمان', nameEn: 'Luqman', isMakki: true),
    SurahMetadata(number: 32, nameAr: 'السجدة', nameEn: 'As-Sajdah', isMakki: true),
    SurahMetadata(number: 33, nameAr: 'الأحزاب', nameEn: 'Al-Ahzab', isMakki: false),
    SurahMetadata(number: 34, nameAr: 'سبأ', nameEn: 'Saba', isMakki: true),
    SurahMetadata(number: 35, nameAr: 'فاطر', nameEn: 'Fatir', isMakki: true),
    SurahMetadata(number: 36, nameAr: 'يس', nameEn: 'Ya-Sin', isMakki: true),
    SurahMetadata(number: 37, nameAr: 'الصافات', nameEn: 'As-Saffat', isMakki: true),
    SurahMetadata(number: 38, nameAr: 'ص', nameEn: 'Sad', isMakki: true),
    SurahMetadata(number: 39, nameAr: 'الزمر', nameEn: 'Az-Zumar', isMakki: true),
    SurahMetadata(number: 40, nameAr: 'غافر', nameEn: 'Ghafir', isMakki: true),
    SurahMetadata(number: 41, nameAr: 'فصلت', nameEn: 'Fussilat', isMakki: true),
    SurahMetadata(number: 42, nameAr: 'الشورى', nameEn: 'Ash-Shura', isMakki: true),
    SurahMetadata(number: 43, nameAr: 'الزخرف', nameEn: 'Az-Zukhruf', isMakki: true),
    SurahMetadata(number: 44, nameAr: 'الدخان', nameEn: 'Ad-Dukhan', isMakki: true),
    SurahMetadata(number: 45, nameAr: 'الجاثية', nameEn: 'Al-Jathiyah', isMakki: true),
    SurahMetadata(number: 46, nameAr: 'الأحقاف', nameEn: 'Al-Ahqaf', isMakki: true),
    SurahMetadata(number: 47, nameAr: 'محمد', nameEn: 'Muhammad', isMakki: false),
    SurahMetadata(number: 48, nameAr: 'الفتح', nameEn: 'Al-Fath', isMakki: false),
    SurahMetadata(number: 49, nameAr: 'الحجرات', nameEn: 'Al-Hujurat', isMakki: false),
    SurahMetadata(number: 50, nameAr: 'ق', nameEn: 'Qaf', isMakki: true),
    SurahMetadata(number: 51, nameAr: 'الذاريات', nameEn: 'Adh-Dhariyat', isMakki: true),
    SurahMetadata(number: 52, nameAr: 'الطور', nameEn: 'At-Tur', isMakki: true),
    SurahMetadata(number: 53, nameAr: 'النجم', nameEn: 'An-Najm', isMakki: true),
    SurahMetadata(number: 54, nameAr: 'القمر', nameEn: 'Al-Qamar', isMakki: true),
    SurahMetadata(number: 55, nameAr: 'الرحمن', nameEn: 'Ar-Rahman', isMakki: false),
    SurahMetadata(number: 56, nameAr: 'الواقعة', nameEn: 'Al-Waqi\'ah', isMakki: true),
    SurahMetadata(number: 57, nameAr: 'الحديد', nameEn: 'Al-Hadid', isMakki: false),
    SurahMetadata(number: 58, nameAr: 'المجادلة', nameEn: 'Al-Mujadila', isMakki: false),
    SurahMetadata(number: 59, nameAr: 'الحشر', nameEn: 'Al-Hashr', isMakki: false),
    SurahMetadata(number: 60, nameAr: 'الممتحنة', nameEn: 'Al-Mumtahanah', isMakki: false),
    SurahMetadata(number: 61, nameAr: 'الصف', nameEn: 'As-Saff', isMakki: false),
    SurahMetadata(number: 62, nameAr: 'الجمعة', nameEn: 'Al-Jumu\'ah', isMakki: false),
    SurahMetadata(number: 63, nameAr: 'المنافقون', nameEn: 'Al-Munafiqun', isMakki: false),
    SurahMetadata(number: 64, nameAr: 'التغابن', nameEn: 'At-Taghabun', isMakki: false),
    SurahMetadata(number: 65, nameAr: 'الطلاق', nameEn: 'At-Talaq', isMakki: false),
    SurahMetadata(number: 66, nameAr: 'التحريم', nameEn: 'At-Tahrim', isMakki: false),
    SurahMetadata(number: 67, nameAr: 'الملك', nameEn: 'Al-Mulk', isMakki: true),
    SurahMetadata(number: 68, nameAr: 'القلم', nameEn: 'Al-Qalam', isMakki: true),
    SurahMetadata(number: 69, nameAr: 'الحاقة', nameEn: 'Al-Haqqah', isMakki: true),
    SurahMetadata(number: 70, nameAr: 'المعارج', nameEn: 'Al-Ma\'arij', isMakki: true),
    SurahMetadata(number: 71, nameAr: 'نوح', nameEn: 'Nuh', isMakki: true),
    SurahMetadata(number: 72, nameAr: 'الجن', nameEn: 'Al-Jinn', isMakki: true),
    SurahMetadata(number: 73, nameAr: 'المزمل', nameEn: 'Al-Muzzammil', isMakki: true),
    SurahMetadata(number: 74, nameAr: 'المدثر', nameEn: 'Al-Muddaththir', isMakki: true),
    SurahMetadata(number: 75, nameAr: 'القيامة', nameEn: 'Al-Qiyamah', isMakki: true),
    SurahMetadata(number: 76, nameAr: 'الإنسان', nameEn: 'Al-Insan', isMakki: false),
    SurahMetadata(number: 77, nameAr: 'المرسلات', nameEn: 'Al-Mursalat', isMakki: true),
    SurahMetadata(number: 78, nameAr: 'النبأ', nameEn: 'An-Naba', isMakki: true),
    SurahMetadata(number: 79, nameAr: 'النازعات', nameEn: 'An-Nazi\'at', isMakki: true),
    SurahMetadata(number: 80, nameAr: 'عبس', nameEn: '\'Abasa', isMakki: true),
    SurahMetadata(number: 81, nameAr: 'التكوير', nameEn: 'At-Takwir', isMakki: true),
    SurahMetadata(number: 82, nameAr: 'الانفطار', nameEn: 'Al-Infitar', isMakki: true),
    SurahMetadata(number: 83, nameAr: 'المطففين', nameEn: 'Al-Mutaffifin', isMakki: true),
    SurahMetadata(number: 84, nameAr: 'الانشقاق', nameEn: 'Al-Inshiqaq', isMakki: true),
    SurahMetadata(number: 85, nameAr: 'البروج', nameEn: 'Al-Buruj', isMakki: true),
    SurahMetadata(number: 86, nameAr: 'الطارق', nameEn: 'At-Tariq', isMakki: true),
    SurahMetadata(number: 87, nameAr: 'الأعلى', nameEn: 'Al-A\'la', isMakki: true),
    SurahMetadata(number: 88, nameAr: 'الغاشية', nameEn: 'Al-Ghashiyah', isMakki: true),
    SurahMetadata(number: 89, nameAr: 'الفجر', nameEn: 'Al-Fajr', isMakki: true),
    SurahMetadata(number: 90, nameAr: 'البلد', nameEn: 'Al-Balad', isMakki: true),
    SurahMetadata(number: 91, nameAr: 'الشمس', nameEn: 'Ash-Shams', isMakki: true),
    SurahMetadata(number: 92, nameAr: 'الليل', nameEn: 'Al-Layl', isMakki: true),
    SurahMetadata(number: 93, nameAr: 'الضحى', nameEn: 'Ad-Duha', isMakki: true),
    SurahMetadata(number: 94, nameAr: 'الشرح', nameEn: 'Ash-Sharh', isMakki: true),
    SurahMetadata(number: 95, nameAr: 'التين', nameEn: 'At-Tin', isMakki: true),
    SurahMetadata(number: 96, nameAr: 'العلق', nameEn: 'Al-\'Alaq', isMakki: true),
    SurahMetadata(number: 97, nameAr: 'القدر', nameEn: 'Al-Qadr', isMakki: true),
    SurahMetadata(number: 98, nameAr: 'البينة', nameEn: 'Al-Bayyinah', isMakki: false),
    SurahMetadata(number: 99, nameAr: 'الزلزلة', nameEn: 'Az-Zalzalah', isMakki: false),
    SurahMetadata(number: 100, nameAr: 'العاديات', nameEn: 'Al-\'Adiyat', isMakki: true),
    SurahMetadata(number: 101, nameAr: 'القارعة', nameEn: 'Al-Qari\'ah', isMakki: true),
    SurahMetadata(number: 102, nameAr: 'التكاثر', nameEn: 'At-Takathur', isMakki: true),
    SurahMetadata(number: 103, nameAr: 'العصر', nameEn: 'Al-\'Asr', isMakki: true),
    SurahMetadata(number: 104, nameAr: 'الهمزة', nameEn: 'Al-Humazah', isMakki: true),
    SurahMetadata(number: 105, nameAr: 'الفيل', nameEn: 'Al-Fil', isMakki: true),
    SurahMetadata(number: 106, nameAr: 'قريش', nameEn: 'Quraysh', isMakki: true),
    SurahMetadata(number: 107, nameAr: 'الماعون', nameEn: 'Al-Ma\'un', isMakki: true),
    SurahMetadata(number: 108, nameAr: 'الكوثر', nameEn: 'Al-Kawthar', isMakki: true),
    SurahMetadata(number: 109, nameAr: 'الكافرون', nameEn: 'Al-Kafirun', isMakki: true),
    SurahMetadata(number: 110, nameAr: 'النصر', nameEn: 'An-Nasr', isMakki: false),
    SurahMetadata(number: 111, nameAr: 'المسد', nameEn: 'Al-Masad', isMakki: true),
    SurahMetadata(number: 112, nameAr: 'الإخلاص', nameEn: 'Al-Ikhlas', isMakki: true),
    SurahMetadata(number: 113, nameAr: 'الفلق', nameEn: 'Al-Falaq', isMakki: true),
    SurahMetadata(number: 114, nameAr: 'الناس', nameEn: 'An-Nas', isMakki: true),
  ];
}
