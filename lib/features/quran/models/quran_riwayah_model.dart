// ============================================================================
// FILE: lib/features/quran/models/quran_riwayah_model.dart
// Description: نموذج بيانات الروايات القرآنية المعتمدة (مصحف مجمع الملك فهد - KFQC)
// التعديلات المعمارية:
// 1. التطهير التام لدوال توليد روابط CDN والـ Fallback لملفات الـ JSON القديمة.
// 2. إزالة حقول أسماء مجلدات الـ JSON والمضلعات لتنقية النموذج بالكامل.
// 3. الحفاظ على روابط تنزيل قواعد بيانات SQLite وخطوط الرسم العثماني لكل رواية.
// ============================================================================

class QuranRiwayah {
  final String id;
  final String nameAr;
  final String nameEn;
  final String readerNameAr;
  final String readerNameEn;
  final String fontFamily;
  final String dbFileName;
  final String fontFileName;
  final String? dbDownloadUrl;
  final String? fontDownloadUrl;
  final String expectedDbSha256;
  final bool isDefaultAsset;

  const QuranRiwayah({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.readerNameAr,
    required this.readerNameEn,
    required this.fontFamily,
    required this.dbFileName,
    required this.fontFileName,
    this.dbDownloadUrl,
    this.fontDownloadUrl,
    required this.expectedDbSha256,
    this.isDefaultAsset = false,
  });

  // --------------------------------------------------------------------------
  // 1. رواية حفص عن عاصم (مصحف مجمع الملك فهد - KFQC)
  // --------------------------------------------------------------------------
  static const QuranRiwayah hafs = QuranRiwayah(
    id: 'hafs',
    nameAr: 'حفص عن عاصم',
    nameEn: 'Hafs from Asim',
    readerNameAr: 'عاصم بن أبي النَّجود',
    readerNameEn: 'Asim ibn Abi al-Najud',
    fontFamily: 'UthmanicHafs',
    dbFileName: 'quran.sqlite',
    fontFileName: 'uthmanic-hafs-v22.ttf',
    dbDownloadUrl:
        'https://raw.githubusercontent.com/fayezmohammad29643-hash/Create-layout-/b46129ff162422fc162384755371dce7a8de91d1/input/hafs/quran.sqlite',
    fontDownloadUrl:
        'https://vqtgwxpcynsqgnxltdid.supabase.co/storage/v1/object/public/mushafs/uthmanic-hafs-v22.ttf',
    expectedDbSha256:
        '8ce28bda7f67e4cd0d3e8372ef15e3545a7dfc6d86188cd0394c9b056b5e6ffc',
    isDefaultAsset: false,
  );

  // --------------------------------------------------------------------------
  // 2. رواية ورش عن نافع (مصحف مجمع الملك فهد - KFQC)
  // --------------------------------------------------------------------------
  static const QuranRiwayah warsh = QuranRiwayah(
    id: 'warsh',
    nameAr: 'ورش عن نافع',
    nameEn: 'Warsh from Nafi',
    readerNameAr: 'نافع بن عبد الرحمن المدني',
    readerNameEn: 'Nafi al-Madani',
    fontFamily: 'UthmanicWarsh',
    dbFileName: 'quran_warsh.sqlite',
    fontFileName: 'uthmanic-warsh-v21.ttf',
    expectedDbSha256:
        '665b6c5274b3b92a3db42750b031f73412c764725487a7afc77a5aecd37994d4',
    dbDownloadUrl:
        'https://raw.githubusercontent.com/fayezmohammad29643-hash/Create-layout-/b46129ff162422fc162384755371dce7a8de91d1/input/warsh/quran.sqlite',
    fontDownloadUrl:
        'https://vqtgwxpcynsqgnxltdid.supabase.co/storage/v1/object/public/mushafs/uthmanic-warsh-v21.ttf',
    isDefaultAsset: false,
  );

  // --------------------------------------------------------------------------
  // 3. رواية قالون عن نافع (مصحف مجمع الملك فهد - KFQC)
  // --------------------------------------------------------------------------
  static const QuranRiwayah qaloun = QuranRiwayah(
    id: 'qaloun',
    nameAr: 'قالون عن نافع',
    nameEn: 'Qaloun from Nafi',
    readerNameAr: 'نافع بن عبد الرحمن المدني',
    readerNameEn: 'Nafi al-Madani',
    fontFamily: 'UthmanicQaloun',
    dbFileName: 'quran_Qaloun.sqlite',
    fontFileName: 'uthmanic-qaloun-v21.ttf',
    expectedDbSha256:
        '1425607f7287cbfba3fb55c5182be20d4cc973d1d98f07e8c1959c7e49dda188',
    dbDownloadUrl:
        'https://raw.githubusercontent.com/fayezmohammad29643-hash/Create-layout-/b46129ff162422fc162384755371dce7a8de91d1/input/qalun/quran.sqlite',
    fontDownloadUrl:
        'https://vqtgwxpcynsqgnxltdid.supabase.co/storage/v1/object/public/mushafs/uthmanic-qaloun-v21.ttf',
    isDefaultAsset: false,
  );

  // --------------------------------------------------------------------------
  // 4. رواية الدوري عن أبي عمرو (مصحف مجمع الملك فهد - KFQC)
  // --------------------------------------------------------------------------
  static const QuranRiwayah douri = QuranRiwayah(
    id: 'douri',
    nameAr: 'الدوري عن أبي عمرو',
    nameEn: 'Al-Douri from Abi Amr',
    readerNameAr: 'أبو عمرو بن العلاء البصري',
    readerNameEn: 'Abu Amr al-Basri',
    fontFamily: 'UthmanicDouri',
    dbFileName: 'quran_Al-Douri.sqlite',
    fontFileName: 'uthmanic-douri-v20.ttf',
    expectedDbSha256:
        'df332390de5bb659e8dad57db1ef4df29c5a185fadbbe9ddffe542a32c53bfdd',
    dbDownloadUrl:
        'https://raw.githubusercontent.com/fayezmohammad29643-hash/Create-layout-/b46129ff162422fc162384755371dce7a8de91d1/input/douri/quran.sqlite',
    fontDownloadUrl:
        'https://vqtgwxpcynsqgnxltdid.supabase.co/storage/v1/object/public/mushafs/uthmanic-douri-v20.ttf',
    isDefaultAsset: false,
  );

  static const List<QuranRiwayah> allRiwayahs = [
    hafs,
    warsh,
    qaloun,
    douri,
  ];

  static QuranRiwayah fromId(String id) {
    return allRiwayahs.firstWhere(
      (r) => r.id == id,
      orElse: () => hafs,
    );
  }
}
