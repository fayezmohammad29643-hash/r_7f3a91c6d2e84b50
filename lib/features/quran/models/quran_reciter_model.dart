// ============================================================================
// FILE: lib/features/quran/models/quran_reciter_model.dart
// Description: نموذج بيانات وقوائم القراء المعتمدين والتنزيل الذري الآمن
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/services/quran_ayah_timing.dart';

class QuranReciter {
  final int id;
  final int readId;
  final String rawName;
  final String cleanName;
  final String rawiName;
  final String recitationTypeName;
  final String serverUrl;

  const QuranReciter({
    required this.id,
    required this.readId,
    required this.rawName,
    required this.cleanName,
    required this.rawiName,
    required this.recitationTypeName,
    required this.serverUrl,
  });

  static const Map<String, String> _englishNamesByArabicName = {
    'مشاري العفاسي': 'Mishary Rashid Alafasy',
    'محمود خليل الحصري': 'Mahmoud Khalil Al-Husary',
    'محمد صديق المنشاوي': 'Muhammad Siddiq Al-Minshawi',
    'عبدالباسط عبدالصمد': 'Abdul Basit Abdus Samad',
    'أحمد بن علي العجمي': 'Ahmed bin Ali Al-Ajmi',
    'سعد الغامدي': 'Saad Al-Ghamdi',
    'سعود الشريم': 'Saud Al-Shuraim',
    'عبدالرحمن السديس': 'Abdulrahman Al-Sudais',
    'ماهر المعيقلي': 'Maher Al-Muaiqly',
    'ياسر الدوسري': 'Yasser Al-Dosari',
    'أبو بكر الشاطري': 'Abu Bakr Al-Shatri',
    'علي جابر': 'Ali Jaber',
    'علي بن عبدالرحمن الحذيفي': 'Ali ibn Abdulrahman Al-Hudhaify',
    'ناصر القطامي': 'Nasser Al-Qatami',
    'إدريس أبكر': 'Idris Abkar',
    'خالد الجليل': 'Khalid Al-Jaleel',
    'فارس عباد': 'Fares Abbad',
    'صلاح بو خاطر': 'Salah Bukhatir',
    'هاني الرفاعي': 'Hani Al-Rifai',
    'محمد أيوب': 'Muhammad Ayyub',
    'محمد محمود الطبلاوي': 'Muhammad Mahmoud Al-Tablawi',
    'عبدالمحسن القاسم': 'Abdulmuhsin Al-Qasim',
    'صلاح البدير': 'Salah Al-Budair',
    'محمود علي البنا': 'Mahmoud Ali Al-Banna',
    'مصطفى إسماعيل': 'Mustafa Ismail',
    'محمد جبريل': 'Muhammad Jibreel',
    'عبدالله بصفر': 'Abdullah Basfar',
    'عبدالله خياط': 'Abdullah Khayat',
    'خالد القحطاني': 'Khalid Al-Qahtani',
    'أحمد ديبان': 'Ahmad Diban',
    'وديع اليمني': 'Wadie Al-Yamani',
    'يوسف بن نوح أحمد': 'Yusuf bin Nuh Ahmad',
    'إبراهيم الأخضر': 'Ibrahim Al-Akhdar',
    'توفيق الصايغ': 'Tawfiq Al-Sayegh',
    'عبدالبارئ الثبيتي': 'Abdulbari Al-Thubaiti',
    'عادل ريان': 'Adel Rayan',
    'القارئ ياسين': 'Qari Yasin',
    'العيون الكوشي': 'Al-Oyoun Al-Koshi',
    'عمر القزابري': 'Omar Al-Qazabri',
  };

  String localizedName({required bool isArabic}) =>
      localizedNameFromArabic(cleanName, isArabic: isArabic);

  static String localizedNameFromArabic(
    String arabicName, {
    required bool isArabic,
  }) {
    if (isArabic) return arabicName;
    return _englishNamesByArabicName[arabicName] ?? arabicName;
  }

  /// الحصول على رابط السورة المباشر عالي الجودة من خوادم mp3quran
  String getSurahAudioUrl(int surahNumber) {
    final surahPadded = surahNumber.toString().padLeft(3, '0');
    final baseUrl = serverUrl.endsWith('/')
        ? serverUrl.substring(0, serverUrl.length - 1)
        : serverUrl;
    return '$baseUrl/$surahPadded.mp3';
  }

  /// رابط استعلام توقيتات الآيات من mp3quran API v3
  String getTimingApiUrl(int surahNumber) {
    return 'https://www.mp3quran.net/api/v3/ayat_timing?surah=$surahNumber&read=$readId';
  }

  // --------------------------------------------------------------------------
  // 1. قراء رواية حفص عن عاصم المعتمدون
  // --------------------------------------------------------------------------
  static const List<QuranReciter> hafsReciters = [
    QuranReciter(id: 123, readId: 123, rawName: 'مصحف مشاري العفاسي', cleanName: 'مشاري العفاسي', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server8.mp3quran.net/afs'),
    QuranReciter(id: 118, readId: 118, rawName: 'مصحف محمود خليل الحصري', cleanName: 'محمود خليل الحصري', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server13.mp3quran.net/husr'),
    QuranReciter(id: 112, readId: 112, rawName: 'مصحف محمد صديق المنشاوي', cleanName: 'محمد صديق المنشاوي', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server10.mp3quran.net/minsh'),
    QuranReciter(id: 53, readId: 53, rawName: 'مصحف عبدالباسط عبدالصمد', cleanName: 'عبدالباسط عبدالصمد', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server7.mp3quran.net/basit'),
    QuranReciter(id: 5, readId: 5, rawName: 'مصحف أحمد بن علي العجمي', cleanName: 'أحمد بن علي العجمي', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server10.mp3quran.net/ajm'),
    QuranReciter(id: 30, readId: 30, rawName: 'مصحف سعد الغامدي', cleanName: 'سعد الغامدي', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server7.mp3quran.net/s_gmd'),
    QuranReciter(id: 31, readId: 31, rawName: 'مصحف سعود الشريم', cleanName: 'سعود الشريم', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server7.mp3quran.net/shur'),
    QuranReciter(id: 54, readId: 54, rawName: 'مصحف عبدالرحمن السديس', cleanName: 'عبدالرحمن السديس', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server11.mp3quran.net/sds'),
    QuranReciter(id: 133, readId: 133, rawName: 'مصحف ماهر المعيقلي', cleanName: 'ماهر المعيقلي', rawiName: 'حفص', recitationTypeName: 'مجود', serverUrl: 'https://server12.mp3quran.net/maher/Almusshaf-Al-Mojawwad'),
    QuranReciter(id: 92, readId: 92, rawName: 'مصحف ياسر الدوسري', cleanName: 'ياسر الدوسري', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server11.mp3quran.net/yasser'),
    QuranReciter(id: 4, readId: 4, rawName: 'مصحف أبو بكر الشاطري', cleanName: 'أبو بكر الشاطري', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server11.mp3quran.net/shatri'),
    QuranReciter(id: 76, readId: 76, rawName: 'مصحف علي جابر', cleanName: 'علي جابر', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server11.mp3quran.net/a_jbr'),
    QuranReciter(id: 74, readId: 74, rawName: 'مصحف علي بن عبدالرحمن الحذيفي', cleanName: 'علي بن عبدالرحمن الحذيفي', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server9.mp3quran.net/hthfi'),
    QuranReciter(id: 86, readId: 86, rawName: 'مصحف ناصر القطامي', cleanName: 'ناصر القطامي', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server6.mp3quran.net/qtm'),
    QuranReciter(id: 12, readId: 12, rawName: 'مصحف إدريس أبكر', cleanName: 'إدريس أبكر', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server6.mp3quran.net/abkr'),
    QuranReciter(id: 20, readId: 20, rawName: 'مصحف خالد الجليل', cleanName: 'خالد الجليل', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server10.mp3quran.net/jleel'),
    QuranReciter(id: 81, readId: 81, rawName: 'مصحف فارس عباد', cleanName: 'فارس عباد', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server8.mp3quran.net/frs_a'),
    QuranReciter(id: 46, readId: 46, rawName: 'مصحف صلاح بو خاطر', cleanName: 'صلاح بو خاطر', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server8.mp3quran.net/bu_khtr'),
    QuranReciter(id: 89, readId: 89, rawName: 'مصحف هاني الرفاعي', cleanName: 'هاني الرفاعي', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server8.mp3quran.net/hani'),
    QuranReciter(id: 109, readId: 109, rawName: 'مصحف محمد أيوب', cleanName: 'محمد أيوب', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server8.mp3quran.net/ayyub'),
    QuranReciter(id: 106, readId: 106, rawName: 'مصحف محمد محمود الطبلاوي', cleanName: 'محمد محمود الطبلاوي', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server12.mp3quran.net/tblawi'),
    QuranReciter(id: 67, readId: 67, rawName: 'مصحف عبدالمحسن القاسم', cleanName: 'عبدالمحسن القاسم', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server8.mp3quran.net/qasm'),
    QuranReciter(id: 43, readId: 43, rawName: 'مصحف صلاح البدير', cleanName: 'صلاح البدير', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server6.mp3quran.net/s_bud'),
    QuranReciter(id: 122, readId: 122, rawName: 'مصحف محمود علي البنا', cleanName: 'محمود علي البنا', rawiName: 'حفص', recitationTypeName: 'مجود', serverUrl: 'https://server8.mp3quran.net/bna/Almusshaf-Al-Mojawwad'),
    QuranReciter(id: 288, readId: 288, rawName: 'مصحف مصطفى إسماعيل', cleanName: 'مصطفى إسماعيل', rawiName: 'حفص', recitationTypeName: 'مجود', serverUrl: 'https://server8.mp3quran.net/mustafa/Almusshaf-Al-Mojawwad'),
    QuranReciter(id: 31, readId: 31, rawName: 'مصحف محمد جبريل', cleanName: 'محمد جبريل', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server8.mp3quran.net/jbrl'),
    QuranReciter(id: 60, readId: 60, rawName: 'مصحف عبدالله بصفر', cleanName: 'عبدالله بصفر', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server6.mp3quran.net/bsfr'),
    QuranReciter(id: 61, readId: 61, rawName: 'مصحف عبدالله خياط', cleanName: 'عبدالله خياط', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server12.mp3quran.net/kyat'),
    QuranReciter(id: 21, readId: 21, rawName: 'مصحف خالد القحطاني', cleanName: 'خالد القحطاني', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server10.mp3quran.net/qht'),
    QuranReciter(id: 265, readId: 265, rawName: 'مصحف أحمد ديبان', cleanName: 'أحمد ديبان', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server16.mp3quran.net/deban/Rewayat-Hafs-A-n-Assem'),
    QuranReciter(id: 219, readId: 219, rawName: 'مصحف وديع اليمني', cleanName: 'وديع اليمني', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server6.mp3quran.net/wdee3'),
    QuranReciter(id: 193, readId: 193, rawName: 'مصحف يوسف بن نوح أحمد', cleanName: 'يوسف بن نوح أحمد', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server8.mp3quran.net/noah'),
    QuranReciter(id: 1, readId: 1, rawName: 'مصحف إبراهيم الأخضر', cleanName: 'إبراهيم الأخضر', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server6.mp3quran.net/akdr'),
    QuranReciter(id: 17, readId: 17, rawName: 'مصحف توفيق الصايغ', cleanName: 'توفيق الصايغ', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server6.mp3quran.net/twfeeq'),
    QuranReciter(id: 49, readId: 49, rawName: 'مصحف عبدالبارئ الثبيتي', cleanName: 'عبدالبارئ الثبيتي', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server6.mp3quran.net/thubti'),
    QuranReciter(id: 48, readId: 48, rawName: 'مصحف عادل ريان', cleanName: 'عادل ريان', rawiName: 'حفص', recitationTypeName: 'مرتل', serverUrl: 'https://server8.mp3quran.net/ryan'),
  ];

  // --------------------------------------------------------------------------
  // 2. قراء رواية قالون عن نافع المعتمدون
  // --------------------------------------------------------------------------
  static const List<QuranReciter> qalounReciters = [
    QuranReciter(id: 270, readId: 270, rawName: 'مصحف محمود خليل الحصري', cleanName: 'محمود خليل الحصري', rawiName: 'قالون', recitationTypeName: 'مرتل', serverUrl: 'https://server13.mp3quran.net/husr/Rewayat-Qalon-A-n-Nafi'),
    QuranReciter(id: 75, readId: 75, rawName: 'مصحف علي بن عبدالرحمن الحذيفي', cleanName: 'علي بن عبدالرحمن الحذيفي', rawiName: 'قالون', recitationTypeName: 'مرتل', serverUrl: 'https://server9.mp3quran.net/huthifi_qalon'),
  ];

  // --------------------------------------------------------------------------
  // 3. قراء رواية ورش عن نافع المعتمدون
  // --------------------------------------------------------------------------
  static const List<QuranReciter> warshReciters = [
    QuranReciter(id: 120, readId: 120, rawName: 'مصحف محمود خليل الحصري', cleanName: 'محمود خليل الحصري', rawiName: 'ورش', recitationTypeName: 'مرتل', serverUrl: 'https://server13.mp3quran.net/husr/Rewayat-Warsh-A-n-Nafi'),
    QuranReciter(id: 14, readId: 14, rawName: 'مصحف القارئ ياسين', cleanName: 'القارئ ياسين', rawiName: 'ورش', recitationTypeName: 'مرتل', serverUrl: 'https://server11.mp3quran.net/qari'),
    QuranReciter(id: 16, readId: 16, rawName: 'مصحف العيون الكوشي', cleanName: 'العيون الكوشي', rawiName: 'ورش', recitationTypeName: 'مرتل', serverUrl: 'https://server11.mp3quran.net/koshi'),
    QuranReciter(id: 80, readId: 80, rawName: 'مصحف عمر القزابري', cleanName: 'عمر القزابري', rawiName: 'ورش', recitationTypeName: 'مرتل', serverUrl: 'https://server9.mp3quran.net/omar_warsh'),
  ];

  // --------------------------------------------------------------------------
  // 4. قراء رواية الدوري عن أبي عمرو المعتمدون
  // --------------------------------------------------------------------------
  static const List<QuranReciter> douriReciters = [
    QuranReciter(id: 269, readId: 269, rawName: 'مصحف محمود خليل الحصري', cleanName: 'محمود خليل الحصري', rawiName: 'الدوري', recitationTypeName: 'مرتل', serverUrl: 'https://server13.mp3quran.net/husr/Rewayat-Aldori-A-n-Abi-Amr'),
  ];

  static List<QuranReciter> getCuratedRecitersForRiwayah(String riwayahId) {
    switch (riwayahId.toLowerCase()) {
      case 'warsh':
        return warshReciters;
      case 'qaloun':
        return qalounReciters;
      case 'douri':
        return douriReciters;
      case 'hafs':
      default:
        return hafsReciters;
    }
  }

  static QuranReciter findReciterById(int id, String riwayahId) {
    final list = getCuratedRecitersForRiwayah(riwayahId);
    return list.firstWhere(
      (r) => r.id == id,
      orElse: () => list.first,
    );
  }
}

/// خدمة إدارة وتنزيل تلاوات وتوقيتات القراء الحقيقية من mp3quran
class QuranRecitersService {
  QuranRecitersService._({
    Future<Directory> Function()? directoryProvider,
    http.Client Function()? clientFactory,
    Duration audioRequestTimeout = const Duration(seconds: 90),
    Duration audioStreamIdleTimeout = const Duration(seconds: 30),
    Duration timingRequestTimeout = const Duration(seconds: 15),
  })  : _directoryProvider = directoryProvider ?? getApplicationDocumentsDirectory,
        _clientFactory = clientFactory ?? (() => http.Client()),
        _audioRequestTimeout = audioRequestTimeout,
        _audioStreamIdleTimeout = audioStreamIdleTimeout,
        _timingRequestTimeout = timingRequestTimeout;

  @visibleForTesting
  QuranRecitersService.forTesting({
    required Future<Directory> Function() directoryProvider,
    required http.Client Function() clientFactory,
    Duration audioRequestTimeout = const Duration(seconds: 90),
    Duration audioStreamIdleTimeout = const Duration(seconds: 30),
    Duration timingRequestTimeout = const Duration(seconds: 15),
  }) : this._(
          directoryProvider: directoryProvider,
          clientFactory: clientFactory,
          audioRequestTimeout: audioRequestTimeout,
          audioStreamIdleTimeout: audioStreamIdleTimeout,
          timingRequestTimeout: timingRequestTimeout,
        );

  static final QuranRecitersService instance = QuranRecitersService._();

  static const String _keyDownloadedReciters = 'downloaded_quran_reciter_ids';

  final Future<Directory> Function() _directoryProvider;
  final http.Client Function() _clientFactory;
  final Duration _audioRequestTimeout;
  final Duration _audioStreamIdleTimeout;
  final Duration _timingRequestTimeout;

  final Map<String, double> _surahProgress = {};
  final Map<int, double> _fullQuranProgress = {};
  final Map<int, bool> _activeCancellations = {};
  final Map<String, http.Client> _activeClients = {};
  final Set<String> _activeDownloads = {};
  final Set<int> _activeFullDownloads = <int>{};
  final Set<String> _pausedSurahDownloads = {};
  final Set<int> _pausedFullDownloads = {};
  final Map<String, Completer<void>> _surahDownloadCompletions = {};
  final Map<int, Completer<void>> _fullDownloadCompletions = {};

  Future<Directory> _getReciterDirectory(int reciterId) async {
    final dir = await _directoryProvider();
    final reciterDir = Directory(p.join(dir.path, 'quran_audio', 'reciter_$reciterId'));
    if (!reciterDir.existsSync()) {
      reciterDir.createSync(recursive: true);
    }
    return reciterDir;
  }

  Future<String> getLocalSurahPath(int reciterId, int surahNumber) async {
    final dir = await _getReciterDirectory(reciterId);
    final surahPadded = surahNumber.toString().padLeft(3, '0');
    return p.join(dir.path, '$surahPadded.mp3');
  }

  Future<String> getLocalTimingPath(int reciterId, int surahNumber) async {
    final dir = await _getReciterDirectory(reciterId);
    final surahPadded = surahNumber.toString().padLeft(3, '0');
    return p.join(dir.path, '${surahPadded}_timing.json');
  }

  Future<String> getLocalManifestPath(int reciterId) async {
    final dir = await _getReciterDirectory(reciterId);
    return p.join(dir.path, 'manifest.json');
  }

  Future<Map<String, dynamic>?> _readManifest(int reciterId) async {
    final file = File(await getLocalManifestPath(reciterId));
    if (!await file.exists()) return null;
    final decoded = json.decode(await file.readAsString());
    if (decoded is! Map ||
        decoded['schemaVersion'] != 1 ||
        decoded['reciterId'] != reciterId ||
        decoded['surahs'] is! Map) {
      throw const FormatException('Invalid Quran reciter manifest.');
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<Map<String, dynamic>> _manifestEntryForFile(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return {
      'file': p.basename(file.path),
      'bytes': await file.length(),
      'sha256': digest.toString(),
    };
  }

  Future<bool> _matchesManifestEntry(
    File file,
    dynamic rawEntry,
  ) async {
    if (rawEntry is! Map) return false;
    final expectedFile = rawEntry['file'];
    final expectedBytes = rawEntry['bytes'];
    final expectedHash = rawEntry['sha256'];
    if (expectedFile != p.basename(file.path) ||
        expectedBytes is! int ||
        expectedHash is! String) {
      return false;
    }
    if (!await file.exists() || await file.length() != expectedBytes) return false;
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString() == expectedHash;
  }

  Future<void> _writeSurahManifest({
    required QuranReciter reciter,
    required int surahNumber,
    required File audioFile,
    required File timingFile,
  }) async {
    final manifestFile = File(await getLocalManifestPath(reciter.id));
    Map<String, dynamic> manifest;
    try {
      manifest = await _readManifest(reciter.id) ??
          <String, dynamic>{
            'schemaVersion': 1,
            'reciterId': reciter.id,
            'readId': reciter.readId,
            'surahs': <String, dynamic>{},
          };
    } on FormatException {
      manifest = <String, dynamic>{
        'schemaVersion': 1,
        'reciterId': reciter.id,
        'readId': reciter.readId,
        'surahs': <String, dynamic>{},
      };
    }

    if (manifest['readId'] != reciter.readId) {
      manifest = <String, dynamic>{
        'schemaVersion': 1,
        'reciterId': reciter.id,
        'readId': reciter.readId,
        'surahs': <String, dynamic>{},
      };
    }
    final surahs = Map<String, dynamic>.from(manifest['surahs'] as Map);
    final key = surahNumber.toString();
    final entry = <String, dynamic>{
      'audio': await _manifestEntryForFile(audioFile),
    };

    if (await timingFile.exists()) {
      try {
        final decoded = json.decode(await timingFile.readAsString());
        if (QuranAyahTiming.parse(decoded).isNotEmpty) {
          entry['timing'] = await _manifestEntryForFile(timingFile);
        }
      } catch (_) {
        // Keep audio available for full-surah playback; omit invalid timing.
      }
    }

    surahs[key] = entry;
    final updated = <String, dynamic>{
      'schemaVersion': 1,
      'reciterId': reciter.id,
      'readId': reciter.readId,
      'surahs': surahs,
    };
    final temporary = File('${manifestFile.path}.download.tmp');
    await temporary.writeAsString(json.encode(updated), flush: true);
    await _installFileAtomically(temporary, manifestFile);
  }

  /// A manifest-bound timing file is verified against the exact reciter/read
  /// pair and digest. Pre-manifest installations remain supported after parsing.
  Future<bool> isLocalTimingAvailable(
    QuranReciter reciter,
    int surahNumber,
  ) async {
    if (surahNumber < 1 || surahNumber > 114) return false;
    try {
      final timingFile = File(
        await getLocalTimingPath(reciter.id, surahNumber),
      );
      if (!await timingFile.exists() || await timingFile.length() <= 10) {
        return false;
      }
      final decoded = json.decode(await timingFile.readAsString());
      if (QuranAyahTiming.parse(decoded).isEmpty) return false;

      final manifestFile = File(await getLocalManifestPath(reciter.id));
      if (!await manifestFile.exists()) return true;
      final manifest = await _readManifest(reciter.id);
      if (manifest == null || manifest['readId'] != reciter.readId) {
        return false;
      }
      final surahs = Map<String, dynamic>.from(manifest['surahs'] as Map);
      final rawSurah = surahs[surahNumber.toString()];
      if (rawSurah is! Map) return false;
      return await _matchesManifestEntry(timingFile, rawSurah['timing']);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _isValidAudioFile(
    File file, {
    int? reciterId,
    int? surahNumber,
  }) async {
    try {
      if (!await file.exists() || await file.length() <= 10000) return false;
      if (!await _hasMpegAudioFrame(file)) return false;
      if (reciterId == null || surahNumber == null) return true;

      final manifestFile = File(await getLocalManifestPath(reciterId));
      if (!await manifestFile.exists()) return true;
      final manifest = await _readManifest(reciterId);
      if (manifest == null) return false;
      final surahs = Map<String, dynamic>.from(manifest['surahs'] as Map);
      final rawSurah = surahs[surahNumber.toString()];
      if (rawSurah == null) return true; // Legacy file not yet recorded.
      if (rawSurah is! Map) return false;
      return await _matchesManifestEntry(file, rawSurah['audio']);
    } catch (_) {
      return false;
    }
  }

  Future<bool> isSurahDownloaded(int reciterId, int surahNumber) async {
    if (surahNumber < 1 || surahNumber > 114) return false;
    return _isValidAudioFile(
      File(await getLocalSurahPath(reciterId, surahNumber)),
      reciterId: reciterId,
      surahNumber: surahNumber,
    );
  }

  Future<bool> isFullQuranDownloaded(int reciterId) async {
    final directory = await _getReciterDirectory(reciterId);
    for (var surah = 1; surah <= 114; surah++) {
      final name = surah.toString().padLeft(3, '0');
      if (!await _isValidAudioFile(
        File(p.join(directory.path, '$name.mp3')),
        reciterId: reciterId,
        surahNumber: surah,
      )) {
        return false;
      }
    }
    return true;
  }

  Future<int> getDownloadedSurahsCount(int reciterId) async {
    final directory = await _getReciterDirectory(reciterId);
    var count = 0;
    for (var surah = 1; surah <= 114; surah++) {
      final name = surah.toString().padLeft(3, '0');
      if (await _isValidAudioFile(
        File(p.join(directory.path, '$name.mp3')),
        reciterId: reciterId,
        surahNumber: surah,
      )) {
        count++;
      }
    }
    return count;
  }

  double? getFullQuranProgress(int reciterId) => _fullQuranProgress[reciterId];
  double? getSurahProgress(int reciterId, int surahNumber) =>
      _surahProgress['${reciterId}_$surahNumber'];

  bool isFullQuranPaused(int reciterId) =>
      _pausedFullDownloads.contains(reciterId);

  bool isSurahPaused(int reciterId, int surahNumber) =>
      _pausedSurahDownloads.contains('${reciterId}_$surahNumber');

  /// Pauses only the selected surah transfer. Its incomplete temporary MP3 is
  /// retained and resumed with an HTTP Range request; completed files are untouched.
  bool pauseSurahDownload({
    required int reciterId,
    required int surahNumber,
  }) {
    final key = '${reciterId}_$surahNumber';
    if (!_activeDownloads.contains(key) ||
        _activeFullDownloads.contains(reciterId)) {
      return false;
    }
    _pausedSurahDownloads.add(key);
    _activeClients[key]?.close();
    return true;
  }

  Future<bool> resumeSurahDownload({
    required QuranReciter reciter,
    required int surahNumber,
    required void Function(double progress) onProgress,
  }) async {
    final key = '${reciter.id}_$surahNumber';
    if (!_pausedSurahDownloads.contains(key)) return false;
    final pending = _surahDownloadCompletions[key];
    if (pending != null) await pending.future;
    if (!_pausedSurahDownloads.remove(key)) return false;
    return downloadSurah(
      reciter: reciter,
      surahNumber: surahNumber,
      onProgress: onProgress,
    );
  }

  Future<List<QuranReciter>> getRecitersByRiwayah(String riwayahId) async {
    return QuranReciter.getCuratedRecitersForRiwayah(riwayahId);
  }

  Future<void> _installFileAtomically(File temporary, File destination) async {
    final backup = File('${destination.path}.backup');
    if (await backup.exists()) {
      if (await destination.exists()) {
        await backup.delete();
      } else {
        await backup.rename(destination.path);
      }
    }

    final hadDestination = await destination.exists();
    if (hadDestination) await destination.rename(backup.path);
    try {
      await temporary.rename(destination.path);
    } catch (_) {
      if (hadDestination && await backup.exists()) {
        await backup.rename(destination.path);
      }
      rethrow;
    }

    // Once the new file is in place, backup cleanup is best-effort. A cleanup
    // failure must not report a failed install while leaving the new file live.
    if (await backup.exists()) {
      try {
        await backup.delete();
      } catch (error) {
        debugPrint('Unable to remove download backup ${backup.path}: $error');
      }
    }
  }

  /// Checks for a structurally plausible MPEG audio frame without loading the
  /// complete recording into memory. ID3 metadata may precede the first frame.
  Future<bool> _hasMpegAudioFrame(File file) async {
    final handle = await file.open(mode: FileMode.read);
    try {
      final length = await handle.length();
      final bytes = await handle.read(length < 65536 ? length : 65536);
      for (var index = 0; index + 3 < bytes.length; index++) {
        final first = bytes[index];
        final second = bytes[index + 1];
        final third = bytes[index + 2];
        if (first != 0xff || (second & 0xe0) != 0xe0) continue;
        final version = (second >> 3) & 0x03;
        final layer = (second >> 1) & 0x03;
        final bitrateIndex = (third >> 4) & 0x0f;
        final sampleRateIndex = (third >> 2) & 0x03;
        if (version != 0x01 &&
            layer != 0 &&
            bitrateIndex != 0 &&
            bitrateIndex != 0x0f &&
            sampleRateIndex != 0x03) {
          return true;
        }
      }
      return false;
    } finally {
      await handle.close();
    }
  }

  void _reportSurahProgress(
    void Function(double progress) callback,
    double progress,
  ) {
    try {
      callback(progress);
    } catch (error) {
      debugPrint('Quran download progress callback failed: $error');
    }
  }

  /// Downloads to temporary files, validates timing payloads and publishes only
  /// completed resources. Closing the active client interrupts an in-flight request.
  Future<bool> downloadSurah({
    required QuranReciter reciter,
    required int surahNumber,
    required void Function(double progress) onProgress,
  }) async {
    if (surahNumber < 1 || surahNumber > 114) return false;
    final key = '${reciter.id}_$surahNumber';
    if (!_activeDownloads.add(key)) return false;
    final operationCompletion = Completer<void>();
    _surahDownloadCompletions[key] = operationCompletion;
    _surahProgress.putIfAbsent(key, () => 0.0);

    http.Client? client;
    File? audioTemp;
    File? timingTemp;
    var timingPayloadValidated = false;
    try {
      _reportSurahProgress(onProgress, _surahProgress[key] ?? 0.0);
      final audioPath = await getLocalSurahPath(reciter.id, surahNumber);
      final timingPath = await getLocalTimingPath(reciter.id, surahNumber);
      audioTemp = File('$audioPath.download.tmp');
      timingTemp = File('$timingPath.download.tmp');
      client = _clientFactory();
      _activeClients[key] = client;

      final request = http.Request('GET', Uri.parse(reciter.getSurahAudioUrl(surahNumber)))
        ..headers['User-Agent'] = 'Observant-App/1.0'
        ..headers['Accept-Encoding'] = 'identity'
        ..followRedirects = true
        ..maxRedirects = 5;
      final existingBytes =
          await audioTemp.exists() ? await audioTemp.length() : 0;
      if (existingBytes > 0) {
        request.headers['Range'] = 'bytes=$existingBytes-';
      }

      final response = await client.send(request).timeout(_audioRequestTimeout);
      var expectedAudioLength = response.contentLength;
      var appendOffset = 0;
      var audioAlreadyComplete = false;

      if (response.statusCode == 206) {
        final contentRange = response.headers['content-range'] ?? '';
        final rangeMatch = RegExp(
          r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$',
          caseSensitive: false,
        ).firstMatch(contentRange);
        final returnedStart =
            rangeMatch == null ? null : int.tryParse(rangeMatch.group(1)!);
        if (rangeMatch == null || returnedStart != existingBytes) {
          await response.stream.drain<void>();
          return false;
        }
        appendOffset = existingBytes;
        final totalBytes = rangeMatch.group(3) == '*'
            ? null
            : int.tryParse(rangeMatch.group(3)!);
        expectedAudioLength = totalBytes ??
            (response.contentLength == null
                ? null
                : appendOffset + response.contentLength!);
      } else if (response.statusCode == 200) {
        // Some mirrors ignore Range. A 200 response is a complete replacement,
        // never append it to the old partial file.
        if (existingBytes > 0 && await audioTemp.exists()) {
          await audioTemp.delete();
        }
        appendOffset = 0;
        expectedAudioLength = response.contentLength;
      } else if (response.statusCode == 416) {
        // The transfer may have been paused after the final byte arrived but
        // before validation/manifest installation.
        final unsatisfiedRange =
            response.headers['content-range'] ?? '';
        final totalMatch = RegExp(
          r'^bytes\s+\*/(\d+)$',
          caseSensitive: false,
        ).firstMatch(unsatisfiedRange);
        final remoteTotal = totalMatch == null
            ? null
            : int.tryParse(totalMatch.group(1)!);
        await response.stream.drain<void>();
        if (remoteTotal != null &&
            remoteTotal == existingBytes &&
            existingBytes > 10000 &&
            await _hasMpegAudioFrame(audioTemp)) {
          expectedAudioLength = remoteTotal;
          audioAlreadyComplete = true;
        } else {
          return false;
        }
      } else {
        await response.stream.drain<void>();
        return false;
      }

      var received = appendOffset;
      if (!audioAlreadyComplete) {
        final sink = audioTemp.openWrite(
          mode: appendOffset > 0 ? FileMode.append : FileMode.write,
        );
        try {
          if (expectedAudioLength != null && expectedAudioLength > 0) {
            final initialProgress =
                (received / expectedAudioLength).clamp(0.0, 1.0).toDouble();
            _surahProgress[key] = initialProgress;
            _reportSurahProgress(onProgress, initialProgress);
          }
          await for (final chunk
              in response.stream.timeout(_audioStreamIdleTimeout)) {
            if (_activeCancellations[reciter.id] == true ||
                _pausedSurahDownloads.contains(key) ||
                _pausedFullDownloads.contains(reciter.id)) {
              throw StateError('Quran download paused or cancelled.');
            }
            sink.add(chunk);
            received += chunk.length;
            if (expectedAudioLength != null && expectedAudioLength > 0) {
              final progress =
                  (received / expectedAudioLength).clamp(0.0, 1.0).toDouble();
              _surahProgress[key] = progress;
              _reportSurahProgress(onProgress, progress);
            }
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
      }

      final audioLength = await audioTemp.length();
      if (_activeCancellations[reciter.id] == true ||
          _pausedSurahDownloads.contains(key) ||
          _pausedFullDownloads.contains(reciter.id) ||
          audioLength <= 10000 ||
          (expectedAudioLength != null &&
              expectedAudioLength > 0 &&
              audioLength != expectedAudioLength) ||
          !await _hasMpegAudioFrame(audioTemp)) {
        return false;
      }

      // Timing is optional for whole-surah offline playback. Malformed timing
      // payloads never overwrite a previously valid local copy.
      try {
        final timingResponse = await client.get(
          Uri.parse(reciter.getTimingApiUrl(surahNumber)),
          headers: const {'User-Agent': 'Observant-App/1.0'},
        ).timeout(_timingRequestTimeout);
        if (timingResponse.statusCode == 200) {
          final timingText = utf8.decode(timingResponse.bodyBytes);
          final parsed = QuranAyahTiming.parse(json.decode(timingText));
          if (parsed.isNotEmpty) {
            if (await timingTemp.exists()) await timingTemp.delete();
            await timingTemp.writeAsString(timingText, flush: true);
            timingPayloadValidated = true;
          }
        }
      } catch (error) {
        debugPrint('Optional timing download failed for surah $surahNumber: $error');
      }

      if (_activeCancellations[reciter.id] == true ||
          _pausedSurahDownloads.contains(key) ||
          _pausedFullDownloads.contains(reciter.id)) {
        return false;
      }
      final audioFile = File(audioPath);
      final timingFile = File(timingPath);
      await _installFileAtomically(audioTemp, audioFile);
      if (timingPayloadValidated && await timingTemp.exists()) {
        try {
          await _installFileAtomically(timingTemp, timingFile);
        } catch (error) {
          debugPrint('Unable to install optional timing for surah $surahNumber: $error');
        }
      }
      try {
        await _writeSurahManifest(
          reciter: reciter,
          surahNumber: surahNumber,
          audioFile: audioFile,
          timingFile: timingFile,
        );
      } catch (error) {
        // The recording remains structurally validated and usable for
        // full-surah playback; log manifest failure for diagnosis.
        debugPrint('Unable to update Quran reciter manifest: $error');
      }
      _surahProgress[key] = 1.0;
      _reportSurahProgress(onProgress, 1.0);
      return true;
    } catch (error) {
      debugPrint('Error downloading surah $surahNumber: $error');
      return false;
    } finally {
      final preservePartialAudio =
          _pausedSurahDownloads.contains(key) ||
          _pausedFullDownloads.contains(reciter.id);
      if (!preservePartialAudio &&
          audioTemp != null &&
          await audioTemp.exists()) {
        await audioTemp.delete();
      }
      if (timingTemp != null && await timingTemp.exists()) {
        await timingTemp.delete();
      }
      if (!preservePartialAudio) {
        _surahProgress.remove(key);
      }
      if (identical(_activeClients[key], client)) _activeClients.remove(key);
      client?.close();
      _activeDownloads.remove(key);
      if (identical(_surahDownloadCompletions[key], operationCompletion)) {
        _surahDownloadCompletions.remove(key);
      }
      if (!operationCompletion.isCompleted) operationCompletion.complete();
    }
  }

  /// Downloads all surahs. Each validated audio file is a checkpoint, so a
  /// paused operation resumes by skipping files that were already completed.
  Future<bool> downloadFullQuran({
    required QuranReciter reciter,
    required void Function(double progress, int currentSurah, int totalSurahs) onProgress,
  }) async {
    if (!_activeFullDownloads.add(reciter.id)) return false;
    final operationCompletion = Completer<void>();
    _fullDownloadCompletions[reciter.id] = operationCompletion;
    _fullQuranProgress.putIfAbsent(reciter.id, () => 0.0);
    _pausedFullDownloads.remove(reciter.id);
    _activeCancellations[reciter.id] = false;

    try {
      var highestProgress = _fullQuranProgress[reciter.id] ?? 0.0;
      final resumeSurah = (highestProgress * 114)
          .round()
          .clamp(1, 114)
          .toInt();
      try {
        onProgress(highestProgress, resumeSurah, 114);
      } catch (error) {
        debugPrint('Full Quran progress callback failed: $error');
      }

      var allSuccess = true;
      for (var surah = 1; surah <= 114; surah++) {
        if (_activeCancellations[reciter.id] == true) return false;

        final alreadyDownloaded = await isSurahDownloaded(reciter.id, surah);
        if (_activeCancellations[reciter.id] == true) return false;

        if (!alreadyDownloaded) {
          final downloaded = await downloadSurah(
            reciter: reciter,
            surahNumber: surah,
            onProgress: (_) {},
          );
          if (!downloaded) allSuccess = false;
        }
        if (_activeCancellations[reciter.id] == true) return false;

        final candidateProgress = surah / 114.0;
        if (candidateProgress > highestProgress) {
          highestProgress = candidateProgress;
          _fullQuranProgress[reciter.id] = highestProgress;
          try {
            onProgress(highestProgress, surah, 114);
          } catch (error) {
            debugPrint('Full Quran progress callback failed: $error');
          }
        }
      }

      if (allSuccess) {
        final prefs = await SharedPreferences.getInstance();
        final list = prefs.getStringList(_keyDownloadedReciters) ?? [];
        if (!list.contains(reciter.id.toString())) {
          list.add(reciter.id.toString());
          await prefs.setStringList(_keyDownloadedReciters, list);
        }
      }
      return allSuccess;
    } finally {
      _activeFullDownloads.remove(reciter.id);
      if (!_pausedFullDownloads.contains(reciter.id)) {
        _fullQuranProgress.remove(reciter.id);
        _activeCancellations.remove(reciter.id);
      }
      if (identical(_fullDownloadCompletions[reciter.id], operationCompletion)) {
        _fullDownloadCompletions.remove(reciter.id);
      }
      if (!operationCompletion.isCompleted) operationCompletion.complete();
    }
  }

  /// Stops the in-flight request but retains the full-Quran checkpoint.
  bool pauseFullQuranDownload(int reciterId) {
    if (!_activeFullDownloads.contains(reciterId)) return false;
    _pausedFullDownloads.add(reciterId);
    _activeCancellations[reciterId] = true;
    final prefix = '${reciterId}_';
    for (final entry in _activeClients.entries.toList()) {
      if (entry.key.startsWith(prefix)) entry.value.close();
    }
    return true;
  }

  Future<bool> resumeFullQuranDownload({
    required QuranReciter reciter,
    required void Function(double progress, int currentSurah, int totalSurahs) onProgress,
  }) async {
    final pending = _fullDownloadCompletions[reciter.id];
    if (pending != null) await pending.future;
    if (!_pausedFullDownloads.remove(reciter.id)) return false;
    return downloadFullQuran(
      reciter: reciter,
      onProgress: onProgress,
    );
  }

  void cancelFullQuranDownload(int reciterId) {
    if (!_fullQuranProgress.containsKey(reciterId) &&
        !_pausedFullDownloads.contains(reciterId)) {
      return;
    }
    _pausedFullDownloads.remove(reciterId);
    _activeCancellations[reciterId] = true;
    _fullQuranProgress.remove(reciterId);
    final prefix = '${reciterId}_';
    for (final entry in _activeClients.entries.toList()) {
      if (entry.key.startsWith(prefix)) entry.value.close();
    }
    if (!_activeFullDownloads.contains(reciterId)) {
      _activeCancellations.remove(reciterId);
    }
  }
}
