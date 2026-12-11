// ============================================================================
// FILE: lib/features/quran/models/quran_reciter_model.dart
// Description: نموذج بيانات وقوائم القراء المعتمدين والتنزيل الذري الآمن
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  QuranRecitersService._();
  static final QuranRecitersService instance = QuranRecitersService._();

  static const String _keyDownloadedReciters = 'downloaded_quran_reciter_ids';

  final Map<String, double> _surahProgress = {};
  final Map<int, double> _fullQuranProgress = {};
  final Map<int, bool> _activeCancellations = {};

  Future<Directory> _getReciterDirectory(int reciterId) async {
    final dir = await getApplicationDocumentsDirectory();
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

  Future<bool> isSurahDownloaded(int reciterId, int surahNumber) async {
    final path = await getLocalSurahPath(reciterId, surahNumber);
    final file = File(path);
    return file.existsSync() && file.lengthSync() > 10000;
  }

  Future<bool> isFullQuranDownloaded(int reciterId) async {
    final dir = await _getReciterDirectory(reciterId);
    if (!dir.existsSync()) return false;
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.mp3') && f.lengthSync() > 10000)
        .toList();
    return files.length >= 114;
  }

  Future<int> getDownloadedSurahsCount(int reciterId) async {
    final dir = await _getReciterDirectory(reciterId);
    if (!dir.existsSync()) return 0;
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.mp3') && f.lengthSync() > 10000)
        .toList();
    return files.length;
  }

  double? getFullQuranProgress(int reciterId) => _fullQuranProgress[reciterId];
  double? getSurahProgress(int reciterId, int surahNumber) =>
      _surahProgress['${reciterId}_$surahNumber'];

  Future<List<QuranReciter>> getRecitersByRiwayah(String riwayahId) async {
    return QuranReciter.getCuratedRecitersForRiwayah(riwayahId);
  }

  /// تنزيل سورة واحدة مع جدول توقيتاتها الزمني بكتابة ذرية آمنة (Atomic Safe Write)
  Future<bool> downloadSurah({
    required QuranReciter reciter,
    required int surahNumber,
    required void Function(double progress) onProgress,
  }) async {
    final key = '${reciter.id}_$surahNumber';
    _surahProgress[key] = 0.0;
    onProgress(0.0);

    final url = reciter.getSurahAudioUrl(surahNumber);
    final finalPath = await getLocalSurahPath(reciter.id, surahNumber);
    final timingPath = await getLocalTimingPath(reciter.id, surahNumber);
    final tempPath = '$finalPath.tmp';
    final timingTempPath = '$timingPath.tmp';
    final client = http.Client();

    try {
      // 1. تنزيل ملف السورة الصوتي MP3
      final request = http.Request('GET', Uri.parse(url));
      request.headers['User-Agent'] = 'Observant-App/1.0';
      request.followRedirects = true;
      request.maxRedirects = 5;

      final response = await client.send(request);

      if (response.statusCode == 200) {
        final contentLength = response.contentLength ?? 0;
        final tempFile = File(tempPath);
        if (tempFile.existsSync()) tempFile.deleteSync();

        final sink = tempFile.openWrite();
        int received = 0;

        await response.stream.listen((chunk) {
          sink.add(chunk);
          received += chunk.length;
          if (contentLength > 0) {
            final progress = (received / contentLength).clamp(0.0, 1.0);
            _surahProgress[key] = progress;
            onProgress(progress);
          }
        }).asFuture();

        await sink.flush();
        await sink.close();

        if (tempFile.existsSync() && tempFile.lengthSync() > 10000) {
          final finalFile = File(finalPath);
          if (finalFile.existsSync()) finalFile.deleteSync();
          await tempFile.rename(finalPath);

          // 2. تنزيل وفحص وحفظ ملف التوقيتات الزمني للسورة ذرياً
          try {
            final timingUrl = reciter.getTimingApiUrl(surahNumber);
            final timingRes = await http.get(Uri.parse(timingUrl), headers: {
              'User-Agent': 'Observant-App/1.0',
            }).timeout(const Duration(seconds: 10));

            if (timingRes.statusCode == 200 && timingRes.body.length > 5) {
              final parsed = json.decode(timingRes.body);
              if (parsed is List) {
                final timingTempFile = File(timingTempPath);
                if (timingTempFile.existsSync()) timingTempFile.deleteSync();
                await timingTempFile.writeAsString(timingRes.body, flush: true);

                final timingFinalFile = File(timingPath);
                if (timingFinalFile.existsSync()) timingFinalFile.deleteSync();
                await timingTempFile.rename(timingPath);
              }
            }
          } catch (_) {
            final timingTempFile = File(timingTempPath);
            if (timingTempFile.existsSync()) timingTempFile.deleteSync();
          }

          _surahProgress.remove(key);
          return true;
        } else {
          if (tempFile.existsSync()) tempFile.deleteSync();
        }
      }
      return false;
    } catch (e) {
      debugPrint('Error downloading surah $surahNumber: $e');
      final tempFile = File(tempPath);
      if (tempFile.existsSync()) tempFile.deleteSync();
      return false;
    } finally {
      _surahProgress.remove(key);
      client.close();
    }
  }

  /// تنزيل القرآن كاملاً مع التوقيتات لجميع السور
  Future<bool> downloadFullQuran({
    required QuranReciter reciter,
    required void Function(double progress, int currentSurah, int totalSurahs) onProgress,
  }) async {
    _fullQuranProgress[reciter.id] = 0.0;
    _activeCancellations[reciter.id] = false;
    onProgress(0.0, 1, 114);

    bool allSuccess = true;

    for (int s = 1; s <= 114; s++) {
      if (_activeCancellations[reciter.id] == true) {
        _fullQuranProgress.remove(reciter.id);
        return false;
      }

      final isAlreadyDownloaded = await isSurahDownloaded(reciter.id, s);
      if (!isAlreadyDownloaded) {
        final ok = await downloadSurah(
          reciter: reciter,
          surahNumber: s,
          onProgress: (_) {},
        );
        if (!ok) allSuccess = false;
      }

      final progress = s / 114.0;
      _fullQuranProgress[reciter.id] = progress;
      onProgress(progress, s, 114);
    }

    _fullQuranProgress.remove(reciter.id);

    if (allSuccess) {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_keyDownloadedReciters) ?? [];
      if (!list.contains(reciter.id.toString())) {
        list.add(reciter.id.toString());
        await prefs.setStringList(_keyDownloadedReciters, list);
      }
    }

    return allSuccess;
  }

  void cancelFullQuranDownload(int reciterId) {
    _activeCancellations[reciterId] = true;
    _fullQuranProgress.remove(reciterId);
  }
}
